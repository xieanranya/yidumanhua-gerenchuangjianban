import SwiftUI

/// 在线阅读器自己的视觉（v2 · 与全 App 同语言）。
///
/// 配色取自 v2 设计基线：画布纯黑 #000 / 面板 #0D0D11 / 强调粉 #FF6E9C（与四个 Tab 一致）。
/// 粉只用在阅读进度、当前选项与「完成」，其余都是深墨衬底上的白灰文字。
/// 结构：点画面中央呼出上下浮层 —— 顶部玻璃胶囊组（返回圆钮 / 章节名 / 页码），
/// 底部玻璃胶囊大卡（可拖进度行 + 上一话 / 目录 / 设置 / 下一话四键）；
/// 工具栏收起后贴底留一根常驻粉细线（同样可拖）。
enum OnlineSkin {
    static let accent = Color(hex: 0xFF6E9C)                            // 强调粉（v2 全 App 统一）
    static let canvas = Color(hex: 0x000000)                            // 阅绘画布纯黑
    static let sheet  = Color(hex: 0x0D0D11)                            // 面板
    static let hair   = Color.white.opacity(0.065)
    static let fg     = Color(hex: 0xF2F3F6)                            // 文字
    static let value  = Color(hex: 0xB6BBC8)                            // 当前值
    static let disabled = Color(hex: 0x4A4D58)
    static let dim    = Color.white.opacity(0.48)
    static let dim2   = Color.white.opacity(0.30)
    static let scrim  = Color.black.opacity(0.46)

    /// v2 玻璃底座：毛玻璃上叠一层固定深色 tint——压在最亮的漫画页上也不会发白发灰，
    /// 任何背景下都稳定呈现原型里的深玻璃质感。
    @ViewBuilder
    static func glass<S: Shape>(_ shape: S, tint: Double = 0.42) -> some View {
        shape
            .fill(Color.black.opacity(tint))
            .background(.ultraThinMaterial, in: shape)
    }
}

// MARK: - 顶栏（章节名衬底）

/// v2：浮动元素（返回玻璃圆钮 / 章节名衬字 / 页码胶囊），不再整条横栏压顶。
struct OnlineTopBar: View {
    let title: String
    let subtitle: String
    let pageLabel: String
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(OnlineSkin.glass(Circle()))
                    .overlay(Circle().stroke(Color.white.opacity(0.26), lineWidth: 1))
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(title.isEmpty ? "阅读" : title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundColor(.white.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OnlineSkin.glass(Capsule()))
            .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 1))
            .clipShape(Capsule())

            Text(pageLabel)
                .font(.system(size: 10))
                .foregroundColor(.white)
                .lineLimit(1)
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
                .background(OnlineSkin.glass(Capsule()))
                .overlay(Capsule().stroke(Color.white.opacity(0.26), lineWidth: 1))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

// MARK: - 底部栏（进度 + 四键）

/// 进度行（页码 + 细进度条 + 章节序号）+「上一话 / 目录 / 设置 / 下一话」。
/// v2：进度条**所有阅读布局都可拖**——拖动中只更新本地预览（拇指圆点 + 页码跟随），
/// 松手才真正跳页；条漫布局的滚动由 OnlineView 的 scrollJump 接住。
struct OnlineBottomBar: View {
    let current: Int
    let total: Int
    let chapterLabel: String
    let hasPrev: Bool
    let hasNext: Bool
    let chaptersAvailable: Bool
    let onSeek: (Int) -> Void
    let onPrev: () -> Void
    let onContents: () -> Void
    let onSettings: () -> Void
    let onNext: () -> Void

    @State private var dragging = false
    @State private var dragValue = 0

    private var shown: Int {
        min(max(dragging ? dragValue : current, 0), max(total - 1, 0))
    }

