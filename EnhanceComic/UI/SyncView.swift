import SwiftUI

/// WebDAV 数据同步：把「在线阅读记录」备份到自己的 WebDAV，
/// 换设备 / 双端下载合并，进度不丢。每天首次打开 App 也会自动备份一次（可关）。
struct SyncView: View {

    @EnvironmentObject private var ui: UiStore
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColors) private var c

    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var busy: String? = nil      // "test" / "upload" / "restore"
    @State private var message: String? = nil
    @State private var ok: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            SubHeader(
                title: "WebDAV 同步",
                subtitle: "阅读记录备份",
                onBack: { dismiss() }
            )
            HLine()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    field("服务器地址", url: $url, placeholder: "https://dav.jianguoyun.com/dav/")
                    field("账号", url: $user, placeholder: "登录邮箱")
                    field("应用密码", url: $pass, placeholder: "坚果云等用应用密码，不是登录密码", secure: true)

                    // 每日自动备份开关（配置好服务器 + 有阅读记录才生效）
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("每日自动备份")
                                .font(.system(size: 12.5))
                                .foregroundColor(c.fg)
                            Text("每天首次打开 App 自动上传一次，失败不打扰")
                                .font(.system(size: 10))
                                .foregroundColor(c.fg3)
                        }
                        Spacer(minLength: 0)
                        Toggle("", isOn: Binding(
                            get: { WebDavSync.autoBackupEnabled },
                            set: { WebDavSync.autoBackupEnabled = $0 }
                        ))
                        .labelsHidden()
                        .tint(c.accent)
                    }
                    .padding(.top, 2)

                    HStack(spacing: 10) {
                        MiniButton(text: busy == "test" ? "测试中…" : "测试连接", enabled: busy == nil) {
                            save()
                            Task { await test() }
                        }
                        MiniButton(text: busy == "upload" ? "上传中…" : "上传备份", accent: true, enabled: busy == nil) {
                            save()
                            Task { await upload() }
                        }
                        MiniButton(text: busy == "restore" ? "恢复中…" : "下载恢复", enabled: busy == nil) {
                            save()
                            Task { await restore() }
                        }
                    }

                    if let message {
                        Text(message)
                            .font(.system(size: 11.5))
                            .foregroundColor(ok ? c.ok : c.bad)
                            .lineSpacing(3)
                    }

                    Text(
                        "说明：\n"
                        + "· 同步内容为「在线阅读记录」，本地书文件不参与（换设备后重下即可）\n"
                        + "· 恢复按「时间戳新者胜」合并，两边的数据都不会丢\n"
                        + "· 坚果云：网页版设置 → 安全选项 → 添加应用密码，用应用密码填这里\n"
                        + "· 云端路径：你的目录 /EnhanceComic/backup.json"
                    )
                    .font(.system(size: 10.5))
                    .foregroundColor(c.fg3)
                    .lineSpacing(3)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 30)
            }
        }
        .background(c.bg.ignoresSafeArea())
        .onAppear {
            if let cfg = WebDavSync.loadConfig() {
                url = cfg.url
                user = cfg.user
                pass = cfg.pass
            }
        }
    }

    private func save() {
        WebDavSync.saveConfig(WebDavSync.Config(
            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
            user: user.trimmingCharacters(in: .whitespacesAndNewlines),
            pass: pass
        ))
    }

    private func test() async {
        busy = "test"
        let cfg = WebDavSync.loadConfig() ?? WebDavSync.Config(url: url, user: user, pass: pass)
        let okTest = await WebDavSync.testConnection(cfg)
        busy = nil
        ok = okTest
        message = okTest
            ? "连接成功 ✓"
            : "连不上：检查地址（要以 / 结尾）、账号与应用密码；坚果云需要用应用密码。"
    }

    private func upload() async {
        busy = "upload"
        let cfg = WebDavSync.loadConfig() ?? WebDavSync.Config(url: url, user: user, pass: pass)
        let r = await WebDavSync.upload(cfg, records: ui.history)
        busy = nil
        switch r {
        case .success(let count):
            ok = true
            message = "上传成功 ✓（记录 \(count) 条）"
        case .failure(let e):
            ok = false
            message = e.localizedDescription
        }
    }

    private func restore() async {
        busy = "restore"
        let cfg = WebDavSync.loadConfig() ?? WebDavSync.Config(url: url, user: user, pass: pass)
        let text = await WebDavSync.restoreAndMerge(cfg, ui: ui)
        busy = nil
        ok = text.hasPrefix("恢复完成")
        message = text
    }

    @ViewBuilder
    private func field(_ label: String, url: Binding<String>, placeholder: String, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(c.fg2)
            Group {
                if secure {
                    SecureField(placeholder, text: url)
                } else {
                    TextField(placeholder, text: url)
                }
            }
            .font(.system(size: 13))
            .foregroundColor(c.fg)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(c.chip)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(c.border, lineWidth: 0.5)
            )
        }
    }
}
