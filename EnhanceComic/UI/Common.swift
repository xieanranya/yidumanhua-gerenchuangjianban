import SwiftUI
import UIKit
import ImageIO

// ======================================================================= 本地书库的封面缓存

/// 本地书封面在磁盘上；滚动书架时不能每次都重新解码 JPEG。
enum CoverCache {
    private static var storage: [String: UIImage] = [:]

    static func image(at url: URL?) -> UIImage? {
        guard let url else { return nil }
        if let hit = storage[url.path] { return hit }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        storage[url.path] = image
        return image
    }

    static func invalidate(_ url: URL) {
        storage.removeValue(forKey: url.path)
    }
}

// ======================================================================= 网络图片（在线模块）

/// 在线图片加载器。
///
/// 为什么不用 `AsyncImage`：它一个请求头都不带（不少站点要 UA、有些要 Referer），
/// 也没有超时 —— 连不上的图会一直转圈，还看不到原因；更没有解码缓存，
/// 同一页滚回来要重解一次。禁漫 / 拷贝的图挂在 CDN 上，丢包时就永远停在菊花上，
/// 用户看到的正是「黑屏两个菊花，而且特别卡」。
/// 这里自己发请求：带 UA、15 秒连接 / 25 秒总超时、解码后按显示尺寸下采样、
/// NSCache 缓存、同一个 URL 的并发请求合并成一次，失败能立刻说话。
/// 每页图片的加载进度（0..1），key = 图片 url。给阅读器占位进度条用。
/// 阶段：0.05 下载 → 0.72 解码 → 0.84 裁边 → 0.88+ AI 上色。完成即移除。
enum PageProgress {
    private static let lock = NSLock()
    private static var map: [String: Double] = [:]

    static func of(_ url: String) -> Double {
        lock.lock(); defer { lock.unlock() }
        return map[url] ?? 0
    }

    static func set(_ url: String, _ v: Double) {
        lock.lock(); defer { lock.unlock() }
        map[url] = min(max(v, 0.01), 0.98)
    }

    static func done(_ url: String) {
        lock.lock(); defer { lock.unlock() }
        map.removeValue(forKey: url)
    }
}

