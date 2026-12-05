import SwiftUI
import UniformTypeIdentifiers

/// 书库（v8 · Yomu 式重构）：大标题 + 库内搜索 + 分段 chips + 三档网格密度。
/// 四个数据段：全部 / 本地漫画（导入的文件） / 网络收藏（跨源聚合收藏） / 历史（在线记录） / 下载。
/// 原书架的导入 / 删除 / 进度 / 下载队列逻辑全部保留（文件名沿用 ShelfScreen.swift）。
struct LibraryScreen: View {

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UiStore
    @Environment(\.appColors) private var c
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var dm = DownloadManager.shared
    @ObservedObject private var favs = LocalFavorites.shared

    @State private var segment = 0        // 0 全部 / 1 本地漫画 / 2 网络收藏 / 3 历史 / 4 下载
    @State private var searchText = ""
    @State private var historyTarget: OnlineRecord?
    @State private var picker: PickerKind?
    @State private var importing = false
    @State private var importNote = ""
    @State private var openBook: Book?
    @State private var pendingDelete: Book?
    @State private var problem: String?
    @State private var message: String?
    /// 网格密度：2 / 3 / 4 列（对应 Yomu 的捏合三档，实装成按钮档）
    @AppStorage("lib.density") private var density = 3

    private var query: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredBooks: [Book] {
        let base = query.isEmpty ? store.books : store.books.filter { $0.title.lowercased().contains(query) }
        return base.sorted { ($0.lastReadAt ?? $0.addedAt) > ($1.lastReadAt ?? $1.addedAt) }
    }

    private var filteredFavs: [FavItem] {
        query.isEmpty ? favs.items : favs.items.filter { $0.title.lowercased().contains(query) }
    }

