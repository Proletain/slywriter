import Foundation
import Security

/// Legacy Keychain reader used **once** when migrating to `SecretsStore` (`secrets.json`).
/// Never writes to Keychain and is never called once `secrets.json` exists.
enum APIKeyVault {
    static func loadAllLegacyKeys(_ providerIDs: [String]) -> [String: String] {
        var found: [String: String] = [:]
        for id in providerIDs {
            if let value = loadExact(account: "slywriter.ai.\(id)") {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    found[id] = trimmed
                }
            }
        }
        return found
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
}