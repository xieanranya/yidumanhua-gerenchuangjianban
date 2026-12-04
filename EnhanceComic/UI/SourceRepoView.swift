import SwiftUI

// MARK: - 源仓库（我的 → 源管理 → 源仓库）
// v2 语言：纯黑/纯白底 + 粉强调 + 发丝线行 + Get 胶囊按钮。
// 不预置仓库，全部由用户手动添加 URL 导入。

struct SourceRepoView: View {
    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.appColors) private var ac
    @StateObject private var store = SourceRepoStore.shared
    @State private var showAddRepo = false
    @State private var repoURLText = ""
    @State private var adding = false
    @State private var toast: String?
    @State private var installing: Set<String> = []

    var body: some View {
        ZStack {
            ac.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                SubHeader(title: "源仓库", showBack: true, onBack: { presentationMode.wrappedValue.dismiss() })
                    .environment(\.appColors, ac)
                if store.repos.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Text("还没有源仓库")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(ac.fg)
                        Text("添加一个仓库地址，即可浏览并安装其中的漫画源\n支持 Aidoku（.aix）/ Breeze 插件仓库")
                            .font(.system(size: 11))
                            .foregroundColor(ac.fg3)
                            .multilineTextAlignment(.center)
                            .lineSpacing(3)
                    }
                    Spacer()
                } else {
                    repoList
                }
                addButton
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
        }
        .onAppear {
            store.loadInstalled()
            for r in store.repos where store.cachedIndex(for: r.url) == nil {
                Task { await store.refreshRepo(r.url) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: SourceRepoStore.reposChanged)) { _ in
            objectWillChangeProxy()
        }
        .alert("添加源仓库", isPresented: $showAddRepo) {
            TextField("https://…/index.min.json", text: $repoURLText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("添加") {
                let u = repoURLText
                repoURLText = ""
                adding = true
                Task {
                    let ok = await store.addRepo(u)
                    adding = false
                    if !ok { toast = store.lastError ?? "添加失败" }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("粘贴仓库索引地址（以 index.min.json / index.pb / plugins_data.json 结尾）")
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Capsule().fill(Color.black.opacity(0.82)))
                    .padding(.bottom, 30)
                    .transition(.opacity)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                            withAnimation { self.toast = nil }
                        }
                    }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func objectWillChangeProxy() {
        // Notification 驱动的刷新（store 的 @Published 变化会自动触发，这里兜底）
    }

    private var addButton: some View {
        Button {
            showAddRepo = true
        } label: {
            HStack(spacing: 6) {
                if adding { ProgressView().tint(ac.accent) } else { Image(systemName: "plus.circle.fill") }
                Text(adding ? "正在拉取仓库…" : "添加源仓库")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(ac.accent)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 13).fill(ac.accent.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(ac.accent.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var repoList: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(store.repos) { repo in
                    repoRow(repo)
                    let idx = store.repos.firstIndex(where: { $0.id == repo.id }) ?? 0
                    if idx < store.repos.count - 1 {
                        Rectangle().fill(ac.border).frame(height: 0.7).padding(.leading, 18)
                    }
                }
                if let idx = selectedRepoIndex {
                    repoSources(index: idx)
                }
            }
            .padding(.bottom, 24)
        }
    }

    @State private var selectedRepoIndex: Int?

    private func repoRow(_ repo: SourceRepo) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) {
                selectedRepoIndex = selectedRepoIndex == store.repos.firstIndex(where: { $0.id == repo.id }) ? nil : store.repos.firstIndex(where: { $0.id == repo.id })
            }
        } label: {
            HStack(spacing: 11) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(repo.name.isEmpty ? repo.url : repo.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(ac.fg)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(repo.format.uppercased())
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(ac.accent)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Capsule().fill(ac.accent.opacity(0.12)))
                        Text(repo.url)
                            .font(.system(size: 9))
                            .foregroundColor(ac.fg3)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Button {
                    Task { await store.refreshRepo(repo.url) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(ac.fg3)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                Button {
                    store.removeRepo(repo.url)
                    if selectedRepoIndex != nil { selectedRepoIndex = nil }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(ac.fg3)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                Image(systemName: selectedRepoIndex == store.repos.firstIndex(where: { $0.id == repo.id }) ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(ac.fg3)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func repoSources(index: Int) -> some View {
        let repo = store.repos[index]
        let entries = store.cachedIndex(for: repo.url)?.sources ?? []
        return VStack(spacing: 0) {
            if entries.isEmpty {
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
        }
        .background(ac.card.opacity(0.4))
    }

    private func sourceRow(_ entry: RepoSourceEntry, repoURL: String) -> some View {
        let installedAlready = store.installedSource(withKey: entry.id) != nil
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(entry.runnable ? ac.fg : ac.fg3)
                    .lineLimit(1)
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
                            if let err { toast = err } else { toast = "已安装「\(entry.name)」" }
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
}
