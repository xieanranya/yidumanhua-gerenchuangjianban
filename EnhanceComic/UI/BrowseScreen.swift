import SwiftUI

// ================================================================================ 浏览（Yomu 式）

/// 浏览 Tab（v1 · Yomu 式）：只干两件事——看已装源、聚合搜索。
///
/// App 不内置任何源：已装源全部来自「更多 → 源管理 → 源仓库」手动导入，
/// 每个源下方标注来源类型。点源图标进入该源发现页（DiscoverScreen 预选源）。
struct BrowseScreen: View {

    @Environment(\.appColors) private var c
    @EnvironmentObject private var ui: UiStore
    @ObservedObject private var hub = SourceHub.shared
    @ObservedObject private var repos = SourceRepoStore.shared

    private let cols = Array(
        repeating: GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 10),
        count: 4
    )

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 大标题
                Text("浏览")
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundColor(c.fg)
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                Text("\(hub.enabledRows.count) 个源可用 · \(appVersionText())")
                    .font(.system(size: 11))
                    .foregroundColor(c.fg3)
                    .padding(.horizontal, 18)
                    .padding(.top, 3)
                    .padding(.bottom, 10)

                // 聚合搜索（点开搜索页）
                NavigationLink {
                    AggSearchView()
                } label: {
                    HStack(spacing: 8) {
                        GlyphView(glyph: .search, tint: c.fg3, size: 14, strokeWidth: 1.6)
                        Text("聚合搜索全部已装源")
                            .font(.system(size: 13.5))
                            .foregroundColor(c.fg3)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(c.field)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
                .padding(.bottom, 4)

                continueReading

                if hub.enabledRows.isEmpty {
                    emptyBox
                } else {
                    // 区块头：标题 + 计数 + 管理入口（进 更多 → 源管理 同款页面）
                    HStack(alignment: .firstTextBaseline) {
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(c.accent.opacity(0.9))
                                .frame(width: 2.5, height: 12)
                            Text("已装源")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(c.fg)
                            Text("\(hub.enabledRows.count)")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(c.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(c.accent.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        Spacer(minLength: 0)
                        NavigationLink {
                            SourceManagerView()
                        } label: {
                            Text("管理 ›")
                                .font(.system(size: 12))
                                .foregroundColor(c.fg3)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, 10)

                    LazyVGrid(columns: cols, alignment: .leading, spacing: 14) {
                        ForEach(hub.enabledRows) { row in
                            sourceIcon(row)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)

                    // 排行榜（原发现页的入口保留）
                    NavigationLink {
                        RankView()
                    } label: {
                        HStack(spacing: 12) {
                            GlyphView(glyph: .rank, tint: c.accent, size: 15, strokeWidth: 1.8)
                                .frame(width: 34, height: 34)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(c.chip))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("排行榜")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundColor(c.fg)
                                Text("各源热门榜单 · 实时聚合")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(c.fg3)
                            }
                            Spacer(minLength: 0)
                            GlyphView(glyph: .right, tint: c.fg3, size: 12, strokeWidth: 1.6)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(c.card2)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(c.border, lineWidth: 0.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                }
            }
            .padding(.bottom, 26)
        }
        .background(c.bg.ignoresSafeArea())
        .task { await hub.load() }
    }

    /// 已装源图标（渐变圆角方块 + 名称 + 来源类型）
    private func sourceIcon(_ row: SourceRow) -> some View {
        NavigationLink {
            DiscoverScreen(presetSource: row.key)
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(coverGradient(seed: row.key.hashValue, dark: c.dark))
                    Text(String(row.name.prefix(1)))
                        .font(.system(size: 19, weight: .heavy))
                        .foregroundColor(.white)
                }
                .frame(width: 56, height: 56)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.22), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(c.dark ? 0.5 : 0.16), radius: 7, x: 0, y: 4)

                Text(row.name)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(c.fg)
                    .lineLimit(1)
                Text(provenance(row.key))
                    .font(.system(size: 8.5))
                    .foregroundColor(c.fg3)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    /// 继续阅读：最近在线记录横滑（Yomu 式首屏价值——打开就有书可续）
    @ViewBuilder
    private var continueReading: some View {
        if !ui.history.isEmpty {
            SectionHeader(title: "继续阅读", inset: false)
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(ui.history.prefix(8)) { rec in
                        NavigationLink {
                            DetailView(work: rec.asWork)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                RemoteCover(url: rec.cover, title: rec.title, seed: rec.comicId.hashValue)
                                    .frame(width: 88, height: 118)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(c.border, lineWidth: 0.5)
                                    )
                                Text(rec.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(c.fg)
                                    .lineLimit(1)
                                    .frame(width: 88, alignment: .leading)
                                Text(rec.epTitle.isEmpty ? rec.sourceName : rec.epTitle)
                                    .font(.system(size: 9.5))
                                    .foregroundColor(c.fg3)
                                    .lineLimit(1)
                                    .frame(width: 88, alignment: .leading)
                            }
                        }
                        .buttonStyle(.scale)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 2)
            }
        }
    }

    /// 来源标注：内置 8 源 / 从源仓库手动导入
    private func provenance(_ key: String) -> String {
        if let inst = repos.installed.first(where: { $0.key == key }) {
            return inst.type == "breeze" ? "来自 Breeze 插件" : "来自 Aidoku 仓库"
        }
        let builtIn: Set<String> = ["jm", "copy_manga", "Komiic", "noyacg", "picacg", "ehentai", "htmanga", "mh18"]
        return builtIn.contains(key) ? "内置源" : "外部源"
    }

    /// 空态：还没有安装任何源
    private var emptyBox: some View {
        VStack(spacing: 10) {
            GlyphView(glyph: .search, tint: c.fg3, size: 26, strokeWidth: 1.4)
            Text("还没有安装任何源")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(c.fg)
            Text("内置源被停用或还没装外部源——\n去「更多 → 源管理」检查开关，或到「源仓库」粘贴链接导入")
                .font(.system(size: 11))
                .foregroundColor(c.fg3)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            NavigationLink {
                SourceRepoView()
            } label: {
                Text("去导入源")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(c.accent)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(c.border, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        )
        .padding(.horizontal, 18)
        .padding(.top, 14)
    }
}

// ================================================================================ 聚合搜索

/// 聚合搜索页：一个关键词并行搜全部已装源，结果按源分组（Mihon 式全局搜索）。
struct AggSearchView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c
    @ObservedObject private var hub = SourceHub.shared

    @State private var keyword = ""
    @State private var query = ""
    @State private var busy = false
    @State private var searched = false
    @State private var failedCount = 0
    @State private var groups: [HitGroup] = []
    @State private var reloadTick = 0

    struct HitGroup: Identifiable {
        let id: String
        let name: String
        let comics: [ComicRow]
    }

    private let cols = [
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 12),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 12),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 12),
    ]

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(
                title: "聚合搜索",
                subtitle: statusLine,
                onBack: { dismiss() }
            )
            HLine()
            searchBar
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if busy && groups.isEmpty {
                        LoadingBox(height: 200)
                    } else if groups.isEmpty && searched {
                        EmptyHint(
                            title: "没有找到「\(query)」",
                            message: failedCount > 0
                                ? "\(failedCount) 个源这次没响应。换个关键词，或稍后再试。"
                                : "试试更短的关键词。",
                            glyph: .search
                        )
                    } else {
                        ForEach(groups) { g in
                            SectionHeader(title: "\(g.name) · \(g.comics.count)", inset: false)
                                .padding(.horizontal, 18)
                            LazyVGrid(columns: cols, alignment: .leading, spacing: 14) {
                                ForEach(g.comics) { comic in
                                    NavigationLink {
                                        DetailView(work: comic.asWork)
                                    } label: {
                                        ComicCell(
                                            title: comic.title,
                                            cover: comic.cover,
                                            seed: comic.comicId.hashValue
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.bottom, 14)
                        }
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 26)
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: "\(query)|\(reloadTick)") {
            if !query.isEmpty { await run() }
        }
    }

    private var statusLine: String? {
        if busy { return groups.isEmpty ? "正在搜索…" : "已搜 \(groups.count) 个源…" }
        if searched { return groups.isEmpty ? nil : "\(groups.count) 个源有结果" }
        return nil
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            GlyphView(glyph: .search, tint: c.fg3, size: 14, strokeWidth: 1.6)
            TextField("搜漫画名、作者、题材", text: $keyword)
                .font(.system(size: 13.5))
                .foregroundColor(c.fg)
                .submitLabel(.search)
                .accentColor(c.accent)
                .onSubmit { submit() }
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                    submit()
                } label: {
                    GlyphView(glyph: .more, tint: c.fg3, size: 13, strokeWidth: 1.6)
                        .rotationEffect(.degrees(45))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(c.chip)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private func submit() {
        query = keyword.trimmingCharacters(in: .whitespaces)
        reloadTick += 1
    }

    private func run() async {
        await MainActor.run {
            busy = true
            searched = true
            failedCount = 0
            if groups.isEmpty == false { groups = [] }
        }
        await hub.load()
        let targets = hub.enabledRows
        guard !targets.isEmpty else {
            await MainActor.run {
                busy = false
            }
            return
        }

        var hits: [HitGroup] = []
        var failed = 0
        await withTaskGroup(of: (SourceRow, [ComicRow])?.self) { group in
            for s in targets {
                group.addTask {
                    guard let r = await searchWithTimeout(key: s.key, keyword: query, seconds: 15),
                          (r["ok"] as? Bool) == true,
                          let d = r["data"] as? [String: Any] else { return nil }
                    let comics = parseSearchComics(d, sourceKey: s.key, sourceName: s.name)
                    return comics.isEmpty ? nil : (s, comics)
                }
            }
            for await result in group {
                if let (s, comics) = result {
                    hits.append(HitGroup(id: s.key, name: s.name, comics: comics))
                } else {
                    failed += 1
                }
                let snapshot = hits
                let failedNow = failed
                await MainActor.run {
                    groups = snapshot
                    failedCount = failedNow
                    if busy { busy = false }
                }
            }
        }
        await MainActor.run {
            groups = hits
            failedCount = failed
            busy = false
        }
    }
}
