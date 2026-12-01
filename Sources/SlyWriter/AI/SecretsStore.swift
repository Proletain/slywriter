import Foundation

/// Protocol abstracting token & visibility storage so `WorkspaceStore` and `CompletionClient` never touch Keychain directly.
protocol TokenStoring: AnyObject {
    func token(for providerID: String) -> String?
    @discardableResult
    func setToken(_ rawToken: String, for providerID: String) -> Bool
    var privateProvidersVisible: Bool { get }
    var lastError: String? { get }
}

/// Single local secrets file store (`~/Library/Application Support/SlyWriter/secrets.json`).
/// Reads once at launch into memory; never re-reads per request and never writes to macOS Keychain.
final class SecretsStore: TokenStoring {
    struct Payload: Codable, Equatable {
        var version: Int
        var keys: [String: String]
        var privateProvidersVisible: Bool
        var updatedAt: String

        init(
            version: Int = 1,
            keys: [String: String] = [:],
            privateProvidersVisible: Bool = false,
            updatedAt: String = SecretsStore.isoTimestamp()
        ) {
            self.version = version
            self.keys = keys
            self.privateProvidersVisible = privateProvidersVisible
            self.updatedAt = updatedAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            keys = try c.decodeIfPresent([String: String].self, forKey: .keys) ?? [:]
            privateProvidersVisible = try c.decodeIfPresent(Bool.self, forKey: .privateProvidersVisible) ?? false
            updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? SecretsStore.isoTimestamp()
        }
    }

    static let shared = SecretsStore()

    static var defaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("SlyWriter", isDirectory: true)
            .appendingPathComponent("secrets.json")
    }

    let fileURL: URL
    private(set) var keys: [String: String] = [:]
    private(set) var privateProvidersVisible: Bool = false
    private(set) var lastError: String?
    private(set) var didMigrateLegacyKeychainOnInit: Bool = false

    init(
        fileURL: URL = SecretsStore.defaultFileURL,
        legacyKeychainLoader: (([String]) -> [String: String])? = nil
    ) {
        self.fileURL = fileURL
        loadOnceAtLaunch(legacyKeychainLoader: legacyKeychainLoader ?? APIKeyVault.loadAllLegacyKeys)
    }

    func token(for providerID: String) -> String? {
        let norm = AISettings.normalizeProviderID(providerID)
        guard norm != APIConfig.ollamaProviderID else { return nil }
        return keys[norm]
    }

    @discardableResult
    func setToken(_ rawToken: String, for providerID: String) -> Bool {
        let norm = AISettings.normalizeProviderID(providerID)
        guard norm != APIConfig.ollamaProviderID else { return true }
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            keys.removeValue(forKey: norm)
        } else {
            keys[norm] = trimmed
        }
        return saveToDisk()
    }

    @discardableResult
    func setPrivateProvidersVisible(_ visible: Bool) -> Bool {
        privateProvidersVisible = visible
        return saveToDisk()
    }

    // MARK: - Launch Load & One-Time Migration

    private func loadOnceAtLaunch(legacyKeychainLoader: ([String]) -> [String: String]) {
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            do {
                let data = try Data(contentsOf: fileURL)
                let decoded = try JSONDecoder().decode(Payload.self, from: data)
                self.keys = Self.normalizeKeyMap(decoded.keys)
                self.privateProvidersVisible = decoded.privateProvidersVisible
                self.lastError = nil
            } catch {
                backupCorruptFile()
                self.keys = [:]
                self.privateProvidersVisible = false
                self.lastError = "Secrets file was corrupt or unreadable; backed up to \(fileURL.lastPathComponent).bak and started with empty keys."
            }
            return
        }

        // First launch without secrets.json: import known legacy Keychain accounts once.
        var candidateIDs = APIConfig.providers
            .map(\.id)
            .filter { $0 != APIConfig.ollamaProviderID }
        candidateIDs.append(APIConfig.legacySillyTravenProviderID)

        let imported = legacyKeychainLoader(candidateIDs)
        self.keys = Self.normalizeKeyMap(imported)
        self.privateProvidersVisible = false
        self.didMigrateLegacyKeychainOnInit = !self.keys.isEmpty
        _ = saveToDisk()
    }

    private func backupCorruptFile() {
        let fm = FileManager.default
        let backupURL = fileURL.appendingPathExtension("bak")
        try? fm.removeItem(at: backupURL)
        do {
            try fm.moveItem(at: fileURL, to: backupURL)
        } catch {
            try? fm.copyItem(at: fileURL, to: backupURL)
        }
    }

    @discardableResult
    private func saveToDisk() -> Bool {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

            let payload = Payload(
                version: 1,
                keys: keys,
                privateProvidersVisible: privateProvidersVisible,
                updatedAt: Self.isoTimestamp()
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(payload)
            try data.write(to: fileURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            lastError = nil
            return true
        } catch {
            lastError = "Failed to save secrets file: \(error.localizedDescription)"
            return false
        }
    }

    private static func normalizeKeyMap(_ raw: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        // Process legacy IDs first so an explicit normalized ID wins if both exist.
        let sortedPairs = raw.sorted { lhs, rhs in
            let lLegacy = lhs.key == APIConfig.legacySillyTravenProviderID
            let rLegacy = rhs.key == APIConfig.legacySillyTravenProviderID
            if lLegacy != rLegacy { return lLegacy }
            return lhs.key < rhs.key
        }
        for (rawID, rawVal) in sortedPairs {
            let norm = AISettings.normalizeProviderID(rawID)
            let trimmed = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, norm != APIConfig.ollamaProviderID else { continue }
            result[norm] = trimmed
        }
        return result
    }

    private static func isoTimestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}

enum FeatureFlags {
    static let privateProviderEnvKey = "SLYWRITER_ENABLE_PRIVATE_PROVIDER"

    /// Resolved once at launch from environment → secrets file → false (§2.1).
    static let privateProvidersEnabled: Bool = resolvePrivateProvidersEnabled(
        fileFlag: SecretsStore.shared.privateProvidersVisible
    )

    static func resolvePrivateProvidersEnabled(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileFlag: Bool
    ) -> Bool {
        if let raw = environment[privateProviderEnvKey]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !raw.isEmpty {
            if raw == "1" || raw == "true" || raw == "yes" { return true }
            if raw == "0" || raw == "false" || raw == "no" { return false }
        }
        return fileFlag
    }
}