    private var ratio: CGFloat {
        guard total > 1 else { return 1 }
        return CGFloat(shown + 1) / CGFloat(total)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("\(min(shown + 1, max(total, 1))) / \(total)")
                    .font(.system(size: 9.5))
                    .foregroundColor(dragging ? OnlineSkin.fg : OnlineSkin.value)
                    .monospacedDigit()
                    .frame(minWidth: 44, alignment: .leading)

                GeometryReader { geo in
                    let w = max(geo.size.width, 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.15)).frame(height: dragging ? 4 : 3)
                        Capsule().fill(OnlineSkin.accent)
                            .frame(width: max(3, w * ratio), height: dragging ? 4 : 3)
                        if dragging {
                            Circle()
                                .fill(OnlineSkin.accent)
                                .frame(width: 13, height: 13)
                                .shadow(color: .black.opacity(0.4), radius: 3, x: 0, y: 1)
                                .offset(x: min(max(w * ratio - 6.5, 0), w - 13))
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                    .contentShape(Rectangle().inset(by: -14))
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                dragging = true
                                let r = min(max(value.location.x / w, 0), 1)
                                dragValue = Int((r * CGFloat(max(total - 1, 1))).rounded())
                            }
                            .onEnded { value in
                                let r = min(max(value.location.x / w, 0), 1)
                                let target = Int((r * CGFloat(max(total - 1, 1))).rounded())
                                dragging = false
                                onSeek(target)
                            }
                    )
                }
                .frame(height: 22)

                Text(chapterLabel)
                    .font(.system(size: 9.5))
                    .foregroundColor(OnlineSkin.value)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 4)

            HStack {
                key("chevron.left", "上一话", enabled: hasPrev, action: onPrev)
                Spacer(minLength: 0)
                key("list.bullet", "目录", enabled: chaptersAvailable, action: onContents)
                Spacer(minLength: 0)
                key("gearshape", "设置", enabled: true, action: onSettings)
                Spacer(minLength: 0)
                key("chevron.right", "下一话", enabled: hasNext, action: onNext)
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)
            .padding(.bottom, 2)
        }
        // v2：悬浮玻璃胶囊底栏——毛玻璃 + 固定深色 tint，压亮图也稳定
        .background(
            OnlineSkin.glass(RoundedRectangle(cornerRadius: 24, style: .continuous), tint: 0.40)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.24), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
        .animation(.easeOut(duration: 0.14), value: dragging)
    }

    private func key(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                Text(label)
                    .font(.system(size: 10))
            }
            .foregroundColor(enabled ? OnlineSkin.fg : OnlineSkin.disabled)
            .frame(width: 66, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// 量设置面板内容的高度：内容少的组不留大片空白，内容多的组再滚动。
private struct PanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - 设置（三组 tab：阅读 / 图像 / 显示）

/// 计划书映射：章节挪到工具栏目录；阅读器/方向/页间距 → 阅读组；
/// 裁白边/上色/画面 → 图像组；亮度/蓝光 → 显示组。
/// 每组只有两三项，当前值用 #B6BBC8，点行进子页调原保存逻辑。
struct OnlineSettingsPanel: View {
    @Binding var prefs: ReaderPrefs
    let onClose: () -> Void

    @State private var tab = 0
    @State private var page = ""
    @State private var contentH: CGFloat = 0
    @ObservedObject private var colorizeStore = ColorizeModelStore.shared

    private let tabs = ["阅读", "图像", "显示"]

    private var layoutLabel: String {
        ReaderLayout.allCases.first { $0 == prefs.onlineLayout }?.label ?? "Webtoon"
    }

    private var cropLabel: String {
        guard prefs.autoCropOnline else { return "关" }
        return "开 · " + ["保守", "中", "激进"][min(max(prefs.cropLevel, 0), 2)]
    }

    private var colorizeLabel: String {
        prefs.colorizeOnline ? "开" : "关"
    }

    private var srLabel: String {
        ["关", "自动 · 仅低清页", "全页"][min(max(prefs.superResOnline, 0), 2)]
    }

    private var filterLabel: String {
        var on: [String] = []
        if prefs.grayscale { on.append("灰度") }
        if prefs.invert { on.append("反色") }
        return on.isEmpty ? "正常" : on.joined(separator: " · ")
    }

    private var title: String {
        switch page {
        case "layout": return "阅读器"
        case "dir": return "阅读方向"
        case "gap": return "页间距"
        case "autospeed": return "自动滚动速度"
        case "crop": return "自动裁白边"
        case "sr": return "画质增强"
        case "colorize": return "黑白上色"
        case "bright": return "亮度"
        case "blue": return "蓝光过滤"
        case "filter": return "画面"
        default: return ""
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.16))
                .frame(width: 34, height: 3.5)
                .padding(.top, 8)
                .padding(.bottom, 4)

            if page.isEmpty {
                head
                tabsRow
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        switch tab {
                        case 0:
                            row("阅读器", layoutLabel) { page = "layout" }
                            row("阅读方向", prefs.rightToLeft ? "右到左" : "左到右") { page = "dir" }
                            row("自动滚动速度", "\(prefs.autoScrollSpeed)x") { page = "autospeed" }
                            row("页间距", prefs.pageGapPercent == 0 ? "无缝" : "\(prefs.pageGapPercent)%", last: true) {
                                page = "gap"
                            }
                        case 1:
                            row("自动裁白边", cropLabel) { page = "crop" }
                            row("画质增强", srLabel) { page = "sr" }
                            row("黑白上色", colorizeLabel) { page = "colorize" }
                            row("画面", filterLabel, last: true) { page = "filter" }
                        default:
                            row("亮度", prefs.autoBrightness ? "跟随系统" : "\(Int(prefs.brightness))%") {
                                page = "bright"
                            }
                            row("蓝光过滤", prefs.blueLight == 0 ? "关" : "\(prefs.blueLight)", last: true) {
                                page = "blue"
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 20)
                    .background(measure)
                }
                .frame(height: sheetHeight)
            } else {
                subHead
                ScrollView(showsIndicators: false) {
                    subBody
                        .padding(.horizontal, 18)
                        .padding(.bottom, 26)
                        .background(measure)
                }
                .frame(height: sheetHeight)
            }
        }
        .frame(maxWidth: .infinity)
        .background(OnlineSkin.sheet)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 0.5)
        )
        .onPreferenceChange(PanelHeightKey.self) { h in
            if abs(h - contentH) > 0.5 { contentH = h }
        }
    }

    private var measure: some View {
        GeometryReader { g in
            Color.clear.preference(key: PanelHeightKey.self, value: g.size.height)
        }
    }

    /// 计划书：设置默认约占屏 38%–45%
    private var sheetHeight: CGFloat {
        let maxH = UIScreen.main.bounds.height * 0.45 - 68
        return min(max(contentH, 120), maxH)
    }

    // MARK: 头部（标题 + 完成）

    private var head: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 44, height: 44)
            Text("阅读设置")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(OnlineSkin.fg)
                .frame(maxWidth: .infinity)
            Button(action: onClose) {
                Text("完成")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(OnlineSkin.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 48)
        .padding(.horizontal, 4)
    }

    private var subHead: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { page = "" }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(OnlineSkin.fg)
                .frame(maxWidth: .infinity)

            Color.clear.frame(width: 44, height: 44)
        }
        .frame(height: 48)
        .padding(.horizontal, 4)
    }

    /// 三组 tab：当前组白字浅底，其余当前值灰
    private var tabsRow: some View {
        HStack(spacing: 6) {
            ForEach(tabs.indices, id: \.self) { i in
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { tab = i }
                } label: {
                    Text(tabs[i])
                        .font(.system(size: 13, weight: tab == i ? .semibold : .regular))
                        .foregroundColor(tab == i ? OnlineSkin.fg : OnlineSkin.value)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(tab == i ? Color.white.opacity(0.07) : Color.white.opacity(0.02))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    // MARK: 组内一行入口

    private func row(
        _ name: String,
        _ value: String,
        last: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(name)
                    .font(.system(size: 14))
                    .foregroundColor(OnlineSkin.fg)
                Spacer(minLength: 8)
                Text(value)
                    .font(.system(size: 12.5))
                    .foregroundColor(OnlineSkin.value)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.22))
                    .padding(.leading, 2)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if !last {
                    Rectangle()
                        .fill(OnlineSkin.hair)
                        .frame(height: 0.5)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: 子页：只有这一项

    @ViewBuilder
    private var subBody: some View {
        switch page {
        case "layout":
            VStack(spacing: 0) {
                ForEach(ReaderLayout.allCases) { layout in
                    option(layout.label, layout.desc, prefs.onlineLayout == layout,
                           last: layout == ReaderLayout.slide) {
                        prefs.onlineLayout = layout
                    }
                }
            }

        case "dir":
            VStack(spacing: 0) {
                option("左到右", "第一页在左边", !prefs.rightToLeft, last: false) {
                    prefs.rightToLeft = false
                }
                option("右到左", "第一页在右边（日漫习惯）", prefs.rightToLeft, last: true) {
                    prefs.rightToLeft = true
                }
            }
            note(prefs.onlineLayout == .webtoon || prefs.onlineLayout == .free
                 ? "当前是竖条模式（上下滚），方向只在相册 / 双页 / 滑动里生效。"
                 : "左右翻的时候从哪一边开始。")

        case "autospeed":
            sliderRow("速度",
                      value: Binding(
                        get: { Double(prefs.autoScrollSpeed) },
                        set: { prefs.autoScrollSpeed = min(max(Int($0.rounded()), 1), 10) }
                      ),
                      range: 1...10,
                      text: "\(prefs.autoScrollSpeed)x")
            ends("慢", "快")
            note("「竖条 / 自由」模式下点右下角的 ▶ 胶囊开始自动滚动，滚到底自动接下一话；拖动屏幕或再点一下即停。")

        case "gap":
            sliderRow("空隙",
                      value: Binding(
                        get: { Double(prefs.pageGapPercent) },
                        set: { prefs.pageGapPercent = min(max(Int($0.rounded()), 0), 20) }
                      ),
                      range: 0...20,
                      text: prefs.pageGapPercent == 0 ? "无缝" : "\(prefs.pageGapPercent)%")
            ends("无缝", "20%")
            note("页与页之间的空隙。看条漫一般保持无缝，翻页阅读时留一点更容易分清两页。")

        case "crop":
            toggleRow("开启", prefs.autoCropOnline) { prefs.autoCropOnline = $0 }
            if prefs.autoCropOnline {
                sliderRow("识别强度",
                          value: Binding(
                            get: { Double(prefs.cropLevel) },
                            set: { prefs.cropLevel = min(max(Int($0.rounded()), 0), 2) }
                          ),
                          range: 0...2,
                          text: ["保守", "中", "激进"][min(max(prefs.cropLevel, 0), 2)])
                ends("保守", "激进")
            }
            note("只裁「整行或整列都是白」的边，画面里的白色气泡和白底对白框不会被切。"
                 + "裁掉超过一半会判定误判，宁可不裁。")

        case "sr":
            option("关", "不做画质增强", prefs.superResOnline == 0, last: false) {
                prefs.superResOnline = 0
            }
            option("自动 · 仅低清页", "源图比屏幕窄一半以上时才增强（推荐）", prefs.superResOnline == 1, last: false) {
                prefs.superResOnline = 1
            }
            option("全页", "每一页都增强（更清晰，但每页要多等几秒）", prefs.superResOnline == 2, last: true) {
                prefs.superResOnline = 2
            }
            note("把低清源页放大重建：轮廓线更锐、压缩块纹和噪点减少（内置模型 2.4MB，"
                 + "无需下载）。增强在后台进行，先显示原图、算完自动替换；对白文字保持原样不被重画。")

        case "colorize":
            toggleRow("开启", prefs.colorizeOnline) { on in
                prefs.colorizeOnline = on
                if on {
                    // 打开开关就自动下载当前风格的模型（模型也可在「我的 → AI 上色模型」管理）
                    let m = ColorizeEngine.by(style: prefs.colorizeStyle)
                    if !ColorizeEngine.ready(m) {
                        colorizeStore.startDownload(m)
                    }
                }
            }
            if prefs.colorizeOnline {
                // 风格选择（切换即自动下载对应模型，两者互不影响）
                HStack(spacing: 8) {
                    ForEach(ColorizeModel.allCases, id: \.rawValue) { m in
                        Button {
                            prefs.colorizeStyle = m.rawValue
                            ColorizeEngine.setStyle(m.rawValue)
                            if !ColorizeEngine.ready(m) {
                                colorizeStore.startDownload(m)
                            }
                        } label: {
                            Text(m.label)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(prefs.colorizeStyle == m.rawValue ? OnlineSkin.accent : .white.opacity(0.65))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(prefs.colorizeStyle == m.rawValue
                                        ? OnlineSkin.accent.opacity(0.16) : Color.white.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)

                let m = ColorizeEngine.by(style: prefs.colorizeStyle)
                switch colorizeStore.state(of: m) {
                case .ready:
                    note("「\(m.label)」模型已就绪。黑白页面会自动上色，每页首次打开要等几秒，"
                         + "看过的页有缓存会秒开。彩色页和本地书不受影响。")
                case .downloading:
                    HStack(spacing: 10) {
                        ProgressView(value: colorizeStore.progress(of: m))
                            .progressViewStyle(.linear)
                            .tint(OnlineSkin.accent)
                        Text("\(Int(colorizeStore.progress(of: m) * 100))%")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.6))
                            .monospacedDigit()
                    }
                    .padding(.vertical, 6)
                    note("正在下载「\(m.label)」模型（\(m.sizeHint)，只下载一次）。下载完成前先显示原图。")
                case .idle:
                    Button {
                        colorizeStore.startDownload(m)
                    } label: {
                        Text("下载「\(m.label)」模型（\(m.sizeHint)，仅一次）")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(OnlineSkin.accent)
                    }
                    .buttonStyle(.plain)
                    note("模型来自 \(m == .anime ? "manga-colorization-v2" : "DDColor")（开源）。"
                         + "下载完成前先显示原图；也可在「我的 → AI 上色模型」里管理。")
                case .failed(let msg):
                    Button {
                        colorizeStore.startDownload(m)
                    } label: {
                        Text("下载失败，点这里重试")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(Color(hex: 0xE0736B))
                    }
                    .buttonStyle(.plain)
                    note(msg)
                }
            } else {
                note("打开后黑白漫画会自动上色。动漫模型约 117MB / 写实约 59MB，"
                     + "选用哪种才下载哪种；也可在「我的 → AI 上色模型」里提前下载。彩色源和本地书不受影响。")
            }

        case "bright":
            toggleRow("跟随系统", prefs.autoBrightness) { prefs.autoBrightness = $0 }
            sliderRow("屏幕亮度",
                      value: Binding(
                        get: { prefs.brightness },
                        set: { prefs.brightness = min(max($0, 5), 100) }
                      ),
                      range: 5...100,
                      text: prefs.autoBrightness ? "跟随系统" : "\(Int(prefs.brightness))%",
                      enabled: !prefs.autoBrightness)
            note("退出阅读页会恢复原来的亮度，不会锁死系统设置。")

        case "blue":
            sliderRow("强度",
                      value: Binding(
                        get: { Double(prefs.blueLight) },
                        set: { prefs.blueLight = min(max(Int($0.rounded()), 0), 100) }
                      ),
                      range: 0...100,
                      text: prefs.blueLight == 0 ? "关" : "\(prefs.blueLight)")
            note("整页盖一层暖色，夜里看着不刺眼。0 就是关闭。")

        case "filter":
            toggleRow("灰度", prefs.grayscale) { prefs.grayscale = $0 }
            toggleRow("反色", prefs.invert) { prefs.invert = $0 }
            toggleRow("阅读时常亮", prefs.keepScreenOn) { prefs.keepScreenOn = $0 }
            note("灰度与反色直接作用在每一张在线图上，改完立刻能看到。")

        default:
            EmptyView()
        }
    }

    private func option(
        _ name: String,
        _ desc: String,
        _ selected: Bool,
        last: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .font(.system(size: 14))
                        .foregroundColor(selected ? OnlineSkin.accent : OnlineSkin.fg)
                    if !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: 11))
                            .foregroundColor(OnlineSkin.dim2)
                            .lineSpacing(1)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(OnlineSkin.accent)
                    .opacity(selected ? 1 : 0)
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if !last {
                    Rectangle().fill(OnlineSkin.hair).frame(height: 0.5)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(_ label: String, _ on: Bool, action: @escaping (Bool) -> Void) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 14))
                .foregroundColor(OnlineSkin.fg)
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(get: { on }, set: { action($0) }))
                .labelsHidden()
                .tint(OnlineSkin.accent)
                .scaleEffect(0.9)
        }
        .padding(.vertical, 12)
    }

    private func sliderRow(
        _ label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        text: String,
        enabled: Bool = true
    ) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label)
                    .font(.system(size: 14))
                    .foregroundColor(OnlineSkin.fg)
                Spacer(minLength: 0)
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundColor(enabled ? OnlineSkin.value : OnlineSkin.dim2)
                    .monospacedDigit()
            }
            Slider(value: value, in: range)
                .tint(OnlineSkin.accent)
                .disabled(!enabled)
                .padding(.top, 4)
        }
        .padding(.top, 10)
    }

    private func ends(_ left: String, _ right: String) -> some View {
        HStack {
            Text(left)
            Spacer()
            Text(right)
        }
        .font(.system(size: 10))
        .foregroundColor(Color.white.opacity(0.32))
        .padding(.top, 2)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundColor(Color.white.opacity(0.38))
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
    }
}

