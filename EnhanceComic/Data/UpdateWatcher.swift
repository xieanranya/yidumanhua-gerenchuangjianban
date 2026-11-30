import Foundation

/// 追更：订阅在线漫画，定期比对章节数，有新增话就标记（首页「有更新」分区展示）。
///
/// - 订阅入口：详情页顶栏的 🔔；打开详情时自动把章节数快照对齐、清掉红点。
/// - 刷新：首页出现时若距上次全量检查超过 30 分钟自动跑一轮；也可以手动触发。
///   逐个源串行拉详情 + 600ms 节流，防止限流（拉失败的跳过不动快照）。
@MainActor
final class UpdateWatcher: ObservableObject {
    static let shared = UpdateWatcher()

    struct Sub: Codable, Identifiable {
        var sourceKey: String
        var sourceName: String
        var comicId: String
        var title: String
        var cover: String
        /// 上次见到的章节总数（快照）
        var chapters: Int = 0
        /// 未读的新增话数（点开详情后清零）
        var newCount: Int = 0
        var checkedAt: Double = 0

        var id: String { sourceKey + "|" + comicId }
        var asWork: Work {
            Work(
                norm: sourceKey + "|" + comicId,
                title: title,
                cover: cover,
                entries: [WorkEntry(
                    sourceKey: sourceKey, sourceName: sourceName,
                    comicId: comicId, title: title, cover: cover
                )]
            )
        }
    }

    @Published private(set) var subs: [Sub] = []
    @Published private(set) var refreshing = false
    private(set) var lastFullCheck: Double = 0

    private let file: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        file = base.appendingPathComponent("update_watcher.json")
        load()
    }

    private var updates: [Sub] { subs.filter { $0.newCount > 0 } }

    func watched(_ sourceKey: String, _ comicId: String) -> Bool {
        subs.contains { $0.sourceKey == sourceKey && $0.comicId == comicId }
    }

    func setWatched(
        _ watched: Bool, sourceKey: String, sourceName: String,
        comicId: String, title: String, cover: String, chapters: Int
    ) {
        let id = sourceKey + "|" + comicId
        if watched {
            if let i = subs.firstIndex(where: { $0.id == id }) {
                subs[i].chapters = chapters
                subs[i].newCount = 0
                subs[i].checkedAt = Date().timeIntervalSince1970
            } else {
                subs.insert(
                    Sub(
                        sourceKey: sourceKey, sourceName: sourceName, comicId: comicId,
                        title: title, cover: cover, chapters: chapters,
                        checkedAt: Date().timeIntervalSince1970
                    ),
                    at: 0
                )
            }
        } else {
            subs.removeAll { $0.id == id }
        }
        save()
    }

    /// 打开详情时对齐快照：章节数刷新 + 清掉 newCount。
    func noteOpened(sourceKey: String, comicId: String, chapters: Int) {
        let id = sourceKey + "|" + comicId
        guard let i = subs.firstIndex(where: { $0.id == id }) else { return }
        subs[i].chapters = chapters
        subs[i].newCount = 0
        subs[i].checkedAt = Date().timeIntervalSince1970
        save()
    }

    /// 全量检查：逐个订阅拉详情，比对章节差。返回本轮发现更新的本数。
    /// 刷新失败（登录过期 / 限流 / 断网）的订阅保留原快照不动。
    @discardableResult
    func refresh(_ engine: SourceEngine, force: Bool = false) async -> Int {
        guard !refreshing, !subs.isEmpty else { return 0 }
        if !force, Date().timeIntervalSince1970 - lastFullCheck < 1800 { return 0 }
        refreshing = true
        defer {
            refreshing = false
            lastFullCheck = Date().timeIntervalSince1970
            save()
        }
        var found = 0
        for i in subs.indices {
            let s = subs[i]
            let r = await engine.detail(key: s.sourceKey, id: s.comicId)
            guard (r["ok"] as? Bool) == true, let d = r["data"] as? [String: Any] else { continue }
            var count = 0
            for g in (d["groups"] as? [[String: Any]] ?? []) {
                count += (g["items"] as? [[String: Any]] ?? []).count
            }
            guard count > 0, i < subs.count else { continue }
            if count > subs[i].chapters {
                subs[i].newCount = count - subs[i].chapters
                subs[i].chapters = count
                found += 1
            } else if count < subs[i].chapters {
                // 章节被下架/重排：快照收缩，红点清掉
                subs[i].chapters = count
                subs[i].newCount = 0
            }
            subs[i].checkedAt = Date().timeIntervalSince1970
            // 首页/角标即时响应
            save()
            try? await Task.sleep(nanoseconds: 600_000_000)   // 600ms 节流防限流
        }
        return found
    }

    // MARK: - 持久化

    /// WebDAV 合并：按 id 并集，checkedAt 新者胜，newCount 取两边最大。
    /// 返回实际并入/更新的条数。
    @discardableResult
    func mergeSubs(_ incoming: [Sub]) -> Int {
        var merged = 0
        for s in incoming {
            if let i = subs.firstIndex(where: { $0.id == s.id }) {
                if s.checkedAt > subs[i].checkedAt {
                    let keepNew = max(subs[i].newCount, s.newCount)
                    subs[i] = s
                    subs[i].newCount = keepNew
                    merged += 1
                }
            } else {
                subs.append(s)
                merged += 1
            }
        }
        if merged > 0 { save() }
        return merged
    }

    private func load() {
        guard let raw = UserDefaults.standard.data(forKey: "update.watcher"),
              let list = try? JSONDecoder().decode([Sub].self, from: raw) else { return }
        subs = list
        lastFullCheck = UserDefaults.standard.double(forKey: "update.watcher.lastCheck")
    }

    private func save() {
        if let raw = try? JSONEncoder().encode(subs) {
            UserDefaults.standard.set(raw, forKey: "update.watcher")
        }
        UserDefaults.standard.set(lastFullCheck, forKey: "update.watcher.lastCheck")
    }
}