final class RemoteImageLoader {
    static let shared = RemoteImageLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var running: [String: Task<UIImage?, Never>] = [:]

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 25
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 128 << 20)
        return URLSession(configuration: cfg)
    }()

    private static let ua =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 " +
        "(KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    private init() {
        cache.countLimit = 240
        // 竖长页现在按全分辨率解码（一张 720x3008 约 8.7MB），96MB 存不下几页
        cache.totalCostLimit = 256 << 20
    }

    func cached(
        _ url: String, maxPixel: CGFloat, headers: [String: String]? = nil, num: Int = 0, crop: Int = 0,
        colorize: Int = 0, sr: Int = 0
    ) -> UIImage? {
        cache.object(forKey: Self.cacheKey(url, maxPixel, headers, num, crop, colorize, sr) as NSString)
    }

    /// maxPixel 是物理像素上限：图再大也只解到这个尺寸（省内存也省 CPU）
    /// - headers: 源在 onImageLoad 里给的请求头（Referer 等），不给会被防盗链拒
    /// - num: 禁漫的分块乱序段数，>1 时按段倒序还原（不还原整页是错位横条）
    /// - sr: 画质增强（超分）：0 关 / 1 自动（仅低清页） / 2 全页
    func image(
        _ url: String,
        referer: String? = nil,
        headers: [String: String]? = nil,
        num: Int = 0,
        maxPixel: CGFloat = 1200,
        crop: Int = 0,
        colorize: Int = 0,
        sr: Int = 0
    ) async -> UIImage? {
        guard !url.isEmpty else { return nil }
        let key = Self.cacheKey(url, maxPixel, headers, num, crop, colorize, sr)
        if let hit = cache.object(forKey: key as NSString) { return hit }

        lock.lock()
        if let task = running[key] {
            lock.unlock()
            return await task.value
        }
        let task = Task<UIImage?, Never>.detached(priority: .userInitiated) { () -> UIImage? in
            await RemoteImageLoader.fetch(
                url,
                referer: referer,
                headers: headers,
                num: num,
                maxPixel: maxPixel,
                crop: crop,
                colorize: colorize,
                sr: sr,
                session: RemoteImageLoader.session
            )
        }
        running[key] = task
        lock.unlock()

        let image = await task.value

        lock.lock()
        running.removeValue(forKey: key)
        lock.unlock()

        if let image {
            cache.setObject(image, forKey: key as NSString, cost: Self.cost(image))
        }
        return image
    }

    /// 上色/后处理算法版本：改了合成逻辑就 +1，旧的上色缓存自动失效
    private static let COLORIZE_PIPE_VER = 3

    private static func cacheKey(
        _ url: String, _ maxPixel: CGFloat, _ headers: [String: String]? = nil, _ num: Int = 0,
        _ crop: Int = 0, _ colorize: Int = 0, _ sr: Int = 0
    ) -> String {
        let bucket = Int(max(320, maxPixel) / 320)
        // 请求头会改变拿到的图（Referer 不同可能一个是 403），必须进 key，否则会串图
        var h = 0
        if let headers, !headers.isEmpty {
            for k in headers.keys.sorted() { h = h &* 31 &+ k.hashValue &+ (headers[k]?.hashValue ?? 0) }
        }
        // crop / colorize / sr 都进 key：裁没裁、上没上色、增没增强是不同的图，
        // 混用会让开关看起来没反应。上色结果 key 带管线版本：改了合成逻辑就 bump
        let cz = colorize == 0 ? "0" : "\(colorize).\(COLORIZE_PIPE_VER)"
        return "\(bucket)|\(num)|\(crop)|\(cz)|\(sr)|\(h)|\(url)"
    }

    private static func cost(_ image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 4 << 20 }
        return cg.bytesPerRow * cg.height
    }

    private static func fetch(
        _ url: String,
        referer: String?,
        headers: [String: String]?,
        num: Int,
        maxPixel: CGFloat,
        crop: Int,
        colorize: Int,
        sr: Int,
        session: URLSession
    ) async -> UIImage? {
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 25
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let referer, !referer.isEmpty {
            req.setValue(referer, forHTTPHeaderField: "Referer")
        }
        // 源自己声明的头优先（它会覆盖上面那几个默认值）
        var hasReferer = !(referer ?? "").isEmpty
        if let headers {
            for (k, v) in headers where !v.isEmpty {
                let lk = k.lowercased()
                if lk == "accept-encoding" || lk == "connection" || lk == "host" || lk == "content-length" { continue }
                if lk == "referer" { hasReferer = true }
                req.setValue(v, forHTTPHeaderField: k)
            }
        }
        // 没拿到 Referer 的（封面/缩略图），用图片自己的站补一个：防盗链多数只校验同站
        if !hasReferer {
            req.setValue("\(u.scheme ?? "https")://\(u.host ?? "")/", forHTTPHeaderField: "Referer")
        }
        do {
            PageProgress.set(url, 0.05)
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard !data.isEmpty else { return nil }
            PageProgress.set(url, 0.72)
            guard let img = downsample(data, maxPixel: maxPixel) else { return nil }
            let straight = num > 1 ? (descramble(img, num: num) ?? img) : img
            // 裁白边放在最后：先还原分块，再按真实画面找边界
            PageProgress.set(url, 0.84)
            let cropped = crop > 0 ? cropWhite(straight, level: crop - 1) : straight
            // 画质增强（超分）：sr 2=全页；1=自动（仅低清页）。
            // shouldEnhance 里还有两道硬闸：源宽已达显示宽（显示端不放大）→ 跳过；
            // 长边超处理上限 2 倍（预处理要缩掉一半以上细节）→ 跳过，避免 GAN 臆造。
            PageProgress.set(url, 0.86)
            var enhanced = cropped
            if SuperResEngine.shouldEnhance(srcW: Int(cropped.size.width), srcH: Int(cropped.size.height),
                                            targetWidth: maxPixel, mode: sr) {
                if let better = await SuperResEngine.enhance(cropped, targetWidth: maxPixel) {
                    enhanced = better
                }
            }
            // 黑白上色在画质增强之后：模型吃的是「干净的画面」
            guard colorize > 0 else { return enhanced }
            PageProgress.set(url, 0.88)
            let out = await ColorizeEngine.colorize(enhanced)
            PageProgress.done(url)
            return out
        } catch {
            PageProgress.done(url)
            return nil
        }
    }

    /// 自动裁白边：只切「整行 / 整列都是白」的那种边。
    ///
    /// 在线源的图经常四周留白，铺到手机上就是左右两条白杠，画面又小又空。
    /// 画面里的白色气泡不会被切 —— 只要那一行有一个像素不是白的，整行就保留。
    ///
    /// - Parameter level: 0 保守 / 1 中 / 2 激进
    static func cropWhite(_ image: UIImage, level: Int) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let w = cg.width
        let h = cg.height
        guard w >= 16, h >= 16 else { return image }

        let bytesPerRow = w * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * h)
        guard let ctx = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let th: UInt8 = level <= 0 ? 232 : (level >= 2 ? 250 : 244)

        func white(_ x: Int, _ y: Int) -> Bool {
            let o = y * bytesPerRow + x * 4
            return buffer[o] >= th && buffer[o + 1] >= th && buffer[o + 2] >= th
        }
        func rowWhite(_ y: Int) -> Bool {
            var x = 0
            while x < w {
                if !white(x, y) { return false }
                x += 3
            }
            return true
        }
        func colWhite(_ x: Int) -> Bool {
            var y = 0
            while y < h {
                if !white(x, y) { return false }
                y += 3
            }
            return true
        }

        var top = 0
        while top < h - 1 && rowWhite(top) { top += 1 }
        var bottom = h - 1
        while bottom > top && rowWhite(bottom) { bottom -= 1 }
        var left = 0
        while left < w - 1 && colWhite(left) { left += 1 }
        var right = w - 1
        while right > left && colWhite(right) { right -= 1 }

        let nw = right - left + 1
        let nh = bottom - top + 1
        // 裁掉一半以上多半是误判（纯白页 / 白底文字页），宁可不裁
        if CGFloat(nw) < CGFloat(w) * 0.45 || CGFloat(nh) < CGFloat(h) * 0.45 { return image }
        if left == 0 && top == 0 && nw == w && nh == h { return image }
        guard let cropped = cg.cropping(to: CGRect(x: left, y: top, width: nw, height: nh)) else {
            return image
        }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }

    /// 禁漫把一页按高度切成 num 段再倒序拼回去。还原 = 第 num-1 段放最上、第 0 段放最下。
    /// 段划分与源里 modifyImage 的算法一致（最后一段吃掉余数）。
    /// JM 乱序还原（按高度切 num 段倒序重拼）。下载器（DownloadManager）也用它。
    static func descramble(_ image: UIImage, num: Int) -> UIImage? {
        guard num > 1, let cg = image.cgImage else { return image }
        let w = cg.width
        let h = cg.height
        let blockSize = h / num
        guard w > 0, h > 0, blockSize > 0 else { return image }
        let remainder = h % num
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }

        var y = 0
        for i in stride(from: num - 1, through: 0, by: -1) {
            let start = i * blockSize
            let end = start + blockSize + (i != num - 1 ? 0 : remainder)
            let ch = end - start
            guard ch > 0, let band = cg.cropping(to: CGRect(x: 0, y: start, width: w, height: ch)) else { continue }
            // CGImage 的 crop 原点是左上；CGContext 的原点在左下，所以要翻一次
            ctx.draw(band, in: CGRect(x: 0, y: h - y - ch, width: w, height: ch))
            y += ch
        }
        guard let out = ctx.makeImage() else { return image }
        return UIImage(cgImage: out, scale: image.scale, orientation: image.imageOrientation)
    }

    private static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let srcOpts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, srcOpts) else { return nil }
        // ThumbnailMaxPixelSize 限制的是「最长边」。阅读页按宽度铺满，对竖长页
        // （禁漫韩漫一页 720x3008 这种）拿它当宽度上限用，会把宽度压到一两百像素，
        // 渲染时再放大几倍 —— 这就是「有的漫画特别模糊」的根源。
        // 竖图改成按「目标宽度」反算最长边，长边封顶 6400 防超大内存。
        var maxSize = maxPixel
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, srcOpts) as? [CFString: Any],
           let w0 = props[kCGImagePropertyPixelWidth] as? CGFloat,
           let h0 = props[kCGImagePropertyPixelHeight] as? CGFloat,
           w0 > 0, h0 > w0 {
            maxSize = min(maxPixel * h0 / w0, 6400)
        }
        let thumb: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxSize),
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumb as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }
}

