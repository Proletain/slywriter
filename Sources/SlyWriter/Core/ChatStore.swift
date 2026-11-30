import Foundation

struct ChatTurn: Codable, Identifiable, Equatable {
    let id: UUID
    let role: ChatMessage.Role
    let content: String
    let thinking: String?
    let ts: Date

    init(id: UUID = UUID(), role: ChatMessage.Role, content: String, thinking: String? = nil, ts: Date = Date()) {
        self.id = id
        self.role = role
        self.content = content
        self.thinking = thinking
        self.ts = ts
    }
}

struct ChatSessionRecord: Codable, Identifiable, Equatable {
    let id: String
    var title: String
    let createdAt: Date
    var updatedAt: Date
    var messages: [ChatTurn]
}

enum ChatStore {
    static let defaultContextChars = 4_000
    static let maxContextChars = 20_000
    static let maxTurnHistoryChars = 12_000
    private static let contextLimitPrefix = "slywriter.chatContextLimit."

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    static func listSessions(in root: URL) -> [ChatSessionRecord] {
        let dir = root.appendingPathComponent("chat", isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue,
              let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }

        var records: [ChatSessionRecord] = []
        for url in urls where url.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: url),
                  let record = try? decoder.decode(ChatSessionRecord.self, from: data)
            else { continue }
            records.append(record)
        }
        return records.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id > $1.id
        }
    }

    static func makeNewSession(now: Date = Date(), existingIDs: Set<String> = []) -> ChatSessionRecord {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        let base = df.string(from: now)
        var candidate = base
        var n = 2
        while existingIDs.contains(candidate) {
            candidate = "\(base)-\(n)"
            n += 1
        }
        return ChatSessionRecord(
            id: candidate,
            title: "New Chat",
            createdAt: now,
            updatedAt: now,
            messages: []
        )
    }

    static func save(_ session: ChatSessionRecord, in root: URL) throws {
        let dir = root.appendingPathComponent("chat", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(session.id).json")
        let data = try encoder.encode(session)
        try data.write(to: url, options: .atomic)
    }

    static func delete(sessionID: String, in root: URL) throws {
        let url = root.appendingPathComponent("chat/\(sessionID).json")
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    static func deriveTitle(from text: String) -> String {
        let oneLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oneLine.isEmpty else { return "New Chat" }
        if oneLine.count <= 36 { return oneLine }
        return String(oneLine.prefix(36)).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func trimTurns(_ turns: [ChatTurn], maxCharacters: Int = maxTurnHistoryChars) -> [ChatTurn] {
        guard !turns.isEmpty else { return [] }
        var startIndex = 0
        var total = turns.reduce(0) { $0 + $1.content.count }

        while total > maxCharacters && startIndex < turns.count - 1 {
            // Drop in user+assistant pairs when possible so turns stay aligned.
            if startIndex + 1 < turns.count - 1,
               turns[startIndex].role == .user,
               turns[startIndex + 1].role == .assistant {
                total -= turns[startIndex].content.count + turns[startIndex + 1].content.count
                startIndex += 2
            } else {
                total -= turns[startIndex].content.count
                startIndex += 1
            }
        }
        return Array(turns[startIndex...])
    }

    static func chapterExcerpt(chapter: String, cursorOffset: Int, maxChars: Int) -> String {
        let limit = max(0, min(maxChars, maxContextChars))
        guard limit > 0, !chapter.isEmpty else { return "" }
        let ns = chapter as NSString
        let clamped = max(0, min(cursorOffset, ns.length))
        if clamped == 0 {
            return String(chapter.prefix(limit))
        }
        let before = ns.substring(to: clamped)
        return String(before.suffix(limit))
    }

    static func loadContextLimit(for root: URL, _ defaults: UserDefaults = .standard) -> Int {
        let key = contextLimitPrefix + root.standardizedFileURL.path
        guard defaults.object(forKey: key) != nil else {
            return defaultContextChars
        }
        return max(0, min(maxContextChars, defaults.integer(forKey: key)))
    }

    static func saveContextLimit(_ value: Int, for root: URL, _ defaults: UserDefaults = .standard) {
        let key = contextLimitPrefix + root.standardizedFileURL.path
        defaults.set(max(0, min(maxContextChars, value)), forKey: key)
    }

    static func migrateContextLimit(from oldRoot: URL, to newRoot: URL, _ defaults: UserDefaults = .standard) {
        let oldKey = contextLimitPrefix + oldRoot.standardizedFileURL.path
        let newKey = contextLimitPrefix + newRoot.standardizedFileURL.path
        guard defaults.object(forKey: oldKey) != nil else { return }
        let val = defaults.integer(forKey: oldKey)
        defaults.removeObject(forKey: oldKey)
        defaults.set(val, forKey: newKey)
    }
}
