import Foundation

/// App 内本地收藏（Aidoku 式 Library）：
/// 与「站点收藏」（源站账号上的收藏，双向联动）互补 —— 本地收藏不依赖任何源站
/// 登录状态，跨源聚合在一个页面，点 ♥ 就进自己的书架。
/// 持久化在 UserDefaults（JSON），条目量级（几百）下足够快。
struct FavItem: Identifiable, Codable, Equatable {
    let sourceKey: String
    let sourceName: String
    let comicId: String
    let title: String
    let cover: String
    let addedAt: Double

    var id: String { sourceKey + "|" + comicId }
}

final class LocalFavorites: ObservableObject {
    static let shared = LocalFavorites()

    @Published private(set) var items: [FavItem] = []   // 新收藏排前面

    private let storeKey = "local.favs.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: storeKey),
           let list = try? JSONDecoder().decode([FavItem].self, from: data) {
            items = list
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storeKey)
        }
    }

    func has(_ sourceKey: String, _ comicId: String) -> Bool {
        items.contains { $0.sourceKey == sourceKey && $0.comicId == comicId }
    }

    /// 收藏 / 取消。返回操作后的收藏状态。
    @discardableResult
    func toggle(sourceKey: String, sourceName: String, comicId: String, title: String, cover: String) -> Bool {
        if let i = items.firstIndex(where: { $0.sourceKey == sourceKey && $0.comicId == comicId }) {
            items.remove(at: i)
            save()
            return false
        }
        items.insert(
            FavItem(
                sourceKey: sourceKey, sourceName: sourceName, comicId: comicId,
                title: title, cover: cover, addedAt: Date().timeIntervalSince1970
            ),
            at: 0
        )
        save()
        return true
    }

    func remove(_ sourceKey: String, _ comicId: String) {
        items.removeAll { $0.sourceKey == sourceKey && $0.comicId == comicId }
        save()
    }

    /// 转 DetailView 要的 Work（单源入口）
    func work(of item: FavItem) -> Work {
        Work(
            norm: item.sourceKey + "|" + item.comicId,
            title: item.title,
            cover: item.cover,
            entries: [WorkEntry(
                sourceKey: item.sourceKey,
                sourceName: item.sourceName,
                comicId: item.comicId,
                title: item.title,
                cover: item.cover
            )]
        )
    }
}

/// 详情页评论区的一行（引擎 comments 门面输出：id/userName/avatar/content/time）
struct CommentRow: Identifiable {
    let id: String
    let userName: String
    let avatar: String
    let content: String
    let time: String
}
