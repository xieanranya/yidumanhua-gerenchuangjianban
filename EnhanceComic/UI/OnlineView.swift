import SwiftUI
import UIKit

// ======================================================================== 单源浏览/搜索

struct BrowseView: View {

    let sourceKey: String
    let sourceName: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c

    @State private var keyword = ""
    @State private var sections: [ExploreSection] = []
    @State private var busy = true
    @State private var error: String?
    @State private var searched = false
    @State private var logged = false
    @State private var tick = 0
    // 点「12 本 ›」打开的分区全部列表
    @State private var openSection: ExploreSection?

    private let columns = [
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 9),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 9),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 9),
    ]

    var body: some View {
        if let sec = openSection {
            SectionListView(
                title: sec.title.isEmpty ? sourceName : sec.title,
                comics: sec.comics,
                onBack: { openSection = nil }
            )
        } else {
            browseContent
        }
    }

    private var browseContent: some View {
        VStack(spacing: 0) {
            SubHeader(
                title: sourceName,
                subtitle: searched ? "搜索结果" : "首页推荐",
                onBack: { dismiss() },
                trailing: AnyView(
                    NavigationLink {
                        AccountView(key: sourceKey, fallbackName: sourceName)
                    } label: {
                        Text(logged ? "已登录" : "账号")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(logged ? c.ok : c.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background((logged ? c.ok : c.accent).opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                )
            )

            searchBar.padding(.horizontal, 16).padding(.bottom, 8)
            HLine()

            ScrollView {
                if busy {
                    LoadingBox(height: 240)
                } else if let error {
                    VStack(spacing: 10) {
                        EmptyHint(
                            title: searched ? "没有找到" : "没有取到内容",
                            message: error,
                            glyph: .search
                        )
                        MiniButton(text: "重新加载", accent: true) { tick += 1 }
                            .padding(.bottom, 30)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(sections) { sec in
                            if !sec.title.isEmpty {
                                SectionHeader(
                                    title: sec.title,
                                    more: "\(sec.comics.count) 本",
                                    onMore: { openSection = sec },
                                    inset: false
                                )
                                    .padding(.horizontal, 18)
                            }
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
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
                            .padding(.top, 6)
                            .padding(.bottom, 10)
                        }
                    }
                    .padding(.bottom, 26)
                }
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        .onChange(of: tick) { _ in Task { await load() } }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            GlyphView(glyph: .search, tint: c.fg3, size: 15, strokeWidth: 1.6)
            TextField("在这个源里搜索", text: $keyword)
                .font(.system(size: 13))
                .foregroundColor(c.fg)
                .submitLabel(.search)
                .onSubmit { Task { await search() } }
                .accentColor(c.accent)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(c.card2)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(c.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func load() async {
        await MainActor.run {
            busy = true
            error = nil
            searched = false
        }
        let a = await SourceEngine.shared.account(key: sourceKey)
        if (a["ok"] as? Bool) == true, let d = a["data"] as? [String: Any] {
            await MainActor.run { logged = (d["logged"] as? Bool) == true }
        }
        guard let r = await exploreWithTimeout(key: sourceKey, seconds: 25) else {
            await MainActor.run {
                busy = false
                sections = []
                error = "等了 25 秒没响应。这个站点可能暂时打不开，稍后再试，或者先开代理。"
            }
            return
        }
        let ok = (r["ok"] as? Bool) == true
        let data = r["data"] as? [String: Any]
        let reason = r["error"] as? String
        await MainActor.run {
            busy = false
            if ok, let data {
                sections = ExploreSection.parse(data, sourceKey: sourceKey, sourceName: sourceName)
                error = sections.isEmpty ? "这个源没有首页内容，试试直接搜索。" : nil
            } else {
                sections = []
                error = friendlyError(reason ?? "加载失败")
            }
        }
    }

    private func search() async {
        let q = keyword.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        await MainActor.run {
            busy = true
            error = nil
            searched = true
        }
        guard let r = await searchWithTimeout(key: sourceKey, keyword: q, seconds: 25) else {
            await MainActor.run {
                busy = false
                sections = []
                error = "搜索超时了。这个源这次没响应，换个关键词或过一会儿再试。"
            }
            return
        }
        let ok = (r["ok"] as? Bool) == true
        let data = r["data"] as? [String: Any]
        let reason = r["error"] as? String
        await MainActor.run {
            busy = false
            if ok, let data {
                let comics = parseSearchComics(data, sourceKey: sourceKey, sourceName: sourceName)
                sections = comics.isEmpty ? [] : [ExploreSection(title: "搜索结果", comics: comics)]
                error = comics.isEmpty ? "没有找到「\(q)」" : nil
            } else {
                sections = []
                error = friendlyError(reason ?? "搜索失败")
            }
        }
    }
}

// ============================================================================== 详情

/// 一话的引用（摊平后仍保留分组标题，暂时只用来定位和显示）
private struct EpRef: Identifiable {
    let id: String
    let title: String
    let index: Int
    let group: String
}

struct DetailView: View {

    let work: Work

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var ui: UiStore
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.appColors) private var c
    @ObservedObject private var dm = DownloadManager.shared

    @State private var entryIndex = 0
    @State private var info: [String: Any] = [:]
    @State private var chapters: [EpRef] = []
    @State private var busy = true
    @State private var error: String?
    @State private var reading: ReadingPayload?
    // 双收藏：♥ 本地收藏（App 内书架，不依赖源站账号）+ ♥+ 站点收藏（源站账号，双向联动）
    @State private var siteFav = false
    @State private var siteFavBusy = false
    @State private var siteFavMsg: String?
    @State private var localFav = false
    // 详情页评论（detail.canComment 为 true 的源才加载）
    @State private var comments: [CommentRow] = []
    @State private var commentsBusy = false
    @State private var commentsError: String?
    @State private var commentPage = 1
    @State private var commentMaxPage = 1
    // 选章节下载
    @State private var showChapterPicker = false

    private let chapterColumns = [
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 7),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 7),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 7),
    ]

    private var entry: WorkEntry {
        work.entries[min(entryIndex, work.entries.count - 1)]
    }

    private var title: String {
        let t = info["title"] as? String ?? ""
        return t.isEmpty ? work.title : t
    }

    private var cover: String {
        let s = info["cover"] as? String ?? ""
        return s.isEmpty ? work.cover : s
    }

    private var description: String {
        (info["description"] as? String ?? "")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private var record: OnlineRecord? {
        ui.record(sourceKey: entry.sourceKey, comicId: entry.comicId)
    }

    private var currentEpId: String { record?.epId ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    GlassCircleButton(glyph: .back) { dismiss() }
                    Text("详情")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(c.fg3)
                    Spacer(minLength: 0)
                    NavigationLink {
                        AccountView(key: entry.sourceKey, fallbackName: entry.sourceName)
                    } label: {
                        GlassCircleLabel(glyph: .user)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, safeTop() + 6)
                .padding(.bottom, 8)

                Group {
                    if busy {
                        LoadingBox(height: 240)
                    } else if let error {
                        VStack(spacing: 10) {
                            EmptyHint(title: "加载失败", message: error, glyph: .spark)
                            MiniButton(text: "重试", accent: true) { Task { await load(entryIndex) } }
                                .padding(.bottom, 30)
                        }
                    } else {
                        // 封面 + 标题/来源（v2：封面加大、标题加重、来源做成徽章）
                        HStack(alignment: .top, spacing: 16) {
                            ZStack {
                                coverGradient(seed: work.norm.hashValue, dark: c.dark)
                                if cover.isEmpty {
                                    Text(String(title.prefix(1)))
                                        .font(.system(size: 28, weight: .bold))
                                        .foregroundColor(placeholderInk(c.dark))
                                } else {
                                    RemoteImage(url: cover, contentMode: .fill, maxPixel: 640)
                                }
                            }
                            .frame(width: 116, height: 156)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(c.border.opacity(0.6), lineWidth: 0.5)
                            )
                            .shadow(color: .black.opacity(c.dark ? 0.35 : 0.16), radius: 12, x: 0, y: 5)

                            VStack(alignment: .leading, spacing: 8) {
                                Text(title)
                                    .font(.system(size: 20, weight: .heavy))
                                    .foregroundColor(c.fg)
                                    .lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 6) {
                                    Text(entry.sourceName)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundColor(c.accent)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(c.accent.opacity(0.11))
                                        .clipShape(Capsule())
                                    if !chapters.isEmpty {
                                        Text("连载中 · \(chapters.count) 话")
                                            .font(.system(size: 11))
                                            .foregroundColor(c.fg3)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)

                        if !description.isEmpty {
                            Text(description)
                                .font(.system(size: 12))
                                .foregroundColor(c.fg2)
                                .lineSpacing(4)
                                .lineLimit(10)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 18)
                                .padding(.top, 10)
                        }

                        // ── 双收藏操作行（原型同款：带文字标签的胶囊）──
                        HStack(spacing: 10) {
                            Button {
                                toggleLocalFav()
                            } label: {
                                HStack(spacing: 6) {
                                    GlyphView(glyph: .heart,
                                              tint: localFav ? c.accent : c.fg2, size: 14, strokeWidth: 1.9)
                                    Text(localFav ? "已在本地收藏 ✓" : "本地收藏")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundColor(localFav ? c.accent : c.fg)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(localFav ? c.accent.opacity(0.13) : c.chip)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(localFav ? c.accent.opacity(0.5) : c.border, lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                toggleSiteFav()
                            } label: {
                                HStack(spacing: 6) {
                                    GlyphView(glyph: .heartPlus,
                                              tint: siteFavBusy ? c.fg3 : (siteFav ? c.accent : c.fg2),
                                              size: 14, strokeWidth: 1.9)
                                    Text(siteFav ? "已在站点收藏 ✓" : "站点收藏")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundColor(siteFavBusy ? c.fg3 : (siteFav ? c.accent : c.fg))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(siteFav ? c.accent.opacity(0.13) : c.chip)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(siteFav ? c.accent.opacity(0.5) : c.border, lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(siteFavBusy)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 12)

                        siteFavMsgText
                        sourceSwitch
                        continueButton
                        downloadButton
                        chapterGrid
                        commentsSection
                    }
                }
            }
            .padding(.bottom, 26)
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load(0) }
        // 用 fullScreenCover 而不是 sheet：sheet 是个卡片，顶部会露出上一页，
        // 看起来就不是全屏阅读（本地阅读器一直是 fullScreenCover）。
        .fullScreenCover(item: $reading) { payload in
            ReaderSheet(payload: payload)
                .environmentObject(store)
        }
    }

    private var subline: String {
        work.sourceCount > 1
            ? "\(work.sourceCount) 个源有这本 · 来源 \(entry.sourceName)"
            : "来源 \(entry.sourceName)"
    }

    /// 站点收藏失败提示（挂在收藏操作行下面）
    @ViewBuilder
    private var siteFavMsgText: some View {
        if let siteFavMsg {
            Text(siteFavMsg)
                .font(.system(size: 10.5))
                .foregroundColor(c.bad)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 8)
        }
    }

    /// 同作品多源：这里直接切源，章节和阅读进度各算各的。
    @ViewBuilder
    private var sourceSwitch: some View {
        if work.entries.count > 1 {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "换一个源看", inset: false)
                    .padding(.horizontal, 18)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(work.entries.indices, id: \.self) { i in
                            Chip(
                                text: work.entries[i].sourceName,
                                selected: i == entryIndex
                            ) {
                                guard i != entryIndex else { return }
                                Task { await load(i) }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
    }

    @ViewBuilder
    private var continueButton: some View {
        if !chapters.isEmpty {
            let target = chapters.first { $0.id == currentEpId } ?? chapters[0]
            Button {
                Task { await open(target) }
            } label: {
                HStack(spacing: 6) {
                    GlyphView(glyph: .right, tint: .white, size: 13, strokeWidth: 2.2)
                        .rotationEffect(.degrees(-90))
                    Text(record != nil ? "继续阅读 · \(target.title)" : "从第一话开始")
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Capsule().fill(c.accent))
                .shadow(color: c.accent.opacity(0.32), radius: 10, x: 0, y: 4)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.top, 14)
        }
    }

    /// 下载：状态化主按钮（点击 = 下载全本 / 暂停⇄继续）+ 右侧「选章节」按钮（部分下载 / 追加章节）
    @ViewBuilder
    private var downloadButton: some View {
        if !chapters.isEmpty {
            let key = DownloadManager.folderKey(sourceKey: entry.sourceKey, comicId: entry.comicId)
            let task = dm.tasks.first { $0.id == key }
            HStack(spacing: 10) {
                Button {
                    if let t = task {
                        if t.status != 3 { dm.toggle(t.id) }
                    } else {
                        dm.start(
                            sourceKey: entry.sourceKey, sourceName: entry.sourceName,
                            comicId: entry.comicId, title: title, cover: cover,
                            chapters: chapters.map { ($0.id, $0.title) }
                        )
                    }
                } label: {
                    HStack(spacing: 6) {
                        GlyphView(glyph: .down, tint: task == nil ? c.accent : c.fg2, size: 13, strokeWidth: 2.2)
                        Text(downloadLabel(task))
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        if let t = task, (t.status == 0 || t.status == 1), t.totalPages > 0 {
                            Spacer(minLength: 0)
                            Text("\(t.donePages)/\(t.totalPages) 页")
                                .font(.system(size: 10.5))
                                .foregroundColor(c.fg3)
                        }
                    }
                    .foregroundColor(task == nil ? c.accent : c.fg)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(task == nil ? c.accent.opacity(0.10) : c.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(task == nil ? c.accent.opacity(0.55) : c.border, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                // 选章节：弹多选列表，确认后只下所选（任务已存在时 = 追加章节）
                Button {
                    showChapterPicker = true
                } label: {
                    VStack(spacing: 3) {
                        GlyphView(glyph: .list, tint: c.fg2, size: 15, strokeWidth: 2.0)
                        Text("选章节")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(c.fg2)
                    }
                    .frame(width: 74)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(c.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(c.border, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .sheet(isPresented: $showChapterPicker) {
                ChapterPickerSheet(
                    chapters: chapters.map { (id: $0.id, title: $0.title) },
                    owned: Set(task?.chapters.map { $0.id } ?? [])
                ) { idxs in
                    enqueueSelected(idxs)
                }
            }
        }
    }

    /// 选章节确认：任务已存在 → 追加；否则按所选章节新建任务（目录序号按完整列表算）
    private func enqueueSelected(_ indices: [Int]) {
        dm.appendChapters(
            sourceKey: entry.sourceKey, sourceName: entry.sourceName,
            comicId: entry.comicId, title: title, cover: cover,
            chapters: chapters.map { ($0.id, $0.title) }, indices: indices
        )
        showChapterPicker = false
    }

    private func downloadLabel(_ task: DownloadManager.DownloadTask?) -> String {
        guard let t = task else { return "下载全本（限速由网络决定 · 最多同时 5 本）" }
        switch t.status {
        case 0: return "排队中 · \(t.doneChapters)/\(t.chapters.count) 话"
        case 1: return "下载中 · \(t.doneChapters)/\(t.chapters.count) 话 · \(Int(t.progress * 100))%（点击暂停）"
        case 2: return "已暂停 · \(Int(t.progress * 100))%（点击继续）"
        case 3: return "已下载 · \(t.chapters.count) 话全本"
        default: return "部分章节失败 · 点击重试"
        }
    }

    /// 章节列表：细分隔线行（v6 安静化，不再是圆角小卡网格）
    private var chapterGrid: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(
                title: "章节",
                more: record != nil ? "读到 \(record?.epTitle ?? "")" : nil,
                inset: false
            )
            .padding(.horizontal, 18)

            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(chapters) { ep in
                    Button {
                        Task { await open(ep) }
                    } label: {
                        HStack {
                            Text(ep.title)
                                .font(.system(size: 12.5, weight: ep.id == currentEpId ? .semibold : .regular))
                                .foregroundColor(ep.id == currentEpId ? c.accent : c.fg)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if ep.id == currentEpId {
                                Text("读到这")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(c.accent)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(c.border.opacity(0.6)).frame(height: 0.7)
                            .padding(.horizontal, 18)
                    }
                }
            }
        }
    }

    /// 评论区块：detail.canComment 的源（nhentai / 禁漫 / 哔咔 / E-Hentai）才显示
    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if (info["canComment"] as? Bool) == true {
                SectionHeader(title: "评论", inset: false)
                    .padding(.horizontal, 18)
                if commentsBusy && comments.isEmpty {
                    LoadingBox(height: 110)
                } else if let commentsError, comments.isEmpty {
                    Text(commentsError)
                        .font(.system(size: 11))
                        .foregroundColor(c.fg3)
                        .padding(.horizontal, 18)
                        .padding(.top, 6)
                } else if comments.isEmpty {
                    Text("还没有评论")
                        .font(.system(size: 11))
                        .foregroundColor(c.fg3)
                        .padding(.horizontal, 18)
                        .padding(.top, 6)
                } else {
                    ForEach(comments) { cm in
                        HStack(alignment: .top, spacing: 10) {
                            Group {
                                if cm.avatar.isEmpty {
                                    ZStack {
                                        Circle().fill(c.chip)
                                        Text(String(cm.userName.prefix(1).uppercased()))
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(c.fg2)
                                    }
                                } else {
                                    RemoteImage(url: cm.avatar, contentMode: .fill, maxPixel: 120)
                                        .clipShape(Circle())
                                }
                            }
                            .frame(width: 32, height: 32)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(cm.userName.isEmpty ? "匿名" : cm.userName)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(c.fg)
                                    Spacer(minLength: 0)
                                    Text(cm.time)
                                        .font(.system(size: 10))
                                        .foregroundColor(c.fg3)
                                }
                                Text(cm.content)
                                    .font(.system(size: 12))
                                    .foregroundColor(c.fg2)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(c.border.opacity(0.6)).frame(height: 0.7)
                                .padding(.horizontal, 18)
                        }
                    }
                    if commentPage < commentMaxPage {
                        MiniButton(text: commentsBusy ? "加载中…" : "更多评论", enabled: !commentsBusy) {
                            Task { await loadComments(commentPage + 1) }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                    }
                }
            }
        }
        .padding(.bottom, 12)
    }

    private func loadComments(_ pageNo: Int) async {
        await MainActor.run { commentsBusy = true }
        let r = await SourceEngine.shared.comments(
            key: entry.sourceKey, comicId: entry.comicId, page: pageNo)
        await MainActor.run {
            commentsBusy = false
            guard (r["ok"] as? Bool) == true, let d = r["data"] as? [String: Any] else {
                commentsError = friendlyError(r["error"] as? String ?? "评论加载失败")
                return
            }
            commentMaxPage = d["maxPage"] as? Int ?? 1
            commentPage = pageNo
            let arr = d["comments"] as? [[String: Any]] ?? []
            let parsed: [CommentRow] = arr.compactMap { o in
                let content = (o["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !content.isEmpty else { return nil }
                return CommentRow(
                    id: o["id"] as? String ?? UUID().uuidString,
                    userName: o["userName"] as? String ?? "",
                    avatar: o["avatar"] as? String ?? "",
                    content: content,
                    time: o["time"] as? String ?? ""
                )
            }
            if pageNo <= 1 { comments = parsed } else { comments += parsed }
        }
    }

    private func load(_ index: Int) async {
        let e = work.entries[min(index, work.entries.count - 1)]
        await MainActor.run {
            entryIndex = index
            busy = true
            error = nil
            chapters = []
            info = [:]
        }
        let r = await SourceEngine.shared.detail(key: e.sourceKey, id: e.comicId)
        guard (r["ok"] as? Bool) == true, let d = r["data"] as? [String: Any] else {
            let reason = r["error"] as? String ?? "加载失败"
            await MainActor.run {
                busy = false
                error = friendlyError(reason)
            }
            return
        }
        var flat: [EpRef] = []
        for g in (d["groups"] as? [[String: Any]] ?? []) {
            let gt = g["title"] as? String ?? ""
            for o in (g["items"] as? [[String: Any]] ?? []) {
                // 「整本一话」的源（NoyACG）章节 id 可能是空的，只有标题也要保留
                let rid = o["id"] as? String ?? ""
                let rtitle = o["title"] as? String ?? ""
                guard !rid.isEmpty || !rtitle.isEmpty else { continue }
                let id = rid.isEmpty ? "-" : rid
                let title = rtitle.isEmpty ? "全部页面" : rtitle
                flat.append(
                    EpRef(
                        id: id,
                        title: title,
                        index: flat.count,
                        group: gt
                    )
                )
            }
        }
        let finalFlat = flat
        await MainActor.run {
            info = d
            chapters = finalFlat
            siteFav = (d["isFavorite"] as? Bool) == true
            siteFavMsg = nil
            localFav = LocalFavorites.shared.has(e.sourceKey, e.comicId)
            busy = false
            if finalFlat.isEmpty {
                error = "这个源没有返回章节。可能需要先登录，或者换个源。"
            }
            comments = []
            commentsError = nil
            commentPage = 1
            commentMaxPage = 1
        }
        if (info["canComment"] as? Bool) == true {
            await loadComments(1)
        }
    }

    /// 本地收藏：进 App 自己的收藏夹（跨源聚合，「我的 → 收藏 → 本地收藏」查看）
    private func toggleLocalFav() {
        localFav = LocalFavorites.shared.toggle(
            sourceKey: entry.sourceKey, sourceName: entry.sourceName,
            comicId: entry.comicId, title: title, cover: cover
        )
    }

    /// 站点收藏：直接调站点 API，源站收藏夹立即可见（双向联动）
    private func toggleSiteFav() {
        guard !siteFavBusy else { return }
        siteFavBusy = true
        siteFavMsg = nil
        Task {
            let r = await SourceEngine.shared.addFavorite(
                key: entry.sourceKey, id: entry.comicId, adding: !siteFav)
            await MainActor.run {
                siteFavBusy = false
                if (r["ok"] as? Bool) == true {
                    siteFav.toggle()
                    siteFavMsg = nil
                } else {
                    siteFavMsg = friendlyError(r["error"] as? String ?? "收藏操作失败")
                }
            }
        }
    }

    private func open(_ ep: EpRef) async {
        await MainActor.run { busy = true }
        let r = await SourceEngine.shared.pages(
            key: entry.sourceKey,
            comicId: entry.comicId,
            epId: ep.id
        )
        await MainActor.run { busy = false }
        guard (r["ok"] as? Bool) == true, let d = r["data"] as? [String: Any] else {
            await MainActor.run { error = friendlyError(r["error"] as? String ?? "取图失败") }
            return
        }
        ui.remember(
            sourceKey: entry.sourceKey,
            sourceName: entry.sourceName,
            comicId: entry.comicId,
            title: work.title,
            cover: cover,
            sourceTitle: title,
            epId: ep.id,
            epTitle: ep.title,
            epIndex: ep.index
        )
        // 惰性源（E-Hentai 这类一页一次 API）只回页数，真地址进阅读器再逐页解
        if (d["lazy"] as? Bool) == true {
            let n = d["count"] as? Int ?? 0
            guard n > 0 else {
                await MainActor.run { error = "这一话没有图片（可能需要登录）" }
                return
            }
            await MainActor.run {
                reading = ReadingPayload(
                    title: ep.title,
                    workTitle: title,
                    urls: [],
                    lazy: LazyRef(
                        key: entry.sourceKey,
                        comicId: entry.comicId,
                        epId: ep.id,
                        count: n
                    ),
                    sourceKey: entry.sourceKey,
                    comicId: entry.comicId,
                    chapters: chapters.map { ($0.id, $0.title) },
                    chapterIndex: ep.index
                )
            }
            return
        }
        let urls = d["images"] as? [String] ?? []
        guard !urls.isEmpty else {
            await MainActor.run { error = "这一话没有图片（可能需要登录）" }
            return
        }
        await MainActor.run {
            reading = ReadingPayload(
                title: ep.title,
                workTitle: title,
                urls: urls,
                sourceKey: entry.sourceKey,
                comicId: entry.comicId,
                chapters: chapters.map { ($0.id, $0.title) },
                chapterIndex: ep.index
            )
        }
    }
}

// ============================================================================== 账号

/// 独立账号页：登录 / 退出 / 看账号信息。照着 PicACG 那种「先登录再进内容」的习惯做的。
struct AccountView: View {

    let key: String
    let fallbackName: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c
    @Environment(\.openURL) private var openURL

    @State private var info: [String: Any] = [:]
    @State private var loading = true
    @State private var loadError: String?
    @State private var user = ""
    @State private var pass = ""
    @State private var busy = false
    @State private var loginError: String?
    @State private var notice: String?
    /// Cookie 登录（E-Hentai 这类）按源声明的字段数填，比如 ipb_member_id / ipb_pass_hash / igneous / star
    @State private var cookieVals: [String] = []
    /// 网页登录（绅士漫画要过滑块，账号密码接口过不去）
    @State private var webLogin = false

    private var name: String {
        let n = info["name"] as? String ?? ""
        return n.isEmpty ? fallbackName : n
    }
    private var logged: Bool { (info["logged"] as? Bool) == true }
    private var canLogin: Bool { (info["canLogin"] as? Bool) == true }
    private var canWeb: Bool { (info["canWebLogin"] as? Bool) == true }
    private var registerUrl: String { info["registerUrl"] as? String ?? "" }
    private var webUrl: String { info["loginWebUrl"] as? String ?? "" }
    private var savedAccount: String { info["savedAccount"] as? String ?? "" }
    private var loginMode: String { info["loginMode"] as? String ?? "" }
    private var loginFields: [String] { info["loginFields"] as? [String] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(
                title: "账号",
                subtitle: name,
                onBack: { dismiss() },
                trailing: AnyView(
                    Text(logged ? "已登录" : (canLogin ? "未登录" : "免登录"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(logged ? c.ok : (canLogin ? c.warn : c.fg3))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background((logged ? c.ok : (canLogin ? c.warn : c.fg3)).opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                )
            )
            HLine()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if loading {
                        LoadingBox(height: 140)
                    } else if canLogin {
                        if logged {
                            groupCard {
                                Text(savedAccount == "cookies"
                                     ? "Cookie 登录"
                                     : (savedAccount.isEmpty ? "（该源未回传账号名）" : savedAccount))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(c.fg)
                                if let notice {
                                    Text(notice)
                                        .font(.system(size: 11))
                                        .foregroundColor(c.ok)
                                        .padding(.top, 4)
                                }
                                infoRows
                            }
                            // 源收藏入口：带 favorites 且已登录才显示（nhentai / 绅士漫画）
                            if logged, (info["canFavorites"] as? Bool) == true {
                                NavigationLink {
                                    FavoritesView(key: key, fallbackName: name)
                                } label: {
                                    HStack(spacing: 10) {
                                        GlyphView(glyph: .heart, tint: c.accent, size: 15, strokeWidth: 1.9)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("我的收藏")
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundColor(c.fg)
                                            Text("站点收藏 · 点开阅读")
                                                .font(.system(size: 10.5))
                                                .foregroundColor(c.fg3)
                                        }
                                        Spacer(minLength: 0)
                                        GlyphView(glyph: .right, tint: c.fg3, size: 13, strokeWidth: 1.9)
                                    }
                                    .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                            }
                            MiniButton(text: busy ? "退出中…" : "退出登录", enabled: !busy) {
                                Task { await logout() }
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 12)
                            Text("退出后这个源要重新登录才能搜索和看图。")
                                .font(.system(size: 10))
                                .foregroundColor(c.fg3)
                                .padding(.horizontal, 18)
                                .padding(.top, 6)
                        } else if loginMode == "cookie" {
                            groupCard {
                                Text("Cookie 登录")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(c.fg)
                                Text("在浏览器里登录 \(name)，打开开发者工具 → Application → Cookies，" +
                                     "把下面这 \(loginFields.count) 项逐个复制过来。填一次就不用再管。")
                                    .font(.system(size: 11))
                                    .foregroundColor(c.fg2)
                                    .padding(.top, 4)
                                ForEach(loginFields.indices, id: \.self) { i in
                                    HLine().padding(.vertical, 2)
                                    TextField(loginFields[i], text: Binding(
                                        get: { i < cookieVals.count ? cookieVals[i] : "" },
                                        set: { v in
                                            while cookieVals.count <= i { cookieVals.append("") }
                                            cookieVals[i] = v
                                        }
                                    ))
                                    .font(.system(size: 12.5))
                                    .foregroundColor(c.fg)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .accentColor(c.accent)
                                    .padding(.vertical, 6)
                                }
                                Text("igneous / star 可以为空（没有就空着）。")
                                    .font(.system(size: 10))
                                    .foregroundColor(c.fg3)
                                    .padding(.top, 6)
                            }
                            if let loginError {
                                NoteBar(text: loginError, tone: .bad, inset: false)
                                    .padding(.horizontal, 18)
                                    .padding(.top, 10)
                            }
                            HStack(spacing: 9) {
                                MiniButton(
                                    text: busy ? "验证中…" : "登录",
                                    accent: true,
                                    enabled: !busy && cookieVals.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                                ) {
                                    Task { await loginCookies() }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 12)
                            Text("Cookie 只存在本机。E-Hentai 校验时会访问它的论坛页，国内需要代理。")
                                .font(.system(size: 10))
                                .foregroundColor(c.fg3)
                                .padding(.horizontal, 18)
                                .padding(.top, 6)
                        } else {
                            groupCard {
                                TextField("账号 / 邮箱", text: $user)
                                    .font(.system(size: 13))
                                    .foregroundColor(c.fg)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .accentColor(c.accent)
                                    .padding(.vertical, 8)
                                HLine()
                                SecureField("密码", text: $pass)
                                    .font(.system(size: 13))
                                    .foregroundColor(c.fg)
                                    .accentColor(c.accent)
                                    .padding(.vertical, 8)
                            }
                            if let loginError {
                                NoteBar(text: loginError, tone: .bad, inset: false)
                                    .padding(.horizontal, 18)
                                    .padding(.top, 10)
                            }
                            HStack(spacing: 9) {
                                MiniButton(
                                    text: busy ? "登录中…" : "登录",
                                    accent: true,
                                    enabled: !busy && !user.isEmpty && !pass.isEmpty
                                ) {
                                    Task { await login() }
                                }
                                if !registerUrl.isEmpty {
                                    MiniButton(text: "去注册") {
                                        if let u = URL(string: registerUrl) { openURL(u) }
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 12)
                            if canWeb && !webUrl.isEmpty {
                                MiniButton(text: "改用网页登录（带滑块）") {
                                    webLogin = true
                                }
                                .padding(.top, 10)
                            }
                            Text("账号密码只存在本机，不会上传。登录后这个源才能搜索和看图。")
                                .font(.system(size: 10))
                                .foregroundColor(c.fg3)
                                .padding(.horizontal, 18)
                                .padding(.top, 6)
                        }
                    } else if canWeb {
                        NoteBar(
                            text: "这个源在网页里登录（有滑块也在网页里拖）。登录后 Cookie 存在本机，之后所有请求自动带上。",
                            tone: .neutral,
                            inset: false
                        )
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                        if !webUrl.isEmpty {
                            MiniButton(text: "网页登录（带滑块）", accent: true) {
                                webLogin = true
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                        }
                    } else {
                        NoteBar(text: "这个源不用登录，直接搜索就行。", tone: .neutral, inset: false)
                            .padding(.horizontal, 18)
                            .padding(.top, 12)
                    }

                    if let loadError {
                        NoteBar(text: loadError, tone: .bad, inset: false)
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                    }
                }
                .padding(.top, 14)
                .padding(.bottom, 30)
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $webLogin) {
            WebLoginView(
                key: key,
                url: webUrl,
                sourceName: name,
                onDone: {
                    webLogin = false
                    notice = "登录成功"
                    Task { await refresh() }
                },
                onCancel: { webLogin = false }
            )
        }
        .task { await refresh() }
    }

    @ViewBuilder
    private var infoRows: some View {
        let items = info["items"] as? [[String: Any]] ?? []
        let shown = items.filter {
            let t = $0["title"] as? String ?? ""
            let v = $0["value"] as? String ?? ""
            let a = $0["action"] as? String ?? ""
            return !t.isEmpty && !(v.isEmpty && a.isEmpty)
        }
        if !shown.isEmpty {
            VStack(spacing: 0) {
                ForEach(shown.indices, id: \.self) { i in
                    HStack(alignment: .top, spacing: 8) {
                        Text(shown[i]["title"] as? String ?? "")
                            .font(.system(size: 11))
                            .foregroundColor(c.fg3)
                            .frame(width: 76, alignment: .leading)
                        let v = shown[i]["value"] as? String ?? ""
                        Text(v.isEmpty ? "需在源设置里填（App 暂不支持）" : v)
                            .font(.system(size: 11))
                            .foregroundColor(c.fg2)
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 6)
                }
            }
        }
    }

    @ViewBuilder
    private func groupCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(c.card2)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(c.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 18)
    }

    private func refresh() async {
        let r = await SourceEngine.shared.account(key: key)
        if (r["ok"] as? Bool) == true, let d = r["data"] as? [String: Any] {
            let saved = d["savedAccount"] as? String ?? ""
            let fields = d["loginFields"] as? [String] ?? []
            await MainActor.run {
                info = d
                loadError = nil
                if !saved.isEmpty && saved != "cookies" && user.isEmpty { user = saved }
                if !fields.isEmpty && cookieVals.count != fields.count {
                    cookieVals = Array(repeating: "", count: fields.count)
                }
                loading = false
            }
        } else {
            let msg = r["error"] as? String ?? "账号信息读取失败"
            await MainActor.run {
                loadError = friendlyError(msg)
                loading = false
            }
        }
    }

    private func login() async {
        await MainActor.run {
            busy = true
            loginError = nil
            notice = nil
        }
        let u = user.trimmingCharacters(in: .whitespaces)
        let r = await SourceEngine.shared.login(key: key, user: u, password: pass)
        let ok = (r["ok"] as? Bool) == true
        let raw = r["error"] as? String ?? "账号或密码不对"
        let code = r["code"] as? String
        await MainActor.run { busy = false }
        if ok {
            await MainActor.run {
                pass = ""
                notice = "登录成功"
            }
            await SourceHub.shared.refreshRows()
            await refresh()
        } else {
            await MainActor.run {
                switch code {
                case "net":
                    loginError = "连不上这个源。先确认网站本身能打开；E-Hentai / 绅士漫画 / PicACG 这类站点国内要开代理。"
                case "forbidden":
                    loginError = "站点拒绝了请求（403），多半是云防护拦了。开或关代理后重试。"
                default:
                    loginError = "登录失败：" + raw
                }
            }
        }
    }

    private func loginCookies() async {
        await MainActor.run {
            busy = true
            loginError = nil
            notice = nil
        }
        let vals = cookieVals.map { $0.trimmingCharacters(in: .whitespaces) }
        let json = (try? JSONSerialization.data(withJSONObject: vals)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let r = await SourceEngine.shared.login(key: key, user: json, password: "")
        let ok = (r["ok"] as? Bool) == true
        let raw = r["error"] as? String ?? "Cookie 无效"
        await MainActor.run { busy = false }
        if ok {
            await MainActor.run {
                cookieVals = cookieVals.map { _ in "" }
                notice = "登录成功"
            }
            await SourceHub.shared.refreshRows()
            await refresh()
        } else {
            await MainActor.run { loginError = "登录失败：" + raw }
        }
    }

    private func logout() async {
        await MainActor.run { busy = true }
        _ = await SourceEngine.shared.logout(key: key)
        await MainActor.run {
            busy = false
            pass = ""
            notice = "已退出登录"
        }
        await SourceHub.shared.refreshRows()
        await refresh()
    }
}

// ============================================================================== 阅读器

/// 惰性取图的引用信息
struct LazyRef {
    let key: String
    let comicId: String
    let epId: String
    let count: Int
}

struct ReadingPayload: Identifiable {
    let id = UUID()
    let title: String
    var workTitle: String = ""      // 书名（顶栏副标）；章节标题是 title
    let urls: [String]
    var lazy: LazyRef? = nil
    /// 源 key / 作品 id：换话时要重新请求 pages，非惰性源也得有这两个
    var sourceKey: String = ""
    var comicId: String = ""
    /// 整本目录（id，标题）—— 阅读中直接换话，不用退出去重进
    var chapters: [(String, String)] = []
    var chapterIndex: Int = 0
}

/// 在线章节阅读。
///
/// 界面分成两套：本地书用 ReaderView 那套「两行工具栏」，在线用这里自己的一套
/// （一行顶栏 + 底部设置面板），因为在线是网页/条漫，顶上两行会一直压着内容。
struct ReaderSheet: View {
    let payload: ReadingPayload

    @EnvironmentObject private var ui: UiStore

    var body: some View {
        OnlineReader(payload: payload)
            // 阅读器永远黑底，状态栏白字（夜间白天一致）；关闭时 onDisappear 自动交还
            .immersiveStatusBar(ui)
    }
}

struct OnlineReader: View {

    let payload: ReadingPayload

    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    /// 一页：地址 + 源要求的请求头 + 打乱段数。
    /// 少了请求头，Komiic/NoyACG/绅士漫画 直接 403；少了段数，禁漫整页是错位横条。
    struct PageRef {
        let url: String
        var headers: [String: String] = [:]
        var num: Int = 0
    }

    @State private var pages: [Int: PageRef]
    @State private var fails: [Int: String] = [:]
    @State private var loading: Set<Int> = []
    @State private var current = 0
    @State private var showBar = true
    @State private var showSettings = false
    @State private var showChapters = false

    /// 当前这一话（换话时改）
    @State private var epId: String
    @State private var epTitle: String
    @State private var pageCount: Int
    @State private var isLazy: Bool
    @State private var chapterIndex: Int
    @State private var chapters: [(String, String)]
    @State private var switching = false

    @State private var savedBrightness: CGFloat = UIScreen.main.brightness
    @State private var hideTask: Task<Void, Never>?
    /// 进度条拖拽跳页（滚动类布局）："目标页|自增号"——序号让重复跳同一页也能触发
    @State private var scrollJump: String?
    @State private var scrollTick = 0
    /// 自动滚动（竖条 / 自由模式）：开启后匀速下滚，滚到底自动接下一话
    @State private var autoScrolling = false
    /// 下一话预加载：记录「已经为哪一章预取过」，每章只做一次
    @State private var prefetchedChapter: Int? = nil
    @State private var nextPrefetchTask: Task<Void, Never>? = nil

    init(payload: ReadingPayload) {
        self.payload = payload
        var seed: [Int: PageRef] = [:]
        for (i, u) in payload.urls.enumerated() where !u.isEmpty { seed[i] = PageRef(url: u) }
        _pages = State(initialValue: seed)
        _epId = State(initialValue: payload.lazy?.epId ?? "")
        _epTitle = State(initialValue: payload.title)
        _pageCount = State(initialValue: payload.lazy?.count ?? payload.urls.count)
        _isLazy = State(initialValue: payload.lazy != nil)
        _chapterIndex = State(initialValue: payload.chapterIndex)
        _chapters = State(initialValue: payload.chapters)
    }

    private var sourceKey: String { payload.lazy?.key ?? payload.sourceKey }
    private var comicId: String { payload.lazy?.comicId ?? payload.comicId }

    private var layout: ReaderLayout { store.prefs.onlineLayout }
    private var spreads: Int { max(1, (pageCount + 1) / 2) }

    /// 页面间距：设置里存的是「视口高度的百分比」
    private var gap: CGFloat {
        UIScreen.main.bounds.height * CGFloat(store.prefs.pageGapPercent) / 100
    }

    private var total: Int { max(pageCount, 0) }

    /// 裁白边的强度；0 = 关（1/2/3 对应 保守/中/激进）
    private var cropLevel: Int {
        store.prefs.autoCropOnline ? store.prefs.cropLevel + 1 : 0
    }

    /// 画质增强（超分）模式：0 关 / 1 自动 / 2 全页
    private var srMode: Int {
        store.prefs.superResOnline
    }

    /// 黑白上色；0 = 关
    private var colorizeLevel: Int {
        store.prefs.colorizeOnline ? 1 : 0
    }

    var body: some View {
        ZStack(alignment: .top) {
            OnlineSkin.canvas.ignoresSafeArea()

            content

            // 自动滚动悬浮胶囊：竖条 / 自由模式下贴右下角，沉浸时才显示（工具栏展开时设置里有速度行）
            if !showBar && !switching && (layout == .webtoon || layout == .free) {
                VStack {
                    Spacer(minLength: 0)
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            autoScrolling.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Text(autoScrolling ? "❚❚" : "▶")
                                    .font(.system(size: 11, weight: .black))
                                Text(autoScrolling ? "自动中" : "自动")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .background(
                                Capsule().fill(Color.black.opacity(0.55))
                                    .overlay(Capsule().stroke(
                                        autoScrolling ? OnlineSkin.accent.opacity(0.9) : Color.white.opacity(0.22),
                                        lineWidth: 1))
                                    .background(.ultraThinMaterial, in: Capsule())
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 16)
                        .padding(.bottom, 40)
                    }
                }
                .transition(.opacity)
            }

            if showBar {
                VStack(spacing: 0) {
                    OnlineTopBar(
                        title: epTitle,
                        subtitle: payload.workTitle,
                        pageLabel: total > 0 ? "\(min(current + 1, total)) / \(total) 页" : "0 页",
                        onBack: { dismiss() }
                    )
                    Spacer(minLength: 0)
                    OnlineBottomBar(
                        current: current,
                        total: total,
                        chapterLabel: "第 \(chapterIndex + 1) 话",
                        hasPrev: chapterIndex > 0,
                        hasNext: chapterIndex < chapters.count - 1,
                        chaptersAvailable: !chapters.isEmpty,
                        onSeek: { seek(to: $0) },
                        onPrev: { if chapterIndex > 0 { switchChapter(chapterIndex - 1) } },
                        onContents: {
                            hideTask?.cancel()
                            withAnimation(.easeOut(duration: 0.22)) { showChapters = true }
                        },
                        onSettings: {
                            hideTask?.cancel()
                            withAnimation(.easeOut(duration: 0.22)) { showSettings = true }
                        },
                        onNext: { if chapterIndex < chapters.count - 1 { switchChapter(chapterIndex + 1) } }
                    )
                }
                .transition(.opacity)
            }

            if showSettings {
                OnlineSkin.scrim
                    .ignoresSafeArea()
                    .onTapGesture { closePanels() }
                    .transition(.opacity)
            }

            if showSettings {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    OnlineSettingsPanel(
                        prefs: $store.prefs,
                        onClose: { closePanels() }
                    )
                }
                .ignoresSafeArea(edges: .bottom)
                .transition(.move(edge: .bottom))
            }

            if showChapters {
                OnlineSkin.scrim
                    .ignoresSafeArea()
                    .onTapGesture { closePanels() }
                    .transition(.opacity)
            }

            if showChapters {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    OnlineChapterPanel(
                        chapters: chapters,
                        chapterIndex: chapterIndex,
                        onPick: { i in
                            if i != chapterIndex { switchChapter(i) }
                            closePanels()
                        },
                        onClose: { closePanels() }
                    )
                }
                .ignoresSafeArea(edges: .bottom)
                .transition(.move(edge: .bottom))
            }

            // 常驻进度条：贴底细线，随页实时更新，可拖拽跳页；
            // 触控区只有线附近 ±11pt，不挡漫画底部的翻页点击，也不随工具栏隐藏。
            // 工具栏展开时收起——工具栏底部有带章节信息的完整进度行，避免重复
            if total > 0, !showBar {
                OnlineProgressRail(current: current, total: total) { seekTo($0) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }

            if switching {
                Color.black.opacity(0.4).ignoresSafeArea()
                ProgressView().tint(.white)
            }
        }
        .statusBarHidden(!showBar)
        .task(id: "as-\(autoScrolling)-\(chapterIndex)") {
            // 自动滚动节拍器：竖条 / 自由模式，~60fps 匀速下滚；到底自动接下一话
            guard autoScrolling, layout == .webtoon || layout == .free else { return }
            try? await Task.sleep(nanoseconds: 400_000_000)   // 等列表首帧布局
            while !Task.isCancelled && autoScrolling {
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard let sv = AutoScrollProbe.scrollView else { continue }
                let maxY = max(0, sv.contentSize.height - sv.bounds.height
                    + sv.adjustedContentInset.top + sv.adjustedContentInset.bottom)
                let y = sv.contentOffset.y + Double(store.prefs.autoScrollSpeed) * 0.9 + 1.1
                if y >= maxY {
                    sv.setContentOffset(CGPoint(x: 0, y: maxY), animated: false)
                    if chapterIndex < chapters.count - 1 {
                        switchChapter(chapterIndex + 1)   // task 以 chapterIndex 为 id，切换后自动重建续滚
                    } else {
                        autoScrolling = false
                    }
                    return
                }
                sv.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            }
        }
        .onAppear {
            applyScreen()
            scheduleHide()
        }
        .onDisappear {
            hideTask?.cancel()
            UIScreen.main.brightness = savedBrightness
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: store.prefs.brightness) { _ in applyScreen() }
        .onChange(of: store.prefs.autoBrightness) { _ in applyScreen() }
        .onChange(of: store.prefs.keepScreenOn) { _ in applyScreen() }
        .onChange(of: store.prefs.onlineLayout) { newValue in
            // 换阅读器类型时把位置带过去，别又从第 1 页开始
            if newValue == .double { current = (current / 2) * 2 }
        }
        .onChange(of: current) { _ in maybePrefetchNext() }
    }

    // MARK: - 下一话预加载

    /// 读到当前话 70% 就在后台把下一话的图拉进缓存（Aidoku 式智能预载），
    /// 翻章时 RemoteImage 直接命中缓存，白屏等待消失。每章只触发一次，静默失败。
    private func maybePrefetchNext() {
        guard total > 0, current >= Int(Double(total) * 0.7) else { return }
        guard chapterIndex + 1 < chapters.count else { return }
        let nextIdx = chapterIndex + 1
        guard prefetchedChapter != nextIdx else { return }
        prefetchedChapter = nextIdx
        let (nextId, _) = chapters[nextIdx]
        let crop = cropLevel, colorize = colorizeLevel, sr = srMode
        let width = UIScreen.main.bounds.width * 3
        nextPrefetchTask?.cancel()
        nextPrefetchTask = Task {
            let r = await SourceEngine.shared.pages(key: sourceKey, comicId: comicId, epId: nextId)
            guard (r["ok"] as? Bool) == true, let d = r["data"] as? [String: Any] else { return }
            var warm: [(url: String, headers: [String: String], num: Int)] = []
            if (d["lazy"] as? Bool) == true {
                // 惰性源：逐页解真地址（只预热前 5 张，省流量；剩下的翻过去再解也不卡）
                let n = d["count"] as? Int ?? 0
                for i in 0..<min(n, 5) {
                    if Task.isCancelled { return }
                    let p = await SourceEngine.shared.pageImage(
                        key: sourceKey, comicId: comicId, epId: nextId, index: i)
                    if let dd = p["data"] as? [String: Any],
                       let u = dd["url"] as? String, !u.isEmpty {
                        var m: [String: String] = [:]
                        if let h = dd["headers"] as? [String: Any] {
                            for (k, v) in h { if let s = v as? String, !s.isEmpty { m[k] = s } }
                        }
                        let num = (dd["descramble"] as? [String: Any])?["num"] as? Int ?? 0
                        warm.append((u, m, num))
                    }
                }
            } else {
                for u in (d["images"] as? [String] ?? []).prefix(5) {
                    warm.append((u, [:], 0))
                }
            }
            for w in warm {
                if Task.isCancelled { return }
                _ = await RemoteImageLoader.shared.image(
                    w.url, headers: w.headers, num: w.num,
                    maxPixel: width, crop: crop, colorize: colorize, sr: sr
                )
            }
        }
    }

    // MARK: - 五种布局

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .webtoon:
            verticalScroll(zoomable: false)
        case .free:
            verticalScroll(zoomable: true)
        case .slide:
            slideScroll
        case .paged:
            pagedTab
        case .double:
            doubleTab
        }
    }

    private func verticalScroll(zoomable: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: gap) {
                    AutoScrollProbe()
                        .frame(width: 0, height: 0)
                    ForEach(Array(0..<total), id: \.self) { i in
                        let cellView = cell(i, fit: false)
                            .frame(maxWidth: .infinity)
                        if zoomable {
                            ZoomablePage { cellView }
                                .onAppear { current = i }
                        } else {
                            cellView.onAppear { current = i }
                        }
                    }
                }
            }
            // 进度条拖拽跳页：滚到目标页顶部（Lazy 容器对未渲染页用占位高度估算，
            // 落点误差由 onAppear 的 current 修正兜底）
            .onChange(of: scrollJump) { jump in
                guard let jump, let i = jump.split(separator: "|").first.flatMap({ Int($0) }),
                      i >= 0, i < total else { return }
                proxy.scrollTo(i, anchor: .top)
            }
        }
        .ignoresSafeArea()
        .simultaneousGesture(tapGesture)
    }

    private var slideScroll: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: gap) {
                        ForEach(Array(0..<total), id: \.self) { i in
                            cell(i, fit: true)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .onAppear { current = i }
                        }
                    }
                }
                .onChange(of: scrollJump) { jump in
                    guard let jump, let i = jump.split(separator: "|").first.flatMap({ Int($0) }),
                          i >= 0, i < total else { return }
                    proxy.scrollTo(i, anchor: .center)
                }
            }
        }
        .ignoresSafeArea()
        .simultaneousGesture(tapGesture)
    }

    private var pagedTab: some View {
        TabView(selection: pageBinding) {
            ForEach(Array(0..<total), id: \.self) { i in
                cell(i, fit: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
        .simultaneousGesture(tapGesture)
    }

    private var doubleTab: some View {
        TabView(selection: spreadBinding) {
            ForEach(Array(0..<spreads), id: \.self) { s in
                HStack(spacing: 0) {
                    cell(s * 2, fit: true)
                    if s * 2 + 1 < total {
                        cell(s * 2 + 1, fit: true)
                    } else {
                        Color.black
                    }
                }
                .tag(s)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
        .simultaneousGesture(tapGesture)
    }

    /// 右到左：把 TabView 的下标反过来映射，图片顺序自然就从右往左
    private var pageBinding: Binding<Int> {
        Binding(
            get: { store.prefs.rightToLeft ? max(total - 1 - current, 0) : current },
            set: { current = store.prefs.rightToLeft ? max(total - 1 - $0, 0) : $0 }
        )
    }

    private var spreadBinding: Binding<Int> {
        Binding(
            get: {
                let s = current / 2
                return store.prefs.rightToLeft ? max(spreads - 1 - s, 0) : s
            },
            set: { value in
                let s = store.prefs.rightToLeft ? max(spreads - 1 - value, 0) : value
                current = s * 2
            }
        )
    }

    // MARK: - 一页

    @ViewBuilder
    private func cell(_ i: Int, fit: Bool) -> some View {
        if let p = pages[i] {
            OnlinePageImage(
                url: p.url,
                index: i,
                headers: p.headers,
                descramble: p.num,
                fit: fit,
                crop: cropLevel,
                colorize: colorizeLevel,
                sr: srMode
            )
            .task(id: p.url) { prefetch(i) }
        } else if let f = fails[i] {
            failCell(i, f, fit: fit)
        } else {
            ZStack {
                Color.black
                ProgressView().tint(.white.opacity(0.4))
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: fit ? .infinity : nil)
            .aspectRatio(fit ? nil : 0.72, contentMode: .fit)
            .task(id: "fetch-\(i)") { await ensure(i) }
        }
    }

    private func failCell(_ i: Int, _ message: String, fit: Bool) -> some View {
        VStack(spacing: 9) {
            Text("第 \(i + 1) 页没取到")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.72))
            Text(message)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.45))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Button {
                fails.removeValue(forKey: i)
                Task { await ensure(i) }
            } label: {
                Text("点这里重试")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(OnlineSkin.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .frame(maxHeight: fit ? .infinity : nil)
        .frame(height: fit ? nil : 260)
    }

    // MARK: - 栏体

    private var tapGesture: some Gesture {
        SpatialTapGesture().onEnded { _ in
            guard !showSettings, !showChapters else { return }
            withAnimation(.easeInOut(duration: 0.16)) { showBar.toggle() }
            scheduleHide()
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard showBar else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if Task.isCancelled { return }
            await MainActor.run {
                guard !showSettings, !showChapters else { return }
                withAnimation(.easeInOut(duration: 0.2)) { showBar = false }
            }
        }
    }

    private func closePanels() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showSettings = false
            showChapters = false
            showBar = true
        }
        scheduleHide()
    }

    private func seek(to target: Int) {
        current = min(max(target, 0), max(total - 1, 0))
        // 拖工具栏进度条时重置自动隐藏计时，别拖到一半栏先没了
        hideTask?.cancel()
        scheduleHide()
    }

    /// 进度条跳页：翻页类布局直接改 current（TabView selection 绑定自动翻过去）；
    /// 滚动类布局（条漫/自由/横滑）经 scrollJump 触发 ScrollViewReader 滚动。
    private func seekTo(_ target: Int) {
        let t = min(max(target, 0), max(total - 1, 0))
        if layout == .double {
            current = (t / 2) * 2     // 对齐左页
        } else if layout == .paged {
            current = t
        } else {
            current = t
            scrollTick += 1
            scrollJump = "\(t)|\(scrollTick)"
        }
    }

    // MARK: - 亮度 / 常亮

    private func applyScreen() {
        UIApplication.shared.isIdleTimerDisabled = store.prefs.keepScreenOn
        if store.prefs.autoBrightness {
            UIScreen.main.brightness = savedBrightness
        } else {
            UIScreen.main.brightness = min(max(CGFloat(store.prefs.brightness / 100), 0.02), 1)
        }
    }

    // MARK: - 换话

    private func switchChapter(_ index: Int) {
        guard index >= 0, index < chapters.count, index != chapterIndex else { return }
        let item = chapters[index]
        chapterIndex = index
        epId = item.0
        epTitle = item.1
        pages = [:]
        fails = [:]
        loading = []
        current = 0
        showSettings = false
        showChapters = false
        showBar = true
        scheduleHide()

        guard !sourceKey.isEmpty, !comicId.isEmpty else { return }
        switching = true
        Task {
            let r = await SourceEngine.shared.pages(key: sourceKey, comicId: comicId, epId: item.0)
            await MainActor.run {
                switching = false
                guard (r["ok"] as? Bool) == true, let d = r["data"] as? [String: Any] else {
                    fails[0] = r["error"] as? String ?? "这一话打不开"
                    pageCount = 0
                    return
                }
                if (d["lazy"] as? Bool) == true {
                    isLazy = true
                    pageCount = d["count"] as? Int ?? 0
                } else {
                    isLazy = false
                    let urls = d["images"] as? [String] ?? []
                    var seed: [Int: PageRef] = [:]
                    for (i, u) in urls.enumerated() where !u.isEmpty { seed[i] = PageRef(url: u) }
                    pages = seed
                    pageCount = urls.count
                }
            }
        }
    }

    // MARK: - 惰性取图

    @MainActor
    private func ensure(_ i: Int) async {
        guard i >= 0, i < pageCount else { return }
        guard pages[i] == nil, fails[i] == nil, !loading.contains(i) else { return }
        guard isLazy, !epId.isEmpty else { return }
        loading.insert(i)
        let r = await SourceEngine.shared.pageImage(
            key: sourceKey,
            comicId: comicId,
            epId: epId,
            index: i
        )
        loading.remove(i)
        if (r["ok"] as? Bool) == true,
           let d = r["data"] as? [String: Any],
           let u = d["url"] as? String,
           !u.isEmpty {
            var p = PageRef(url: u)
            if let h = d["headers"] as? [String: Any] {
                var m: [String: String] = [:]
                for (k, v) in h { if let s = v as? String, !s.isEmpty { m[k] = s } }
                p.headers = m
            }
            if let ds = d["descramble"] as? [String: Any], let n = ds["num"] as? Int {
                p.num = n
            }
            pages[i] = p
        } else {
            fails[i] = r["error"] as? String ?? "取图失败"
        }
    }

    /// 后面两页顺手解出来，并且把图先下好 —— 往下划的时候直接命中缓存
    private func prefetch(_ i: Int) {
        guard isLazy else { return }
        for k in 1...2 {
            let next = i + k
            guard next < total, pages[next] == nil, fails[next] == nil, !loading.contains(next) else {
                continue
            }
            Task { @MainActor in
                await ensure(next)
                guard let p = pages[next] else { return }
                    let width = UIScreen.main.bounds.width * 3
                    _ = await RemoteImageLoader.shared.image(
                        p.url, headers: p.headers, num: p.num, maxPixel: width, crop: cropLevel,
                        colorize: colorizeLevel, sr: srMode
                    )
            }
        }
    }
}

/// 「自由放大」：整页双指缩放 1–4 倍，竖向滚动照常（用 simultaneousGesture，不抢滚动）。
private struct ZoomablePage<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        content()
            .scaleEffect(scale)
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = min(max(lastScale * value, 1), 4)
                    }
                    .onEnded { _ in
                        lastScale = scale
                        if scale <= 1.01 {
                            scale = 1
                            lastScale = 1
                        }
                    }
            )
    }
}

/// 源收藏列表（nhentai / 绅士漫画这类带 favorites 的源，需登录）：分页网格 + 手动翻页
struct FavoritesView: View {
    let key: String
    let fallbackName: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c

    @State private var rows: [ComicRow] = []
    @State private var page = 1
    @State private var maxPage = 1
    @State private var busy = true
    @State private var more = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(title: "我的收藏 · \(fallbackName)", subtitle: nil, onBack: { dismiss() })
            HLine()
            if busy && rows.isEmpty {
                LoadingBox(height: 220)
            } else if rows.isEmpty {
                VStack(spacing: 10) {
                    EmptyHint(
                        title: (message?.contains("登录")) == true ? "还没登录" : "收藏是空的",
                        message: message ?? "登录后就能看到你在站点上收藏的本子",
                        glyph: .bookmark
                    )
                    MiniButton(text: "重新加载", accent: true) { Task { await load(1) } }
                }
                .padding(.bottom, 40)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                        ],
                        spacing: 14
                    ) {
                        ForEach(rows) { r in
                            NavigationLink {
                                DetailView(work: Work(
                                    norm: key + "|" + r.comicId,
                                    title: r.title,
                                    cover: r.cover,
                                    entries: [WorkEntry(
                                        sourceKey: key, sourceName: fallbackName,
                                        comicId: r.comicId, title: r.title, cover: r.cover
                                    )]
                                ))
                            } label: {
                                ComicCell(title: r.title, cover: r.cover, sub: r.sub, seed: r.title.hashValue)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)

                    if let message {
                        Text(message)
                            .font(.system(size: 10.5))
                            .foregroundColor(c.bad)
                            .padding(.top, 8)
                    }
                    if page < maxPage {
                        MiniButton(text: more ? "加载中…" : "加载更多（\(page)/\(maxPage) 页）", enabled: !more) {
                            Task { await load(page + 1) }
                        }
                        .padding(.top, 6)
                    } else {
                        Text("没有更多了")
                            .font(.system(size: 10.5))
                            .foregroundColor(c.fg3)
                            .padding(.top, 8)
                    }
                }
                .refreshable {
                    // 下拉刷新：重拉第一页，回到站点最新收藏
                    await load(1)
                }
            }
        }
        .background(c.bg.ignoresSafeArea())
        .task { await load(1) }
    }

    private func load(_ pageNo: Int) async {
        if pageNo > 1 && more { return }
        await MainActor.run {
            if pageNo == 1 { busy = true } else { more = true }
            message = nil
        }
        let r = await SourceEngine.shared.favorites(key: key, page: pageNo)
        let ok = (r["ok"] as? Bool) == true
        let d = r["data"] as? [String: Any]
        let list = ok ? parseSearchComics(d ?? [:], sourceKey: key, sourceName: fallbackName) : []
        await MainActor.run {
            busy = false
            more = false
            if ok {
                rows = pageNo == 1 ? list : rows + list
                page = pageNo
                maxPage = max(1, d?["maxPage"] as? Int ?? 1)
            } else {
                message = r["error"] as? String ?? "加载失败"
            }
        }
    }
}

/// 自动滚动探针：藏一个零尺寸视图进滚动容器，向上层找到 UIScrollView，
/// 节拍器据此直接 setContentOffset 匀速滚动（ScrollViewReader 没有逐像素滚动 API）。
struct AutoScrollProbe: UIViewRepresentable {
    static weak var scrollView: UIScrollView?

    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: .zero)
        DispatchQueue.main.async { Self.locate(from: v) }
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if AutoScrollProbe.scrollView == nil {
            DispatchQueue.main.async { Self.locate(from: uiView) }
        }
    }

    static func locate(from v: UIView) {
        var cur: UIView? = v
        while let node = cur {
            if let sv = node as? UIScrollView {
                scrollView = sv
                return
            }
            cur = node.superview
        }
    }
}

