import Foundation
import UIKit
import OnnxRuntimeBindings

/// 简称（历史代码/视图层引用）。
typealias ColorizeModel = ColorizeEngine.Model

/// 黑白漫画自动上色（双模型，与安卓对齐）：
///
/// - **动漫**（ANIME）：manga-colorization-v2 generator，ONNX **fp32** 117MB（Tinigon 导出）。
///   输入 [1,5,H,W]：ch0 = 灰度(0..1)，ch1-3 = 颜色提示（自动模式全 0），ch4 = 提示掩码（0）。
///   H/W 为 32 的倍数（动态维度）—— 长边 ≤ 上限（见 sizeTier）对齐 32。
///   输出 [1,3,H,W]：RGB **[-1,1]**（tanh，需 *0.5+0.5 反归一化）。
/// - **写实**（REALISTIC）：DDColor int8 59MB。输入 [1,3,S,S] 灰度×3，输出 [1,2,S,S]
///   的 Lab ab 色度（部分导出给 [1,3,S,S] RGB）；ab 上采样回原尺寸与灰度 L 合成。
///
/// 合成（anime line-mix，与安卓 1.9.52 对齐）：
///   暗部（原图线稿 Y<0.45）→ 亮度用原图（锐利黑线），色度向中性收 55%；
///   其余全部用模型原生输出。不要换回 fp16 模型，也不要直接放大模型输出。
///
/// 任何失败都返回原图，绝不挡阅读。
/// native 崩溃（Swift 拦不住）靠「推理中标记」熔断 + **尺寸降档自愈**：崩一次把
/// 推理长边上限降一档（768→512→384），最低档再崩才真正关掉上色开关。
enum ColorizeEngine {

    // MARK: - 模型定义

    enum Model: String, CaseIterable {
        case anime
        case realistic

        var id: String { rawValue }
        var label: String { self == .anime ? "动漫" : "写实" }
        var file: String {
            self == .anime ? "manga-colorizer-fp32.onnx" : "ddcolor-int8.onnx"
        }
        var bytes: Int {
            self == .anime ? 122_944_482 : 61_926_813
        }
        var sizeHint: String {
            self == .anime ? "约 117MB" : "约 59MB"
        }
        var desc: String {
            self == .anime ? "manga-colorization-v2 fp32 · 明快平涂" : "DDColor int8 · 真实质感"
        }
        var urls: [String] {
            switch self {
            case .anime:
                return [
                    "https://hf-mirror.com/Tinigon/manga-colorizer-onnx/resolve/main/colorizer.onnx",
                    "https://huggingface.co/Tinigon/manga-colorizer-onnx/resolve/main/colorizer.onnx",
                ]
            case .realistic:
                return [
                    "https://hf-mirror.com/Faridzar/ddcolor-mirror/resolve/main/ddcolor-int8.onnx",
                    "https://huggingface.co/Faridzar/ddcolor-mirror/resolve/main/ddcolor-int8.onnx",
                ]
            }
        }
    }

    static func by(style: String) -> Model {
        style == "realistic" ? .realistic : .anime
    }

    // MARK: - 存储路径

    private static let fm = FileManager.default
    private static let legacyModelFile = "manga-colorize-fp16.onnx"