// MARK: - 常驻进度条（贴底细线，可拖拽跳页）

/// 常驻在屏幕底部的一条细进度线：随当前页实时更新，点住可拖拽预览、
/// 松手跳到目标页。触控区在细线附近 ±22pt，不挡漫画底部的翻页点击；
/// 拖拽时放大成 4pt + 拇指圆点 + 页码气泡。粉 = v2 强调色。
/// 手势用 highPriorityGesture：压住下层 ScrollView / TabView 的抢手势，
/// 任何阅读布局下都拖得动。
struct OnlineProgressRail: View {
    let current: Int
    let total: Int
    let onSeek: (Int) -> Void

    @State private var dragging = false
    @State private var dragValue = 0

    private var shown: Int {
        min(max(dragging ? dragValue : current, 0), max(total - 1, 0))
    }

    private var ratio: CGFloat {
        guard total > 1 else { return 1 }
        return CGFloat(shown + 1) / CGFloat(total)
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let thumbX = w * ratio
            VStack(spacing: 0) {
                if dragging {
                    Text("\(shown + 1) / \(total)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(OnlineSkin.fg)
                        .monospacedDigit()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(OnlineSkin.sheet.opacity(0.97)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.5))
                        .offset(
                            x: min(max(thumbX, 44), w - 44),
                            y: dragging ? -2 : 0
                        )
                }
                Spacer(minLength: 0)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.15))
                        .frame(height: dragging ? 4 : 2.5)
                    Capsule()
                        .fill(OnlineSkin.accent)
                        .frame(width: max(3, w * ratio), height: dragging ? 4 : 2.5)
                    if dragging {
                        Circle()
                            .fill(OnlineSkin.accent)
                            .frame(width: 14, height: 14)
                            .shadow(color: .black.opacity(0.4), radius: 4, x: 0, y: 1)
                            .offset(x: min(max(thumbX - 7, 0), w - 14))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // 触控区只在线附近 ±22pt：好抓，又不挡漫画底部的翻页点击
                .contentShape(Rectangle().inset(by: -22))
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !dragging { dragging = true }
                            let r = min(max(value.location.x / w, 0), 1)
                            dragValue = Int((r * CGFloat(max(total - 1, 1))).rounded())
                        }
                        .onEnded { value in
                            let r = min(max(value.location.x / w, 0), 1)
                            let target = Int((r * CGFloat(max(total - 1, 1))).rounded())
                            dragging = false
                            onSeek(target)
                        }
                )
            }
        }
        .frame(height: 30)
        .animation(.easeOut(duration: 0.14), value: dragging)
    }
}

