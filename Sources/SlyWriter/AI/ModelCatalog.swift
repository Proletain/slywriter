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
    static let conservativeUnknownWindow = 16_384
    static let dzmmAPIRoot = URL(string: "https://api.sillytraven.dev/api/ai")!
    private static let cacheKey = "slywriter.dzmm.modelsCache"

    static let curatedDZMMModels: [CachedRemoteModel] = [
        .init(id: "x-apex-surge-0505-16k", name: "X-Apex Surge 16K", contextWindow: 16_384),
        .init(id: "x-apex-dash-0826-128k", name: "X-Apex Dash 128K", contextWindow: 131_072),
        .init(id: "x-apex-pulse-0731-128k", name: "X-Apex Pulse 128K", contextWindow: 131_072),
        .init(id: "x-apex-xl-1110", name: "X-Apex XL 32K", contextWindow: 32_768),
        .init(id: "x-apex-sigma-0829", name: "X-Apex Sigma 32K", contextWindow: 32_768),
        .init(id: "nalang-turbo-1115", name: "Nalang Turbo 32K", contextWindow: 32_768),
        .init(id: "nalang-max-0826", name: "Nalang Max 32K", contextWindow: 32_768)
    ]

    static let curatedWindows: [String: Int] = [
        // DZMM models
        "x-apex-surge-0505-16k": 16_384,
        "x-apex-dash-0826-128k": 131_072,
        "x-apex-pulse-0731-128k": 131_072,
        "x-apex-xl-1110": 32_768,
        "x-apex-sigma-0829": 32_768,
        "nalang-turbo-1115": 32_768,
        "nalang-max-0826": 32_768,
        // Mainstream built-in presets
        "deepseek-chat": 65_536,
        "deepseek-reasoner": 65_536,
        "gemini-2.5-flash": 1_048_576,
        "gemini-2.5-pro": 1_048_576,
        "gemini-2.0-flash": 1_048_576,
        "grok-3": 131_072,
        "grok-3-mini": 131_072,
        "grok-2-latest": 131_072,
        "moonshot-v1-8k": 8_192,
        "moonshot-v1-32k": 32_768,
        "kimi-latest": 131_072,
        "qwen-plus": 131_072,
        "qwen-max": 32_768,
        "qwen-turbo": 131_072,
        "gpt-4.1": 1_048_576,
        "gpt-4.1-mini": 1_048_576,
        "gpt-4o": 131_072,
        "llama3.2": 32_768,
        "qwen2.5": 32_768
    ]

    /// Infers window size from `-128k` / `-64k` / `-32k` / `-16k` suffix when `context_window` is omitted.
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
        let base = ProviderProfile.find(providerID).models
        guard providerID == "dzmm" else { return base }

        let cached = loadCachedDZMMModels(defaults).map(\.id)
        guard !cached.isEmpty else { return base }

        var seen = Set<String>()
        var merged: [String] = []
        // Put live models from the user's DZMM account first, then curated fallbacks.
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

    /// Parses DZMM `/v2/models` or `/v1/models` JSON (`{ data: [{ id, name, context_window, ... }] }`).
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

    /// Fetches DZMM's model list using `Authorization: Bearer <token>` against `/v2/models`, falling back to `/v1/models`.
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
                    lastError = NSError(domain: "DZMMModels", code: (resp as? HTTPURLResponse)?.statusCode ?? -1,
                                        userInfo: [NSLocalizedDescriptionKey: msg])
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
            // If user entered .../api/ai/v1 or .../api/ai/v2, try both v2/models and v1/models under .../api/ai
            let last = custom.lastPathComponent.lowercased()
            if last == "v1" || last == "v2" {
                let root = custom.deletingLastPathComponent()
                return [
                    root.appendingPathComponent("v2/models"),
                    root.appendingPathComponent("v1/models")
                ]
            }
            return [custom.appendingPathComponent("models")]
        }
        return [
            dzmmAPIRoot.appendingPathComponent("v2/models"),
            dzmmAPIRoot.appendingPathComponent("v1/models")
        ]
    }
}
