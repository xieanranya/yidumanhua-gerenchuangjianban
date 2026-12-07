import SwiftUI

/// 首页（v9 · 对齐设计原型）：大标题 + 搜索胶囊 + 继续阅读卡 + 热门推荐网格。
/// 搜索进发现页（聚合搜索）；分类浏览在发现 Tab；杂志海报与发现入口卡已按原型移除。
struct HomeScreen: View {

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UiStore
    @Environment(\.appColors) private var c
    @ObservedObject private var hub = SourceHub.shared

    // 今日热门（三个源并发拉，合并后取前 12 本横排）
    @State private var hot: [Work] = []
    @State private var hotFrom = 0
    @State private var hotBusy = true

    @State private var appeared = false
    @State private var posterDetail: Work?
    @State private var showDiscover = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // ── Hero 横幅（v2）：渐变粉底 + 时段问候 + 日期 + 源状态 ──
                heroBanner
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 16)

                // ── 搜索胶囊：点开发现页（聚合搜索在那里）──
                Button {
                    showDiscover = true
                } label: {
                    HStack(spacing: 8) {
                        GlyphView(glyph: .search, tint: c.fg3, size: 14, strokeWidth: 1.9)
                        Text("搜作品 / 作者 / 标签")
                            .font(.system(size: 12.5))
                            .foregroundColor(c.fg3)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.chip)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(c.border, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
                .padding(.bottom, 18)

                // ── 继续阅读卡：最近一条记录（封面 + 读到哪 + 粉色「继续」）──
                if let rec = ui.history.first {
                    SectionHeader(title: "继续阅读", inset: false)
                        .padding(.horizontal, 18)
                    Button {
                        posterDetail = rec.asWork
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                coverGradient(seed: rec.comicId.hashValue, dark: c.dark)
                                if !rec.cover.isEmpty {
                                    RemoteImage(url: rec.cover, contentMode: .fill, maxPixel: 200)
                                }
                            }
                            .frame(width: 44, height: 58)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(rec.title.isEmpty ? "未命名" : rec.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(c.fg)
                                    .lineLimit(1)
                                Text("\(rec.sourceName) · 读到 \(rec.epTitle)")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(c.fg3)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Text("继续")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(c.accent)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.card)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(c.border, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                }

                // ── 热门推荐：2 列大卡（叠字标题 + 源徽章，v2）──
                SectionHeader(
                    title: "热门推荐",
                    more: hotBusy ? nil : (hotFrom > 0 ? "已连上 \(hotFrom) 个源" : nil),
                    inset: false
                )
                .padding(.horizontal, 18)

                if hotBusy {
                    LoadingBox(height: 300)
                } else if hot.isEmpty {
                    Text("这些源这次都没给出内容，回头再刷一次试试。")
                        .font(.system(size: 11.5))
                        .foregroundColor(c.fg3)
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 12),
                            GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 12),
                        ],
                        alignment: .leading,
                        spacing: 16
                    ) {
                        ForEach(Array(hot.prefix(6))) { work in
                            NavigationLink {
                                DetailView(work: work)
                            } label: {
                                bigCard(work)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 26)
                }
            }
            // 入场：整页轻微上移淡入（低帧率设备也流畅）
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 14)
            .onAppear {
                withAnimation(.easeOut(duration: 0.35)) { appeared = true }
            }
        }
        .background(c.bg.ignoresSafeArea())
        // 海报封面/按钮 → 详情（多源聚合，里面再继续阅读）
        .navigationDestination(
            isPresented: Binding(
                get: { posterDetail != nil },
                set: { if !$0 { posterDetail = nil } }
            )
        ) {
            if let w = posterDetail { DetailView(work: w) }
        }
        .navigationDestination(isPresented: $showDiscover) {
            DiscoverScreen()
        }
        .task { await loadHot() }
        // 每日 WebDAV 自动备份：每天首次打开自动上传一次（已配置且开关开着才做，静默失败）
        .task {
            await WebDavSync.maybeAutoBackup(history: ui.history)
        }
    }

    // ══════════════════════ v2 组件 ══════════════════════

    /// Hero 横幅：渐变粉底 + 时段问候 + 日期 + 源状态（替代品牌头标题）
    private var heroBanner: some View {
        let hour = Calendar.current.component(.hour, from: Date())
        let greeting = hour < 5 ? "夜深了" : (hour < 11 ? "早上好" : (hour < 18 ? "下午好" : "晚上好"))
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 EEEE"
        let dateStr = df.string(from: Date())
        let srcLine = hub.enabledRows.isEmpty
            ? "正在准备源…"
            : "\(hub.enabledRows.count) 个源在用 · 今天也想接着看"
        return ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(
                    colors: [c.accent, c.accent.opacity(0.72)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
            Circle().fill(Color.white.opacity(0.15)).frame(width: 110).offset(x: 36, y: -38)
            Circle().fill(Color.white.opacity(0.1)).frame(width: 56).offset(x: -18, y: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(greeting)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundColor(.white)
                Text("\(dateStr) · \(srcLine)")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.88))
                    .lineLimit(1)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// v2 热门大卡：高封面 + 底部渐变压字标题 + 左上源徽章（替代 3 列小格）
    private func bigCard(_ work: Work) -> some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                coverGradient(seed: work.norm.hashValue, dark: c.dark)
                if !work.cover.isEmpty {
                    RemoteImage(url: work.cover, contentMode: .fill, maxPixel: 700)
                }
            }
            .frame(height: 205)
            .clipped()

            LinearGradient(
                colors: [.clear, .black.opacity(0.68)],
                startPoint: .center, endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 3) {
                Text(work.title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(work.sourceCount > 1 ? work.sourceNames : work.primary.sourceName)
                    .font(.system(size: 9.5))
                    .foregroundColor(.white.opacity(0.78))
                    .lineLimit(1)
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topLeading) {
            Text(work.sourceCount > 1 ? "\(work.sourceCount) 个源" : work.primary.sourceName)
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color.black.opacity(0.5)))
                .padding(8)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(c.border, lineWidth: 1)
        )
    }

    // ══════════════════════ 数据 ══════════════════════

    private func loadHot() async {
        await hub.load()
        let targets = Array(hub.enabledRows.prefix(3))
        if targets.isEmpty {
            hotBusy = false
            return
        }
        let sig = "home|" + targets.map { $0.key }.joined(separator: ",")
        if let cached = ExploreCache.get(sig) {
            await MainActor.run {
                hot = Array(cached.works.prefix(12))
                hotFrom = cached.ok
                hotBusy = false
            }
            return
        }
        var all: [ComicRow] = []
        var hit = 0
        var done = 0
        await withTaskGroup(of: [ComicRow]?.self) { group in
            for s in targets {
                group.addTask {
                    guard let r = await exploreWithTimeout(key: s.key, seconds: 12),
                          (r["ok"] as? Bool) == true,
                          let d = r["data"] as? [String: Any] else { return nil }
                    let comics = ExploreSection.parse(d, sourceKey: s.key, sourceName: s.name)
                        .flatMap { $0.comics }
                    return comics.isEmpty ? nil : comics
                }
            }
            for await result in group {
                done += 1
                if let list = result {
                    hit += 1
                    all.append(contentsOf: list)
                    let snap = Array(groupWorks(all, sort: false).prefix(12))
                    let h = hit
                    await MainActor.run {
                        hot = snap
                        hotFrom = h
                        if hotBusy { hotBusy = false }
                    }
                }
                if done == targets.count {
                    let finalWorks = groupWorks(all)
                    let h = hit
                    let miss = targets.count - hit
                    await MainActor.run {
                        hot = Array(finalWorks.prefix(12))
                        hotFrom = h
                        hotBusy = false
                        ExploreCache.put(sig, finalWorks, h, miss)
                    }
                }
            }
        }
    }
}
