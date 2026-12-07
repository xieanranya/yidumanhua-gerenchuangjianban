import Foundation
import zlib
import JavaScriptCore
import CommonCrypto
import UIKit

/// 漫画源引擎（iOS 侧宿主）
///
/// 源是 JS 脚本，跑在系统自带的 JavaScriptCore 里（不引第三方解释器）。
/// 桥的关键是**同步**：源脚本里 `sendMessage({method:'http'})` 是同步调用，
/// 所以给 JSC 注入一个 `@convention(block)` 的 `__hostCall`，它在 JS 线程上同步返回。
///
/// 一个坑：JSC 的 Promise 微任务不会自己跑，必须反复 evaluateScript 才能排空，
/// 所以等待结果时在同一个串行队列上泵一下（pump）。
final class SourceEngine {
    static let shared = SourceEngine()

    private let queue = DispatchQueue(label: "com.enhance.comic.source-engine")
    private var ctx: JSContext?
    private var booted = false
    private var events: [String: [String: Any]] = [:]
    private let defaults = UserDefaults.standard

    private init() {}

    private struct HostError: Error, CustomStringConvertible {
        let msg: String
        var description: String { msg }
    }

    // MARK: - 启动

    func start() async -> Bool {
        await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: self.bootLocked()) }
        }
    }

    private func bootLocked() -> Bool {
        if booted { return true }
        guard let js = JSContext() else { return false }
        js.exceptionHandler = { _, err in
            NSLog("[source] JS 异常: %@", err?.toString() ?? "?")
        }

        // 同步桥：JS -> 原生。原生只负责“返回一段 JSON 文本”，
        // 拆包装（{v:...} / __err / bytes）交给下面注入的 JS 前置做——
        // 跟安卓侧 HOSTCALL_PRELUDE 完全一致，别在这里返回解好的对象：
        // 之前就是在原生这层直接回了 {v:...}，JS 那边当成结果用，
        // 于是 res.status 变 undefined，而 !!{v:null} 恒为真（所有源都显示已登录）。
        let hostRaw: @convention(block) (JSValue?) -> JSValue? = { [weak js] msg in
            guard let js else { return nil }
            let json = msg?.toString() ?? "{}"
            let out = self.handleHostCall(json)
            return JSValue(object: out, in: js)
        }
        js.setObject(hostRaw, forKeyedSubscript: "__hostRaw" as NSString)

        // 异步事件：任务结果回传
        let hostEvent: @convention(block) (JSValue?) -> Void = { [weak self] o in
            guard let self, let dict = o?.toDictionary() as? [String: Any] else { return }
            let id = dict["id"] as? String ?? ""
            guard !id.isEmpty else { return }
            if id == "route_state" {
                if let data = dict["data"], JSONSerialization.isValidJSONObject(data),
                   let raw = try? JSONSerialization.data(withJSONObject: data) {
                    self.defaults.set(String(data: raw, encoding: .utf8), forKey: "source_route_state")
                }
                return
            }
            self.events[id] = dict
        }
        js.setObject(hostEvent, forKeyedSubscript: "__hostEvent" as NSString)

        guard let bundleURL = resourceURL("bundle", "js"),
              let source = try? String(contentsOf: bundleURL, encoding: .utf8) else {
            NSLog("[source] 找不到 bundle.js")
            return false
        }
        js.evaluateScript(source)
        js.evaluateScript(Self.hostBridgeJS)
        js.evaluateScript("SourceEngine.setEventSink(function(o){ __hostEvent(o); })")

        js.evaluateScript("SourceEngine.init(\(jsLiteral(routesJson())), \(jsLiteral(defaults.string(forKey: "source_route_state"))))")
        js.evaluateScript("SourceEngine.boot()")

        ctx = js
        booted = true
        return true
    }

    /// JSC 里没有 window / console。桥的拆包装与二进制转换都在引擎 prelude 里做（两端共用），
    /// 这里只补 JSC 缺的全局对象。
    private static let hostBridgeJS = """
    (function () {
      var g = (typeof globalThis !== 'undefined') ? globalThis : this;
      if (typeof g.console === 'undefined') {
        g.console = { log: function () {}, error: function () {}, warn: function () {}, info: function () {} };
      }
    })();
    """

    /// 资源可能在 bundle 根目录，也可能被保留在 Resources/ 子目录里（看 Xcode 怎么同步的）
    private func resourceURL(_ name: String, _ ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Resources")
    }

    private func routesJson() -> String {
        guard let url = resourceURL("routes", "json"),
              let s = try? String(contentsOf: url, encoding: .utf8) else {
            return "{\"sources\":[]}"
        }
        return s
    }

    /// Swift 字符串 -> 安全的 JS 字面量
    private func jsLiteral(_ s: String?) -> String {
        guard let s else { return "null" }
        guard let data = try? JSONSerialization.data(withJSONObject: [s]),
              let arr = String(data: data, encoding: .utf8) else { return "null" }
        return String(arr.dropFirst().dropLast())
    }

    // MARK: - 对外 API

    func sources() async -> [[String: Any]] {
        (await syncCall("sources") as? [[String: Any]]) ?? []
    }

    func search(key: String, keyword: String, options: String, page: Int) async -> [String: Any] {
        await asyncCall("search", [jsLiteral(key), jsLiteral(keyword), jsLiteral(options), "\(page)"])
    }

    func explore(key: String, index: Int = 0) async -> [String: Any] {
        // 探索页：与首页/发现页的超时对齐（12 秒），超时后尽快释放引擎队列，
        // 不让失败的探索把排在后面的请求（排行榜等）堵死
        await asyncCall("explore", [jsLiteral(key), "\(index)"], timeout: 14)
    }

    func detail(key: String, id: String) async -> [String: Any] {
        // 30 秒没回来就给结果：转圈必须能变成「看得懂的失败 + 重试」
        await asyncCall("detail", [jsLiteral(key), jsLiteral(id)], timeout: 30)
    }

    func pages(key: String, comicId: String, epId: String) async -> [String: Any] {
        await asyncCall("pages", [jsLiteral(key), jsLiteral(comicId), jsLiteral(epId)])
    }

    /// 惰性取图：解第 index 页的真地址（E-Hentai 这类一页一次 API 的源用）
    func pageImage(key: String, comicId: String, epId: String, index: Int) async -> [String: Any] {
        await asyncCall("pageImage", [jsLiteral(key), jsLiteral(comicId), jsLiteral(epId), "\(index)"])
    }

    func login(key: String, user: String, password: String) async -> [String: Any] {
        await asyncCall("login", [jsLiteral(key), jsLiteral(user), jsLiteral(password)])
    }

    func logout(key: String) async -> [String: Any] {
        await asyncCall("logout", [jsLiteral(key)])
    }

    /// 网页登录：把 WKWebView 里登录成功后拿到的 Cookie 交给引擎（绅士漫画要过滑块）。
    func loginWithCookieString(key: String, url: String, cookie: String) async -> [String: Any] {
        await asyncCall(
            "loginWithCookieString",
            [jsLiteral(key), jsLiteral(url), jsLiteral(cookie)],
            timeout: 20
        )
    }

    /// 账号页：登录态 + 源自己声明的信息项（account.infoItems）
    func account(key: String) async -> [String: Any] {
        await asyncCall("account", [jsLiteral(key)])
    }

    /// 排行榜能力：该源的排行选项 [{value,text}]；源网站没有排行接口返回空数组
    func rankOptions(key: String) async -> [[String: Any]] {
        (await syncCall("rankOptions", [jsLiteral(key)]) as? [[String: Any]]) ?? []
    }

    /// 拉一份排行榜（option 来自 rankOptions 的 value）
    func rank(key: String, option: String, page: Int = 1) async -> [String: Any] {
        await asyncCall("rank", [jsLiteral(key), jsLiteral(option), "\(page)"], timeout: 30)
    }

    /// 源收藏列表（需登录；未登录时源抛中文错误原样透出）
    func favorites(key: String, page: Int = 1) async -> [String: Any] {
        await asyncCall("favorites", [jsLiteral(key), "\(page)"], timeout: 30)
    }

    /// 收藏 / 取消收藏（详情页 ♥ 按钮）
    func addFavorite(key: String, id: String, adding: Bool) async -> [String: Any] {
        await asyncCall("addFavorite", [jsLiteral(key), jsLiteral(id), "\(adding)"], timeout: 30)
    }

    /// 详情页评论列表（detail.canComment 的源才可用）
    func comments(key: String, comicId: String, page: Int) async -> [String: Any] {
        await asyncCall("comments", [jsLiteral(key), jsLiteral(comicId), "\(page)"], timeout: 30)
    }

    /// 通用源方法调用（禁漫签到这类「源自己暴露的能力」）。
    /// 源 throw 的错误会在返回的 error 字段里原样带出。
    func invoke(key: String, method: String, args: [Any] = [], timeout: TimeInterval = 30) async -> [String: Any] {
        let argsJson: String
        if let d = try? JSONSerialization.data(withJSONObject: args),
           let s = String(data: d, encoding: .utf8) {
            argsJson = s
        } else {
            argsJson = "[]"
        }
        return await asyncCall("invoke", [jsLiteral(key), jsLiteral(method), jsLiteral(argsJson)], timeout: timeout)
    }

    // MARK: - KV 直读（宿主 UI 要看源的数据/设置，不经 JS）

    /// 源 saveData 写的 KV（d_<key>_<field>）。比如禁漫的 lastCheckInDate。
    func kvData(_ key: String, _ field: String) -> Any? {
        defaults.object(forKey: "d_\(key)_\(field)")
    }

    /// 源 loadSetting 读的 KV（s_<key>_<field>）。
    func kvSetting(_ key: String, _ field: String) -> Any? {
        defaults.object(forKey: "s_\(key)_\(field)")
    }

    /// 写源的设置（源下次 loadSetting 就能读到）。注意设置名必须和源里 settings 声明的一致。
    func setKvSetting(_ key: String, _ field: String, _ value: Any) {
        defaults.set(value, forKey: "s_\(key)_\(field)")
    }

    /// 删掉一个设置 = 恢复源里的默认值。
    func removeKvSetting(_ key: String, _ field: String) {
        defaults.removeObject(forKey: "s_\(key)_\(field)")
    }

    // MARK: - 调 JS

    private func syncCall(_ method: String, _ args: [String] = []) async -> Any? {
        await withCheckedContinuation { cont in
            queue.async {
                guard self.bootLocked(), let js = self.ctx else { cont.resume(returning: nil); return }
                let expr = "JSON.stringify(SourceEngine.\(method)(\(args.joined(separator: ","))))"
                let s = js.evaluateScript(expr)?.toString() ?? ""
                cont.resume(returning: Self.parseJSON(s))
            }
        }
    }

    private func asyncCall(_ method: String, _ args: [String], timeout: TimeInterval = 45) async -> [String: Any] {
        await withCheckedContinuation { cont in
            queue.async {
                guard self.bootLocked(), let js = self.ctx else {
                    cont.resume(returning: ["ok": false, "error": "引擎未启动"]); return
                }
                let id = js.evaluateScript("SourceEngine.\(method)(\(args.joined(separator: ",")))")?.toString() ?? ""
                guard !id.isEmpty, id != "undefined" else {
                    cont.resume(returning: ["ok": false, "error": "引擎未返回任务号"]); return
                }
                let deadline = Date().addingTimeInterval(timeout)
                while Date() < deadline {
                    if let evt = self.events.removeValue(forKey: id) {
                        cont.resume(returning: evt); return
                    }
                    // JSC 的 Promise 微任务必须靠重新进入 JS 引擎才排空
                    js.evaluateScript("0")
                    Thread.sleep(forTimeInterval: 0.012)
                }
                cont.resume(returning: ["ok": false, "error": "超时（\(Int(timeout)) 秒）"])
            }
        }
    }

    private static func parseJSON(_ s: String) -> Any? {
        guard !s.isEmpty, s != "null", s != "undefined",
              let data = s.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    // MARK: - 同步宿主方法

    private func handleHostCall(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let msg = obj as? [String: Any] else {
            return "{\"__err\":\"bad json\"}"
        }
        do {
            let raw = try dispatch(msg)
            let wrapped: [String: Any] = ["v": Self.jsonSafe(raw)]
            let d = try JSONSerialization.data(withJSONObject: wrapped)
            return String(data: d, encoding: .utf8) ?? "{\"v\":null}"
        } catch {
            let d = try? JSONSerialization.data(withJSONObject: ["__err": "\(error)"])
            return d.flatMap { String(data: $0, encoding: .utf8) } ?? "{\"__err\":\"error\"}"
        }
    }

    /// JSON 表达不了二进制：统一转成 {"__b64":"..."}，由引擎 prelude 还原成 Uint8Array。
    /// 之前这里直接回 Data，JSONSerialization 直接抛错 —— 表现为 jm 签名、拷贝正文解密全失败。
    private static func jsonSafe(_ v: Any?) -> Any {
        switch v {
        case let d as Data: return ["__b64": d.base64EncodedString()]
        case let a as [UInt8]: return ["__b64": Data(a).base64EncodedString()]
        default: return v ?? NSNull()
        }
    }

    /// KV 必须按源隔离：prelude 每个请求都带 key（源自己的 key）。
    /// 不加前缀的话「登录了 A 源」会让 B 源也显示已登录，两个源的 token 还会互相覆盖。
    private func kvKey(_ msg: [String: Any], _ prefix: String, _ field: String) -> String {
        let src = (msg["key"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "default"
        return prefix + src + "_" + (msg[field] as? String ?? "")
    }

    private func dispatch(_ msg: [String: Any]) throws -> Any? {
        let method = msg["method"] as? String ?? ""
        switch method {
        case "http":
            return try http(msg)
        case "convert":
            return try convert(msg)
        case "cookie":
            return cookie(msg)
        case "load_data":
            let dk = kvKey(msg, "d_", "data_key")
            if let v = defaults.object(forKey: dk) { return v }
            // 卸载重装后 UserDefaults 被清 → 从 Keychain 回灌（登录态/Cookie 都在这）
            return KeychainKV.hydrate(dk, into: defaults)
        case "save_data":
            // 源里 saveData(key, null) 是「删掉这项」的写法（wnacg logout 就这么用），
            // UserDefaults 不能存 null —— 直接 set 会抛 NSException 把 App 干崩
            // （「App 已被终止」就是它）。null 一律转成删除。
            let dk = kvKey(msg, "d_", "data_key")
            let dv = msg["data"]
            if dv == nil || dv is NSNull {
                defaults.removeObject(forKey: dk)
                KeychainKV.delete(dk)
            } else {
                defaults.set(dv, forKey: dk)
                KeychainKV.set(dk, dv)
            }
            return nil
        case "delete_data":
            let ddk = kvKey(msg, "d_", "data_key")
            defaults.removeObject(forKey: ddk)
            KeychainKV.delete(ddk)
            return nil
        case "load_setting":
            let sk = kvKey(msg, "s_", "setting_key")
            if let v = defaults.object(forKey: sk) { return v }
            return KeychainKV.hydrate(sk, into: defaults)
        case "save_setting":
            let sk = kvKey(msg, "s_", "setting_key")
            let sv = msg["value"]
            if sv == nil || sv is NSNull {
                defaults.removeObject(forKey: sk)
                KeychainKV.delete(sk)
            } else {
                defaults.set(sv, forKey: sk)
                KeychainKV.set(sk, sv)
            }
            return nil
        case "isLogged":
            // 登录态只有一处真相：引擎写的 d_<key>___logged。
            // 原来读 logged_<key>（从来没人写）→ 恒 false，源里的 this.isLogged 永远「没登录」。
            let k = (msg["key"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "default"
            let lk = "d_\(k)___logged"
            if defaults.object(forKey: lk) != nil { return true }
            // 卸载重装后从 Keychain 回灌（Keychain 不随卸载清除）
            return KeychainKV.hydrate(lk, into: defaults) != nil
        case "UI":
            return (msg["function"] as? String) == "showDialog" ? 0 : nil
        case "random":
            let lo = (msg["min"] as? Double) ?? 0
            let hi = (msg["max"] as? Double) ?? 1
            return lo + Double.random(in: 0..<1) * (hi - lo)
        case "uuid":
            return UUID().uuidString
        case "delay":
            return nil
        case "getPlatform":
            return "ios"
        case "getLocale":
            return "zh"
        case "log":
            return nil
        case "jm_ui":
            // 禁漫会问宿主「有没有原生 UI 增强」，回 false 让它用源自带的默认 UI。
            // 不认这个方法会抛「未实现的宿主方法」，源的 ui getter 直接炸。
            return false
        case "htmanga_state":
            // 绅士漫画问「现在用哪个 API 域名」。
            // 1.9.14 之后没有线路层了，域名交给 prelude 的别名表改写；
            // 这里只把老版本升级残留在 source_route_state 里的 host 当线索回一次，
            // 拿不到就回空，让源用它自己的 fallback。全新安装永远是空。
            let key = msg["key"] as? String ?? "htmanga"
            if let raw = defaults.string(forKey: "source_route_state"),
               let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let st = obj["state"] as? [String: Any],
               let me = st[key] as? [String: Any],
               let host = me["host"] as? String, !host.isEmpty {
                return ["baseUrl": "https://\(host)"]
            }
            return [:]
        default:
            throw HostError(msg: "未实现的宿主方法: \(method)")
        }
    }

    // MARK: - HTTP（同步，供 JS 线程调用）

    private func http(_ msg: [String: Any]) throws -> [String: Any] {
        let rawUrl = Self.normalizeUrl(msg["url"] as? String ?? "")
        guard let url = URL(string: rawUrl) else {
            return ["status": 0, "headers": [String: String](), "body": "", "error": "bad url"]
        }
        var req = URLRequest(url: url)
        req.httpMethod = (msg["http_method"] as? String ?? "GET").uppercased()
        // 被墙的域名是「不发 RST、直接没响应」，只能靠超时结束。多个源在 JS 里是排队跑的，
        // 30 秒 × 几个源 = 发现页要等一分多钟，所以收到 15 秒（正常站点握手都在 1 秒内）。
        req.timeoutInterval = 15

        if let headers = msg["headers"] as? [String: Any] {
            for (k, v) in headers {
                let lk = k.lowercased()
                if lk == "accept-encoding" || lk == "connection" ||
                    lk == "content-length" || lk == "host" { continue }
                req.setValue("\(v)", forHTTPHeaderField: k)
            }
        }
        if req.value(forHTTPHeaderField: "User-Agent") == nil {
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 " +
                         "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
        }
        let host = url.host ?? ""
        var cookie = cookies(for: host).map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        // 兜底：网页登录的 Cookie 串直存（d_<key>__webviewCookie）。jar / HTTPCookieStorage
        // 这条链有过「写进去读出来是空」的静默失败，源自己的会话就丢了。这里 jar 空
        // 而源有 webviewCookie 时直接用它 —— 登录态永不丢。
        if cookie.isEmpty, let srcKey = msg["key"] as? String, !srcKey.isEmpty {
            if let saved = defaults.string(forKey: "d_\(srcKey)__webviewCookie"), !saved.isEmpty {
                cookie = saved
            }
        }
        if !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }

        if let data = msg["data"], !(data is NSNull), req.httpMethod != "GET" {
            if let s = data as? String {
                req.httpBody = s.data(using: .utf8)
            } else if let o = data as? [String: Any], let b = o["__b64"] as? String,
                      let d = Data(base64Encoded: b) {
                req.httpBody = d
            } else if let d = try? JSONSerialization.data(withJSONObject: data) {
                req.httpBody = d
            }
        }

        var status = 0
        var body = Data()
        var respHeaders: [String: String] = [:]
        let sem = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: req) { data, resp, _ in
            if let h = resp as? HTTPURLResponse {
                status = h.statusCode
                for (k, v) in h.allHeaderFields {
                    respHeaders["\(k)"] = "\(v)"
                }
            }
            body = data ?? Data()
            sem.signal()
        }
        task.resume()
        sem.wait()

        let wantBytes = (msg["bytes"] as? Bool) ?? false
        // 二进制不直接塞进 JSON（会变成乱码字符串），统一走 {"__b64":...}
        let bodyValue: Any = wantBytes
            ? ["__b64": body.base64EncodedString()]
            : (String(data: body, encoding: .utf8) ?? "")
        return ["status": status, "headers": respHeaders, "body": bodyValue]
    }

    private static func normalizeUrl(_ u: String) -> String {
        // URL 里的中文必须先变成 %XX，否则 URL(string:) 直接返回 nil（安卓那边是 400）。
        // 只转空格和非 ASCII；/ : ? & = # 这些结构字符要原样保留，不能整体转义。
        var out = ""
        out.reserveCapacity(u.count + 16)
        for byte in u.utf8 {
            if byte > 0x20 && byte < 0x7F {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    // MARK: - Cookie

    private func cookieStore() -> [String: [String: String]] {
        if let d = defaults.dictionary(forKey: "source_cookies") as? [String: [String: String]] { return d }
        // 卸载重装后 UserDefaults 被清 → 从 Keychain 回灌引擎 Cookie 表
        if let kc = KeychainKV.get("source_cookies") as? [String: [String: String]] {
            defaults.set(kc, forKey: "source_cookies")
            return kc
        }
        return [:]
    }

    /// Cookie 表统一写入口：UserDefaults + Keychain 镜像（卸载重装不掉 Cookie）
    private func saveCookieStore(_ store: [String: [String: String]]) {
        defaults.set(store, forKey: "source_cookies")
        KeychainKV.set("source_cookies", store)
    }

    /// Cookie 表按 host 存，但源给的 domain 常是 `.e-hentai.org` 这种父域，
    /// 请求却发到 forums.e-hentai.org，所以取的时候必须做后缀匹配。
    private func hostMatch(_ host: String, _ jarKey: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: .whitespaces)
        var k = jarKey.lowercased().trimmingCharacters(in: .whitespaces)
        while k.hasPrefix(".") { k.removeFirst() }
        if h.isEmpty || k.isEmpty { return false }
        return h == k || h.hasSuffix(".\(k)")
    }

    private func cookies(for host: String) -> [String: String] {
        var out: [String: String] = [:]
        let store = cookieStore()
        // 更精确的 host 先写入，父域后写、不覆盖
        for key in store.keys.sorted(by: { $0.count > $1.count }) where hostMatch(host, key) {
            for (n, v) in store[key] ?? [:] where out[n] == nil { out[n] = v }
        }
        // 站点用 Set-Cookie 下发的（拷贝登录页的 csrftoken 这种）不在我们的表里，
        // 由 URLSession 存在 HTTPCookieStorage。getCookies 必须能看见它们，
        // 否则源拿不到 csrftoken，登录 POST 会被站点拒。
        // 注意不能用 cookies(for: url)：它按 domain+path+secure 精确匹配，
        // 网页登录写进来的会话 Cookie（带 path / SameSite 属性）经常被漏掉 ——
        // nhentai 登录「写进去读出来是空」就是它。改成全量取回再按 host 后缀过滤。
        if let shared = HTTPCookieStorage.shared.cookies {
            for c in shared {
                var d = c.domain.lowercased()
                while d.hasPrefix(".") { d.removeFirst() }
                if hostMatch(host, d) && out[c.name] == nil { out[c.name] = c.value }
            }
        }
        return out
    }

    private func saveCookie(host: String, setCookie: String) {
        let first = setCookie.split(separator: ";").first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard let eq = first.firstIndex(of: "=") else { return }
        let name = String(first[first.startIndex..<eq])
        let value = String(first[first.index(after: eq)...])
        var store = cookieStore()
        var jar = store[host] ?? [:]
        jar[name] = value
        store[host] = jar
        saveCookieStore(store)
    }

    private func cookie(_ msg: [String: Any]) -> Any? {
        let host = URL(string: msg["url"] as? String ?? "")?.host ?? ""
        switch msg["function"] as? String ?? "" {
        case "get":
            return cookies(for: host).map { ["name": $0.key, "value": $0.value, "domain": host] }
        // 源会自己塞 Cookie：E-Hentai 校验前先 setCookies 写入 4 个值，拷贝登录成功
        // 也写 token/name/user_id。这里以前没有 set 分支，等于把这些 Cookie 丢掉，
        // 表现就是「Cookie 填对了也提示无效」。
        case "set":
            var store = cookieStore()
            var jar = store[host] ?? [:]
            for c in (msg["cookies"] as? [[String: Any]]) ?? [] {
                guard let n = c["name"] as? String, !n.isEmpty else { continue }
                let v = (c["value"] as? String) ?? ""
                jar[n] = v
                // 同时写进 URLSession 的 Cookie 存储：http() 里我们只塞 Cookie 头，
                // 但重定向/后续请求走的是 URLSession，两边得一致。
                var d = (c["domain"] as? String) ?? host
                if d.isEmpty { d = host }
                if !d.hasPrefix(".") { d = ".\(d)" }
                let props: [HTTPCookiePropertyKey: Any] = [
                    .name: n, .value: v, .domain: d, .path: "/",
                ]
                if let hc = HTTPCookie(properties: props) {
                    HTTPCookieStorage.shared.setCookie(hc)
                }
            }
            store[host] = jar
            saveCookieStore(store)
            return nil
        case "delete":
            var store = cookieStore()
            let names = (msg["names"] as? [Any])?.compactMap { $0 as? String } ?? []
            for key in store.keys.filter({ hostMatch(host, $0) }) {
                if names.isEmpty {
                    store.removeValue(forKey: key)
                } else {
                    var jar = store[key] ?? [:]
                    for n in names { jar.removeValue(forKey: n) }
                    store[key] = jar
                }
            }
            saveCookieStore(store)
            // URLSession 那份也要清，否则「退出登录」之后请求还带着旧 Cookie
            if let all = HTTPCookieStorage.shared.cookies {
                for c in all {
                    var d = c.domain.lowercased()
                    while d.hasPrefix(".") { d.removeFirst() }
                    let hit = hostMatch(host, d) || hostMatch(d, host)
                    if !hit { continue }
                    if names.isEmpty || names.contains(c.name) {
                        HTTPCookieStorage.shared.deleteCookie(c)
                    }
                }
            }
            return nil
        default:
            return nil
        }
    }

    // MARK: - convert

    private func convert(_ msg: [String: Any]) throws -> Any? {
        let type = (msg["type"] as? String ?? "").lowercased()
        let encode = (msg["isEncode"] as? Bool) ?? false

        func bytes(_ v: Any?) -> Data {
            if let s = v as? String { return Data(s.utf8) }
            if let d = v as? Data { return d }
            if let a = v as? [Int] { return Data(a.map { UInt8(truncatingIfNeeded: $0) }) }
            if let a = v as? [UInt8] { return Data(a) }
            // 引擎把 Uint8Array 打包成 {"__b64":"..."} 传下来
            if let o = v as? [String: Any], let b = o["__b64"] as? String,
               let d = Data(base64Encoded: b) { return d }
            return Data()
        }
        let value = bytes(msg["value"])

        switch type {
        case "utf8":
            return encode ? value : (String(data: value, encoding: .utf8) ?? "")
        case "gbk":
            if encode { return value }
            let enc = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            return String(data: value, encoding: String.Encoding(rawValue: enc)) ?? ""
        case "base64":
            return encode ? value.base64EncodedString()
                : (Data(base64Encoded: msg["value"] as? String ?? "") ?? Data())
        case "md5":
            return Self.md5(value)
        case "sha1":
            return Self.hash(value, .sha1)
        case "sha256":
            return Self.hash(value, .sha256)
        case "sha512":
            return Self.hash(value, .sha512)
        case "hmac":
            let key = bytes(msg["key"])
            let out = Self.hmac(key: key, data: value,
                                alg: (msg["hash"] as? String ?? "sha256").lowercased())
            return (msg["isString"] as? Bool) == true ? out.hexString : out
        case "aes-ecb":
            return try Self.aes(value, key: bytes(msg["key"]), iv: nil, encrypt: encode)
        case "aes-cbc":
            return try Self.aes(value, key: bytes(msg["key"]), iv: bytes(msg["iv"]), encrypt: encode)
        default:
            throw HostError(msg: "convert 未实现: \(type)")
        }
    }

    private enum HashAlg { case sha1, sha256, sha512 }

    private static func md5(_ d: Data) -> Data {
        var out = Data(count: Int(CC_MD5_DIGEST_LENGTH))
        out.withUnsafeMutableBytes { ob in
            d.withUnsafeBytes { db in
                _ = CC_MD5(db.baseAddress, CC_LONG(d.count), ob.baseAddress?.assumingMemoryBound(to: UInt8.self))
            }
        }
        return out
    }

    private static func hash(_ d: Data, _ alg: HashAlg) -> Data {
        switch alg {
        case .sha1:
            var out = Data(count: Int(CC_SHA1_DIGEST_LENGTH))
            out.withUnsafeMutableBytes { ob in
                d.withUnsafeBytes { db in
                    _ = CC_SHA1(db.baseAddress, CC_LONG(d.count), ob.baseAddress?.assumingMemoryBound(to: UInt8.self))
                }
            }
            return out
        case .sha256:
            var out = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
            out.withUnsafeMutableBytes { ob in
                d.withUnsafeBytes { db in
                    _ = CC_SHA256(db.baseAddress, CC_LONG(d.count), ob.baseAddress?.assumingMemoryBound(to: UInt8.self))
                }
            }
            return out
        case .sha512:
            var out = Data(count: Int(CC_SHA512_DIGEST_LENGTH))
            out.withUnsafeMutableBytes { ob in
                d.withUnsafeBytes { db in
                    _ = CC_SHA512(db.baseAddress, CC_LONG(d.count), ob.baseAddress?.assumingMemoryBound(to: UInt8.self))
                }
            }
            return out
        }
    }

    private static func hmac(key: Data, data: Data, alg: String) -> Data {
        let a: CCHmacAlgorithm
        let len: Int
        switch alg {
        case "sha1": a = CCHmacAlgorithm(kCCHmacAlgSHA1); len = Int(CC_SHA1_DIGEST_LENGTH)
        case "sha512": a = CCHmacAlgorithm(kCCHmacAlgSHA512); len = Int(CC_SHA512_DIGEST_LENGTH)
        case "md5": a = CCHmacAlgorithm(kCCHmacAlgMD5); len = Int(CC_MD5_DIGEST_LENGTH)
        default: a = CCHmacAlgorithm(kCCHmacAlgSHA256); len = Int(CC_SHA256_DIGEST_LENGTH)
        }
        var out = Data(count: len)
        out.withUnsafeMutableBytes { ob in
            key.withUnsafeBytes { kb in
                data.withUnsafeBytes { db in
                    CCHmac(a, kb.baseAddress, key.count, db.baseAddress, data.count, ob.baseAddress)
                }
            }
        }
        return out
    }

    private static func aes(_ data: Data, key: Data, iv: Data?, encrypt: Bool) throws -> Data {
        let keyLen = key.count
        guard keyLen == 16 || keyLen == 24 || keyLen == 32 else {
            throw HostError(msg: "AES key 长度不对: \(keyLen)")
        }
        // CommonCrypto 只有 kCCAlgorithmAES128 这一个算法标识（值就是 kCCAlgorithmAES），
        // 192/256 位是靠 key 长度区分的，没有单独的常量，写了会编译不过。
        let alg = CCAlgorithm(kCCAlgorithmAES128)
        var options = CCOptions(kCCOptionPKCS7Padding)
        if iv == nil { options |= CCOptions(kCCOptionECBMode) }

        var out = Data(count: data.count + kCCBlockSizeAES128)
        var moved = 0
        let status: CCCryptorStatus = out.withUnsafeMutableBytes { ob in
            data.withUnsafeBytes { db in
                key.withUnsafeBytes { kb in
                    if let iv {
                        return iv.withUnsafeBytes { ib in
                            CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), alg, options,
                                    kb.baseAddress, keyLen, ib.baseAddress,
                                    db.baseAddress, data.count,
                                    ob.baseAddress, ob.count, &moved)
                        }
                    }
                    return CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), alg, options,
                                   kb.baseAddress, keyLen, nil,
                                   db.baseAddress, data.count,
                                   ob.baseAddress, ob.count, &moved)
                }
            }
        }
        guard status == kCCSuccess else { throw HostError(msg: "AES 失败: \(status)") }
        return out.prefix(moved)
    }
}

private extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}


// MARK: - 外部源仓库（Aidoku wasm 运行时桥）

extension SourceEngine {
    /// 引擎是否已启动、可以进行外部源安装
    func wasmInstallSupport() -> Bool {
        var ok = false
        let sem = DispatchSemaphore(value: 0)
        queue.async {
            ok = self.bootLocked()
            sem.signal()
        }
        sem.wait()
        return ok
    }

    /// 用 JS 端的 readZip 解包 .aix，返回 JSON 文本：{ok, wasmB64, sourceJson, name, id, languages, urls}
    nonisolated func unzipAixSync(_ data: Data) -> String? {
        let sem = DispatchSemaphore(value: 0)
        var out: String?
        let b64 = data.base64EncodedString()
        queue.async {
            guard self.bootLocked(), let js = self.ctx else { sem.signal(); return }
            let expr = "JSON.stringify(SourceEngine.unzipAix(\(self.jsLiteral(b64))))"
            out = js.evaluateScript(expr)?.toString()
            sem.signal()
        }
        sem.wait()
        return out
    }

    /// 引擎是否已启动、可以进行外部源安装（异步版，主线程安全）
    func wasmInstallSupportAsync() async -> Bool {
        await withCheckedContinuation { cont in
            queue.async { cont.resume(returning: self.bootLocked()) }
        }
    }

