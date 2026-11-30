import Foundation

enum CoworkerAction: String, CaseIterable, Identifiable {
    case continueProse
    case suggestOnSelection
    case chat

    var id: String { rawValue }

    var title: String {
        switch self {
        case .continueProse: return "Continue"
        case .suggestOnSelection: return "Suggest"
        case .chat: return "Chat"
        }
    }

    var iconName: String {
        switch self {
        case .continueProse: return "text.append"
        case .suggestOnSelection: return "wand.and.stars"
        case .chat: return "bubble.left.and.bubble.right"
        }
    }

    var subtitle: String {
        switch self {
        case .continueProse: return "Write forward from your cursor"
        case .suggestOnSelection: return "Revise or explore alternatives for selected text"
        case .chat: return "Discuss plot, characters, or phrasing with your cowriter"
        }
    }

    var allowsInspiration: Bool {
        self == .continueProse || self == .chat
    }
}

struct ChatMessage: Codable, Equatable {
    enum Role: String, Codable { case system, user, assistant }
    let role: Role
    let content: String
}

struct Steering: Equatable {
    var text = ""

    var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var block: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return "### Steering\n\n\(trimmed)"
    }

    mutating func loadSceneFile(_ markdown: String) {
        text = ""
        let fmLines = Self.frontmatterLines(from: markdown)
        let linesToParse = fmLines.isEmpty ? markdown.components(separatedBy: .newlines) : fmLines

        // 1. Prefer pinned_steering if present
        if let idx = linesToParse.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("pinned_steering:") }) {
            let header = linesToParse[idx].trimmingCharacters(in: .whitespaces)
            let rhs = header.dropFirst("pinned_steering:".count).trimmingCharacters(in: .whitespaces)
            if rhs == "|" || rhs == "|-" {
                var collected: [String] = []
                for line in linesToParse[(idx + 1)...] {
                    if line.hasPrefix("  ") {
                        collected.append(String(line.dropFirst(2)))
                    } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                        collected.append("")
                    } else {
                        break
                    }
                }
                while collected.last?.isEmpty == true {
                    collected.removeLast()
                }
                text = collected.joined(separator: "\n")
                return
            } else if !rhs.isEmpty {
                text = Self.unquoteYAML(String(rhs))
                return
            }
        }

        // 2. Legacy migration: merge Guide -> Plan -> Ideas (D-05)
        var guide = ""
        var plan = ""
        var ideas = ""
        for line in linesToParse {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("pinned_guide:") {
                guide = Self.yamlValue(trimmed) ?? guide
            } else if trimmed.hasPrefix("pinned_plan:") {
                plan = Self.yamlValue(trimmed) ?? plan
            } else if trimmed.hasPrefix("pinned_ideas:") {
                ideas = Self.yamlValue(trimmed) ?? ideas
            }
        }
        let legacyParts = [guide, plan, ideas]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        text = legacyParts.joined(separator: "\n\n")
    }

    func sceneFileBody() -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let indented = lines.map { line in
            line.isEmpty ? "" : "  \(line)"
        }.joined(separator: "\n")
        return """
        ---
        pinned_steering: |
        \(indented)
        ---
        """
    }

    private static func frontmatterLines(from markdown: String) -> [String] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return [] }
        var body: [String] = []
        for line in lines.dropFirst() {
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                return body
            }
            body.append(line)
        }
        return []
    }

    private static func yamlValue(_ line: String) -> String? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let raw = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        return unquoteYAML(raw)
    }

    private static func unquoteYAML(_ raw: String) -> String {
        guard raw.count >= 2, raw.hasPrefix("\""), raw.hasSuffix("\"") else { return raw }
        return String(raw.dropFirst().dropLast())
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\\"", with: "\"")
    }
}

struct SelectionContextSnapshot: Equatable {
    let range: NSRange
    let text: String
    let above: String
    let below: String
}

struct DraftAttempt: Identifiable, Equatable {
    let id = UUID()
    let action: CoworkerAction
    let prose: String
    let thinking: String?
    let raw: String
    let createdAt = Date()
}

@MainActor
final class DraftSession: ObservableObject {
    @Published private(set) var attempts: [DraftAttempt] = []
    @Published var index = 0
    @Published var steerHistory: [String] = []
    @Published var capturedDocumentURL: URL?
    @Published var capturedCursorOffset: Int?
    @Published var capturedSelection: SelectionContextSnapshot?

    static let maxSteers = 6
    static let maxSteerCharacters = 1_600

    var current: DraftAttempt? {
        guard index >= 0, index < attempts.count else { return nil }
        return attempts[index]
    }

    func push(action: CoworkerAction, prose: String, thinking: String?, raw: String) {
        attempts.append(DraftAttempt(action: action, prose: prose, thinking: thinking, raw: raw))
        index = attempts.count - 1
    }

    func appendSteer(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        steerHistory.append(trimmed)
        trimSteers()
    }

    func removeSteer(at idx: Int) {
        guard steerHistory.indices.contains(idx) else { return }
        steerHistory.remove(at: idx)
    }

    func reset(keepTarget: Bool = false) {
        attempts = []
        index = 0
        steerHistory = []
        if !keepTarget {
            capturedDocumentURL = nil
            capturedCursorOffset = nil
            capturedSelection = nil
        }
    }

