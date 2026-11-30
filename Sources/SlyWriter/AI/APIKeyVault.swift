import Foundation
import Security

enum APIKeyVault {
    static func save(_ key: String, provider: String) throws {
        let account = "slywriter.ai.\(provider)"
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(key.utf8)
        ]
        SecItemDelete(q as CFDictionary)
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw VaultError.store }
    }

    static func load(provider: String) -> String? {
        if let v = loadExact(account: "slywriter.ai.\(provider)") {
            return v
        }
        // Migrate legacy "sillytraven" keychain item to "dzmm" if present.
        if provider == "dzmm", let legacy = loadExact(account: "slywriter.ai.sillytraven") {
            try? save(legacy, provider: "dzmm")
            return legacy
        }
        return nil
    }

    private static func loadExact(account: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    enum VaultError: Error { case store }
}