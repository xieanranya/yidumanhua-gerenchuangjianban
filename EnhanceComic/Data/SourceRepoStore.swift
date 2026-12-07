import Foundation

// MARK: - 数据模型

struct RepoSourceEntry: Identifiable, Hashable {
    var id: String            // aidoku: id / breeze: uuid / mihon: pkg
    var name: String
    var version: Int          // aidoku/breeze 用；mihon 用字符串另存
    var versionText: String
    var languages: [String]
    var iconURL: String?
    var downloadURL: String?  // 相对仓库 base 的路径或绝对 URL
    var baseURL: String?
    var kind: String          // "aidoku" / "breeze" / "mihon"
    var runnable: Bool        // mihon=false
    var note: String?
    var contentRating: Int = 0  // 0 全年龄 / 1 擦边(suggestive) / 2 成人(adult)——Aidoku 索引自带
}

struct SourceRepo: Identifiable, Hashable, Codable {
    var id: String { url }
    var url: String
    var name: String
    var format: String        // "aidoku" / "breeze" / "mihon"
    var addedAt: Double
}

struct InstalledSource: Identifiable, Hashable, Codable {
    var id: String { key }
    var key: String           // 引擎里的 source key
    var name: String
    var type: String          // "aidoku" / "breeze"
    var version: Int
    var languages: [String]
    var site: String
    var dirName: String       // Documents/InstalledSources/ 下的目录
    var installedAt: Double
}

// MARK: - SourceRepoStore

/// 源仓库：仓库 URL 管理、索引拉取/嗅探/解析、源安装（Aidoku wasm / Breeze js）。
/// 不预置任何仓库，全部由用户手动添加（用户明确要求）。
@MainActor
final class SourceRepoStore: ObservableObject {
    static let shared = SourceRepoStore()

    static let reposChanged = Notification.Name("SourceRepoStore.reposChanged")

    @Published private(set) var repos: [SourceRepo] = []
    @Published private(set) var lastError: String?
    @Published private(set) var fetchingURLs: Set<String> = []