// MARK: - 目录（工具栏「目录」键呼出）

/// 独立章节面板：打开时定位当前话（滚动到屏幕中央），点行切章并关闭。
struct OnlineChapterPanel: View {
    let chapters: [(String, String)]
    let chapterIndex: Int
    let onPick: (Int) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.16))
                .frame(width: 34, height: 3.5)
                .padding(.top, 8)
                .padding(.bottom, 2)

            HStack(spacing: 0) {
                Color.clear.frame(width: 44, height: 44)
                Text("目录")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(OnlineSkin.fg)
                    .frame(maxWidth: .infinity)
                Button(action: onClose) {
                    Text("完成")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(OnlineSkin.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 48)
            .padding(.horizontal, 4)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0, pinnedViews: []) {
                        ForEach(Array(chapters.indices), id: \.self) { i in
                            chapterRow(i).id(i)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)
                }
                .onAppear {
                    proxy.scrollTo(chapterIndex, anchor: .center)
                }
            }
        }
        .frame(height: UIScreen.main.bounds.height * 0.58)
        .frame(maxWidth: .infinity)
        .background(OnlineSkin.sheet)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 0.5)
        )
    }

    private func chapterRow(_ i: Int) -> some View {
        Button {
            onPick(i)
        } label: {
            HStack(spacing: 10) {
                Text(chapters[i].1.isEmpty ? "第 \(i + 1) 话" : chapters[i].1)
                    .font(.system(size: 13.5, weight: i == chapterIndex ? .semibold : .regular))
                    .foregroundColor(i == chapterIndex ? OnlineSkin.accent : OnlineSkin.fg)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if i == chapterIndex {
                    Text("当前")
                        .font(.system(size: 10.5))
                        .foregroundColor(OnlineSkin.accent)
                }
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if i != chapters.count - 1 {
                    Rectangle().fill(OnlineSkin.hair).frame(height: 0.5)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
