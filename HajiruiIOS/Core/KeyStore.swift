import Foundation
import Security

/// 会话与密钥落地：Keychain（对应安卓端 KeystoreBox）
struct KeyStore {
    static let service = "com.inkedus.hajirui.session"

    static func save(_ data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

struct StoredSession: Codable {
    var phone: String = ""
    var accessToken: String = ""
    var refreshToken: String = ""
    var secretKey: String = ""
    var mobileModel: String = "iPhone"
    var sysVersion: String = "16"
    var controlPassword: String = ""
    var vin: String = ""
    var deviceId: String = ""

    static func load() -> StoredSession {
        guard let data = KeyStore.load(account: "session"),
              let s = try? JSONDecoder().decode(StoredSession.self, from: data) else { return StoredSession() }
        return s
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        KeyStore.save(data, account: "session")
    }
}