    private let defaults = UserDefaults.standard
    private static let reposKey = "source_repos_v1"
    private let cacheDir: URL
    private let installDir: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        cacheDir = docs.appendingPathComponent("SourceRepos", isDirectory: true)
        installDir = docs.appendingPathComponent("InstalledSources", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: installDir, withIntermediateDirectories: true)
        if let raw = defaults.string(forKey: Self.reposKey),
           let data = raw.data(using: .utf8),
           let list = try? JSONDecoder().decode([SourceRepo].self, from: data) {
            repos = list
        }
    }

    /// 常用仓库（导入 sheet 里的快捷填充项，非预置——点了才算导入）
    struct PopularRepo: Hashable {
        let name: String
        let url: String
    }
    static let popularRepos: [PopularRepo] = [
        PopularRepo(name: "Aidoku 社区源（英文/多语言）", url: "https://aidoku-community.github.io/sources/index.min.json"),
        PopularRepo(name: "Aidoku 中文精选", url: "https://0blueyan0.github.io/aidoku-new-zh-sources/index.min.json"),
        PopularRepo(name: "Aidoku 中文仓 2（DM5 等）", url: "https://raw.githubusercontent.com/wilkques/aidoku-sources/refs/heads/sources/index.min.json"),
        PopularRepo(name: "Breeze 插件（中文源为主）", url: "https://raw.githubusercontent.com/deretame/Breeze-plugin-list/HEAD/plugins_data.json"),
    ]

    private func persistRepos() {
        if let data = try? JSONEncoder().encode(repos) {
            defaults.set(String(data: data, encoding: .utf8), forKey: Self.reposKey)
        }
    }

    // MARK: 仓库管理

    func addRepo(_ urlString: String) async -> Bool {
        var url = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty { return false }
        // github 页面链接 → raw 链接的常见纠错
        if url.contains("github.com") && !url.contains("raw.githubusercontent.com") {
            url = url
                .replacingOccurrences(of: "://github.com/", with: "://raw.githubusercontent.com/")
                .replacingOccurrences(of: "/blob/", with: "/")
        }
        guard let index = await fetchIndex(url) else { return false }
        if repos.contains(where: { $0.url == url }) {
            await refreshRepo(url)
            return true
        }
        let repo = SourceRepo(url: url, name: index.name, format: index.format, addedAt: Date().timeIntervalSince1970)
        repos.append(repo)
        persistRepos()
        saveIndexCache(index, for: url)
        objectWillChange.send()
        NotificationCenter.default.post(name: Self.reposChanged, object: nil)
        return true
    }

    func removeRepo(_ url: String) {
        repos.removeAll { $0.url == url }
        persistRepos()
        let h = cacheFile(for: url)
        try? FileManager.default.removeItem(at: h)
        objectWillChange.send()
        NotificationCenter.default.post(name: Self.reposChanged, object: nil)
    }

    func refreshRepo(_ url: String) async {
        if let index = await fetchIndex(url) {
            saveIndexCache(index, for: url)
            objectWillChange.send()
        }
    }

    // MARK: 索引拉取与解析

    struct RepoIndex {
        var name: String
        var format: String
        var sources: [RepoSourceEntry]
    }

    private func cacheFile(for url: String) -> URL {
        let h = Self.sha1Hex(url)
        return cacheDir.appendingPathComponent(h + ".json")
    }

    private func saveIndexCache(_ index: RepoIndex, for url: String) {
        let payload: [String: Any] = [
            "name": index.name, "format": index.format,
            "sources": index.sources.map { ["id": $0.id, "name": $0.name, "version": $0.version, "versionText": $0.versionText, "languages": $0.languages, "icon": $0.iconURL ?? "", "download": $0.downloadURL ?? "", "base": $0.baseURL ?? "", "kind": $0.kind, "runnable": $0.runnable, "note": $0.note ?? "", "rating": $0.contentRating] },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
            try? data.write(to: cacheFile(for: url))
        }
    }

    func cachedIndex(for url: String) -> RepoIndex? {
        guard let data = try? Data(contentsOf: cacheFile(for: url)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let format = obj["format"] as? String else { return nil }
        let arr = obj["sources"] as? [[String: Any]] ?? []
        let sources: [RepoSourceEntry] = arr.compactMap { e in
            guard let id = e["id"] as? String, let name = e["name"] as? String else { return nil }
            return RepoSourceEntry(
                id: id, name: name,
                version: e["version"] as? Int ?? 0,
                versionText: e["versionText"] as? String ?? "",
                languages: e["languages"] as? [String] ?? [],
                iconURL: e["icon"] as? String,
                downloadURL: e["download"] as? String,
                baseURL: e["base"] as? String,
                kind: e["kind"] as? String ?? format,
                runnable: e["runnable"] as? Bool ?? false,
                note: e["note"] as? String,
                contentRating: e["rating"] as? Int ?? 0
            )
        }
        return RepoIndex(name: obj["name"] as? String ?? "", format: format, sources: sources)
    }

    func fetchIndex(_ urlString: String) async -> RepoIndex? {
        await MainActor.run { fetchingURLs.insert(urlString) }
        defer { Task { await MainActor.run { fetchingURLs.remove(urlString) } } }
        guard let url = URL(string: urlString) else { lastError = "无效的仓库地址"; return nil }
        do {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            req.setValue("EnhanceComic/1.9", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                lastError = "仓库拉取失败（HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)）"
                return nil
            }
            return parseIndex(data, base: url)
        } catch {
            lastError = "仓库拉取失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// 格式嗅探：gzip(1f8b) → Aidoku pb；JSON {sources:[]} → Aidoku/Breeze；JSON 数组含 pkg/apk → Mihon
    nonisolated func parseIndex(_ data: Data, base: URL) -> RepoIndex? {
        // gzip？
        if data.count > 2, data[0] == 0x1f, data[1] == 0x8b {
            guard let raw = Self.gunzip(data) else { return nil }
            return Self.parseAidokuPb(raw)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let dict = obj as? [String: Any], let arr = dict["sources"] as? [[String: Any]] {
            // Aidoku 或 Breeze：Aidoku 条目有 id/downloadURL；Breeze 条目有 repo/manifest
            if let first = arr.first, first["manifest"] != nil || first["repo"] != nil {
                return Self.parseBreeze(arr)
            }
            return Self.parseAidoku(arr, name: dict["name"] as? String ?? base.host ?? "仓库")
        }
        if let arr = obj as? [[String: Any]], let first = arr.first, first["pkg"] != nil, first["apk"] != nil {
            return Self.parseMihon(arr)
        }
        return nil
    }

    nonisolated private static func parseAidoku(_ arr: [[String: Any]], name: String) -> RepoIndex {
        let sources: [RepoSourceEntry] = arr.compactMap { e in
            guard let id = e["id"] as? String, let sname = e["name"] as? String else { return nil }
            let langs = (e["languages"] as? [String]) ?? (e["lang"] as? [String]) ?? []
            let icon = (e["iconURL"] as? String) ?? (e["icon"] as? String)
            let dl = (e["downloadURL"] as? String) ?? (e["file"] as? String).map { "sources/\($0)" }
            return RepoSourceEntry(
                id: id, name: sname,
                version: e["version"] as? Int ?? 0,
                versionText: "\(e["version"] as? Int ?? 0)",
                languages: langs, iconURL: icon, downloadURL: dl,
                baseURL: e["baseURL"] as? String,
                kind: "aidoku", runnable: true, note: nil,
                contentRating: e["contentRating"] as? Int ?? 0
            )
        }
        return RepoIndex(name: name, format: "aidoku", sources: sources)
    }

    nonisolated private static func parseBreeze(_ arr: [[String: Any]]) -> RepoIndex {
        var sources: [RepoSourceEntry] = []
        for e in arr {
            guard let m = e["manifest"] as? [String: Any], let uuid = m["uuid"] as? String else { continue }
            let name = m["name"] as? String ?? uuid
            let repo = e["repo"] as? String ?? ""
            // Breeze 插件的 js bundle 从插件仓库 release/raw 拉：优先 manifest.packageUrl，缺省用 raw 入口
            let dl: String?
            if let pu = m["packageUrl"] as? String {
                dl = pu
            } else if !repo.isEmpty {
                dl = "https://raw.githubusercontent.com/" + repo + "/HEAD/dist/main.js"
            } else {
                dl = nil
            }
            var langs: [String] = []
            if let l = m["languages"] as? [String] { langs = l }
            let ver = (m["version"] as? NSString)?.intValue ?? 0
            sources.append(RepoSourceEntry(
                id: uuid, name: name,
                version: Int(ver),
                versionText: "\(m["version"] ?? "")",
                languages: langs, iconURL: m["iconUrl"] as? String,
                downloadURL: dl,
                baseURL: m["home"] as? String,
                kind: "breeze", runnable: true,
                note: "Breeze 插件 · 运行支持开发中"
            ))
        }
        return RepoIndex(name: "Breeze", format: "breeze", sources: sources)
    }

    nonisolated private static func parseMihon(_ arr: [[String: Any]]) -> RepoIndex {
        let sources: [RepoSourceEntry] = arr.compactMap { e in
            guard let pkg = e["pkg"] as? String else { return nil }
            let srcs = e["sources"] as? [[String: Any]] ?? []
            let sname = (srcs.first?["name"] as? String) ?? pkg
            var langs: [String] = []
            if let l = e["lang"] as? String { langs = [l] }
            return RepoSourceEntry(
                id: pkg, name: sname,
                version: e["code"] as? Int ?? 0,
                versionText: e["version"] as? String ?? "",
                languages: langs,
                iconURL: nil,
                downloadURL: e["apk"] as? String,
                baseURL: srcs.first?["baseUrl"] as? String,
                kind: "mihon", runnable: false,
                note: "安卓编译插件（dex），本 App 无法运行"
            )
        }
        return RepoIndex(name: "Mihon 兼容仓", format: "mihon", sources: sources)
    }

    /// Aidoku index.pb：gzip + protobuf。结构化解析顶层，启发式归类字符串字段。
    nonisolated static func parseAidokuPb(_ raw: Data) -> RepoIndex {
        var sources: [RepoSourceEntry] = []
        func wireFields(_ data: Data) -> [(Int, Data)] {
            var out: [(Int, Data)] = []
            var i = 0
            while i < data.count {
                var key: UInt64 = 0, shift: UInt64 = 0
                var ok = false
                while i < data.count {
                    let b = data[i]; i += 1
                    key |= UInt64(b & 0x7f) << shift
                    if b & 0x80 == 0 { ok = true; break }
                    shift += 7
                }
                guard ok else { break }
                let fno = Int(key >> 3), wt = Int(key & 7)
                switch wt {
                case 0:
                    while i < data.count { let b = data[i]; i += 1; if b & 0x80 == 0 { break } }
                case 1: i += 8
                case 5: i += 4
                case 2:
                    var ln: UInt64 = 0; shift = 0
                    while i < data.count {
                        let b = data[i]; i += 1
                        ln |= UInt64(b & 0x7f) << shift
                        if b & 0x80 == 0 { break }
                        shift += 7
                    }
                    let n = Int(ln)
                    guard n >= 0, i + n <= data.count else { return out }
                    out.append((fno, data[i..<i+n]))
                    i += n
                default: return out
                }
            }
            return out
        }
        func stringsIn(_ data: Data) -> [String] {
            wireFields(data).compactMap { (_, v) in String(data: v, encoding: .utf8) }
        }
        // 顶层：field 85 (0xaa 0x06) 为插件条目；也兜底收集 field 1..64 的 bytes 逐个试
        let top = wireFields(raw)
        for (fno, payload) in top where fno == 85 || fno >= 2 {
            let strs = stringsIn(payload)
            guard !strs.isEmpty else { continue }
            var pkg = "", apkURL = "", icon = "", ver = "", nm = "", base = ""
            for s in strs {
                if s.hasPrefix("eu.kanade.tachiyomi.extension.") && pkg.isEmpty { pkg = s }
                else if s.contains("releases/download") && s.hasSuffix(".apk") && apkURL.isEmpty { apkURL = s }
                else if s.hasPrefix("http") && (s.hasSuffix(".png") || s.contains("icon")) && icon.isEmpty { icon = s }
                else if s.hasPrefix("http") && base.isEmpty && !s.contains("github") && !s.contains("discord") { base = s }
                else if s.first?.isNumber == true && s.contains(".") && ver.isEmpty && s.count <= 10 { ver = s }
                else if nm.isEmpty && !s.hasPrefix("http") && s.count < 40 && !s.contains("/") { nm = s }
            }
            guard !pkg.isEmpty else { continue }
            let lang: String = {
                let parts = pkg.split(separator: ".")
                return parts.count >= 4 ? String(parts[3]) : "all"
            }()
            sources.append(RepoSourceEntry(
                id: pkg, name: nm.isEmpty ? pkg : nm,
                version: 0, versionText: ver,
                languages: [lang],
                iconURL: icon.isEmpty ? nil : icon,
                downloadURL: apkURL.isEmpty ? nil : apkURL,
                baseURL: base.isEmpty ? nil : base,
                kind: "mihon", runnable: false,
                note: "安卓编译插件（dex），本 App 无法运行"
            ))
        }
        return RepoIndex(name: "Aidoku 兼容仓(pb)", format: "mihon", sources: dedupe(sources))
    }

    nonisolated private static func dedupe(_ list: [RepoSourceEntry]) -> [RepoSourceEntry] {
        var seen = Set<String>(), out: [RepoSourceEntry] = []
        for e in list where !seen.contains(e.id) { seen.insert(e.id); out.append(e) }
        return out
    }

    // MARK: 已装源


    private static let installedKey = "installed_sources_v1"

    @Published private(set) var installed: [InstalledSource] = []

    func loadInstalled() {
        if let raw = defaults.string(forKey: Self.installedKey),
           let data = raw.data(using: .utf8),
           let list = try? JSONDecoder().decode([InstalledSource].self, from: data) {
            installed = list
        }
    }

    func installedSource(withKey key: String) -> InstalledSource? {
        installed.first { $0.key == key }
    }

    /// 下载并安装一个 Aidoku .aix 源（解包与 wasm 实例化在 JS 引擎里完成）
    func installAidoku(entry: RepoSourceEntry, repoURL: String) async -> String? {
        guard var dl = entry.downloadURL else { return "缺少下载地址" }
        if !dl.hasPrefix("http"), let base = URL(string: repoURL), let u = URL(string: dl, relativeTo: base) {
            dl = u.absoluteString
        }
        guard let url = URL(string: dl) else { return "下载地址无效" }
        do {
            var req = URLRequest(url: url, timeoutInterval: 60)
            req.setValue("EnhanceComic/1.9", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return "下载失败（HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)）"
            }
            guard let unzipped = await SourceEngine.shared.unzipAixAsync(data),
                  let uz = try? JSONSerialization.jsonObject(with: Data(unzipped.utf8)) as? [String: Any],
                  (uz["ok"] as? Bool) == true,
                  let wasmB64 = uz["wasmB64"] as? String else { return "源包解析失败（不是有效的 .aix）" }
            guard await SourceEngine.shared.wasmInstallSupportAsync() else { return "引擎未就绪" }
            let metaJson = (uz["sourceJson"] as? String) ?? "{}"
            let metaB64 = Data(metaJson.utf8).base64EncodedString()
            guard let r = await SourceEngine.shared.installAidoku(key: entry.id, wasmB64: wasmB64, sourceJsonB64: metaB64, metaName: entry.name) else {
                return "源初始化失败"
            }
            guard (r["ok"] as? Bool) == true else { return r["error"] as? String ?? "安装失败" }
            let dirName = "aidoku_\(entry.id.replacingOccurrences(of: ".", with: "_"))_v\(entry.version)"
            let dir = installDir.appendingPathComponent(dirName, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: dir.appendingPathComponent("package.aix"))
            let info = InstalledSource(
                key: entry.id, name: entry.name, type: "aidoku",
                version: entry.version, languages: entry.languages,
                site: entry.baseURL ?? "", dirName: dirName,
                installedAt: Date().timeIntervalSince1970
            )
            installed.removeAll { $0.key == entry.id }
            installed.append(info)
            persistInstalled()
            NotificationCenter.default.post(name: Self.reposChanged, object: nil)
            return nil // 成功
        } catch {
            return "安装失败：\(error.localizedDescription)"
        }
    }

    func removeInstalled(_ key: String) {
        if let s = installedSource(withKey: key) {
            let dir = installDir.appendingPathComponent(s.dirName, isDirectory: true)
            try? FileManager.default.removeItem(at: dir)
        }
        installed.removeAll { $0.key == key }
        persistInstalled()
        SourceEngine.shared.removeExternalSource(key: key)
        NotificationCenter.default.post(name: Self.reposChanged, object: nil)
    }

    private func persistInstalled() {
        if let data = try? JSONEncoder().encode(installed) {
            defaults.set(String(data: data, encoding: .utf8), forKey: Self.installedKey)
        }
    }

    /// 引擎启动后把已装的 aidoku 源全部注册回去（幂等，主线程安全）
    func reRegisterInstalled() {
        loadInstalled()
        for s in installed where s.type == "aidoku" {
            let dir = installDir.appendingPathComponent(s.dirName, isDirectory: true)
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("package.aix")) else { continue }
            let meta = s
            Task {
                guard let unzipped = await SourceEngine.shared.unzipAixAsync(data),
                      let obj = try? JSONSerialization.jsonObject(with: Data(unzipped.utf8)) as? [String: Any],
                      (obj["ok"] as? Bool) == true,
                      let wasmB64 = obj["wasmB64"] as? String else { return }
                _ = await SourceEngine.shared.installAidoku(key: meta.key, wasmB64: wasmB64, sourceJsonB64: nil, metaName: meta.name)
            }
        }
    }

    // MARK: 工具

    /// 解包 .aix：取 Payload/main.wasm 与 Payload/source.json，返回 (wasmB64, sourceJson)
    nonisolated static func unzipAix(_ data: Data) -> String? {
        // 用 JS 引擎解（bundle 里有 zip+inflate）：走 SourceEngine 的同步调用由调用方完成；
        // 这里走本地 zlib 直接解（iOS 自带 libz，gzip-only 由 JS 端处理），改为简单方案：
        // .aix 是标准 zip（deflate），iOS 侧用 Compression/zip 处理比较繁琐——委托 JS：
        return SourceEngine.shared.unzipAixSync(data)
    }

    nonisolated static func gunzip(_ data: Data) -> Data? {
        SourceEngine.shared.gunzipSync(data)
    }

    nonisolated static func sha1Hex(_ s: String) -> String {
        let d = Data(s.utf8)
        var digest = [UInt8](repeating: 0, count: 20)
        d.withUnsafeBytes { ptr in
            _ = CC_SHA1(ptr.baseAddress, CC_LONG(d.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

import CommonCrypto