/// 一张网络图。封面这类位置不显示菊花（失败就留底下的色块），章节页要显示。
struct RemoteImage: View {
    let url: String
    var referer: String? = nil
    var contentMode: ContentMode = .fill
    var maxPixel: CGFloat = 1200
    var spinner: Bool = false

    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if spinner && !failed {
                ProgressView().tint(.white.opacity(0.55))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(url)|\(attempt)") { await load() }
    }

    private func load() async {
        guard !url.isEmpty else {
            failed = true
            return
        }
        if let hit = RemoteImageLoader.shared.cached(url, maxPixel: maxPixel) {
            image = hit
            failed = false
            return
        }
        let got = await RemoteImageLoader.shared.image(url, referer: referer, maxPixel: maxPixel)
        if Task.isCancelled { return }
        image = got
        failed = (got == nil)
    }
}

/// 在线章节的一页：尺寸未知时先按 0.72 的宽高比占位，图到了换成真实比例。
/// 用固定 360pt 的占位块换真实高度，会让整条 LazyVStack 每来一张图就重排一次，
/// 100 多页连着来就是「很卡」的来源。
struct OnlinePageImage: View {
    let url: String
    let index: Int
    var referer: String? = nil
    var headers: [String: String]? = nil
    var descramble: Int = 0
    /// true = 适应屏幕（相册/双页）；false = 按宽度铺满（Webtoon）
    var fit: Bool = false
    /// 0 = 不裁白边；1/2/3 = 裁（等级 + 1）
    var crop: Int = 0
    /// 0 = 黑白上色
    var colorize: Int = 0
    /// 画质增强（超分）：0 关 / 1 自动（仅低清页） / 2 全页
    var sr: Int = 0

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image {
                if fit {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(
                            image.size.width / max(image.size.height, 1),
                            contentMode: .fit
                        )
                }
            } else if failed {
                VStack(spacing: 9) {
                    Text("第 \(index + 1) 页没取到")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.72))
                    Button {
                        failed = false
                        attempt += 1
                    } label: {
                        Text("点这里重试")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(Color(red: 1, green: 0.43, blue: 0.61))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 260)
            } else {
                Color.black
                    .aspectRatio(0.72, contentMode: .fit)
                    .overlay(PageLoadProgress(url: url))
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: "\(url)|\(descramble)|\(crop)|\(colorize)|\(sr)|\(attempt)") { await load() }
    }

    /// 页面加载进度条：下载/解码各阶段 + AI 上色提示（对齐安卓 1.9.48）
    struct PageLoadProgress: View {
        let url: String
        @State private var prog: Double = 0

        var body: some View {
            VStack(spacing: 9) {
                ProgressView(value: prog)
                    .progressViewStyle(.linear)
                    .tint(Color(red: 1, green: 0.43, blue: 0.61).opacity(0.8))
                    .frame(width: 170)
                Text(
                    prog >= 0.85 ? "AI 上色中…" :
                    (prog > 0.02 ? "加载中 \(Int(prog * 100))%" : "加载中…")
                )
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.62))
            }
            .task {
                while !Task.isCancelled {
                    prog = PageProgress.of(url)
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }
        }
    }

    private func load() async {
        let width = UIScreen.main.bounds.width * max(scale, 2)
        if let hit = RemoteImageLoader.shared.cached(
            url, maxPixel: width, headers: headers, num: descramble, crop: crop, colorize: colorize, sr: sr
        ) {
            image = hit
            failed = false
            return
        }
        let got = await RemoteImageLoader.shared.image(
            url, referer: referer, headers: headers, num: descramble, maxPixel: width, crop: crop,
            colorize: colorize, sr: sr
        )
        if Task.isCancelled { return }
        image = got
        failed = (got == nil)
    }
}

