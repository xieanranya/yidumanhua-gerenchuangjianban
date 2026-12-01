import Security
import UIKit

/// 源数据的 Keychain 镜像：解决「卸载重装掉登录」。
///
/// 背景：源的登录态（__logged）、网页登录 Cookie 副本（__webviewCookie）、
/// 引擎 Cookie 表（source_cookies）全部存 UserDefaults —— **iOS 卸载 App 时
/// 会连 UserDefaults 一起清掉**，而本 App 用免费签名（7 天过期），
/// 用户经常卸载重装 → 每次装完全部源变回「未登录」。
///
/// Keychain 不受卸载影响（同 bundle id 重装后仍可读），所以把引擎 KV
/// 的每次写入镜像一份到 Keychain；读取时 UserDefaults 没有就从这里回灌。
/// 退出登录走 deleteData / saveData(null) → 两边一起删，不会复活已退出的会话。
enum KeychainKV {

    private static let service = "com.enhance.comic.srcdata"

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// 写入（value 为 nil 等同删除）
    static func set(_ account: String, _ value: Any?) {
        if value == nil || value is NSNull {
            delete(account)
            return
        }
        guard JSONSerialization.isValidJSONObject([value!]) || value is String || value is NSNumber || value is Bool else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: [value!], options: [.fragmentsAllowed]) else { return }
        SecItemDelete(baseQuery(account) as CFDictionary)
        var q = baseQuery(account)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    /// 读取（取不到返回 nil）
    static func get(_ account: String) -> Any? {
        var q = baseQuery(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data
        else { return nil }
        let arr = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [Any]
        return arr?.first
    }

    static func delete(_ account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    /// UserDefaults 读不到时从 Keychain 回灌（把值写回 UserDefaults 再返回）。
    /// 引擎每次 load_data / load_setting / isLogged 都走这里，装回 App 后第一读即恢复。
    static func hydrate(_ account: String, into defaults: UserDefaults) -> Any? {
        guard let v = get(account), !(v is NSNull) else { return nil }
        defaults.set(v, forKey: account)
        return v
    }
}