    private static var modelDir: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("models", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func modelURL(_ m: Model) -> URL { modelDir.appendingPathComponent(m.file) }

    static func ready(_ m: Model) -> Bool {
        let size = (try? fm.attributesOfItem(atPath: modelURL(m).path))?[.size] as? Int
        return size == m.bytes
    }

    static func deleteModel(_ m: Model) {
        try? fm.removeItem(at: modelURL(m))
        try? fm.removeItem(atPath: modelURL(m).path + ".part")
        if m == .anime { // 旧 fp16 模型清理
            try? fm.removeItem(at: modelDir.appendingPathComponent(legacyModelFile))
        }
        sessions.removeValue(forKey: m.id)
    }

    // MARK: - 下载（双源，进度回调）

    static func download(_ m: Model, progress: @escaping (Double) -> Void) async throws {
        var lastError: Error?
        for u in m.urls {
            guard let url = URL(string: u) else { continue }
            do {
                try await fetchModel(m, url: url, progress: progress)
                if ready(m) { return }
            } catch { lastError = error }
        }
        throw lastError ?? NSError(
            domain: "colorize", code: -1,
            userInfo: [NSLocalizedDescriptionKey: "模型下载失败：两个源都没成功"]
        )
    }

    private static func fetchModel(_ m: Model, url: URL, progress: @escaping (Double) -> Void) async throws {
        let tmp = modelURL(m).path + ".part"
        try? fm.removeItem(atPath: tmp)
        var req = URLRequest(url: url)
        req.timeoutInterval = 120
        let (stream, resp) = try await URLSession.shared.bytes(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw NSError(domain: "colorize", code: -2,
                userInfo: [NSLocalizedDescriptionKey: "下载源返回异常"])
        }
        let total = Double(max(http.expectedContentLength, 1))
        var data = Data()
        data.reserveCapacity(m.bytes)
        var lastReport = 0
        // 按块读（64KB）：逐字节 for-await 上百 MB 太慢
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        var filled = 0
        for try await byte in stream {
            buffer[filled] = byte
            filled += 1
            if filled == buffer.count {
                data.append(contentsOf: buffer)
                filled = 0
                if data.count - lastReport >= (1 << 20) {
                    lastReport = data.count
                    progress(min(Double(data.count) / total, 0.99))
                }
            }
        }
        if filled > 0 { data.append(contentsOf: buffer[0..<filled]) }
        guard data.count == m.bytes else {
            throw NSError(domain: "colorize", code: -3,
                userInfo: [NSLocalizedDescriptionKey: "模型大小校验失败（拿到 \(data.count) 字节）"])
        }
        try data.write(to: URL(fileURLWithPath: tmp))
        try? fm.removeItem(atPath: modelURL(m).path)
        try fm.moveItem(atPath: tmp, toPath: modelURL(m).path)
        if m == .anime {
            try? fm.removeItem(at: modelDir.appendingPathComponent(legacyModelFile))
        }
        progress(1.0)
    }

    // MARK: - 崩溃熔断 + 尺寸降档

    private static let inflightKey = "colorize.inflight"
    private static let tierKey = "colorize.sizeTier"   // 0=768 / 1=512 / 2=384

    static func markInflight() {
        UserDefaults.standard.set(true, forKey: inflightKey)
    }

    static func clearInflight() {
        UserDefaults.standard.set(false, forKey: inflightKey)
    }

    /// 上次启动时推理标记还挂着 = App 死在上色推理里（native 崩溃）。
    static func wasInflightCrash() -> Bool {
        UserDefaults.standard.bool(forKey: inflightKey)
    }

    /// 启动检查：死过一次就把推理尺寸降一档（768→512→384）；
    /// 只有最低档（384）还崩，才真正关闭上色开关。
    /// 要写 LibraryStore.prefs（MainActor），所以本方法也在主 actor 上跑。
    @MainActor
    static func checkAndAutoDisable(_ store: LibraryStore) {
        guard wasInflightCrash() else { return }
        UserDefaults.standard.set(false, forKey: inflightKey)
        let tier = UserDefaults.standard.integer(forKey: tierKey)
        if tier < 2 {
            // 降一档后保持上色开启，自动重试 —— 大概率是推理内存峰值问题，降分辨率即解
            UserDefaults.standard.set(tier + 1, forKey: tierKey)
            return
        }
        if store.prefs.colorizeOnline {
            var p = store.prefs
            p.colorizeOnline = false
            store.prefs = p
        }
    }

    /// 当前推理长边上限（按降档档位）。
    static var longSideCap: CGFloat {
        CGFloat([768, 512, 384][min(UserDefaults.standard.integer(forKey: tierKey), 2)])
    }

    // MARK: - 推理

    private static let runQueue = DispatchQueue(label: "colorize.run", qos: .userInitiated)
    private static let styleKey = "colorize.style"
    nonisolated(unsafe) private static var sessions: [String: ORTSession] = [:]
    nonisolated(unsafe) private static var env: ORTEnv?

    /// 风格切换时同步写一份到 UserDefaults：推理在后台队列里读，不走 prefs（MainActor）。
    static func setStyle(_ style: String) {
        UserDefaults.standard.set(style, forKey: styleKey)
    }

    static var currentStyle: String {
        UserDefaults.standard.string(forKey: styleKey) ?? "anime"
    }

    private static func acquireSession(_ m: Model) throws -> ORTSession {
        if let s = sessions[m.id] { return s }
        guard ready(m) else {
            throw NSError(domain: "colorize", code: -4,
                userInfo: [NSLocalizedDescriptionKey: "上色模型还没下载"])
        }
        let e = try ORTEnv(loggingLevel: .warning)
        // 会话配置保守化（1.9.88 起）：图优化降 BASIC（ALL 级的常量折叠/图重写在
        // 部分 ORT 构建上是推理 native 崩溃的来源）+ 线程 4（2 太慢，崩溃与线程数无关）。
        let o = try ORTSessionOptions()
        try? o.setIntraOpNumThreads(4)
        try? o.setGraphOptimizationLevel(.basic)
        let s = try ORTSession(env: e, modelPath: modelURL(m).path, sessionOptions: o)
        env = e
        sessions[m.id] = s
        return s
    }

    /// 上色一页（模型按当前风格自动选择）。模型没就绪 / 推理失败一律返回 nil（调用方回退原图）。
    static func colorize(_ input: UIImage) async -> UIImage? {
        let model = by(style: UserDefaults.standard.string(forKey: styleKey) ?? "anime")
        return await withCheckedContinuation { cont in
            runQueue.async {
                markInflight()
                let r: UIImage?
                switch model {
                case .anime: r = runColorizeAnime(input)
                case .realistic: r = runColorizeRealistic(input)
                }
                // 正常走完摘标记；App 若在推理中被杀（native 崩溃），标记残留，
                // 下次启动 checkAndAutoDisable 命中 → 降档重试或自动关上色开关
                clearInflight()
                cont.resume(returning: r)
            }
        }
    }

    private static func runColorizeAnime(_ input: UIImage) -> UIImage? {
        guard let cg = input.cgImage, cg.width > 0, cg.height > 0 else { return nil }
        guard let session = try? acquireSession(.anime) else { return nil }
        return autoreleasepool { colorizeCoreAnime(cg, session: session) }
    }

    private static func runColorizeRealistic(_ input: UIImage) -> UIImage? {
        guard let cg = input.cgImage, cg.width > 0, cg.height > 0 else { return nil }
        guard let session = try? acquireSession(.realistic) else { return nil }
        return autoreleasepool { colorizeCoreRealistic(cg, session: session) }
    }

    // MARK: - 动漫（manga-colorization-v2）

    private static func colorizeCoreAnime(_ cg: CGImage, session: ORTSession) -> UIImage? {
        let w0 = cg.width, h0 = cg.height

        // 推理尺寸：长边 ≤ 上限（降档可到 512/384），对齐 32。只影响色度精细度
        var tw = w0, th = h0
        let long = max(w0, h0)
        let cap = longSideCap
        if CGFloat(long) > cap {
            let k = cap / CGFloat(long)
            tw = Int((CGFloat(w0) * k).rounded())
            th = Int((CGFloat(h0) * k).rounded())
        }
        tw = max(32, (tw / 32) * 32)
        th = max(32, (th / 32) * 32)

        // ---- 原图全分辨率灰度 Y（line-mix 合成用，线稿清晰度全靠它） ----
        var grayFull = [UInt8](repeating: 0, count: w0 * h0)
        var drewFull = false
        grayFull.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            guard let gctx = CGContext(
                data: base, width: w0, height: h0, bitsPerComponent: 8,
                bytesPerRow: w0, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            gctx.interpolationQuality = .high
            gctx.draw(cg, in: CGRect(x: 0, y: 0, width: w0, height: h0))
            drewFull = true
        }
        guard drewFull else { return nil }

        // ---- 画推理用灰度（8bit） ------------------------------------------
        var gray = [UInt8](repeating: 0, count: tw * th)
        var drew = false
        gray.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            guard let gctx = CGContext(
                data: base, width: tw, height: th, bitsPerComponent: 8,
                bytesPerRow: tw, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            gctx.interpolationQuality = .high
            gctx.draw(cg, in: CGRect(x: 0, y: 0, width: tw, height: th))
            drew = true
        }
        guard drew else { return nil }

        // ---- 组输入 [1,5,H,W] ---------------------------------------------
        let plane = th * tw
        var inp = [Float](repeating: 0, count: 5 * plane)
        for i in 0 ..< plane { inp[i] = Float(gray[i]) / 255.0 }
        let inputData = inp.withUnsafeBytes { Data($0) }

        // ---- 推理 -----------------------------------------------------------
        let inName: String
        let outName: String
        do {
            inName = (try? session.inputNames())?.first ?? "input"
            outName = (try? session.outputNames())?.first ?? "output"
            let value = try ORTValue(
                tensorData: NSMutableData(data: inputData),
                elementType: .float,
                shape: [1, 5, NSNumber(value: th), NSNumber(value: tw)]
            )
            let outputs = try session.run(
                withInputs: [inName: value],
                outputNames: Set([outName]),
                runOptions: nil
            )
            guard let out = outputs[outName] else { return nil }
            let outData = try out.tensorData() as Data
            guard outData.count == plane * 3 * MemoryLayout<Float>.size else { return nil }

            // ---- line-mix 合成：暗部线稿用原图亮度（色度收中性），其余用模型原生输出 ----
            let rgba = outData.withUnsafeBytes { buf -> [UInt8] in
                let f = buf.bindMemory(to: Float.self)
                var px = [UInt8](repeating: 255, count: w0 * h0 * 4)
                for y in 0 ..< h0 {
                    let fy = Float(y) * Float(th) / Float(h0)
                    let yi0 = min(Int(fy), th - 1), yi1 = min(yi0 + 1, th - 1)
                    let wy = fy - Float(yi0)
                    let row = y * w0
                    for x in 0 ..< w0 {
                        let fx = Float(x) * Float(tw) / Float(w0)
                        let xi0 = min(Int(fx), tw - 1), xi1 = min(xi0 + 1, tw - 1)
                        let wx = fx - Float(xi0)
                        let i = row + x
                        // 模型 RGB（tanh [-1,1] → 反归一化 [0,1]）双线性采样
                        let mr = clamp01(bilerp(f, 0, plane, tw, xi0, xi1, yi0, yi1, wx, wy) * 0.5 + 0.5)
                        let mg = clamp01(bilerp(f, plane, plane, tw, xi0, xi1, yi0, yi1, wx, wy) * 0.5 + 0.5)
                        let mb = clamp01(bilerp(f, 2 * plane, plane, tw, xi0, xi1, yi0, yi1, wx, wy) * 0.5 + 0.5)
                        let ys = Float(grayFull[i]) / 255.0
                        let ym = 0.299 * mr + 0.587 * mg + 0.114 * mb
                        let mask = max(0.0, min(1.0, (0.45 - ys) / 0.22))
                        let yf = ys * mask + ym * (1 - mask)
                        let chroma = 1.0 - 0.55 * mask
                        let cb = 0.5 + (-0.168736 * mr - 0.331264 * mg + 0.5 * mb) * chroma
                        let cr = 0.5 + (0.5 * mr - 0.418688 * mg - 0.081312 * mb) * chroma
                        px[i * 4 + 0] = clampByte(Float(yf + 1.402 * (cr - 0.5)))
                        px[i * 4 + 1] = clampByte(Float(yf - 0.344136 * (cb - 0.5) - 0.714136 * (cr - 0.5)))
                        px[i * 4 + 2] = clampByte(Float(yf + 1.772 * (cb - 0.5)))
                    }
                }
                return px
            }
            guard let img = image(fromRGBA: rgba, width: w0, height: h0) else { return nil }
            return img
        } catch {
            return nil
        }
    }

    // MARK: - 写实（DDColor）：输入 [1,3,S,S] 灰度×3，输出 ab 色度（兼容 RGB 输出）

    private static func colorizeCoreRealistic(_ cg: CGImage, session: ORTSession) -> UIImage? {
        let w0 = cg.width, h0 = cg.height
        // DDColor 输入固定方图：官方导出为 256（兜底值）
        let side = 256

        // ---- 原图灰度（0..255，合成 L 用） ----
        var gray0 = [UInt8](repeating: 0, count: w0 * h0)
        var drew0 = false
        gray0.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            guard let gctx = CGContext(
                data: base, width: w0, height: h0, bitsPerComponent: 8,
                bytesPerRow: w0, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            gctx.interpolationQuality = .high
            gctx.draw(cg, in: CGRect(x: 0, y: 0, width: w0, height: h0))
            drew0 = true
        }
        guard drew0 else { return nil }

        // ---- 推理用小图灰度（side×side） ----
        var gray = [UInt8](repeating: 0, count: side * side)
        var drew = false
        gray.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            guard let gctx = CGContext(
                data: base, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            gctx.interpolationQuality = .high
            gctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            drew = true
        }
        guard drew else { return nil }

        // ---- 组输入 [1,3,S,S]（灰度复制三通道） ----
        let plane = side * side
        var inp = [Float](repeating: 0, count: 3 * plane)
        for i in 0 ..< plane {
            let v = Float(gray[i]) / 255.0
            inp[i] = v
            inp[plane + i] = v
            inp[2 * plane + i] = v
        }
        let inputData = inp.withUnsafeBytes { Data($0) }

        do {
            let inName = (try? session.inputNames())?.first ?? "input"
            let outName = (try? session.outputNames())?.first ?? "output"
            let value = try ORTValue(
                tensorData: NSMutableData(data: inputData),
                elementType: .float,
                shape: [1, 3, NSNumber(value: side), NSNumber(value: side)]
            )
            let outputs = try session.run(
                withInputs: [inName: value],
                outputNames: Set([outName]),
                runOptions: nil
            )
            guard let out = outputs[outName] else { return nil }
            let outData = try out.tensorData() as Data
            let n = outData.count / MemoryLayout<Float>.size
            guard n == 2 * plane || n == 3 * plane else { return nil }

            let rgba = outData.withUnsafeBytes { buf -> [UInt8] in
                let f = buf.bindMemory(to: Float.self)
                var px = [UInt8](repeating: 255, count: w0 * h0 * 4)
                for y in 0 ..< h0 {
                    let fy = Float(y) * Float(side) / Float(h0)
                    let yi0 = min(Int(fy), side - 1), yi1 = min(yi0 + 1, side - 1)
                    let wy = fy - Float(yi0)
                    let row = y * w0
                    for x in 0 ..< w0 {
                        let fx = Float(x) * Float(side) / Float(w0)
                        let xi0 = min(Int(fx), side - 1), xi1 = min(xi0 + 1, side - 1)
                        let wx = fx - Float(xi0)
                        let i = row + x
                        let L = Double(gray0[i] & 0xFF) * 100.0 / 255.0
                        if n == 2 * plane {
                            // DDColor 原生：Lab ab 色度（无增益，1.9.45/46 的效果用户认可过）
                            let a = Double(bilerp(f, 0, plane, side, xi0, xi1, yi0, yi1, wx, wy))
                            let b = Double(bilerp(f, plane, plane, side, xi0, xi1, yi0, yi1, wx, wy))
                            let rgb = labToRgbBytes(L: L, a: a, b: b)
                            px[i * 4 + 0] = rgb[0]
                            px[i * 4 + 1] = rgb[1]
                            px[i * 4 + 2] = rgb[2]
                        } else {
                            // 某些导出直接给 RGB
                            px[i * 4 + 0] = clampByte(bilerp(f, 0, plane, side, xi0, xi1, yi0, yi1, wx, wy))
                            px[i * 4 + 1] = clampByte(bilerp(f, plane, plane, side, xi0, xi1, yi0, yi1, wx, wy))
                            px[i * 4 + 2] = clampByte(bilerp(f, 2 * plane, plane, side, xi0, xi1, yi0, yi1, wx, wy))
                        }
                    }
                }
                return px
            }
            guard let img = image(fromRGBA: rgba, width: w0, height: h0) else { return nil }
            return img
        } catch {
            return nil
        }
    }

    // MARK: - 图像 / 颜色工具

    private static func clamp01(_ v: Float) -> Float { max(0, min(1, v)) }

    private static func bilerp(
        _ f: UnsafeBufferPointer<Float>, _ chBase: Int, _ plane: Int, _ tw: Int,
        _ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int, _ wx: Float, _ wy: Float
    ) -> Float {
        let v00 = f[chBase + y0 * tw + x0]
        let v10 = f[chBase + y0 * tw + x1]
        let v01 = f[chBase + y1 * tw + x0]
        let v11 = f[chBase + y1 * tw + x1]
        return v00 * (1 - wx) * (1 - wy) + v10 * wx * (1 - wy) +
            v01 * (1 - wx) * wy + v11 * wx * wy
    }

    private static func clampByte(_ f: Float) -> UInt8 {
        UInt8(max(0, min(255, f * 255.0)))
    }

    /// Lab(sRGB, D65) → [R,G,B,A] 字节（sRGB gamma）。
    private static func labToRgbBytes(L: Double, a: Double, b: Double) -> [UInt8] {
        let fy = (L + 16.0) / 116.0
        let fx = a / 500.0 + fy
        let fz = fy - b / 200.0
        let eps = 0.008856
        let k = 903.3
        let xr = pow(fx, 3) > eps ? pow(fx, 3) : (116 * fx - 16) / k
        let yr = L > k * eps ? pow((L + 16) / 116.0, 3) : L / k
        let zr = pow(fz, 3) > eps ? pow(fz, 3) : (116 * fz - 16) / k
        let X = xr * 0.95047
        let Y = yr
        let Z = zr * 1.08883
        let r = 3.2404542 * X - 1.5371385 * Y - 0.4985314 * Z
        let g = -0.9692660 * X + 1.8760108 * Y + 0.0415560 * Z
        let b2 = 0.0556434 * X - 0.2040259 * Y + 1.0572252 * Z
        func gamma(_ c: Double) -> UInt8 {
            let v = max(0.0, min(1.0, c))
            let lin = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
            return UInt8((lin * 255).rounded())
        }
        return [gamma(r), gamma(g), gamma(b2), 255]
    }

    private static func image(fromRGBA px: [UInt8], width: Int, height: Int) -> UIImage? {
        var data = px
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &data, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: cs,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ), let img = ctx.makeImage() else { return nil }
        return UIImage(cgImage: img)
    }
}