enum CoverPalette {    static func typeLabel(_ type: BookType) -> String {
        switch type {
        case .zip: return "ZIP"
        case .rar: return "RAR"
        case .pdf: return "PDF"
        case .folder: return "文件夹"
        }
    }

    /// 7z / tar 解包成文件夹入库，书架上仍标原容器名，免得用户以为格式变了。
    static func label(for book: Book) -> String {
        book.sourceLabel.isEmpty ? typeLabel(book.type) : book.sourceLabel
    }
}

func appVersionText() -> String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    return "v\(version) (\(build))"
}

// ================================================================================= 公共组件

struct HLine: View {
    @Environment(\.appColors) private var c
    var body: some View {
        Rectangle().fill(c.border).frame(height: 0.5)
    }
}

/// 页面大标题。放在网格里时传 inset = false，避免和外层内边距叠成双份。
struct BigTitle: View {
    let text: String
    var sub: String? = nil
    var inset: Bool = true
    /// 标题右侧的操作圆钮（Aidoku 式 Large Title）
    var actions: (() -> AnyView)? = nil
    @Environment(\.appColors) private var c

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(text)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(c.fg)
                    .tracking(-0.6)
                if let sub, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 11.5))
                        .foregroundColor(c.fg3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let actions { actions() }
        }
        .padding(.horizontal, inset ? 18 : 0)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }
}

