import SwiftUI

/// 一条在线阅读记录。同源同书只留最新一条，最多 60 条。
struct OnlineRecord: Codable, Identifiable, Equatable {
    let sourceKey: String
    let sourceName: String
    let comicId: String
    let title: String
    let cover: String
    let sourceTitle: String
    let epId: String
    let epTitle: String
    let epIndex: Int
    var at: Double

    var id: String { sourceKey + "|" + comicId }
}

/// 界面偏好：主题、上次停留的 Tab、在线阅读记录。
///
/// 单独存 UserDefaults，不去碰 LibraryStore 那份书库文件 —— 书库是用户数据，
/// 界面偏好丢了无所谓，混在一个文件里反而容易一起丢。
final class UiStore: ObservableObject {

    @Published var theme: ThemeMode {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    @Published var lastTab: AppTab {
        didSet { defaults.set(lastTab.rawValue, forKey: Keys.tab) }
    }

    /// 沉浸头图页可见时 = true：状态栏白字压在头图上。
    /// 全局只有一个状态栏值：页面用 immersiveStatusBar() 在 onAppear 声明、
    /// onDisappear 交还，AppRootView 背景里的 StatusBarLightController 读它。
    /// （不能给页面挂 preferredColorScheme(.dark) —— 那会顺着 window 把整套
    /// 主题判定一起翻成夜间，白天模式直接失效。）
    @Published var statusBarLight = false

    @Published private(set) var history: [OnlineRecord] {
        didSet { saveHistory() }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let theme = "ui.theme"
        static let tab = "ui.tab"
        static let history = "ui.history"
    }

    init() {
        let d = UserDefaults.standard
        if let raw = d.string(forKey: Keys.theme), let mode = ThemeMode(rawValue: raw) {
            theme = mode
        } else {
            theme = .auto
        }
        // v3 三 Tab 迁移：旧四 Tab 的 raw 值映射到新书库/浏览/更多
        if let raw = d.string(forKey: Keys.tab) {
            switch raw {
            case "shelf", "library": lastTab = .library
            case "discover", "browse": lastTab = .browse
            case "me", "more": lastTab = .more
            default: lastTab = .library   // "home"（旧首页已退役）与未知值
            }
        } else {
            lastTab = .library
        }
        if let data = d.data(forKey: Keys.history),
           let list = try? JSONDecoder().decode([OnlineRecord].self, from: data) {
            history = list
        } else {
            history = []
        }
    }

    /// 系统配色 + 用户选择 → 最终是不是深色。
    func isDark(_ system: ColorScheme) -> Bool {
        switch theme {
        case .auto: return system == .dark
        case .day: return false
        case .night: return true
        }
    }

    var colors: AppColors {
        // 主题明确时才给定；跟随系统由外面用 isDark 计算后覆盖。
        switch theme {
        case .auto: return .night
        case .day: return .day
        case .night: return .night
        }
    }

    func remember(
        sourceKey: String,
        sourceName: String,
        comicId: String,
        title: String,
        cover: String,
        sourceTitle: String,
        epId: String,
        epTitle: String,
        epIndex: Int
    ) {
        let rec = OnlineRecord(
            sourceKey: sourceKey,
            sourceName: sourceName,
            comicId: comicId,
            title: title,
            cover: cover,
            sourceTitle: sourceTitle,
            epId: epId,
            epTitle: epTitle,
            epIndex: epIndex,
            at: Date().timeIntervalSince1970
        )
        var list = history.filter { $0.id != rec.id }
        list.insert(rec, at: 0)
        history = Array(list.prefix(60))
    }

    /// 继续阅读一侧要显示「读到哪一话」，详情页据此高亮。
    func record(sourceKey: String, comicId: String) -> OnlineRecord? {
        history.first { $0.id == sourceKey + "|" + comicId }
    }

    func clearHistory() { history = [] }

    /// WebDAV 合并：同 id 的记录取 at 更新的一条，新记录直接并入（按时间倒序，上限 60）。
    /// 返回实际并入/更新的条数。
    @discardableResult
    func mergeHistory(_ incoming: [OnlineRecord]) -> Int {
        var list = history
        var merged = 0
        for r in incoming {
            if let i = list.firstIndex(where: { $0.id == r.id }) {
                if r.at > list[i].at {
                    list[i] = r
                    merged += 1
                }
            } else {
                list.append(r)
                merged += 1
            }
        }
        if merged > 0 {
            list.sort { $0.at > $1.at }
            history = Array(list.prefix(60))
        }
        return merged
    }

    private func saveHistory() {
        guard let data = try? JSONEncoder().encode(history) else { return }
        defaults.set(data, forKey: Keys.history)
    }
}
