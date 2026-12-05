import SwiftUI
import UIKit

// ================================================================ 帧率说明

// 帧率「根据手机自动调节」是 iOS 系统默认行为：ProMotion 高刷屏（13 Pro 起）
// 动画自动跑到 120Hz，普通屏 60Hz，无需也不允许 App 干预
// （UIScreen.maximumFramesPerSecond 是只读的，没有公开的全局帧率 API）。
// 我们做的是减轻渲染负担让高帧率真正跑满：列表全部懒加载（LazyVGrid/LazyRow）、
// 远端图片解码限制最大像素（RemoteImage maxPixel）、入场动画用短时长轻动画。

// ================================================================ 主题

/// 外观三档。开关只放在「我的 → 外观」，阅读界面里不放。
enum ThemeMode: String, Codable, CaseIterable, Identifiable {
    case auto
    case day
    case night

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "跟随系统"
        case .day: return "白天"
        case .night: return "夜晚"
        }
    }
}

/// 状态语义色，只用在圆点和小标签上。
enum Tone {
    case neutral
    case accent
    case ok
    case warn
    case bad

    func fg(_ c: AppColors) -> Color {
        switch self {
        case .neutral: return c.fg2
        case .accent: return c.accent
        case .ok: return c.ok
        case .warn: return c.warn
        case .bad: return c.bad
        }
    }

    func bg(_ c: AppColors) -> Color {
        switch self {
        case .neutral: return c.chip
        case .accent: return c.accent.opacity(0.14)
        case .ok: return c.okBg
        case .warn: return c.warnBg
        case .bad: return c.badBg
        }
    }
}

/// 全套界面色。纯黑 / 纯白打底，强调色只有一个：PicaComic 粉。
/// 数值与 Android 的 `AppTheme.kt` 一一对应，两端看起来必须是同一套。
struct AppColors {
    let dark: Bool
    let bg: Color
    let card: Color
    let card2: Color
    let border: Color
    let fg: Color
    let fg2: Color
    let fg3: Color
    let chip: Color
    let accent: Color
    let accentInk: Color
    let ok: Color
    let okBg: Color
    let warn: Color
    let warnBg: Color
    let bad: Color
    let badBg: Color

    static let night = AppColors(
        dark: true,
        // v9：底色仍压得够暗，但把卡片、输入框、描边分出层次，
        // 避免整屏纯黑糊成一块（列表/卡片终于看得出边界）。
        bg: Color(hex: 0x050507),
        card: Color(hex: 0x0A0A0E),
        card2: Color(hex: 0x101017),
        border: Color(hex: 0x23232D),
        fg: Color(hex: 0xF7F7FA),
        fg2: Color(hex: 0xA6A6B4),
        fg3: Color(hex: 0x6F6F7C),
        chip: Color(hex: 0x18181F),
        accent: Color(hex: 0xFF5C8A),
        accentInk: Color(hex: 0x14060C),
        ok: Color(hex: 0x4ADE80),
        okBg: Color(hex: 0x4ADE80).opacity(0.13),
        warn: Color(hex: 0xFBBF24),
        warnBg: Color(hex: 0xFBBF24).opacity(0.13),
        bad: Color(hex: 0xF87171),
        badBg: Color(hex: 0xF87171).opacity(0.13)
    )

    static let day = AppColors(
        dark: false,
        // v6：暖白底 / 墨黑字（和网页版 v6 交互稿一致；Android 对齐时同步）
        bg: Color(hex: 0xFAF7F2),
        card: Color(hex: 0xFFFFFF),
        card2: Color(hex: 0xFFFFFF),
        border: Color(hex: 0xE8E2D9),
        fg: Color(hex: 0x1C1A17),
        fg2: Color(hex: 0x636363),
        fg3: Color(hex: 0x9B9B9B),
        chip: Color(hex: 0xEFECF1),
        accent: Color(hex: 0xE0336E),
        accentInk: Color(hex: 0xFFFFFF),
        ok: Color(hex: 0x15803D),
        okBg: Color(hex: 0x15803D).opacity(0.09),
        warn: Color(hex: 0xB45309),
        warnBg: Color(hex: 0xB45309).opacity(0.09),
        bad: Color(hex: 0xC0392B),
        badBg: Color(hex: 0xC0392B).opacity(0.09)
    )

    static func of(_ dark: Bool) -> AppColors { dark ? night : day }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1
        )
    }
}

private struct AppColorsKey: EnvironmentKey {
    static let defaultValue = AppColors.night
}

extension EnvironmentValues {
    /// 页面里统一用 `@Environment(\.appColors)` 取色，别直接读系统语义色。
    var appColors: AppColors {
        get { self[AppColorsKey.self] }
        set { self[AppColorsKey.self] = newValue }
    }
}