/// Aidoku 式圆形工具按钮（大标题右侧的搜索/更多入口）
struct CircleToolButton: View {
    let glyph: String
    let onTap: () -> Void
    @Environment(\.appColors) private var c

    var body: some View {
        Button(action: onTap) {
            ZStack {
                Circle()
                    .fill(c.fg3.opacity(0.14))
                    .frame(width: 33, height: 33)
                Text(glyph)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(c.fg2)
            }
        }
        .buttonStyle(.plain)
    }
}

struct SearchStub: View {
    let text: String
    let onTap: () -> Void
    var inset: Bool = true
    @Environment(\.appColors) private var c

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                GlyphView(glyph: .search, tint: c.fg3, size: 15, strokeWidth: 1.6)
                Text(text).font(.system(size: 13)).foregroundColor(c.fg3)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13)
            .frame(height: 40)
            .background(c.card2)
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(c.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, inset ? 16 : 0)
    }
}

struct SectionHeader: View {
    let title: String
    var more: String? = nil
    var onMore: (() -> Void)? = nil
    var inset: Bool = true
    @Environment(\.appColors) private var c

    var body: some View {
        HStack(spacing: 8) {
            // v2：粉色竖条accent，全 App 分区标题统一带（对齐设计原型）
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(c.accent)
                .frame(width: 3, height: 14)
            Text(title)
                .font(.system(size: 15, weight: .heavy))
                .foregroundColor(c.fg)
                .tracking(-0.2)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 0)
            if let more {
                Button {
                    onMore?()
                } label: {
                    Text(more + " ›")
                        .font(.system(size: 11))
                        .foregroundColor(c.fg3)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(onMore == nil)
            }
        }
        .padding(.horizontal, inset ? 18 : 0)
        .padding(.top, 24)
        .padding(.bottom, 11)
    }
}

/// 分区的「全部条目」列表页：发现页点「12 本 ›」进来看这一区的完整内容。
/// 聚合发现页和单源发现页共用；点击行为统一走跨源合并的 DetailView。
struct SectionListView: View {
    let title: String
    let comics: [ComicRow]
    let onBack: () -> Void

    @Environment(\.appColors) private var c

    private let columns = [
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 9),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 9),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 9),
    ]

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(
                title: title,
                subtitle: "\(comics.count) 本",
                onBack: onBack,
                trailing: nil
            )
            HLine()
            if comics.isEmpty {
                Spacer()
                Text("这一区没有内容")
                    .font(.system(size: 12))
                    .foregroundColor(c.fg3)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(Array(comics.enumerated()), id: \.offset) { _, comic in
                            NavigationLink {
                                DetailView(work: comic.asWork)
                            } label: {
                                ComicCell(
                                    title: comic.title,
                                    cover: comic.cover,
                                    sub: comic.sub.isEmpty ? nil : comic.sub,
                                    seed: comic.title.hashValue
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 26)
                }
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct Pill: View {
    let text: String
    var tone: Tone = .neutral
    var fontSize: CGFloat = 10

    @Environment(\.appColors) private var c

    var body: some View {
        Text(text)            .font(.system(size: fontSize, weight: .medium))
            .foregroundColor(tone.fg(c))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tone.bg(c))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

struct MiniButton: View {
    let text: String
    var accent: Bool = false
    var enabled: Bool = true
    let action: () -> Void

    @Environment(\.appColors) private var c

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(accent ? c.accentInk : c.fg)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(accent ? c.accent : c.chip)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(accent ? Color.clear : c.border, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

struct Chip: View {
    let text: String
    let selected: Bool
    let action: () -> Void

    @Environment(\.appColors) private var c

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? c.accentInk : c.fg2)
                .lineLimit(1)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(selected ? c.accent : c.chip)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 网络封面：先铺一个哈希色块，图到了盖上去。图挂了就留色块 + 书名首字。
struct RemoteCover: View {
    let url: String
    let title: String
    let seed: Int
    var badge: String? = nil

    @Environment(\.appColors) private var c

    var body: some View {
        ZStack {
            coverGradient(seed: seed, dark: c.dark)
            // 首字一直垫在底下：图没来（或来不了）时它就是封面，图到了直接盖住。
            initial
            if !url.isEmpty {
                RemoteImage(url: url, contentMode: .fill, maxPixel: 600)
            }
        }
        .clipped()
        .overlay(alignment: .bottomTrailing) {
            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(c.fg)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(c.bg.opacity(0.78))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(5)
            }
        }
    }

    private var initial: some View {
        Text(String(title.prefix(1)))
            .font(.system(size: 30, weight: .bold))
            .foregroundColor(placeholderInk(c.dark).opacity(0.9))
    }
}

/// 首页 Hero 全宽大卡：今日最热。封面内嵌底部渐变 + 白字标题（Apple TV 式）。
struct HeroCard: View {
    let title: String
    let cover: String
    let sourceText: String
    let badge: String?
    let seed: Int

    @Environment(\.appColors) private var c

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteCover(url: cover, title: title, seed: seed, badge: nil)
            LinearGradient(
                colors: [.clear, .black.opacity(0.30), .black.opacity(0.78)],
                startPoint: .center, endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 6) {
                Text("TODAY · 今日最热")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundColor(.white.opacity(0.92))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.white.opacity(0.22)))
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(.white)
                    .tracking(-0.3)
                    .lineLimit(1)
                Text(sourceText)
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.82))
                    .lineLimit(1)
            }
            .padding(14)
        }
        .frame(height: 208)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(c.dark ? 0.42 : 0.16), radius: 12, x: 0, y: 5)
    }
}

