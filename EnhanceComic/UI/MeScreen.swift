import SwiftUI

/// 我的：源管理 / 阅读记录 / 外观 / 本地漫画 / 阅读设置 / 关于。
struct MeScreen: View {

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UiStore
    @Environment(\.appColors) private var c
    @ObservedObject private var hub = SourceHub.shared
    @ObservedObject private var dm = DownloadManager.shared
    @ObservedObject private var colorizeStore = ColorizeModelStore.shared

    @State private var showTheme = false
    /// 面板用枚举驱动，别在同一个 View 上挂两个 .sheet —— 老系统上会互相顶掉
    @State private var sheet: MeSheet?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // ── 品牌卡：暖粉渐变 + 数据胶囊 ──
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(hex: 0xFF5C8A), Color(hex: 0xFF9E64)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                    Circle().fill(Color.white.opacity(0.16)).frame(width: 110).offset(x: 34, y: -38)
                    Circle().fill(Color.white.opacity(0.10)).frame(width: 74).offset(x: -150, y: 62)
                    VStack(alignment: .leading, spacing: 9) {
                        Text("画质漫画")
                            .font(.system(size: 20, weight: .heavy))
                            .foregroundColor(.white)
                        Text("\(hub.rows.filter { $0.logged }.count)/\(hub.rows.count) 源已登录 · 本地 \(store.books.count) 本")
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.9))
                            .lineLimit(1)
                        HStack(spacing: 7) {
                            ForEach(
                                ["\(hub.rows.count) 个源",
                                 "\(hub.rows.filter { $0.logged }.count) 已登录",
                                 "\(store.books.count) 本"],
                                id: \.self
                            ) { text in
                                Text(text)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3.5)
                                    .background(Capsule().fill(Color.white.opacity(0.18)))
                            }
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 18)

                groupCard {
                    NavigationLink {
                        SourceManagerView()
                    } label: {
                        row(
                            glyph: .list,
                            title: "源管理",
                            sub: sourceSummary(hub.rows),
                            tone: .neutral
                        )
                    }
                    .buttonStyle(.plain)
                    divider
                    NavigationLink {
                        HistoryView()
                    } label: {
                        row(
                            glyph: .bookmark,
                            title: "阅读记录",
                            sub: ui.history.isEmpty ? "还没有在线记录" : "\(ui.history.count) 条"
                        )
                    }
                    .buttonStyle(.plain)
                    divider
                    NavigationLink {
                        FavoritesHubView()
                    } label: {
                        row(
                            glyph: .heart,
                            title: "收藏",
                            sub: "站点收藏 · 按源查看"
                        )
                    }
                    .buttonStyle(.plain)
                }

                groupCard {
                    Button {
                        showTheme = true
                    } label: {
                        row(glyph: .theme, title: "外观", sub: ui.theme.label)
                    }
                    .buttonStyle(.plain)
                    divider
                    Button {
                        sheet = .readerPrefs
                    } label: {
                        row(glyph: .layout, title: "阅读设置", sub: readerPrefsSub)
                    }
                    .buttonStyle(.plain)
                    divider
                    NavigationLink {
                        DownloadCenterView()
                    } label: {
                        row(
                            glyph: .down,
                            title: "下载管理",
                            sub: downloadSub
                        )
                    }
                    .buttonStyle(.plain)
                    divider
                    NavigationLink {
                        SyncView()
                    } label: {
                        row(
                            glyph: .cloud,
                            title: "WebDAV 同步",
                            sub: "阅读记录 · 跨设备不丢"
                        )
                    }
                    .buttonStyle(.plain)
                    divider
                    NavigationLink {
                        ColorizeModelView()
                    } label: {
                        row(
                            glyph: .spark,
                            title: "AI 上色模型",
                            sub: colorizeSub
                        )
                    }
                    .buttonStyle(.plain)
                    divider
                    NavigationLink {
                        LocalBooksView()
                    } label: {
                        row(glyph: .shelf, title: "本地漫画", sub: "\(store.books.count) 本")
                    }
                    .buttonStyle(.plain)
                }

                groupCard {
                    Button {
                        sheet = .about
                    } label: {
                        row(glyph: .gear, title: "关于", sub: "画质漫画 \(appVersionText())")
                    }
                    .buttonStyle(.plain)
                }

                Text("纯自用版本，不上传任何数据。源脚本登录凭证只存在本机。")
                    .font(.system(size: 11.5))
                    .foregroundColor(c.fg3)
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 30)
            }
        }
        .background(c.bg.ignoresSafeArea())
        .task {
            colorizeStore.refresh()
            await hub.load()
        }
        .confirmationDialog("外观", isPresented: $showTheme, titleVisibility: .visible) {
            ForEach(ThemeMode.allCases) { mode in
                Button(mode.label) { ui.theme = mode }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("「跟随系统」跟手机的深色模式走；阅读界面里不放这个开关。")
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .readerPrefs:
                ReaderPrefsSheet()
                    .environmentObject(store)
                    .environment(\.appColors, c)
            case .about:
                AboutSheet()
                    .environment(\.appColors, c)
            }
        }
    }

    private enum MeSheet: String, Identifiable {
        case readerPrefs
        case about
        var id: String { rawValue }
    }

    private var readerPrefsSub: String {
        var parts = [store.prefs.readingMode.label]
        if store.prefs.autoCropWhiteBorders { parts.append("裁白边") }
        if store.prefs.blueLight > 0 { parts.append("蓝光 \(store.prefs.blueLight)") }
        return parts.joined(separator: " · ")
    }

    private var downloadSub: String {
        guard !dm.tasks.isEmpty else { return "离线下载 · 导出 CBZ / 图片" }
        let running = dm.tasks.filter { $0.status == 0 || $0.status == 1 }.count
        let done = dm.tasks.filter { $0.status == 3 }.count
        if running > 0 { return "\(running) 个下载中 · \(done) 个已完成" }
        return "\(dm.tasks.count) 个任务 · \(done) 个已完成"
    }

    private var colorizeSub: String {
        let anime = colorizeStore.state(of: .anime)
        let real = colorizeStore.state(of: .realistic)
        if anime == .downloading { return "动漫模型下载中…" }
        if real == .downloading { return "写实模型下载中…" }
        switch (anime == .ready, real == .ready) {
        case (true, true): return "动漫 / 写实模型均已下载"
        case (true, false): return "动漫已下载 · 写实未下载（59MB）"
        case (false, true): return "写实已下载 · 动漫未下载（117MB）"
        default: return "下载一次永久使用 · 动漫 117MB / 写实 59MB"
        }
    }

    private var divider: some View {
        HLine().padding(.leading, 62)
    }

    @ViewBuilder
    private func groupCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(c.card2)
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(c.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
    }

    /// 分组图标的彩色底（Aidoku Settings 式）：按枚举给固定色相
    private func iconTint(_ g: Glyph) -> Color {
        switch g {
        case .list: return Color(red: 0.33, green: 0.42, blue: 0.88)
        case .bookmark: return Color(red: 0.15, green: 0.56, blue: 0.95)
        case .shelf: return Color(red: 0.95, green: 0.55, blue: 0.25)
        case .theme: return Color(red: 0.58, green: 0.40, blue: 0.88)
        case .layout: return Color(red: 0.28, green: 0.62, blue: 0.92)
        case .spark: return Color(red: 1.00, green: 0.43, blue: 0.61)
        case .gear: return Color(red: 0.44, green: 0.48, blue: 0.56)
        case .heart: return Color(red: 0.94, green: 0.30, blue: 0.48)
        default: return Color(red: 0.55, green: 0.45, blue: 0.85)
        }
    }

    private func row(glyph: Glyph, title: String, sub: String, tone: Tone = .neutral) -> some View {
        HStack(spacing: 13) {
            GlyphView(glyph: glyph, tint: .white, size: 16, strokeWidth: 1.7)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(iconTint(glyph))
                )
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundColor(c.fg)
                Text(sub)
                    .font(.system(size: 12))
                    .foregroundColor(tone == .neutral ? c.fg3 : tone.fg(c))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            GlyphView(glyph: .right, tint: c.fg3, size: 14, strokeWidth: 1.6)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}