/// 封面没生成出来时的占位块：按书名哈希取色相，饱和度压得很低，
/// 夜里是暗色块、白天是浅色块，都不抢真封面的风头。
func coverGradient(seed: Int, dark: Bool) -> LinearGradient {
    let raw = ((seed &* 47) % 360 + 360) % 360
    let a = Double(raw) / 360.0
    let b = Double((raw + 40) % 360) / 360.0
    let colors: [Color] = dark
        ? [Color(hue: a, saturation: 0.24, brightness: 0.23),
           Color(hue: b, saturation: 0.20, brightness: 0.12)]
        : [Color(hue: a, saturation: 0.20, brightness: 0.87),
           Color(hue: b, saturation: 0.16, brightness: 0.77)]
    return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
}

func placeholderInk(_ dark: Bool) -> Color {
    dark ? Color.white.opacity(0.26) : Color.black.opacity(0.34)
}

/// 把主题选到 Material/SwiftUI 的控件上，免得系统控件还是默认蓝。
extension View {
    func appTint(_ c: AppColors) -> some View { self.tint(c.accent) }
}

/// 头图上的毛玻璃圆钮（搜索 / 返回 / 账号）。
struct GlassCircleLabel: View {
    let glyph: Glyph
    var body: some View {
        GlyphView(glyph: glyph, tint: .white, size: 15, strokeWidth: 1.9)
            .frame(width: 33, height: 33)
            .background(Circle().fill(Color.black.opacity(0.26)))
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
    }
}

struct GlassCircleButton: View {
    let glyph: Glyph
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            GlassCircleLabel(glyph: glyph)
        }
        .buttonStyle(.plain)
    }
}

/// 头图渐变色板（对照网页版交互稿的 g1–g9）。
enum PosterPalette {
    static let violet  = [Color(hex: 0x3B2F63), Color(hex: 0x7B4BB7), Color(hex: 0xC86DD7)] // 发现
    static let rose    = [Color(hex: 0x5B1E36), Color(hex: 0xC0336D), Color(hex: 0xFF8BB0)] // 我的
    static let forest  = [Color(hex: 0x123C2B), Color(hex: 0x1F9E6E), Color(hex: 0x7FF2C3)] // 首页兜底
    static let iris    = [Color(hex: 0x2C1A4D), Color(hex: 0x6A4FBF), Color(hex: 0xD3A5FF)] // 书架兜底
    static let ember   = [Color(hex: 0x6B3212), Color(hex: 0xE07F2E), Color(hex: 0xFFD08A)]
    static let steel   = [Color(hex: 0x232526), Color(hex: 0x414345), Color(hex: 0x8E9EAB)]
    static let azure   = [Color(hex: 0x0F3460), Color(hex: 0x3A7BD5), Color(hex: 0x7FD7FF)]
    static let crimson = [Color(hex: 0x7A1230), Color(hex: 0xE0455E), Color(hex: 0xFFB08A)]
    static let ocean   = [Color(hex: 0x0B2545), Color(hex: 0x1D7FA8), Color(hex: 0x88E0F0)]
    static let all: [[Color]] = [violet, rose, forest, iris, ember, steel, azure, crimson, ocean]

    /// 按任意 seed 取一组稳定色（同一源/同一本书每次进来颜色一致）
    static func bySeed(_ seed: Int) -> [Color] {
        all[((seed % all.count) + all.count) % all.count]
    }
}

// ================================================================== 状态栏白字

/// 全局唯一的状态栏控制器。挂在 AppRootView 背景里，读 ui.statusBarLight。
/// 不能按页面挂多个 —— 系统只会问其中最上层那个，push 之后就乱了；
/// 单点 + 页面 onAppear/onDisappear 显式声明，行为完全可控。
final class StatusBarLightControllerVC: UIViewController {
    var light: Bool = false {
        didSet {
            if light != oldValue { setNeedsStatusBarAppearanceUpdate() }
        }
    }
    override var preferredStatusBarStyle: UIStatusBarStyle {
        light ? .lightContent : .default
    }
}

struct StatusBarLightController: UIViewControllerRepresentable {
    let light: Bool

    func makeUIViewController(context: Context) -> StatusBarLightControllerVC {
        let vc = StatusBarLightControllerVC()
        vc.light = light
        vc.view.backgroundColor = .clear
        return vc
    }

    func updateUIViewController(_ vc: StatusBarLightControllerVC, context: Context) {
        vc.light = light
    }
}

extension View {
    /// 声明本页面可见期间的状态栏样式。沉浸头图页用默认 light = true（白字压图）；
    /// 从沉浸页弹出的普通 sheet 用 light = false，关闭时自动交还。
    func immersiveStatusBar(_ ui: UiStore, light: Bool) -> some View {
        onAppear { ui.statusBarLight = light }
            .onDisappear { ui.statusBarLight = !light }
    }

    func immersiveStatusBar(_ ui: UiStore) -> some View {
        immersiveStatusBar(ui, light: true)
    }
}

/// 头图悬浮圆钮的顶部起点：状态栏实际高度 + 8pt。
/// 固定值会在灵动岛机型（54pt）上压到岛，老机型（44pt）又空一截。
func safeTop() -> CGFloat {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
        for window in scene.windows where window.isKeyWindow {
            return window.safeAreaInsets.top
        }
    }
    return 54
}