/// 三列网格里的一格：封面 + 书名 +（可选）副标题。
struct ComicCell: View {
    let title: String
    let cover: String
    var sub: String? = nil
    var badge: String? = nil
    let seed: Int

    @Environment(\.appColors) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.clear
                .aspectRatio(0.72, contentMode: .fit)
                .overlay { RemoteCover(url: cover, title: title, seed: seed, badge: badge) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(c.dark ? 0.30 : 0.10), radius: 8, x: 0, y: 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(c.border.opacity(0.7), lineWidth: 0.5)
                )
            Text(title)
                .font(.system(size: 11.5))
                .foregroundColor(c.fg)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let sub, !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 9.5))
                    .foregroundColor(c.fg3)
                    .lineLimit(1)
            }
        }
    }
}

struct NoteBar: View {
    let text: String
    var tone: Tone = .neutral
    var inset: Bool = true

    @Environment(\.appColors) private var c

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(tone.fg(c))
                .frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 11))
                .foregroundColor(c.fg2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(tone.bg(c))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, inset ? 18 : 0)
    }
}

struct EmptyHint: View {
    let title: String
    let message: String
    var glyph: Glyph = .search

    @Environment(\.appColors) private var c

    var body: some View {
        VStack(spacing: 9) {
            GlyphView(glyph: glyph, tint: c.fg3, size: 34, strokeWidth: 1.3)
                .padding(.bottom, 2)
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(c.fg)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundColor(c.fg3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 40)
        .padding(.vertical, 46)
    }
}

struct LoadingBox: View {
    var height: CGFloat = 120
    @Environment(\.appColors) private var c

    var body: some View {
        ProgressView()
            .tint(c.accent)
            .frame(maxWidth: .infinity)
            .frame(height: height)
    }
}

// ======================================================================= v4 品牌头

/// v4 品牌头（全部页面的顶部统一结构）：
/// 主题色底 + 粉/紫两团光晕，左下页面大标题 + 副标，右上工具钮槽。
/// 高度固定 92pt（v5 瘦身版），头图里永远不出现封面图——封面只活在网格里。
struct BrandHeader: View {
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil

    @Environment(\.appColors) private var c

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle()
                .fill(c.bg)
                .overlay(
                    ZStack {
                        RadialGradient(
                            colors: [c.accent.opacity(c.dark ? 0.26 : 0.12), .clear],
                            center: UnitPoint(x: 0.88, y: -0.30), startRadius: 0, endRadius: 300
                        )
                        RadialGradient(
                            colors: [Color(hex: 0x7B4BB7).opacity(c.dark ? 0.18 : 0.09), .clear],
                            center: UnitPoint(x: -0.12, y: 1.20), startRadius: 0, endRadius: 250
                        )
                    }
                    .allowsHitTesting(false)
                )
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(c.fg)
                    .tracking(-0.5)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(c.fg3)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
        .frame(height: 92)
        .overlay(alignment: .topTrailing) {
            if let trailing {
                trailing
                    .padding(.top, safeTop() + 6)
                    .padding(.trailing, 14)
            }
        }
    }
}

/// 首页焦点大卡：今日热门第一本。封面铺满当背景（顶部亮、底部压暗），
/// 左下角 pill + 大标题 + 来源。整卡可点（NavigationLink 包在外面的场景用 onTapGesture）。
struct FocusCard: View {
    let title: String
    let cover: String
    let sub: String
    let seed: Int