/// 模型下载状态机（设置页用），按模型独立。
@MainActor
final class ColorizeModelStore: ObservableObject {

    static let shared = ColorizeModelStore()

    enum MState: Equatable {
        case idle
        case downloading
        case ready
        case failed(String)
    }

    @Published var states: [ColorizeModel: MState] = {
        var d: [ColorizeModel: MState] = [:]
        for m in ColorizeModel.allCases { d[m] = ColorizeEngine.ready(m) ? .ready : .idle }
        return d
    }()
    @Published var progress: [ColorizeModel: Double] = [:]

    func state(of m: ColorizeModel) -> MState { states[m] ?? .idle }
    func progress(of m: ColorizeModel) -> Double { progress[m] ?? 0 }

    func refresh() {
        let downloading = states.values.contains { $0 == .downloading }
        guard !downloading else { return }
        for m in ColorizeModel.allCases {
            states[m] = ColorizeEngine.ready(m) ? .ready : .idle
        }
        progress = [:]
    }

    func startDownload(_ m: ColorizeModel) {
        guard states[m] != .downloading else { return }
        states[m] = .downloading
        progress[m] = 0
        Task {
            do {
                try await ColorizeEngine.download(m) { [weak self] p in
                    Task { @MainActor in self?.progress[m] = p }
                }
                states[m] = .ready
                progress[m] = 1
            } catch {
                states[m] = .failed(error.localizedDescription)
            }
        }
    }
}
