import Foundation
import Security

/// API tokens live in the login keychain, one per data source
/// (service "tesla-status", account "ha" / "tessie" / "teslemetry").
enum Keychain {
    static let service = "tesla-status"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func get(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ account: String, _ value: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        if value.isEmpty { return true }
        var add = query(account)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrLabel as String] = "Tesla Status (\(account))"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