    private func trimSteers() {
        while steerHistory.count > Self.maxSteers {
            steerHistory.removeFirst()
        }
        while steerHistory.joined(separator: "\n").count > Self.maxSteerCharacters, steerHistory.count > 1 {
            steerHistory.removeFirst()
        }
    }
}

enum DZMMAPIMode: String, Codable, CaseIterable, Identifiable {
    case v1OpenAI = "v1"
    case v2CardChat = "v2"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .v1OpenAI: return "v1 Chat Completions (OpenAI-compatible)"
        case .v2CardChat: return "v2 Card-Chat (Character Card + Context)"
        }
    }
}

struct AISettings: Codable, Equatable {
    static let defaultMaxTokens = 1_200

    var providerID = "dzmm"
    var model = "x-apex-surge-0505-16k"
    var customBaseURL: String?
    /// Maximum completion tokens (`0` omits `max_tokens` from the request payload).
    var maxTokens: Int = Self.defaultMaxTokens
    var dzmmMode: DZMMAPIMode = .v1OpenAI

    init(
        providerID: String = "dzmm",
        model: String = "x-apex-surge-0505-16k",
        customBaseURL: String? = nil,
        maxTokens: Int = Self.defaultMaxTokens,
        dzmmMode: DZMMAPIMode = .v1OpenAI
    ) {
        self.providerID = Self.normalizeProviderID(providerID)
        self.model = model
        self.customBaseURL = customBaseURL
        self.maxTokens = max(0, maxTokens)
        self.dzmmMode = dzmmMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawProvider = try c.decodeIfPresent(String.self, forKey: .providerID) ?? "dzmm"
        providerID = Self.normalizeProviderID(rawProvider)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ProviderProfile.find(providerID).models[0]
        customBaseURL = try c.decodeIfPresent(String.self, forKey: .customBaseURL)
        maxTokens = max(0, try c.decodeIfPresent(Int.self, forKey: .maxTokens) ?? Self.defaultMaxTokens)
        dzmmMode = try c.decodeIfPresent(DZMMAPIMode.self, forKey: .dzmmMode) ?? .v1OpenAI
    }

    private static func normalizeProviderID(_ raw: String) -> String {
        raw == "sillytraven" ? "dzmm" : raw
    }

    static func load(_ defaults: UserDefaults = .standard) -> AISettings {
        guard let data = defaults.data(forKey: "slywriter.ai"),
              let s = try? JSONDecoder().decode(AISettings.self, from: data) else {
            return AISettings()
        }
        return s
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let d = try? JSONEncoder().encode(self) { defaults.set(d, forKey: "slywriter.ai") }
    }
}

struct ProviderProfile: Identifiable, Hashable {
    let id: String
    let label: String
    let baseURL: URL
    let models: [String]
    let help: URL
    let isThirdPartyProxy: Bool

    init(id: String, label: String, baseURL: URL, models: [String], help: URL, isThirdPartyProxy: Bool = false) {
        self.id = id
        self.label = label
        self.baseURL = baseURL
        self.models = models
        self.help = help
        self.isThirdPartyProxy = isThirdPartyProxy
    }

    static let catalog: [ProviderProfile] = [
        .init(
            id: "dzmm",
            label: "DZMM",
            baseURL: URL(string: "https://api.sillytraven.dev/api/ai/v1")!,
            models: ModelCatalog.curatedDZMMModels.map(\.id),
            help: URL(string: "https://api.sillytraven.dev/")!,
            isThirdPartyProxy: true
        ),
        .init(id: "deepseek", label: "DeepSeek", baseURL: URL(string: "https://api.deepseek.com/v1")!,
              models: ["deepseek-chat", "deepseek-reasoner"], help: URL(string: "https://platform.deepseek.com/")!),
        .init(id: "gemini", label: "Gemini",
              baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/")!,
              models: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"], help: URL(string: "https://aistudio.google.com/apikey")!),
        .init(id: "grok", label: "Grok", baseURL: URL(string: "https://api.x.ai/v1")!,
              models: ["grok-3", "grok-3-mini", "grok-2-latest"], help: URL(string: "https://console.x.ai/")!),
        .init(id: "kimi", label: "Kimi", baseURL: URL(string: "https://api.moonshot.cn/v1")!,
              models: ["moonshot-v1-8k", "moonshot-v1-32k", "kimi-latest"], help: URL(string: "https://platform.moonshot.cn/")!),
        .init(id: "qwen", label: "Qwen", baseURL: URL(string: "https://dashscope.aliyuncs.com/compatible-mode/v1")!,
              models: ["qwen-plus", "qwen-max", "qwen-turbo"], help: URL(string: "https://dashscope.aliyun.com/")!),
        .init(id: "openai", label: "OpenAI", baseURL: URL(string: "https://api.openai.com/v1")!,
              models: ["gpt-4.1", "gpt-4.1-mini", "gpt-4o"], help: URL(string: "https://platform.openai.com/api-keys")!),
        .init(id: "ollama", label: "Local (Ollama)", baseURL: URL(string: "http://localhost:11434/v1")!,
              models: ["llama3.2", "qwen2.5"], help: URL(string: "https://ollama.com/")!)
    ]

    static func find(_ id: String) -> ProviderProfile { catalog.first { $0.id == id } ?? catalog[0] }
}