    @Environment(\.appColors) private var c

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: cover, contentMode: .fill, maxPixel: 1000)
            LinearGradient(
                colors: [.black.opacity(0.04), .black.opacity(0.10), .black.opacity(0.74)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 6) {
                Text("今日热门 · No.1")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(1.2)
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(c.accent.opacity(0.92)))
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
                    .lineLimit(1)
                Text(sub)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.85))
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    .lineLimit(1)
            }
            .padding(14)
        }
        .frame(height: 176)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(c.dark ? 0.35 : 0.16), radius: 10, x: 0, y: 4)
        .contentShape(Rectangle())
    }
}

/// 排行榜网格单元：封面 + 左上排名角标（No.1 粉 / No.2 银 / No.3 铜，其余半透明黑）。
struct RankCell: View {
    let index: Int
    let title: String
    let cover: String
    let seed: Int
    var sub: String? = nil

    @Environment(\.appColors) private var c

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.clear
                .aspectRatio(0.72, contentMode: .fit)
                .overlay {
                    RemoteCover(url: cover, title: title, seed: seed, badge: nil)
                    rankBadge
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(c.dark ? 0.30 : 0.10), radius: 8, x: 0, y: 3)
            Text(title)
                .font(.system(size: 11.5))
                .foregroundColor(c.fg)
                .lineLimit(1)
            if let sub, !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 9.5))
                    .foregroundColor(c.fg3)
                    .lineLimit(1)
            }
        }
    }

    private var rankBadge: some View {
        Text("No.\(index + 1)")
            .font(.system(size: 9, weight: .heavy))
            .tracking(0.5)
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(badgeColor))
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var badgeColor: Color {
        switch index {
        case 0: return c.accent
        case 1: return Color(hex: 0x6B7280)
        case 2: return Color(hex: 0x8A5A2E)
        default: return Color.black.opacity(0.55)
        }
    }
}

/// 「继续阅读」横卡：本地书和在线记录共用一个样子。
/// 本身不带点击（外面可能要用 NavigationLink 包一层），呼叫方自己决定怎么响应。
struct ContinueCard: View {
    let title: String
    let meta: String
    let label: String
    let coverURL: String?
    let localCover: UIImage?
    let seed: Int

    var inset: Bool = true

    @Environment(\.appColors) private var c

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                coverGradient(seed: seed, dark: c.dark)
                if let localCover {
                    Image(uiImage: localCover).resizable().scaledToFill()
                } else if let coverURL, !coverURL.isEmpty {
                    RemoteImage(url: coverURL, contentMode: .fill, maxPixel: 320)
                } else {
                    Text(String(title.prefix(1)))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(placeholderInk(c.dark))
                }
            }
            .frame(width: 52, height: 70)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(c.accent)
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(c.fg)
                    .lineLimit(1)
                Text(meta)
                    .font(.system(size: 10.5))
                    .foregroundColor(c.fg3)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            GlyphView(glyph: .right, tint: c.fg3, size: 15, strokeWidth: 1.6)
        }
        .padding(10)
        .background(c.card2)
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(c.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .contentShape(Rectangle())
        .padding(.horizontal, inset ? 18 : 0)
    }
}

/// 二级页的顶栏：返回箭头 + 标题 + 右侧操作。工程里所有导航都用自绘顶栏，
/// 好处是颜色跟主题完全一致，不会突然冒出一条系统半透明导航条。
struct SubHeader: View {
    let title: String
    var subtitle: String? = nil
    let onBack: (() -> Void)?
    var trailing: AnyView? = nil

    @Environment(\.appColors) private var c

