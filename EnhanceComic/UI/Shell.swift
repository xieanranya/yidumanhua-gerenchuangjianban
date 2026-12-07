import SwiftUI

// ==================================================================================== 三 Tab（Yomu 式）

enum AppTab: String, CaseIterable, Identifiable {
    // v3（对齐 Yomu 重构）：书库 / 浏览 / 更多。
    // 旧「首页/发现」退役：源发现并入浏览页；源仓库在 更多 → 源管理 里。
    case library
    case browse
    case more

    var id: String { rawValue }

    var label: String {
        switch self {
        case .library: return "书库"
        case .browse: return "浏览"
        case .more: return "更多"
        }
    }

    /// 系统 SF Symbols（原生 TabBar 用）
    var sysIcon: String {
        switch self {
        case .library: return "books.vertical"
        case .browse: return "sparkles"
        case .more: return "ellipsis"
        }
    }
}

/// 整个 App 的壳：主题注入 + 系统 TabView（原生毛玻璃 TabBar，Yomu 式三 Tab）。
struct AppRootView: View {
    @EnvironmentObject private var ui: UiStore
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: AppTab = .library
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
        TabView(selection: $tab) {
            NavigationStack {
                LibraryScreen()
                    .toolbar(.hidden, for: .navigationBar)
            }
            .tabItem { Label(AppTab.library.label, systemImage: AppTab.library.sysIcon) }
            .tag(AppTab.library)

            NavigationStack {
                BrowseScreen()
                    .toolbar(.hidden, for: .navigationBar)
            }
            .tabItem { Label(AppTab.browse.label, systemImage: AppTab.browse.sysIcon) }
            .tag(AppTab.browse)

            NavigationStack {
                MeScreen()
                    .toolbar(.hidden, for: .navigationBar)
            }
            .tabItem { Label(AppTab.more.label, systemImage: AppTab.more.sysIcon) }
            .tag(AppTab.more)
        }
        .tint(colors.accent)
        .environment(\.appColors, colors)
        .background(colors.bg.ignoresSafeArea())
        // 全局唯一的状态栏控制器：沉浸头图页可见时白字压图
        .background(StatusBarLightController(light: ui.statusBarLight))
        .preferredColorScheme(preferred)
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
}
