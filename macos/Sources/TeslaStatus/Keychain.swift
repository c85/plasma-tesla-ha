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

    /// The last error, as a readable message, for Settings to show.
    nonisolated(unsafe) static var lastError = ""

    static func get(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        guard st == errSecSuccess, let data = out as? Data else {
            lastError = st == errSecItemNotFound ? "" : describe(st)
            if !lastError.isEmpty { NSLog("Keychain read (%@): %@", account, lastError) }
            return nil
        }
        lastError = ""
        return String(data: data, encoding: .utf8)
    }

    static func describe(_ st: OSStatus) -> String {
        let msg = (SecCopyErrorMessageString(st, nil) as String?) ?? "unknown error"
        return "\(msg) (\(st))"
    }

    @discardableResult
    static func set(_ account: String, _ value: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        if value.isEmpty { return true }
        var add = query(account)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrLabel as String] = "Tesla Status (\(account))"
        let st = SecItemAdd(add as CFDictionary, nil)
        lastError = st == errSecSuccess ? "" : describe(st)
        if st != errSecSuccess { NSLog("Keychain save (%@): %@", account, lastError) }
        return st == errSecSuccess
    }
}