    var body: some View {
        HStack(spacing: 10) {
            if let onBack {
                Button(action: onBack) {
                    GlyphView(glyph: .back, tint: c.fg, size: 19, strokeWidth: 1.8)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(c.fg)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundColor(c.fg3)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let trailing { trailing }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

// ======================================================================= v6 杂志封面

/// v6 轻顶栏：页面名 + 右侧工具钮，透明底（配合暖白/海报色块），替代品牌头。
struct PageTopBar: View {
    let title: String
    var trailing: AnyView? = nil

    @Environment(\.appColors) private var c

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(c.fg)
                .tracking(-0.3)
            Spacer(minLength: 0)
            if let trailing { trailing }
        }
        .padding(.horizontal, 18)
        .padding(.top, safeTop() + 4)
        .padding(.bottom, 6)
    }
}

extension Color {
    /// 向白色混合 ratio 比例（0.85 ≈ 调成浅色）
    func lightened(_ ratio: CGFloat = 0.85) -> Color {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: r + (1 - r) * ratio, green: g + (1 - g) * ratio, blue: b + (1 - b) * ratio)
    }
}

/// 海报底色：从封面提取平均色再调成浅色。封面未加载时回退暖灰。
enum CoverTint {
    private static let cache = NSCache<NSString, UIColor>()

    static func posterTint(url: String) async -> Color {
        if let hit = cache.object(forKey: url as NSString) { return Color(hit) }
        let fallback = Color(hex: 0xEFE7F0)
        guard !url.isEmpty,
              let img = await RemoteImageLoader.shared.image(url, maxPixel: 320) else { return fallback }
        // 缩到 4x4 再画进 1x1 的已知 RGBA 上下文取平均色
        // （UIColor(cgImage:) 的分量提取不可靠，必须用显式 RGBA 位图上下文）
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
        let small = renderer.image { _ in
            img.draw(in: CGRect(origin: .zero, size: CGSize(width: 4, height: 4)))
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        let bitmapCtx = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let bitmapCtx,
              let cg = small.cgImage else { return fallback }
        bitmapCtx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let r = CGFloat(pixel[0]) / 255.0
        let g = CGFloat(pixel[1]) / 255.0
        let b = CGFloat(pixel[2]) / 255.0
        // 平均色调成浅色（向白混合 84%）
        let ui = UIColor(
            red: r + (1 - r) * 0.84,
            green: g + (1 - g) * 0.84,
            blue: b + (1 - b) * 0.84,
            alpha: 1
        )
        cache.setObject(ui, forKey: url as NSString)
        return Color(ui)
    }
}

/// v6 杂志封面海报：浅色色块（封面提取色）+ 右侧竖版封面伸出上沿 20px +
/// 左上竖排装饰标题（最多 6 字）+ 底部完整标题/进度/主按钮。
/// 实机教训：竖排标题不限字数会把海报撑爆（书名+作者 20+ 字全竖排）——
/// 竖排只做装饰（prefix 6），完整标题横排在底部行，整个 ZStack 限高 330。
struct MagazinePoster: View {
    let title: String
    let cover: String
    let pill: String
    let progressLine: String
    let buttonLabel: String
    let onButton: () -> Void
    let onCover: () -> Void

    @Environment(\.appColors) private var c
    @State private var tint: Color = Color(hex: 0xF1E8F4)

    /// 竖排装饰标题：最多 6 字，超出的部分在底部完整显示
    private var verticalTitle: String {
        String(title.replacingOccurrences(of: " ", with: "").prefix(6))
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // 色块：封面提取色的浅色版
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [tint, tint.lightened(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(height: 330)
                .shadow(color: .black.opacity(c.dark ? 0.3 : 0.12), radius: 12, x: 0, y: 5)

            // 竖排装饰标题（左上，限高 240）
            Text(verticalTitle.map { String($0) }.joined(separator: "\n"))
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(c.fg)
                .lineSpacing(6)
                .frame(width: 36, height: 240, alignment: .top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 16)
                .padding(.top, 26)
                .allowsHitTesting(false)

            // 竖版封面（右上，伸出上沿 20px）
            Button(action: onCover) {
                RemoteImage(url: cover, contentMode: .fill, maxPixel: 1000)
                    .frame(height: 262)
                    .frame(maxWidth: 196)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(c.dark ? 0.4 : 0.24), radius: 14, x: 0, y: 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.trailing, 14)
            .offset(y: -20)
            .allowsHitTesting(true)

            // 底部：pill + 完整标题 + 进度 + 主按钮
            VStack(alignment: .leading, spacing: 8) {
                Text(pill)
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(1.1)
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(c.accent.opacity(0.94)))
                    .lineLimit(1)
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(c.fg)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(progressLine)
                    .font(.system(size: 10.5))
                    .foregroundColor(c.fg.opacity(0.72))
                    .lineLimit(1)
                Button(action: onButton) {
                    HStack(spacing: 6) {
                        GlyphView(glyph: .right, tint: .white, size: 11, strokeWidth: 2.2)
                            .rotationEffect(.degrees(-90))
                        Text(buttonLabel)
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(c.accent))
                    .shadow(color: c.accent.opacity(0.34), radius: 9, x: 0, y: 4)
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 62)
            .padding(.trailing, 18)
            .padding(.bottom, 18)
        }
        .frame(height: 330)   // 整体限高：竖排/封面都不允许把海报撑开（封面伸出上沿靠 ZStack 不裁剪）
        .task(id: cover) { tint = await CoverTint.posterTint(url: cover) }
        .contentShape(Rectangle())
    }
}