    private var filteredHistory: [OnlineRecord] {
        query.isEmpty ? ui.history : ui.history.filter { $0.title.lowercased().contains(query) }
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 10), count: max(2, min(4, density)))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                libraryHeader
                libSearchBar
                segmentChips
                if segment != 4 {
                    countAndDensity
                }

                if importing {
                    importingCard
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                }

                switch segment {
                case 4: downloadList
                case 3: historySection
                case 2: favsSection
                case 1: localSection
                default: allSection
                }
            }
            .padding(.bottom, 26)
        }
        .background(c.bg.ignoresSafeArea())
        .navigationDestination(
            isPresented: Binding(
                get: { historyTarget != nil },
                set: { if !$0 { historyTarget = nil } }
            )
        ) {
            if let rec = historyTarget { DetailView(work: rec.asWork) }
        }
        .task {
            await store.backfillCovers()
            // 文件共享目录里躺着压缩包就顺手收进书库。这条路径不经过选择器，
            // 万一选择器在某些系统版本上还是不灵，用户从「文件」App 拖进来也能用。
            await store.sweepDocumentsFolder()
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            Task { await store.sweepDocumentsFolder() }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let problem {
                    problemBanner(problem)
                } else if let message {
                    Text(message)
                        .font(.system(size: 12.5))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.88))
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .padding(.horizontal, 24)
                }
            }
            .padding(.bottom, 18)
        }
        .fullScreenCover(item: $openBook) { book in
            ReaderView(book: book).environmentObject(store)
        }
        .sheet(item: $picker) { kind in
            DocumentPicker(
                kind: kind,
                onPick: { urls in
                    picker = nil
                    guard !urls.isEmpty else {
                        problem = "没有拿到文件。如果它还在 iCloud 里，请先在「文件」App 里下载到本机再导入。"
                        return
                    }
                    runImport(urls)
                },
                onCancel: { picker = nil }
            )
            .ignoresSafeArea()
        }
        .confirmationDialog(
            "删除这本书？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let book = pendingDelete { store.delete(book) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("会同时删除导入时复制到应用内的文件，手机里的原始文件不受影响。")
        }
    }

    // ══════════════════════ 头部 ══════════════════════

    private var libraryHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("书库")
                        .font(.system(size: 34, weight: .heavy))
                        .foregroundColor(c.fg)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(LinearGradient(
                            colors: [c.accent, Color(hex: 0xFF9E64)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .frame(width: 40, height: 3)
                }
                Spacer(minLength: 8)
                Text(appVersionText())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(c.fg3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(c.card2))
                    .overlay(Capsule().stroke(c.border, lineWidth: 0.8))
            }
            Text(subline)
                .font(.system(size: 11.5))
                .foregroundColor(c.fg3)
        }
        .padding(.horizontal, 18)
        .padding(.top, safeTop() + 10)
        .padding(.bottom, 12)
    }

    private var subline: String {
        let total = store.books.count + favs.items.count
        return total == 0 ? "书库还是空的" : "\(total) 项收藏"
    }

    private var libSearchBar: some View {
        HStack(spacing: 8) {
            GlyphView(glyph: .search, tint: c.fg3, size: 14, strokeWidth: 1.6)
            TextField("搜索书库", text: $searchText)
                .font(.system(size: 13.5))
                .foregroundColor(c.fg)
                .accentColor(c.accent)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    GlyphView(glyph: .more, tint: c.fg3, size: 13, strokeWidth: 1.6)
                        .rotationEffect(.degrees(45))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 40)
        .background(c.card2)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(c.border, lineWidth: 0.8)
        )
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }

    private var segmentChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Chip(text: "全部", selected: segment == 0) { segment = 0 }
                Chip(text: "本地漫画 \(store.books.count)", selected: segment == 1) { segment = 1 }
                Chip(text: "网络收藏 \(favs.items.count)", selected: segment == 2) { segment = 2 }
                Chip(text: "历史 \(ui.history.count)", selected: segment == 3) { segment = 3 }
                Chip(text: "下载", selected: segment == 4) { segment = 4 }
                Chip(text: "＋ 导入", selected: false) {
                    problem = nil
                    picker = .files
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 2)
        }
        .frame(height: 38)
        .padding(.bottom, 4)
    }

    private var countAndDensity: some View {
        HStack {
            Text(countText)
                .font(.system(size: 12))
                .foregroundColor(c.fg3)
            Spacer(minLength: 0)
            densitySwitcher
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var countText: String {
        switch segment {
        case 1: return "本地漫画 \(filteredBooks.count) 本"
        case 2: return "网络收藏 \(filteredFavs.count) 部"
        case 3: return "历史 \(filteredHistory.count) 条"
        default: return "共 \(filteredBooks.count + filteredFavs.count) 项"
        }
    }

    /// 三档密度（对应 Yomu 的捏合缩放；实装成按钮档，2 / 3 / 4 列）
    private var densitySwitcher: some View {
        HStack(spacing: 2) {
            densityBtn("▦", 2)
            densityBtn("◫", 3)
            densityBtn("☰", 4)
        }
        .padding(3)
        .background(c.chip)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func densityBtn(_ glyph: String, _ n: Int) -> some View {
        Button {
            density = n
        } label: {
            Text(glyph)
                .font(.system(size: 12))
                .foregroundColor(density == n ? c.accent : c.fg3)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(density == n ? c.card2 : .clear)
                )
        }
        .buttonStyle(.plain)
    }

    // ══════════════════════ 数据段 ══════════════════════

    /// 全部 = 本地漫画 + 网络收藏 两块上下排
    @ViewBuilder
    private var allSection: some View {
        if filteredBooks.isEmpty && filteredFavs.isEmpty {
            emptyState
        } else {
            if !filteredBooks.isEmpty {
                SectionHeader(title: "本地漫画 · \(filteredBooks.count)", inset: false)
                    .padding(.horizontal, 18)
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 12) {
                    ForEach(filteredBooks) { book in
                        bookCard(book)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, filteredFavs.isEmpty ? 0 : 16)
            }
            if !filteredFavs.isEmpty {
                SectionHeader(title: "网络收藏 · \(filteredFavs.count)", inset: false)
                    .padding(.horizontal, 18)
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 12) {
                    ForEach(filteredFavs) { item in
                        favCard(item)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
            importButtons
                .padding(.horizontal, 18)
                .padding(.top, 2)
        }
    }

    /// 本地漫画：在读 / 未读 两组（书架时代定稿的分组保留）
    @ViewBuilder
    private var localSection: some View {
        let reading = filteredBooks.filter { $0.lastPage > 0 }
        let unread = filteredBooks.filter { $0.lastPage == 0 }
        if filteredBooks.isEmpty {
            emptyState
        } else {
            if !reading.isEmpty {
                SectionHeader(title: "在读 · \(reading.count) 本", inset: false)
                    .padding(.horizontal, 18)
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 12) {
                    ForEach(reading) { book in
                        bookCard(book)
                    }
                }
                .padding(.horizontal, 18)
            }
            if !unread.isEmpty {
                SectionHeader(title: "未读 · \(unread.count) 本", inset: false)
                    .padding(.horizontal, 18)
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 12) {
                    ForEach(unread) { book in
                        bookCard(book)
                    }
                }
                .padding(.horizontal, 18)
            }
            importButtons
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 12)
        }
    }

    @ViewBuilder
    private var favsSection: some View {
        if filteredFavs.isEmpty {
            VStack(spacing: 10) {
                EmptyHint(title: "还没有网络收藏", message: "在线漫画详情页点 ♥ 收藏后出现在这里，跨源聚合、不依赖源站登录。", glyph: .heart)
                importButtons
                    .padding(.horizontal, 30)
            }
            .padding(.top, 30)
        } else {
            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 12) {
                ForEach(filteredFavs) { item in
                    favCard(item)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    @ViewBuilder
    private var historySection: some View {
        if filteredHistory.isEmpty {
            EmptyHint(title: "还没有在线阅读记录", message: "在线漫画读到哪都记在这里，点开直接跳回上次的话。", glyph: .bookmark)
                .padding(.top, 30)
        } else {
            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 12) {
                ForEach(filteredHistory) { rec in
                    historyCard(rec)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    // ══════════════════════ 卡片 ══════════════════════

    private func bookCard(_ book: Book) -> some View {
        let progress = book.pageCount > 0
            ? min(1, Double(book.lastPage) / Double(book.pageCount))
            : 0
        return VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottom) {
                ZStack {
                    coverGradient(seed: book.title.hashValue, dark: c.dark)
                    if let cover = CoverCache.image(at: store.coverURL(for: book)) {
                        Image(uiImage: cover).resizable().scaledToFill()
                    } else {
                        Text(String(book.title.prefix(1)))
                            .font(.system(size: c.dark ? 26 : 34, weight: .bold))
                            .foregroundColor(placeholderInk(c.dark))
                    }
                }
                .aspectRatio(0.72, contentMode: .fit)
                .clipped()

                if progress > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Color.clear
                            Rectangle()
                                .fill(c.accent)
                                .frame(width: geo.size.width * CGFloat(progress), height: 2.5)
                        }
                    }
                    .frame(height: 2.5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(c.border, lineWidth: 0.5)
            )
            .overlay(alignment: .bottomTrailing) {
                Text(CoverPalette.label(for: book))
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(c.fg)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(c.bg.opacity(0.76))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(5)
            }

            Text(book.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(c.fg)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(book.lastPage > 0
                 ? "\(book.pageCount) 页 · 读到 \(book.lastPage + 1)"
                 : "\(book.pageCount) 页")
                .font(.system(size: 9.5))
                .foregroundColor(c.fg3)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture { openBook = book }
        .onLongPressGesture { pendingDelete = book }
    }

    /// 网络收藏卡：封面 + 标题 + 来源
    private func favCard(_ item: FavItem) -> some View {
        NavigationLink {
            DetailView(work: favWork(item))
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                RemoteCover(url: item.cover, title: item.title, seed: item.comicId.hashValue)
                    .aspectRatio(0.72, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(c.border, lineWidth: 0.5)
                    )
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(c.fg)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(item.sourceName)
                    .font(.system(size: 9.5))
                    .foregroundColor(c.fg3)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    /// 历史卡：封面 + 标题 + 来源 · 章节
    private func historyCard(_ rec: OnlineRecord) -> some View {
        Button {
            historyTarget = rec
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                RemoteCover(url: rec.cover, title: rec.title, seed: rec.comicId.hashValue)
                    .aspectRatio(0.72, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(c.border, lineWidth: 0.5)
                    )
                Text(rec.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(c.fg)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(rec.sourceName) · \(rec.epTitle.isEmpty ? "已读" : rec.epTitle)")
                    .font(.system(size: 9.5))
                    .foregroundColor(c.fg3)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private func favWork(_ f: FavItem) -> Work {
        let entry = WorkEntry(
            sourceKey: f.sourceKey,
            sourceName: f.sourceName,
            comicId: f.comicId,
            title: f.title,
            cover: f.cover
        )
        return Work(norm: normalizeTitle(f.title), title: f.title, cover: f.cover, entries: [entry])
    }

    // ══════════════════════ 导入 / 下载（原书架逻辑） ══════════════════════

    private var importButtons: some View {
        HStack(spacing: 8) {
            MiniButton(text: "导入漫画", accent: true) {
                problem = nil
                picker = .files
            }
            MiniButton(text: "导入文件夹") {
                problem = nil
                picker = .folder
            }
            Spacer(minLength: 0)
        }
    }

    private var importingCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(importNote.isEmpty ? "正在导入，请稍候…" : importNote)
                .font(.system(size: 11.5))
                .foregroundColor(c.fg2)
                .lineLimit(2)
            ProgressView().progressViewStyle(.linear).tint(c.accent)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.card2)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// 常驻的错误条。必须手动关掉，不能自动消失 —— 3.6 秒的 toast 在被选择器
    /// 盖住时等于没有，用户只会看到「点了没反应」。
    private func problemBanner(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                GlyphView(glyph: .spark, tint: c.bad, size: 13, strokeWidth: 1.8)
                Text("导入未完成")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(c.fg)
                Spacer(minLength: 6)
                Button {
                    withAnimation { problem = nil }
                } label: {
                    GlyphView(glyph: .more, tint: c.fg3, size: 12, strokeWidth: 1.8)
                        .rotationEffect(.degrees(45))
                        .padding(6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(text)
                .font(.system(size: 11.5))
                .foregroundColor(c.fg2)
                .fixedSize(horizontal: false, vertical: true)
            Text("原文件还在原处，没有被动过。")
                .font(.system(size: 10))
                .foregroundColor(c.fg3)
        }
        .padding(13)
        .background(c.card2)
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(c.bad.opacity(0.4), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .padding(.horizontal, 18)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            GlyphView(glyph: .shelf, tint: c.fg3, size: 38, strokeWidth: 1.3)
            Text("书库还是空的")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(c.fg)
            Text("支持 ZIP / CBZ / RAR / CBR / 7Z / CB7 / TAR / PDF，\n也可以直接导入一个装满图片的文件夹。")
                .font(.system(size: 11.5))
                .foregroundColor(c.fg3)
                .multilineTextAlignment(.center)
            VStack(spacing: 3) {
                Text("导入没反应的话")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(c.fg2)
                Text("打开「文件」App → 我的 iPhone → 画质漫画，\n把压缩包放进去，回到这里会自动收进书库。")
                    .font(.system(size: 10.5))
                    .foregroundColor(c.fg3)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 4)
            importButtons
                .padding(.horizontal, 12)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 44)
        .padding(.bottom, 40)
    }

    // MARK: - 下载段（在线书离线队列）

    private func downloadedBook(_ task: DownloadManager.DownloadTask) -> Book? {
        store.books.first { $0.type == .folder && $0.relativePath == DownloadManager.relativePath(task.id) }
    }

    private func dlStatusText(_ t: DownloadManager.DownloadTask) -> String {
        let ch = t.chapters.first { $0.status == 1 }
        let tail = ch.map { " · \($0.title)" } ?? ""
        switch t.status {
        case 0: return "排队中 · \(t.doneChapters)/\(t.chapters.count) 话\(tail)"
        case 1: return "下载中 \(Int(t.progress * 100))% · \(t.donePages)/\(t.totalPages) 页\(tail)"
        case 2: return "已暂停 · \(t.doneChapters)/\(t.chapters.count) 话"
        case 3: return "已下载 · \(t.chapters.count) 话 · \(t.totalPages) 页"
        default: return "部分章节失败 · 点击继续可重试"
        }
    }

    @ViewBuilder
    private var downloadList: some View {
        if dm.tasks.isEmpty {
            EmptyHint(title: "没有下载任务", message: "在线漫画详情页里点「下载」，整话离线后在这里看。", glyph: .down)
                .padding(.top, 30)
        } else {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(dm.tasks) { task in
                    let book = downloadedBook(task)
                    Button {
                        if let book { openBook = book }
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(coverGradient(seed: task.title.hashValue, dark: c.dark))
                                if let book, let cover = CoverCache.image(at: store.coverURL(for: book)) {
                                    Image(uiImage: cover).resizable().scaledToFill()
                                } else {
                                    RemoteCover(url: task.cover, title: task.title, seed: task.comicId.hashValue)
                                }
                            }
                            .frame(width: 52, height: 70)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(c.border, lineWidth: 0.5)
                            )

                            VStack(alignment: .leading, spacing: 4) {
                                Text(task.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(c.fg)
                                    .lineLimit(1)
                                Text("\(task.sourceName) · \(dlStatusText(task))")
                                    .font(.system(size: 10))
                                    .foregroundColor(c.fg3)
                                    .lineLimit(1)
                                if task.status == 0 || task.status == 1 || task.status == 2 {
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Rectangle().fill(c.border)
                                            Rectangle()
                                                .fill(c.accent)
                                                .frame(width: geo.size.width * CGFloat(max(0.02, task.progress)))
                                        }
                                    }
                                    .frame(height: 3)
                                    .clipShape(Capsule())
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            if book != nil {
                                Text("阅读")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(c.accent)
                            }
                            Button {
                                dm.toggle(task.id)
                            } label: {
                                Text(task.status == 1 || task.status == 0 ? "暂停" : (task.status == 2 || task.status == 4 ? "继续" : ""))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(c.fg2)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(c.card)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(c.border, lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .disabled(task.status == 3)
                            Button {
                                dm.remove(task.id)
                            } label: {
                                Text("删除")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(c.fg3)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(c.card)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(c.border, lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(c.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(c.border, lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
        }
    }

    private func runImport(_ urls: [URL]) {
        problem = nil
        importing = true
        importNote = urls.count == 1
            ? "正在导入「\(urls[0].lastPathComponent)」…"
            : "正在导入 \(urls.count) 个文件…"
        Task { @MainActor in
            let outcome = await store.importAny(urls)
            importing = false
            importNote = ""
            if !outcome.problems.isEmpty {
                problem = outcome.problems.prefix(3).joined(separator: "\n")
            }
            if outcome.added > 0 {
                showMessage(outcome.problems.isEmpty
                    ? "已导入 \(outcome.added) 本"
                    : "已导入 \(outcome.added) 本，其余见下方提示")
            }
        }
    }

    private func showMessage(_ text: String) {
        withAnimation { message = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation { message = nil }
        }
    }
}
