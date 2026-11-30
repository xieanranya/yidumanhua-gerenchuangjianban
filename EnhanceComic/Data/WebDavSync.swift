import Foundation

/// WebDAV 数据同步（对标 PicaComic 的 WebDAV 备份）：
/// 同步「在线阅读记录 + 追更订阅」到用户自己的 WebDAV（坚果云 / InfiniCloud 等）。
/// 书架不进同步包 —— 本地书是设备上的文件，跨端路径没意义。
enum WebDavSync {

    // MARK: - 配置

    struct Config: Codable {
        var url: String      // 例：https://dav.jianguoyun.com/dav/
        var user: String
        var pass: String     // 坚果云用「应用密码」
    }

    static func loadConfig() -> Config? {
        guard let raw = UserDefaults.standard.data(forKey: "webdav.cfg") else { return nil }
        return try? JSONDecoder().decode(Config.self, from: raw)
    }

    static func saveConfig(_ c: Config) {
        if let raw = try? JSONEncoder().encode(c) {
            UserDefaults.standard.set(raw, forKey: "webdav.cfg")
        }
    }

    // MARK: - 同步包

    struct Bundle: Codable {
        var v: Int = 1
        var at: Double = Date().timeIntervalSince1970
        var records: [OnlineRecord]
        var subs: [UpdateWatcher.Sub]
    }

    private static let filePath = "EnhanceComic/backup.json"

    // MARK: - WebDAV 原语

    private static func request(
        _ method: String, _ url: URL, _ cfg: Config,
        body: Data? = nil, depth: String? = nil
    ) async -> (status: Int, data: Data?) {
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = method
        if let depth { req.addValue(depth, forHTTPHeaderField: "Depth") }
        let auth = "\(cfg.user):\(cfg.pass)".data(using: .utf8)?.base64EncodedString() ?? ""
        req.addValue("Basic \(auth)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.addValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            return ( (resp as? HTTPURLResponse)?.statusCode ?? 0, data )
        } catch {
            return (0, nil)
        }
    }

    private static func normalizedBase(_ cfg: Config) -> URL? {
        var s = cfg.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.hasPrefix("http") { s = "https://" + s }
        if !s.hasSuffix("/") { s += "/" }
        return URL(string: s)
    }

    static func testConnection(_ cfg: Config) async -> Bool {
        guard let base = normalizedBase(cfg) else { return false }
        let (status, _) = await request("PROPFIND", base, cfg, depth: "0")
        return (200...299).contains(status) || status == 207
    }

    private static func ensureFolder(_ cfg: Config) async {
        guard let base = normalizedBase(cfg) else { return }
        let folder = base.appendingPathComponent("EnhanceComic")
        // 已存在时 MKCOL 会报 405，忽略即可 —— 目的只是保证目录在
        _ = await request("MKCOL", folder, cfg)
    }

    // MARK: - 上传 / 下载

    /// 导出当前数据并上传。返回 (是否成功, 导出的记录条数 / 订阅条数)。
    static func upload(
        _ cfg: Config, records: [OnlineRecord], subs: [UpdateWatcher.Sub]
    ) async -> Result<(Int, Int), Error> {
        await ensureFolder(cfg)
        guard let base = normalizedBase(cfg) else {
            return .failure(NSError(domain: "webdav", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "服务器地址不合法"]))
        }
        let bundle = Bundle(records: records, subs: subs)
        guard let data = try? JSONEncoder().encode(bundle) else {
            return .failure(NSError(domain: "webdav", code: -2,
                userInfo: [NSLocalizedDescriptionKey: "备份打包失败"]))
        }
        let (status, _) = await request("PUT", base.appendingPathComponent(filePath), cfg, body: data)
        guard (200...299).contains(status) else {
            return .failure(NSError(domain: "webdav", code: status,
                userInfo: [NSLocalizedDescriptionKey: "上传失败（HTTP \(status)）：检查地址/账号/应用密码，以及目录是否可写"]))
        }
        return .success((records.count, subs.count))
    }

    /// 下载备份并解码（不做合并，合并由调用方决定）。
    static func download(_ cfg: Config) async -> Result<Bundle, Error> {
        guard let base = normalizedBase(cfg) else {
            return .failure(NSError(domain: "webdav", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "服务器地址不合法"]))
        }
        let (status, data) = await request("GET", base.appendingPathComponent(filePath), cfg)
        guard (200...299).contains(status), let data, !data.isEmpty else {
            return .failure(NSError(domain: "webdav", code: status,
                userInfo: [NSLocalizedDescriptionKey: status == 404
                    ? "云端还没有备份（先上传一次）"
                    : "下载失败（HTTP \(status)）"]))
        }
        do {
            return .success(try JSONDecoder().decode(Bundle.self, from: data))
        } catch {
            return .failure(NSError(domain: "webdav", code: -3,
                userInfo: [NSLocalizedDescriptionKey: "备份文件解析失败：\(error.localizedDescription)"]))
        }
    }

    /// 一键恢复：下载 + 按「时间戳新者胜」合并进本机。返回描述文本。
    static func restoreAndMerge(
        _ cfg: Config, ui: UiStore, watcher: UpdateWatcher
    ) async -> String {
        let result = await download(cfg)
        switch result {
        case .failure(let e):
            return e.localizedDescription
        case .success(let bundle):
            // mergeHistory / mergeSubs 都在主 actor（UI 数据），切过去执行
            let (mr, ms) = await MainActor.run {
                (ui.mergeHistory(bundle.records), watcher.mergeSubs(bundle.subs))
            }
            return "恢复完成：阅读记录合并 \(mr) 条 · 追更合并 \(ms) 个"
        }
    }
}
