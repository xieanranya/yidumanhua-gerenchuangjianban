import SwiftUI

// ================================================================================ 浏览（Yomu 式）

/// 浏览 Tab（v1 · Yomu 式）：只干两件事——看已装源、聚合搜索。
///
/// App 不内置任何源：已装源全部来自「更多 → 源管理 → 源仓库」手动导入，
/// 每个源下方标注来源类型。点源图标进入该源发现页（DiscoverScreen 预选源）。
struct BrowseScreen: View {

    @Environment(\.appColors) private var c
    @ObservedObject private var hub = SourceHub.shared
    @ObservedObject private var repos = SourceRepoStore.shared

    private let cols = Array(
        repeating: GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 10),
        count: 3
    )

    var body: some View {
        ZStack {
            browseBackdrop
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    searchCard
                    if hub.enabledRows.isEmpty {
                        emptyBox
                    } else {
                        sourceSectionHeader
                        sourceGrid
                        rankCard
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .task { await hub.load(force: true) }
    }

    // MARK: 背景 / 头部

    private var browseBackdrop: some View {
        ZStack {
            c.bg
            Circle()
                .fill(c.accent.opacity(c.dark ? 0.16 : 0.09))
                .frame(width: 340, height: 340)
                .blur(radius: 90)
                .offset(x: 140, y: -250)
            Circle()
                .fill(Color(hex: 0xFF9E64).opacity(c.dark ? 0.08 : 0.05))
                .frame(width: 280, height: 280)
                .blur(radius: 80)
                .offset(x: -150, y: 160)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("浏览")
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundColor(c.fg)
                HStack(spacing: 6) {
                    Circle()
                        .fill(hub.enabledRows.isEmpty ? c.fg3 : c.ok)
                        .frame(width: 6, height: 6)
                    Text("\(hub.enabledRows.count) 个源可用 · \(appVersionText())")
                        .font(.system(size: 11.5))
                        .foregroundColor(c.fg3)
                }
            }
            Spacer(minLength: 0)
            NavigationLink {
                SourceManagerView()
            } label: {
                GlyphView(glyph: .list, tint: c.fg, size: 15, strokeWidth: 1.8)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(c.card2))
                    .overlay(Circle().stroke(c.border, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, safeTop() + 10)
        .padding(.bottom, 18)
    }

    /// 聚合搜索入口：做成主卡片，而不是一条灰色输入框。
    private var searchCard: some View {
        NavigationLink {
            AggSearchView()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(LinearGradient(
                            colors: [c.accent, Color(hex: 0xFF9E64)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                    GlyphView(glyph: .search, tint: .white, size: 18, strokeWidth: 2)
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 2) {
                    Text("聚合搜索")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(c.fg)
                    Text("一次搜遍全部已装源")
                        .font(.system(size: 10.5))
                        .foregroundColor(c.fg3)
                }
                Spacer(minLength: 0)
                Text("搜索")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(c.accent.opacity(0.92)))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(c.card2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(c.border, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
    }

    private var sourceSectionHeader: some View {
        HStack(spacing: 7) {
            Text("已装源")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(c.fg2)
            Text("\(hub.enabledRows.count)")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundColor(c.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 1.5)
                .background(c.accent.opacity(0.14))
                .clipShape(Capsule())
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
    }

    private var sourceGrid: some View {
        LazyVGrid(columns: cols, alignment: .leading, spacing: 10) {
            ForEach(hub.enabledRows) { row in
                sourceIcon(row)
            }
        }
        .padding(.horizontal, 16)
    }

    private var rankCard: some View {
        NavigationLink {
            RankView()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.18))
                    GlyphView(glyph: .rank, tint: .white, size: 16, strokeWidth: 1.8)
                }
                .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("排行榜")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                    Text("各源热门榜单 · 实时聚合")
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.82))
                }
                Spacer(minLength: 0)
                GlyphView(glyph: .right, tint: .white.opacity(0.9), size: 12, strokeWidth: 1.6)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(
                        colors: PosterPalette.violet,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.top, 18)
    }

    /// 已装源卡片（渐变方块 + 名称 + 来源类型）
    private func sourceIcon(_ row: SourceRow) -> some View {
        NavigationLink {
            DiscoverScreen(presetSource: row.key)
        } label: {
            VStack(spacing: 7) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .fill(coverGradient(seed: row.key.hashValue, dark: c.dark))
                    Text(String(row.name.prefix(1)))
                        .font(.system(size: 25, weight: .heavy))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if row.logged {
                        Circle()
                            .fill(c.ok)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(c.card2, lineWidth: 2))
                            .padding(6)
                    }
                }
                .frame(height: 74)
                .overlay(
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )

                Text(row.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(c.fg)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                Text(provenance(row.key))
                    .font(.system(size: 8.5))
                    .foregroundColor(c.fg3)
                    .lineLimit(1)
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(c.card2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(c.border, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 来源标注：这个源是从哪个渠道导入的（全部来自用户手动导入）
    private func provenance(_ key: String) -> String {
        if let inst = repos.installed.first(where: { $0.key == key }) {
            return inst.type == "breeze" ? "来自 Breeze 插件" : "来自 Aidoku 仓库"
        }
        return "外部源"
    }

    /// 空态：还没有安装任何源
    private var emptyBox: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(LinearGradient(
                        colors: [c.accent.opacity(0.34), Color(hex: 0xFF9E64).opacity(0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 74, height: 74)
                GlyphView(glyph: .search, tint: c.accent, size: 26, strokeWidth: 1.5)
            }
            Text("还没有安装任何源")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(c.fg)
            Text("App 不内置源——去「源管理 → 源仓库」\n粘贴仓库链接导入，点「获取」安装后出现在这里")
                .font(.system(size: 11))
                .foregroundColor(c.fg3)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            NavigationLink {
                SourceRepoView()
            } label: {
                Text("去源仓库导入")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background(
                        Capsule().fill(LinearGradient(
                            colors: [c.accent, Color(hex: 0xFF9E64)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                    )
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(c.card2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(c.border, style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
        )
        .padding(.horizontal, 18)
        .padding(.top, 18)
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