    /// 用 JS 端的 readZip 解包 .aix（异步版，主线程安全）
    func unzipAixAsync(_ data: Data) async -> String? {
        await withCheckedContinuation { cont in
            queue.async {
                guard self.bootLocked(), let js = self.ctx else { cont.resume(returning: nil); return }
                let b64 = data.base64EncodedString()
                let expr = "JSON.stringify(SourceEngine.unzipAix(\(self.jsLiteral(b64))))"
                cont.resume(returning: js.evaluateScript(expr)?.toString())
            }
        }
    }

    /// 安装一个 Aidoku wasm 源并注册进引擎（返回 {ok, name, site, languages} 或 {ok:false, error}）
    func installAidoku(key: String, wasmB64: String, sourceJsonB64: String?, metaName: String) async -> [String: Any]? {
        let json = sourceJsonB64.flatMap { Data(base64Encoded: $0) }.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return await syncCall("installAidoku", [jsLiteral(key), jsLiteral(wasmB64), jsLiteral(json)]) as? [String: Any]
    }

    func removeExternalSource(key: String) {
        queue.async {
            _ = self.ctx?.evaluateScript("SourceEngine.removeExternalSource(\(self.jsLiteral(key)))")
        }
    }

    /// gzip/zlib 解压（源仓库 index.pb 索引用）
    func gunzipSync(_ data: Data) -> Data? {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            guard let src = raw.baseAddress, data.count > 0 else { return nil }
            var stream = z_stream()
            guard inflateInit2_(&stream, 47, zlibVersion(), Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
            defer { inflateEnd(&stream) }
            var out = Data()
            let chunk = 65536
            var buf = [UInt8](repeating: 0, count: chunk)
            stream.next_in = UnsafeMutableRawPointer(mutating: src).assumingMemoryBound(to: Bytef.self)
            stream.avail_in = UInt32(data.count)
            var produced = 0
            repeat {
                var status: Int32 = Z_OK
                buf.withUnsafeMutableBytes { (bp: UnsafeMutableRawBufferPointer) in
                    stream.next_out = bp.baseAddress?.assumingMemoryBound(to: Bytef.self)
                    stream.avail_out = UInt32(chunk)
                    status = inflate(&stream, Z_NO_FLUSH)
                    produced = chunk - Int(stream.avail_out)
                }
                if produced > 0 { out.append(buf, count: produced) }
                if status == Z_STREAM_END { return out }
                if status != Z_OK { return nil }
            } while stream.avail_in > 0 || produced == chunk
            return out
        }
    }
}
