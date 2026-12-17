import SwiftUI

/// 源发现页（从浏览页的源图标推入）：单源 explore 分区 + 3 列封面网格。
///
/// 职责收窄（1.9.121 精简）：聚合搜索归 BrowseScreen 的 AggSearchView、源切换归浏览页——
/// 此页不再有源 chips / 聚合模式 / 自带搜索栏，只干「看这个源的内容」一件事。
struct DiscoverScreen: View {

    /// 浏览页推入时预选的源（"" = 自动选第一个启用的源）
    var presetSource: String = ""
    var showsBack: Bool = true

    @Environment(\.appColors) private var c
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var hub = SourceHub.shared

    @State private var picked = ""
    @State private var sectionIdx = 0
    @State private var sections: [ExploreSection] = []
    @State private var busy = true
    @State private var error: String?
    @State private var reloadTick = 0

    private let columns = [
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 12),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 12),
    ]

    private var pickedName: String {
        hub.enabledRows.first { $0.key == picked }?.name ?? ""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTopBar(
                    title: pickedName.isEmpty ? "发现" : pickedName,
                    trailing: AnyView(
                        GlassCircleButton(glyph: .search) { dismiss() }
                    )
                )

                if busy {
                    LoadingBox(height: 260)
                } else if let error {
                    VStack(spacing: 10) {
                        EmptyHint(title: "没有取到内容", message: error, glyph: .search)
                        MiniButton(text: "重新加载", accent: true) { reloadTick += 1 }
                            .padding(.bottom, 30)
                    }
                } else if sections.isEmpty {
                    Text("这个源没有返回内容，换一个源试试。")
                        .font(.system(size: 11.5))
                        .foregroundColor(c.fg3)
                        .padding(.horizontal, 18)
                        .padding(.top, 20)
                } else {
                    sectionsView
                }
            }
            .padding(.bottom, 26)
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topLeading) {
            if showsBack {
                GlassCircleButton(glyph: .back) { dismiss() }
                    .padding(.leading, 16)
                    .padding(.top, safeTop() + 8)
            }
        }
        .task(id: "\(picked)|\(reloadTick)") { await load() }
    }

    @ViewBuilder
    private var sectionsView: some View {
        let safeIdx = min(sectionIdx, max(sections.count - 1, 0))
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(Array(sections.enumerated()), id: \.offset) { i, sec in
                    Chip(text: sec.title.isEmpty ? "分区 \(i + 1)" : sec.title, selected: safeIdx == i) {
                        sectionIdx = i
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 2)
        }
        .frame(height: 38)
        .padding(.top, 4)
        .padding(.bottom, 6)

        let sec = sections[safeIdx]
        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(sec.comics) { comic in
                NavigationLink {
                    DetailView(work: comic.asWork)
                } label: {
                    ComicCell(
                        title: comic.title,
                        cover: comic.cover,
                        sub: comic.sub.isEmpty ? nil : comic.sub,
                        seed: comic.comicId.hashValue
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
    }

    private func load() async {
        await MainActor.run {
            busy = true
            error = nil
        }
        await hub.load()

        if picked.isEmpty {
            let pref = presetSource.isEmpty
                ? (hub.enabledRows.first { $0.key == "jm" }?.key ?? hub.enabledRows.first?.key ?? "")
                : presetSource
            guard !pref.isEmpty else {
                await MainActor.run {
                    busy = false
                    error = "没有可用的源。去「更多 → 源管理」至少打开一个。"
                }
                return
            }
            await MainActor.run { picked = pref }
            return   // picked 变化会重启本 task，带着正确的源重新加载
        }

        guard let row = hub.enabledRows.first(where: { $0.key == picked }) else {
            await MainActor.run {
                busy = false
                error = "这个源不在列表里了。"
            }
            return
        }

        var secs: [ExploreSection] = []
        var fail: String?
        if let r = await exploreWithTimeout(key: row.key, seconds: 18),
           (r["ok"] as? Bool) == true,
           let d = r["data"] as? [String: Any] {
            secs = ExploreSection.parse(d, sourceKey: row.key, sourceName: row.name)
        } else {
            fail = "这个源没返回首页内容。"
        }
        let finalSecs = secs
        let finalFail = fail
        await MainActor.run {
            sections = finalSecs
            sectionIdx = 0
            busy = false
            if finalSecs.isEmpty {
                error = friendlyError(finalFail ?? "这个源没有内容。可能需要先登录，或者换个源。")
            }
        }
    }
}

extension ComicRow {
    var asWork: Work {
        let entry = WorkEntry(
            sourceKey: sourceKey,
            sourceName: sourceName,
            comicId: comicId,
            title: title,
            cover: cover
        )
        return Work(norm: normalizeTitle(title), title: title, cover: cover, entries: [entry])
    }
}
