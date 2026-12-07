import SwiftUI

// MARK: - 源仓库（我的 → 源管理 → 源仓库）
// 照 Aidoku / PicaComic 的源导入交互：粘贴仓库链接 → 列出源 → 点「获取」安装。
// 页面核心就是导入：空态大按钮 + 底部常驻导入按钮 + 常用仓库一键填充。

struct SourceRepoView: View {
    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.appColors) private var ac
    @StateObject private var store = SourceRepoStore.shared
    @State private var showImportSheet = false
    @State private var importURLText = ""
    @State private var importing = false
    @State private var toast: String?
    @State private var installing: Set<String> = []
    @State private var expandedRepo: String?
    /// 语言筛选（全部 / 简体 / 繁體 / English / 多语言）—— Aidoku 索引 languages 字段
    @State private var langFilter = "全部"
    /// 成人内容源显示开关（默认关；对标 Yomu/Mihon 的 allowNsfwSources）
    @AppStorage("repo.showAdult") private var showAdult = false

    /// 语言 chips：Aidoku 的 zh=简体、zh-Hant=繁体、en=英语、multi=多语言
    private let langChips = ["全部", "简体", "繁體", "English", "多语言"]

    private func langMatch(_ langs: [String]) -> Bool {
        switch langFilter {
        case "简体": return langs.contains { $0.hasPrefix("zh") && !$0.contains("Hant") }
        case "繁體": return langs.contains { $0.contains("Hant") }
        case "English": return langs.contains { $0.hasPrefix("en") }
        case "多语言": return langs.contains("multi")
        default: return true
        }
    }

    /// 仓库源列表的过滤（语言 + 分级）
    private func filteredEntries(_ entries: [RepoSourceEntry]) -> [RepoSourceEntry] {
        entries.filter { e in
            if !showAdult && e.contentRating >= 2 { return false }
            return langMatch(e.languages)
        }
    }

    var body: some View {
        ZStack {
            ac.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                SubHeader(title: "源仓库", subtitle: "粘贴仓库链接 · 导入外部漫画源", onBack: { presentationMode.wrappedValue.dismiss() })
                    .environment(\.appColors, ac)
                if store.repos.isEmpty {
                    emptyState
                } else {
                    repoList
                }
            }
            importButtonBar
        }
        .onAppear {
            store.loadInstalled()
        }
        .sheet(isPresented: $showImportSheet) {
            importSheet
                .environment(\.appColors, ac)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Capsule().fill(Color.black.opacity(0.85)))
                    .padding(.bottom, 90)
                    .transition(.opacity)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                            withAnimation { self.toast = nil }
                        }
                    }
            }
        }
    }

    // MARK: 空态（还没有导入过仓库）

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 42, weight: .light))
                .foregroundColor(ac.accent.opacity(0.75))
            Text("导入源仓库")
                .font(.system(size: 17, weight: .heavy))
                .foregroundColor(ac.fg)
            Text("把漫画源仓库的链接粘贴进来，就能浏览并安装其中的源。")
                .font(.system(size: 11.5))
                .foregroundColor(ac.fg3)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
            Button {
                openImport()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                    Text("导入仓库链接")
                        .font(.system(size: 14, weight: .bold))
                }
                .foregroundColor(ac.accentInk)
                .frame(width: 210, height: 48)
                .background(RoundedRectangle(cornerRadius: 14).fill(ac.accent))
            }
            .buttonStyle(.plain)
            quickRepos
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 40)
    }

    /// 常用仓库快捷行（点击直接填入并导入；只是省去复制粘贴，不是预置）
    private var quickRepos: some View {
        VStack(spacing: 8) {
            ForEach(SourceRepoStore.popularRepos, id: \.url) { pr in
                Button {
                    importURLText = pr.url
                    Task { await importRepo(pr.url) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "link.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(ac.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pr.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(ac.fg)
                            Text(pr.url)
                                .font(.system(size: 8.5))
                                .foregroundColor(ac.fg3)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(ac.accent)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 12).fill(ac.chip))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(ac.border, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 28)
    }

    // MARK: 底部常驻导入按钮

    private var importButtonBar: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Button {
                openImport()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                    Text("导入仓库链接")
                        .font(.system(size: 13.5, weight: .bold))
                }
                .foregroundColor(ac.accentInk)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 14).fill(ac.accent))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
            .padding(.top, 10)
            .background(
                LinearGradient(colors: [ac.bg.opacity(0), ac.bg.opacity(0.92)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
            )
        }
        .allowsHitTesting(!importing)
    }

    // MARK: 导入 sheet（粘贴链接 / 选常用仓库）

    private var importSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("导入源仓库")
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundColor(ac.fg)
                Spacer()
                Button {
                    showImportSheet = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(ac.fg3)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            TextField("https://…/index.min.json（仓库索引链接）", text: $importURLText)
                .font(.system(size: 13))
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(ac.chip))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(ac.border, lineWidth: 1))
                .padding(.horizontal, 16)
            HStack(spacing: 8) {
                Button {
                    if let s = UIPasteboard.general.string {
                        importURLText = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.clipboard")
                        Text("粘贴")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(ac.fg2)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(ac.chip))
                }
                .buttonStyle(.plain)
                Text("以 index.min.json / index.pb / plugins_data.json 结尾的仓库索引")
                    .font(.system(size: 9.5))
                    .foregroundColor(ac.fg3)
                    .lineLimit(2)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            VStack(spacing: 6) {
                Text("常用仓库（点选自动填入）")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(ac.fg3)
                ForEach(SourceRepoStore.popularRepos, id: \.url) { pr in
                    Button {
                        importURLText = pr.url
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: importURLText == pr.url ? "checkmark.circle.fill" : "link")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(importURLText == pr.url ? ac.accent : ac.fg3)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(pr.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(ac.fg)
                                Text(pr.url)
                                    .font(.system(size: 8.5))
                                    .foregroundColor(ac.fg3)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(importURLText == pr.url ? ac.accent.opacity(0.1) : ac.chip))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(importURLText == pr.url ? ac.accent.opacity(0.5) : ac.border, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            Spacer(minLength: 0)
            Button {
                let u = importURLText
                Task { await importRepo(u) }
            } label: {
                HStack(spacing: 6) {
                    if importing { ProgressView().tint(ac.accentInk) }
                    Text(importing ? "正在导入…" : "导入")
                        .font(.system(size: 14, weight: .bold))
                }
                .foregroundColor(ac.accentInk)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 14).fill(importURLText.isEmpty ? ac.chip : ac.accent))
            }
            .buttonStyle(.plain)
            .disabled(importURLText.isEmpty || importing)
            .padding(16)
        }
        .presentationDetents([.large])
    }

    // MARK: 仓库列表（导入后）

    private var repoList: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                filterBar
                ForEach(store.repos) { repo in
                    repoRow(repo)
                    if let idx = store.repos.firstIndex(where: { $0.id == repo.id }), idx < store.repos.count - 1 {
                        Rectangle().fill(ac.border).frame(height: 0.7).padding(.leading, 18)
                    }
                }
                if let repo = store.repos.first(where: { $0.url == expandedRepo }) {
                    repoSources(repo)
                }
            }
            .padding(.bottom, 96)
        }
    }

    // MARK: 过滤条（语言筛选 + 成人内容开关）

    private var filterBar: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(langChips, id: \.self) { l in
                        Button {
                            langFilter = l
                        } label: {
                            Text(l)
                                .font(.system(size: 11.5, weight: langFilter == l ? .bold : .medium))
                                .foregroundColor(langFilter == l ? ac.accentInk : ac.fg2)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Capsule().fill(langFilter == l ? ac.accent : ac.chip))
                                .overlay(Capsule().stroke(langFilter == l ? ac.accent : ac.border, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
            }

            HStack(spacing: 8) {
                Image(systemName: showAdult ? "eye" : "eye.slash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(showAdult ? ac.accent : ac.fg3)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text("显示成人内容源（18+）")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(ac.fg)
                    Text("关闭时源列表自动隐藏分级为成人（adult）的源")
                        .font(.system(size: 9))
                        .foregroundColor(ac.fg3)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: $showAdult)
                    .labelsHidden()
                    .tint(showAdult ? ac.accent : .gray)
                    .scaleEffect(0.78, anchor: .trailing)
                    .frame(width: 44)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(ac.card.opacity(0.4))
        }
    }

    private func repoRow(_ repo: SourceRepo) -> some View {
        let expanded = expandedRepo == repo.url
        let fetching = store.fetchingURLs.contains(repo.url)
        return Button {
            withAnimation(.easeOut(duration: 0.15)) {
                expandedRepo = expanded ? nil : repo.url
            }
        } label: {
            HStack(spacing: 11) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(repo.name.isEmpty ? repo.url : repo.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(ac.fg)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if !repo.format.isEmpty {
                            Text(repo.format.uppercased())
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundColor(ac.accent)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Capsule().fill(ac.accent.opacity(0.12)))
                        }
                        Text(repo.url)
                            .font(.system(size: 9))
                            .foregroundColor(ac.fg3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if fetching {
                    ProgressView().tint(ac.accent).scaleEffect(0.8)
                } else {
                    if let idx = store.cachedIndex(for: repo.url) {
                        Text("\(idx.sources.count) 个源")
                            .font(.system(size: 10))
                            .foregroundColor(ac.fg3)
                    }
                    Button {
                        Task { await store.refreshRepo(repo.url) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(ac.fg3)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    Button {
                        store.removeRepo(repo.url)
                        if expandedRepo == repo.url { expandedRepo = nil }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(ac.fg3)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(ac.fg3)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func repoSources(_ repo: SourceRepo) -> some View {
        let all = store.cachedIndex(for: repo.url)?.sources ?? []
        let entries = filteredEntries(all)
        let hiddenAdult = all.count - entries.filter { langMatch($0.languages) }.count
        return VStack(spacing: 0) {
            if all.isEmpty {
                Text("索引为空，点刷新重试")
                    .font(.system(size: 11))
                    .foregroundColor(ac.fg3)
                    .padding(.vertical, 14)
            }
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                sourceRow(entry, repoURL: repo.url)
                if i < entries.count - 1 {
                    Rectangle().fill(ac.border).frame(height: 0.7).padding(.leading, 18)
                }
            }
            if entries.isEmpty && !all.isEmpty {
                Text("没有符合当前筛选的源")
                    .font(.system(size: 11))
                    .foregroundColor(ac.fg3)
                    .padding(.vertical, 12)
            }
            if !showAdult && hiddenAdult > 0 {
                Text("已隐藏 \(hiddenAdult) 个成人内容源（开启上方开关显示）")
                    .font(.system(size: 9.5))
                    .foregroundColor(ac.fg3.opacity(0.75))
                    .padding(.vertical, 10)
            }
        }
        .background(ac.card.opacity(0.4))
    }

    private func sourceRow(_ entry: RepoSourceEntry, repoURL: String) -> some View {
        let installedAlready = store.installedSource(withKey: entry.id) != nil
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(entry.runnable ? ac.fg : ac.fg3)
                        .lineLimit(1)
                    if entry.contentRating >= 2 {
                        Text("18+")
                            .font(.system(size: 8, weight: .heavy))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0xE0336E)))
                    } else if entry.contentRating == 1 {
                        Text("擦边")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0xE0A033)))
                    }
                }
                HStack(spacing: 5) {
                    ForEach(entry.languages.prefix(3), id: \.self) { l in
                        Text(l)
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundColor(ac.fg3)
                            .padding(.horizontal, 4).padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4).fill(ac.chip))
                    }
                    if let site = entry.baseURL.flatMap({ URL(string: $0)?.host }) {
                        Text(site)
                            .font(.system(size: 9))
                            .foregroundColor(ac.fg3)
                            .lineLimit(1)
                    }
                }
                if let note = entry.note {
                    Text(note)
                        .font(.system(size: 9))
                        .foregroundColor(ac.fg3.opacity(0.8))
                }
            }
            Spacer(minLength: 6)
            if entry.runnable {
                if installing.contains(entry.id) {
                    ProgressView().tint(ac.accent)
                } else if installedAlready {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                        Text("已安装").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(ac.accent)
                    Button {
                        store.removeInstalled(entry.id)
                    } label: {
                        Text("删除")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(ac.fg3)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        installing.insert(entry.id)
                        Task {
                            let err = await store.installAidoku(entry: entry, repoURL: repoURL)
                            installing.remove(entry.id)
                            if let err { toast = err } else { toast = "已安装「\(entry.name)」，去搜索页试试" }
                        }
                    } label: {
                        Text("获取")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(ac.accent)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Capsule().fill(ac.accent.opacity(0.14)))
                            .overlay(Capsule().stroke(ac.accent.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("不可运行")
                    .font(.system(size: 10))
                    .foregroundColor(ac.fg3)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    // MARK: 导入动作

    private func openImport() {
        importURLText = ""
        showImportSheet = true
    }

    private func importRepo(_ url: String) async {
        importing = true
        let ok = await store.addRepo(url)
        importing = false
        if ok {
            showImportSheet = false
            expandedRepo = store.repos.first(where: { $0.url == url.trimmingCharacters(in: .whitespacesAndNewlines) })?.url
            toast = "导入成功，点仓库查看源列表"
        } else {
            toast = store.lastError ?? "导入失败，请检查链接"
        }
    }
}