// ================================================================================== 源管理

/// 源管理（v3 沉浸式）：头图 + 毛玻璃源卡（渐变图标 / 登录态 / 开关 / 排序）；
/// 禁漫展开专属区：线路选择 + 自动签到开关 + 立即签到。
struct SourceManagerView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var ui: UiStore
    @Environment(\.appColors) private var c
    @ObservedObject private var hub = SourceHub.shared
    @State private var account: SourceRow?
    // 源专属面板：线路选择目标（源key + 设置项 + 标题）
    @State private var linePick: LinePickTarget?
    @State private var checkinBusy: Set<String> = []
    @State private var checkinMsg: [String: String] = [:]
    // 线路现场测速
    @State private var probeResults: [String: String] = [:]
    @State private var probeRunning = false

    struct LinePickTarget: Identifiable {
        let rowKey: String
        let group: SourceHub.LineGroup
        var id: String { rowKey + group.settingKey }
    }

    private var sourceRepoEntry: some View {
        let bg = RoundedRectangle(cornerRadius: 14).fill(c.accent.opacity(0.05))
        let stroke = RoundedRectangle(cornerRadius: 14).stroke(c.accent.opacity(0.25), lineWidth: 1)
        return NavigationLink {
            SourceRepoView()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(c.accent)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 10).fill(c.accent.opacity(0.1)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("源仓库")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(c.fg)
                    Text("添加仓库地址 · 安装外部漫画源")
                        .font(.system(size: 10))
                        .foregroundColor(c.fg3)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(c.fg3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(bg)
            .overlay(stroke)
        }
        .buttonStyle(.plain)
    }

    private var loggedCount: Int { hub.rows.filter { $0.logged }.count }

    private var subline: String {
        "\(hub.rows.count) 个源 · 已登录 \(loggedCount) 个"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // ── v2：大标题 + 状态副标题（浮动返回圆钮保留）──
                Text("源管理")
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundColor(c.fg)
                    .padding(.horizontal, 18)
                    .padding(.top, safeTop() + 46)
                Text("\(hub.rows.count) 个源 · 已登录 \(loggedCount) 个")
                    .font(.system(size: 11))
                    .foregroundColor(c.fg3)
                    .padding(.horizontal, 18)
                    .padding(.top, 2)
                    .padding(.bottom, 14)

                // ── 源仓库入口（外部源 .aix / 插件）──
                sourceRepoEntry
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)

                VStack(spacing: 0) {
                    ForEach(Array(hub.rows.enumerated()), id: \.element.id) { idx, row in
                        sourceCard(row, idx)
                        if row.enabled && hasPanel(row) {
                            sourcePanel(row, idx)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)

                NoteBar(
                    text: "关掉的源不参与「全部源」搜索和首页推荐，单独点进去仍然能看。"
                        + "标「可直连」的线路不用开代理；连不上时会自动换备用线路。",
                    tone: .neutral,
                    inset: false
                )
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 30)
            }
        }
        .onAppear {
            SourceRepoStore.shared.reRegisterInstalled()
        }
        .background(c.bg.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            GlassCircleButton(glyph: .back) { dismiss() }
                .padding(.leading, 16)
                .padding(.top, safeTop() + 8)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await hub.load(force: false) }
        .navigationDestination(
            isPresented: Binding(
                get: { account != nil },
                set: { shown in
                    if !shown {
                        account = nil
                        Task { await hub.refreshRows() }
                    }
                }
            )
        ) {
            AccountView(key: account?.key ?? "", fallbackName: account?.name ?? "")
        }
        .confirmationDialog(
            "选择\(linePick?.group.title ?? "线路")",
            isPresented: Binding(
                get: { linePick != nil },
                set: { if !$0 { linePick = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = linePick {
                // 直连的排前面；每条线路旁显示现场测速结果（真实可达性一目了然）
                ForEach(Array(target.group.lines.sorted { $0.direct && !$1.direct }.enumerated()), id: \.offset) { _, line in
                    Button {
                        // 只读组（单域名源）只展示/测速，不写值
                        if target.group.writable {
                            SourceHub.setLineValue(target.rowKey, target.group.settingKey, line.value)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(line.label)
                            if line.direct {
                                Text("· 可直连").foregroundColor(c.ok)
                            }
                            if probeRunning, line.probeHost != nil {
                                Text("测速中…").foregroundColor(c.fg3)
                            } else if let r = probeResults[line.label] {
                                Text(r)
                                    .foregroundColor(r.hasPrefix("✓") ? c.ok : c.bad)
                            }
                        }
                    }
                }
                if target.group.writable {
                    Button("恢复默认", role: .destructive) {
                        SourceHub.setLineValue(target.rowKey, target.group.settingKey, nil)
                    }
                }
                Button("关闭", role: .cancel) {}
            }
        } message: {
            Text(linePick?.group.writable == true
                 ? "线路清单全部来自官方 App 与源代码，打开时自动逐条实测：✓ = 服务器可达（含耗时）。"
                 : "这个源只有一条线路（域名来自源代码），打开时自动实测。")
        }
    }

    /// 打开线路选择时自动对每条线路发一次真实请求（最多 8 秒/条，并发跑）
    private func probeStart(_ target: LinePickTarget) {
        probeResults = [:]
        guard target.group.lines.contains(where: { $0.probeHost != nil }) else { return }
        probeRunning = true
        Task {
            let r = await SourceHub.shared.probeLines(target.rowKey, target.group)
            await MainActor.run {
                probeResults = r
                probeRunning = false
            }
        }
    }

    private func hasPanel(_ row: SourceRow) -> Bool {
        !SourceHub.lineGroups(for: row.key).isEmpty || (row.canCheckin && row.logged)
    }

    // ────────────────────────── 源行卡（v2：发丝线行式，去掉卡片堆） ──────────────────────────

    private func sourceCard(_ row: SourceRow, _ idx: Int) -> some View {
        HStack(spacing: 11) {
            NavigationLink {
                BrowseView(sourceKey: row.key, sourceName: row.name)
            } label: {
                HStack(spacing: 11) {
                    Text(String(row.name.prefix(1)))
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: PosterPalette.bySeed(idx),
                                        startPoint: .topLeading, endPoint: .bottomTrailing
                                    )
                                )
                        )
                        .opacity(row.enabled ? 1 : 0.4)

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(row.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(row.enabled ? c.fg : c.fg3)
                        HStack(spacing: 5) {
                            if row.logged {
                                Circle().fill(c.ok).frame(width: 5.5, height: 5.5)
                            }
                            Text(row.logged ? "已登录"
                                 : (row.needLogin ? "不登录看不了"
                                    : (row.canLogin ? "未登录" : "公开内容")))
                                .font(.system(size: 10))
                                .foregroundColor(row.logged ? c.ok : c.fg3)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if row.canLogin {
                Button {
                    account = row
                } label: {
                    Text(row.logged ? "账号" : "登录")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(row.logged ? c.ok : c.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().stroke((row.logged ? c.ok : c.accent).opacity(0.55), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 1) {
                moveButton("chevron.up", enabled: idx > 0) {
                    hub.move(row.key, by: -1)
                }
                moveButton("chevron.down", enabled: idx < hub.rows.count - 1) {
                    hub.move(row.key, by: 1)
                }
            }

            Toggle("", isOn: Binding(
                get: { row.enabled },
                set: { hub.setEnabled(row.key, $0) }
            ))
            .labelsHidden()
            .tint(c.accent)
            .scaleEffect(0.82)
            .frame(width: 43, height: 26)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle().fill(c.border.opacity(0.6)).frame(height: 0.7)
                .padding(.leading, 18)
        }
    }

    // ────────────────────────── 源专属面板（线路 + 签到） ──────────────────────────

    private func sourcePanel(_ row: SourceRow, _ idx: Int) -> some View {
        let groups = SourceHub.lineGroups(for: row.key)
        // v2：缩进的发丝线细行（去粉卡）——与源行同一套语言
        return VStack(spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.settingKey) { gi, group in
                if gi > 0 { panelDivider }
                Button {
                    let target = LinePickTarget(rowKey: row.key, group: group)
                    linePick = target
                    probeStart(target)
                } label: {
                    panelRow(
                        glyph: .layout,
                        title: group.title,
                        sub: SourceHub.lineLabel(row.key, group)
                    ) {
                        GlyphView(glyph: .right, tint: c.fg3, size: 12, strokeWidth: 1.6)
                    }
                }
                .buttonStyle(.plain)
            }

            if row.canCheckin {
                if !groups.isEmpty { panelDivider }
                // 自动签到
                panelRow(
                    glyph: .spark,
                    title: "自动签到",
                    sub: row.logged ? "打开 App 时自动签" : "登录后可用"
                ) {
                    Toggle("", isOn: Binding(
                        get: { row.logged && hub.autoCheckinOn(row.key) },
                        set: { if row.logged { hub.setAutoCheckin(row.key, $0) } }
                    ))
                    .labelsHidden()
                    .tint(c.accent)
                    .scaleEffect(0.82)
                    .frame(width: 43, height: 26)
                    .disabled(!row.logged)
                }
                panelDivider
                // 立即签到
                panelRow(
                    glyph: .bookmark,
                    title: "立即签到",
                    sub: checkinMsg[row.key]
                        ?? (hub.checkedToday(row.key) ? "今天已签到" : "今天还没签到")
                ) {
                    if checkinBusy.contains(row.key) {
                        ProgressView().tint(c.accent).scaleEffect(0.8)
                    } else if hub.checkedToday(row.key) {
                        GlyphView(glyph: .spark, tint: c.ok, size: 14, strokeWidth: 1.8)
                    } else {
                        Button {
                            checkinBusy.insert(row.key)
                            Task {
                                let (ok, msg) = await hub.checkinNow(row)
                                await MainActor.run {
                                    checkinMsg[row.key] = ok ? msg : "失败：\(msg)"
                                    checkinBusy.remove(row.key)
                                }
                            }
                        } label: {
                            Text("签到")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(c.accentInk)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(c.accent)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }

    private var panelDivider: some View {
        HLine().padding(.leading, 66)
    }

    @ViewBuilder
    private func panelRow<Trailing: View>(
        glyph: Glyph, title: String, sub: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 11) {
            GlyphView(glyph: glyph, tint: c.fg2, size: 14, strokeWidth: 1.7)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(c.chip)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(c.fg)
                Text(sub)
                    .font(.system(size: 10))
                    .foregroundColor(c.fg3)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.leading, 66)
        .padding(.trailing, 18)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    /// 行内的小箭头：调顺序用。到头了就淡掉并禁用，不做「绕回」。
    @ViewBuilder
    private func moveButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(enabled ? c.fg2 : c.fg3.opacity(0.3))
                .frame(width: 21, height: 19)
                .background(enabled ? c.chip : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

// ================================================================================= 阅读记录

struct HistoryView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var ui: UiStore
    @Environment(\.appColors) private var c

    @State private var query = ""
    @State private var srcFilter: String?

    /// 历史里出现过的源（保序去重）
    private var srcList: [String] {
        var out: [String] = []
        for rec in ui.history where !out.contains(rec.sourceName) { out.append(rec.sourceName) }
        return out
    }

    /// 搜索词 + 源筛选后的记录
    private var filtered: [OnlineRecord] {
        ui.history.filter { rec in
            if let srcFilter, rec.sourceName != srcFilter { return false }
            if query.isEmpty { return true }
            let q = query.lowercased()
            return rec.title.lowercased().contains(q)
                || rec.sourceTitle.lowercased().contains(q)
                || rec.epTitle.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(
                title: "阅读记录",
                subtitle: ui.history.isEmpty ? nil : "\(ui.history.count) 条",
                onBack: { dismiss() },
                trailing: clearButton
            )
            HLine()

            if ui.history.isEmpty {
                EmptyHint(
                    title: "还没有在线记录",
                    message: "在「发现」里点开一本书开始读，这里会记住读到哪一话。",
                    glyph: .bookmark
                )
                Spacer(minLength: 0)
            } else {
                // 搜索框 + 按源筛选 chips
                HStack(spacing: 8) {
                    HStack(spacing: 7) {
                        GlyphView(glyph: .search, tint: c.fg3, size: 13, strokeWidth: 1.9)
                        TextField("搜标题 / 章节", text: $query)
                            .font(.system(size: 12.5))
                            .foregroundColor(c.fg)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                GlyphView(glyph: .back, tint: c.fg3, size: 11, strokeWidth: 2.2)
                                    .rotationEffect(.degrees(45))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(c.chip))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(c.border, lineWidth: 1))
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                if !srcList.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            Chip(text: "全部源", selected: srcFilter == nil) {
                                srcFilter = nil
                            }
                            ForEach(srcList, id: \.self) { src in
                                Chip(text: src, selected: srcFilter == src) {
                                    srcFilter = (srcFilter == src) ? nil : src
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .padding(.top, 8)
                }

                if filtered.isEmpty {
                    EmptyHint(
                        title: "没找到匹配的记录",
                        message: "换个关键词，或点上面的「全部源」清掉筛选。",
                        glyph: .search
                    )
                    Spacer(minLength: 0)
                } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(filtered) { rec in
                            NavigationLink {
                                DetailView(work: rec.asWork)
                            } label: {
                                HStack(spacing: 11) {
                                    ZStack {
                                        coverGradient(seed: rec.comicId.hashValue, dark: c.dark)
                                        if !rec.cover.isEmpty {
                                            RemoteImage(url: rec.cover, contentMode: .fill, maxPixel: 240)
                                        }
                                    }
                                    .frame(width: 38, height: 50)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(rec.sourceTitle.isEmpty ? rec.title : rec.sourceTitle)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundColor(c.fg)
                                            .lineLimit(1)
                                        Text("\(rec.sourceName) · 读到 \(rec.epTitle)")
                                            .font(.system(size: 10.5))
                                            .foregroundColor(c.fg3)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    GlyphView(glyph: .right, tint: c.fg3, size: 13, strokeWidth: 1.6)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            HLine().padding(.leading, 65)
                        }
                    }
                    .padding(.bottom, 24)
                }
                }
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private var clearButton: AnyView? {
        guard !ui.history.isEmpty else { return nil }
        return AnyView(
            Button {
                ui.clearHistory()
            } label: {
                Text("清空")
                    .font(.system(size: 12))
                    .foregroundColor(c.fg3)
            }
            .buttonStyle(.plain)
        )
    }
}

// =========================================================================== 本地漫画（我的页）

struct LocalBooksView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.appColors) private var c
    @State private var openBook: Book?

    private var columns: [GridItem] {
        let n = c.dark ? 3 : 2
        return Array(repeating: GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 9), count: n)
    }

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(
                title: "本地漫画",
                subtitle: "\(store.books.count) 本",
                onBack: { dismiss() },
                trailing: nil
            )
            HLine()
            ScrollView {
                if store.books.isEmpty {
                    EmptyHint(title: "书架还是空的", message: "去「书架」页导入漫画。", glyph: .shelf)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(store.books) { book in
                            VStack(alignment: .leading, spacing: 5) {
                                ZStack {
                                    coverGradient(seed: book.title.hashValue, dark: c.dark)
                                    if let cover = CoverCache.image(at: store.coverURL(for: book)) {
                                        Image(uiImage: cover).resizable().scaledToFill()
                                    } else {
                                        Text(String(book.title.prefix(1)))
                                            .font(.system(size: 24, weight: .bold))
                                            .foregroundColor(placeholderInk(c.dark))
                                    }
                                }
                                .aspectRatio(0.72, contentMode: .fit)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                Text(book.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(c.fg)
                                    .lineLimit(2)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { openBook = book }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $openBook) { book in
            ReaderView(book: book).environmentObject(store)
        }
    }
}

// ============================================================================ 阅读设置面板

/// 阅读设置。阅读器里那套面板照旧存在（读的时候临时调），这里是「设一次」的地方。
struct ReaderPrefsSheet: View {

    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c

    // ── v2 两层入口式：第一层只有入口行，点进去是独立小界面（与在线阅读器同一套模式）──
    var body: some View {
        VStack(spacing: 0) {
            SubHeader(title: "阅读设置", subtitle: "跟阅读器里的面板是同一份设置", onBack: { dismiss() }, trailing: nil)
            HLine()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    NavigationLink {
                        prefsSub("翻页方式") {
                            // v2：选项行式（标签 + 说明 + 选中打勾），不再散落的 chips
                            VStack(spacing: 0) {
                                ForEach(ReadingMode.allCases) { mode in
                                    Button {
                                        var p = store.prefs
                                        p.readingMode = mode
                                        store.prefs = p
                                    } label: {
                                        HStack(spacing: 10) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(mode.label)
                                                    .font(.system(size: 13, weight: .medium))
                                                    .foregroundColor(store.prefs.readingMode == mode ? c.accent : c.fg)
                                                Text(mode == .paged ? "一屏一页，左右或点按翻页"
                                                     : mode == .vertical ? "上下连续滚动（条漫）"
                                                     : "左右连续滚动")
                                                    .font(.system(size: 10))
                                                    .foregroundColor(c.fg3)
                                            }
                                            Spacer(minLength: 0)
                                            if store.prefs.readingMode == mode {
                                                GlyphView(glyph: .check, tint: c.accent, size: 14, strokeWidth: 2.2)
                                            }
                                        }
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 12)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(c.border.opacity(0.6)).frame(height: 0.7)
                                            .padding(.leading, 18)
                                    }
                                }
                            }
                            Text("选完立即生效，回到阅读器就能看到。")
                                .font(.system(size: 10))
                                .foregroundColor(c.fg3)
                                .padding(.horizontal, 18)
                                .padding(.top, 12)
                        }
                    } label: {
                        entryRow("翻页方式", value: store.prefs.readingMode.label, glyph: .turn)
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        prefsSub("显示与方向") {
                            SectionHeader(title: "方向与分页", inset: false)
                                .padding(.horizontal, 18)
                            toggleRow("从右往左翻（日漫）", hint: "日漫的阅读顺序", on: store.prefs.rightToLeft) { v in
                                var p = store.prefs; p.rightToLeft = v; store.prefs = p
                            }
                            toggleRow("宽页自动对半分", hint: "单页横图切成两页看", on: store.prefs.splitWidePages) { v in
                                var p = store.prefs; p.splitWidePages = v; store.prefs = p
                            }
                            SectionHeader(title: "画质", inset: false)
                                .padding(.horizontal, 18)
                                .padding(.top, 8)
                            toggleRow("自动裁白边", hint: "只切整行 / 整列全白的边", on: store.prefs.autoCropWhiteBorders) { v in
                                var p = store.prefs; p.autoCropWhiteBorders = v; store.prefs = p
                            }
                            toggleRow("白色工具栏", hint: "工具栏用浅色底", on: store.prefs.chromeLight) { v in
                                var p = store.prefs; p.chromeLight = v; store.prefs = p
                            }
                        }
                    } label: {
                        entryRow("显示与方向", value: store.prefs.rightToLeft ? "日漫向" : "普通向", glyph: .theme)
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        prefsSub("蓝光过滤") {
                            HStack(spacing: 10) {
                                Text("过滤强度")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(c.fg)
                                Spacer(minLength: 0)
                                Text(store.prefs.blueLight == 0 ? "关闭" : "\(store.prefs.blueLight)%")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(c.accent)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 14)
                            Slider(
                                value: Binding(
                                    get: { Double(store.prefs.blueLight) },
                                    set: { v in
                                        var p = store.prefs
                                        p.blueLight = Int(v.rounded())
                                        store.prefs = p
                                    }
                                ),
                                in: 0...100
                            )
                            .tint(c.accent)
                            .padding(.horizontal, 18)
                            Text("0 = 关闭。夜晚看久了眼睛累就往上调，画面会整体蒙一层暖色。")
                                .font(.system(size: 10))
                                .foregroundColor(c.fg3)
                                .padding(.horizontal, 18)
                                .padding(.top, 10)
                        }
                    } label: {
                        entryRow("蓝光过滤", value: store.prefs.blueLight > 0 ? "强度 \(store.prefs.blueLight)" : "未开启", glyph: .sun)
                    }
                    .buttonStyle(.plain)

                    // 音量键翻页：单项，不进子页
                    toggleRow("音量键翻页（本地漫画）", on: store.prefs.volumeTurn) { v in
                        var p = store.prefs; p.volumeTurn = v; store.prefs = p
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
        }
        .background(c.bg.ignoresSafeArea())
    }

    /// 第二层子页骨架：标题 + 内容 + 统一说明
    private func prefsSub(
        _ title: String, @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SubHeader(title: title, subtitle: nil, onBack: { dismiss() }, trailing: nil)
            HLine()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
        }
        .background(c.bg.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    }

    /// 第一层入口行：图标 + 标签 + 当前值 + 箭头（v2：图标块提对比）
    private func entryRow(_ title: String, value: String, glyph: Glyph) -> some View {
        HStack(spacing: 11) {
            GlyphView(glyph: glyph, tint: c.accent, size: 15, strokeWidth: 1.8)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(c.chip)
                )
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(c.fg)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 11))
                .foregroundColor(c.fg2)
                .lineLimit(1)
            GlyphView(glyph: .right, tint: c.fg3, size: 12, strokeWidth: 1.6)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle().fill(c.border).frame(height: 0.7)
                .padding(.leading, 18)
        }
    }

    private func toggleRow(_ title: String, hint: String? = nil, on: Bool, onChange: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundColor(c.fg)
                if let hint {
                    Text(hint)
                        .font(.system(size: 10))
                        .foregroundColor(c.fg3)
                }
            }
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(get: { on }, set: { onChange($0) }))
                .labelsHidden()
                .tint(c.accent)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle().fill(c.border.opacity(0.6)).frame(height: 0.7)
                .padding(.leading, 18)
        }
    }
}

// ==================================================================================== 关于

struct AboutSheet: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(title: "关于", onBack: { dismiss() }, trailing: nil)
            HLine()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("画质漫画")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(c.fg)
                    Text(appVersionText())
                        .font(.system(size: 11))
                        .foregroundColor(c.fg3)
                    Text("双端自用阅读器：本地 ZIP / RAR / 7Z / TAR / PDF + 在线漫画源。\n"
                         + "源脚本是 Venera 兼容的 JS，App 内置 JS 引擎自己跑；\n"
                         + "登录凭证只存在本机，不上传任何服务器。")
                        .font(.system(size: 12))
                        .foregroundColor(c.fg2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
        }
        .background(c.bg.ignoresSafeArea())
    }
}
