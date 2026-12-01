import Foundation

struct ModelWindowSpec: Codable, Equatable {
    let id: String
    let contextWindow: Int
    let isAssumed: Bool

    var formattedWindow: String {
        Self.formatTokenCount(contextWindow) + (isAssumed ? "*" : "")
    }

    static func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            let m = Double(count) / 1_000_000.0
            return m.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(m))M" : String(format: "%.1fM", m)
        }
        if count >= 1_024 {
            let k = Int(round(Double(count) / 1_024.0))
            return "\(k)K"
        }
        return "\(count)"
    }
}

struct CachedRemoteModel: Codable, Equatable, Identifiable {
    let id: String
    let name: String?
    let contextWindow: Int
}

enum ModelCatalog {
    static let conservativeUnknownWindow = APIConfig.conservativeUnknownWindow
    static let dzmmAPIRoot = APIConfig.dzmmAPIRoot
    private static let cacheKey = "slywriter.dzmm.modelsCache"

    static let curatedDZMMModels: [CachedRemoteModel] = APIConfig.curatedDZMMModels.map {
        CachedRemoteModel(id: $0.id, name: $0.name, contextWindow: $0.contextWindow)
    }

    static let curatedWindows: [String: Int] = APIConfig.curatedWindows

    /// Infers window size from `-128k` / `-64k` / `-32k` / `-16k` / `-8k` suffix when `context_window` is omitted.
    static func inferWindowFromModelID(_ modelID: String) -> Int? {
        let lower = modelID.lowercased()
        for (suffix, tokens) in [
            ("128k", 131_072),
            ("64k", 65_536),
            ("32k", 32_768),
            ("16k", 16_384),
            ("8k", 8_192)
        ] {
            if lower.hasSuffix("-\(suffix)") || lower.contains("-\(suffix)-") {
                return tokens
            }
        }
        return nil
    }

    /// Resolves the context window for `modelID`, falling back to a conservative 16K window for unknown IDs.
    static func windowSpec(for modelID: String, defaults: UserDefaults = .standard) -> ModelWindowSpec {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if let cached = loadCachedDZMMModels(defaults).first(where: { $0.id.lowercased() == lower }),
           cached.contextWindow > 0 {
            return ModelWindowSpec(id: trimmed, contextWindow: cached.contextWindow, isAssumed: false)
        }
        if let known = curatedWindows[lower] {
            return ModelWindowSpec(id: trimmed, contextWindow: known, isAssumed: false)
        }
        if let inferred = inferWindowFromModelID(trimmed) {
            return ModelWindowSpec(id: trimmed, contextWindow: inferred, isAssumed: false)
        }
        return ModelWindowSpec(id: trimmed, contextWindow: conservativeUnknownWindow, isAssumed: true)
    }

    /// Returns preset model IDs for `providerID`, preferring live authenticated DZMM models when cached.
    static func presetModels(for providerID: String, defaults: UserDefaults = .standard) -> [String] {
        let norm = AISettings.normalizeProviderID(providerID)
        let base = ProviderProfile.find(norm).models
        guard norm == APIConfig.dzmmProviderID else { return base }

        let cached = loadCachedDZMMModels(defaults).map(\.id)
        guard !cached.isEmpty else { return base }

        var seen = Set<String>()
        var merged: [String] = []
        for id in cached + base where !id.isEmpty {
            if seen.insert(id).inserted {
                merged.append(id)
            }
        }
        return merged
    }

    static func loadCachedDZMMModels(_ defaults: UserDefaults = .standard) -> [CachedRemoteModel] {
        guard let data = defaults.data(forKey: cacheKey),
              let decoded = try? JSONDecoder().decode([CachedRemoteModel].self, from: data)
        else { return [] }
        return decoded
    }

    static func saveCachedDZMMModels(_ models: [CachedRemoteModel], _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(models) {
            defaults.set(data, forKey: cacheKey)
        }
    }

    static func parseRemoteModels(from data: Data) throws -> [CachedRemoteModel] {
        struct RawEntry: Decodable {
            let id: String
            let name: String?
            let context_window: Int?
            let contextWindow: Int?
            let max_context_length: Int?
        }
        struct Wrapped: Decodable {
            let data: [RawEntry]?
            let models: [RawEntry]?
        }

        let entries: [RawEntry]
        if let direct = try? JSONDecoder().decode([RawEntry].self, from: data) {
            entries = direct
        } else {
            let wrapped = try JSONDecoder().decode(Wrapped.self, from: data)
            entries = wrapped.data ?? wrapped.models ?? []
        }

        return entries.compactMap { item in
            let trimmed = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let win = item.context_window
                ?? item.contextWindow
                ?? item.max_context_length
                ?? curatedWindows[trimmed.lowercased()]
                ?? inferWindowFromModelID(trimmed)
                ?? 0
            return CachedRemoteModel(id: trimmed, name: item.name, contextWindow: win)
        }
    }

    static func refreshDZMMModels(
        token: String?,
        customBaseURL: String? = nil,
        defaults: UserDefaults = .standard
    ) async throws -> [CachedRemoteModel] {
        let trimmedToken = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedToken.isEmpty else {
            return loadCachedDZMMModels(defaults)
        }

        let candidates = candidateModelEndpoints(customBaseURL: customBaseURL)
        var lastError: Error?

        for url in candidates {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 15
            req.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")

            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
                    let msg = String(data: data, encoding: .utf8) ?? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)"
                    lastError = NSError(
                        domain: "DZMMModels",
                        code: (resp as? HTTPURLResponse)?.statusCode ?? -1,
                        userInfo: [NSLocalizedDescriptionKey: msg]
                    )
                    continue
                }
                let parsed = try parseRemoteModels(from: data)
                if !parsed.isEmpty {
                    saveCachedDZMMModels(parsed, defaults)
                    return parsed
                }
            } catch {
                lastError = error
            }
        }

        if let lastError {
            throw lastError
        }
        return loadCachedDZMMModels(defaults)
    }

    static func candidateModelEndpoints(customBaseURL: String?) -> [URL] {
        let trimmed = customBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty, let custom = URL(string: trimmed) {
            let last = custom.lastPathComponent.lowercased()
            if last == "v1" || last == "v2" {
                let root = custom.deletingLastPathComponent()
                return [
                    root.appendingPathComponent(APIConfig.v2ModelsPath),
                    root.appendingPathComponent(APIConfig.v1ModelsPath)
                ]
            }
            return [custom.appendingPathComponent(APIConfig.genericModelsPath)]
        }
        return [
            APIConfig.dzmmAPIRoot.appendingPathComponent(APIConfig.v2ModelsPath),
            APIConfig.dzmmAPIRoot.appendingPathComponent(APIConfig.v1ModelsPath)
        ]
    }
}
