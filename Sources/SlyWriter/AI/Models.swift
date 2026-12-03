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

enum AITask: String, Codable, CaseIterable, Hashable {
    case continueProse = "continue"
    case suggest = "suggest"
    case chat = "chat"
    case memory = "memory"

    init(coworkerAction: CoworkerAction) {
        switch coworkerAction {
        case .continueProse: self = .continueProse
        case .suggestOnSelection: self = .suggest
        case .chat: self = .chat
        }
    }

    var title: String {
        switch self {
        case .continueProse: return "Continue"
        case .suggest: return "Suggest"
        case .chat: return "Chat"
        case .memory: return "Memory"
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
    static let defaultMaxTokens = APIConfig.defaultMaxTokens

    var providerID = APIConfig.defaultProviderID
    var model = APIConfig.defaultModelID
    var customBaseURL: String?
    /// Maximum completion tokens (`0` omits `max_tokens` from the request payload).
    var maxTokens: Int = Self.defaultMaxTokens
    var dzmmMode: DZMMAPIMode = .v1OpenAI
    /// Per-function model overrides keyed by `AITask.rawValue` (`"continue"`, `"suggest"`, `"chat"`, `"memory"`).
    var taskModels: [String: String] = [:]
    /// Per-function provider overrides keyed by `AITask.rawValue`.
    var taskProviders: [String: String] = [:]

    init(
        providerID: String = APIConfig.defaultProviderID,
        model: String = APIConfig.defaultModelID,
        customBaseURL: String? = nil,
        maxTokens: Int = Self.defaultMaxTokens,
        dzmmMode: DZMMAPIMode = .v1OpenAI,
        taskModels: [String: String] = [:],
        taskProviders: [String: String] = [:]
    ) {
        self.providerID = Self.normalizeProviderID(providerID)
        self.model = model
        self.customBaseURL = customBaseURL
        self.maxTokens = max(0, maxTokens)
        self.dzmmMode = dzmmMode
        self.taskModels = taskModels
        self.taskProviders = taskProviders.mapValues { Self.normalizeProviderID($0) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawProvider = try c.decodeIfPresent(String.self, forKey: .providerID) ?? APIConfig.defaultProviderID
        providerID = Self.normalizeProviderID(rawProvider)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ProviderProfile.find(providerID).models[0]
        customBaseURL = try c.decodeIfPresent(String.self, forKey: .customBaseURL)
        maxTokens = max(0, try c.decodeIfPresent(Int.self, forKey: .maxTokens) ?? Self.defaultMaxTokens)
        dzmmMode = try c.decodeIfPresent(DZMMAPIMode.self, forKey: .dzmmMode) ?? .v1OpenAI
        taskModels = try c.decodeIfPresent([String: String].self, forKey: .taskModels) ?? [:]
        let rawTaskProviders = try c.decodeIfPresent([String: String].self, forKey: .taskProviders) ?? [:]
        taskProviders = rawTaskProviders.mapValues { Self.normalizeProviderID($0) }
    }

    static func normalizeProviderID(_ raw: String) -> String {
        raw == APIConfig.legacySillyTravenProviderID ? APIConfig.dzmmProviderID : raw
    }

    /// Resolves the provider assigned to `task`, falling back to the global `providerID`.
    func providerID(for task: AITask) -> String {
        if let assigned = taskProviders[task.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !assigned.isEmpty {
            return Self.normalizeProviderID(assigned)
        }
        return providerID
    }

    /// Resolves the model assigned to `task`, falling back to the global `model` (§1.3).
    func model(for task: AITask) -> String {
        if let assigned = taskModels[task.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !assigned.isEmpty {
            return assigned
        }
        return model
    }

    func hasTaskOverride(for task: AITask) -> Bool {
        model(for: task) != model || providerID(for: task) != providerID
    }

    mutating func setModel(_ modelID: String, providerID newProviderID: String? = nil, for task: AITask) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetProvider = Self.normalizeProviderID(newProviderID ?? providerID)

        if targetProvider == providerID {
            taskProviders.removeValue(forKey: task.rawValue)
        } else {
            taskProviders[task.rawValue] = targetProvider
        }

        guard !trimmed.isEmpty else {
            taskModels.removeValue(forKey: task.rawValue)
            return
        }
        if trimmed == model && targetProvider == providerID {
            taskModels.removeValue(forKey: task.rawValue)
        } else {
            taskModels[task.rawValue] = trimmed
        }
    }

    /// Applies `modelID` (and optional `providerID`) as the global default and across every function (`continue`, `suggest`, `chat`, `memory`).
    mutating func useModelForAllFunctions(_ modelID: String, providerID newProviderID: String? = nil) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let newProviderID {
            let norm = Self.normalizeProviderID(newProviderID)
            if norm != providerID {
                customBaseURL = nil
            }
            providerID = norm
        }
        model = trimmed
        taskModels.removeAll()
        taskProviders.removeAll()
    }

    func withResolvedModel(for task: AITask) -> AISettings {
        var copy = self
        let resolvedProvider = providerID(for: task)
        if resolvedProvider != providerID {
            copy.customBaseURL = nil
        }
        copy.providerID = resolvedProvider
        copy.model = model(for: task)
        return copy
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
    let isPrivate: Bool

    init(
        id: String,
        label: String,
        baseURL: URL,
        models: [String],
        help: URL,
        isThirdPartyProxy: Bool = false,
        isPrivate: Bool = false
    ) {
        self.id = id
        self.label = label
        self.baseURL = baseURL
        self.models = models
        self.help = help
        self.isThirdPartyProxy = isThirdPartyProxy
        self.isPrivate = isPrivate
    }

    static let catalog: [ProviderProfile] = APIConfig.providers.map { spec in
        ProviderProfile(
            id: spec.id,
            label: spec.label,
            baseURL: spec.baseURL,
            models: spec.defaultModels,
            help: spec.helpURL,
            isThirdPartyProxy: spec.isThirdPartyProxy,
            isPrivate: spec.isPrivate
        )
    }

    /// Providers visible in the UI: public providers, plus any private provider when enabled or grandfathered as `currentProviderID` (§2.3).
    static func visibleCatalog(
        currentProviderID: String,
        privateProvidersEnabled: Bool
    ) -> [ProviderProfile] {
        let current = AISettings.normalizeProviderID(currentProviderID)
        return catalog.filter { !$0.isPrivate || privateProvidersEnabled || $0.id == current }
    }

    static func find(_ id: String) -> ProviderProfile {
        let norm = AISettings.normalizeProviderID(id)
        return catalog.first { $0.id == norm } ?? catalog[0]
    }
}
