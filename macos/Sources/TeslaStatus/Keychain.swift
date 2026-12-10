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

    /// Save a token, or delete it when empty. An existing item is updated in
    /// place, so a failed save (a denied keychain prompt, say) keeps the old token.
    @discardableResult
    static func set(_ account: String, _ value: String) -> Bool {
        if value.isEmpty {
            let st = SecItemDelete(query(account) as CFDictionary)
            let ok = st == errSecSuccess || st == errSecItemNotFound
            lastError = ok ? "" : describe(st)
            if !ok { NSLog("Keychain delete (%@): %@", account, lastError) }
            return ok
        }
        let data = Data(value.utf8)
        var st = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if st == errSecItemNotFound {
            var add = query(account)
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "Tesla Status (\(account))"
            st = SecItemAdd(add as CFDictionary, nil)
        }
        lastError = st == errSecSuccess ? "" : describe(st)
        if st != errSecSuccess { NSLog("Keychain save (%@): %@", account, lastError) }
        return st == errSecSuccess
    }
}