// MARK: - 选章节下载（详情页「选章节」按钮弹出的多选列表）

struct ChapterPickerSheet: View {
    let chapters: [(id: String, title: String)]   // 完整章节列表（顺序即详情页展示顺序）
    let owned: Set<String>                        // 已在下载任务里的章节 id（灰掉不可选）
    let onConfirm: ([Int]) -> Void                // 回传完整列表里的下标

    @Environment(\.appColors) private var c
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int> = []

    private var pickable: [Int] {
        chapters.indices.filter { !owned.contains(chapters[$0].id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SubHeader(
                title: "选择章节",
                subtitle: "已选 \(selected.count) / \(pickable.count) 章",
                onBack: { dismiss() }
            )
            .padding(.horizontal, 16)
            .padding(.top, 10)

            // 工具行：全选 / 清除 + 已有章节提示
            HStack(spacing: 10) {
                MiniButton(text: "全选", enabled: !pickable.isEmpty) {
                    selected = Set(pickable)
                }
                MiniButton(text: "清除", enabled: !selected.isEmpty) {
                    selected.removeAll()
                }
                Spacer(minLength: 0)
                if !owned.isEmpty {
                    Text("灰色的已在下载任务里")
                        .font(.system(size: 10))
                        .foregroundColor(c.fg3)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(chapters.indices, id: \.self) { idx in
                        let isOwned = owned.contains(chapters[idx].id)
                        Button {
                            guard !isOwned else { return }
                            if selected.contains(idx) {
                                selected.remove(idx)
                            } else {
                                selected.insert(idx)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Text(chapters[idx].title)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(isOwned ? c.fg3 : (selected.contains(idx) ? c.accent : c.fg))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if isOwned {
                                    Text("已有")
                                        .font(.system(size: 10))
                                        .foregroundColor(c.fg3)
                                } else if selected.contains(idx) {
                                    GlyphView(glyph: .check, tint: c.accent, size: 14, strokeWidth: 2.2)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(c.border.opacity(0.6)).frame(height: 0.7)
                                .padding(.horizontal, 18)
                        }
                    }
                }
            }

            // 底部确认按钮
            Button {
                onConfirm(selected.sorted())
            } label: {
                Text(selected.isEmpty ? "先勾选要下载的章节" : "下载所选 \(selected.count) 章")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(selected.isEmpty ? c.fg3 : c.accentInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(selected.isEmpty ? c.card : c.accent)
                    )
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty)
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
        .background(c.bg)
    }
}
