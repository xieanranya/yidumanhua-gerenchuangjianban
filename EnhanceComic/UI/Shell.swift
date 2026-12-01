import SwiftUI

// ==================================================================================== 四 Tab

enum AppTab: String, CaseIterable, Identifiable {
    // v2（对齐设计原型）：首页 / 书架 / 发现 / 我的；排行榜挪进发现页顶部入口
    case home
    case shelf
    case discover
    case me

    var id: String { rawValue }

    var label: String {
        switch self {
        case .home: return "首页"
        case .shelf: return "书架"
        case .discover: return "发现"
        case .me: return "我的"
        }
    }

    var glyph: Glyph {
        switch self {
        case .home: return .home
        case .shelf: return .shelf
        case .discover: return .discover
        case .me: return .user
        }
    }
}

/// v2：浮动胶囊底栏（毛玻璃圆角、悬浮于内容之上），选中项 = 粉色胶囊底 + 品牌墨色字。
struct AppBottomBar: View {
    let selected: AppTab
    let onSelect: (AppTab) -> Void

    @Environment(\.appColors) private var c

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { t in
                let on = t == selected
                Button {
                    onSelect(t)
                } label: {
                    VStack(spacing: 2.5) {
                        GlyphView(
                            glyph: t.glyph,
                            tint: on ? c.accentInk : c.fg3,
                            size: 20,
                            strokeWidth: on ? 1.9 : 1.5
                        )
                        Text(t.label)
                            .font(.system(size: 9.5, weight: on ? .bold : .regular))
                            .foregroundColor(on ? c.accentInk : c.fg3)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 21, style: .continuous)
                            .fill(on ? c.accent : .clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: 27, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(c.bg.opacity(c.dark ? 0.45 : 0.4))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 27, style: .continuous)
                .stroke(c.border, lineWidth: 1)
        )
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
}

/// 整个 App 的壳：主题注入 + 四个 Tab + 底部栏。
struct AppRootView: View {
    @EnvironmentObject private var ui: UiStore
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: AppTab = .home
    @State private var loadedTab = false

    private var colors: AppColors { AppColors.of(ui.isDark(systemScheme)) }

    private var preferred: ColorScheme? {
        switch ui.theme {
        case .auto: return nil
        case .day: return .light
        case .night: return .dark
        }
    }

    var body: some View {
        content
            .environment(\.appColors, colors)
            .tint(colors.accent)
            .background(colors.bg.ignoresSafeArea())
            // 全局唯一的状态栏控制器：沉浸头图页可见时白字压图
            .background(StatusBarLightController(light: ui.statusBarLight))
            .preferredColorScheme(preferred)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                AppBottomBar(selected: tab) { picked in
                    tab = picked
                }
                .environment(\.appColors, colors)
            }
            .onAppear {
                guard !loadedTab else { return }
                loadedTab = true
                tab = ui.lastTab
            }
            .onChange(of: tab) { value in
                ui.lastTab = value
            }
            // 禁漫自动签到：启动 + 每次回前台都检查一次；
            // 里面有三道闸（开关 / 登录态 / 当日去重），空跑只是三次 UserDefaults 读
            .task { await SourceHub.shared.maybeAutoCheckin() }
            .onChange(of: scenePhase) { phase in
                guard phase == .active else { return }
                Task { await SourceHub.shared.maybeAutoCheckin() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .home:
            NavigationStack {
                HomeScreen()
                    .toolbar(.hidden, for: .navigationBar)
            }
        case .shelf:
            NavigationStack {
                ShelfScreen()
                    .toolbar(.hidden, for: .navigationBar)
            }
        case .discover:
            NavigationStack {
                DiscoverScreen()
                    .toolbar(.hidden, for: .navigationBar)
            }
        case .me:
            NavigationStack {
                MeScreen()
                    .toolbar(.hidden, for: .navigationBar)
            }
        }
    }
}
