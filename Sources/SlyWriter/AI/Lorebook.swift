import Foundation

struct LoreEntry: Equatable {
    let title: String
    let keys: [String]
    let body: String
    let priority: Int
}

enum Lorebook {
    static func matchedEntries(root: URL, in text: String, limit: Int = 8) -> [LoreEntry] {
        let dir = root.appendingPathComponent("worldbook", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        let hay = text.lowercased()
        var hits: [LoreEntry] = []
        for f in files where f.pathExtension.lowercased() == "md" {
            guard let raw = try? String(contentsOf: f, encoding: .utf8),
                  let e = parse(name: f.deletingPathExtension().lastPathComponent, raw: raw),
                  !e.body.isEmpty,
                  e.keys.contains(where: { !$0.isEmpty && hay.contains($0.lowercased()) })
            else { continue }
            hits.append(e)
        }
        hits.sort {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        return Array(hits.prefix(limit))
    }

    static func active(root: URL, in text: String, limit: Int = 8) -> String {
        let hits = matchedEntries(root: root, in: text, limit: limit)
        guard !hits.isEmpty else { return "" }
        var out = "## Lorebook\n\n"
        for e in hits {
            out += "### \(e.title)\n\(e.body)\n\n"
        }
        return out
    }

    static func parse(name: String, raw: String) -> LoreEntry? {
        var keys: [String] = [name]
        var priority = 0
        var body = raw
        if raw.hasPrefix("---") {
            let parts = raw.components(separatedBy: "---")
            if parts.count >= 3 {
                body = parts.dropFirst(2).joined(separator: "---")
                for line in parts[1].split(separator: "\n") {
                    let s = String(line).trimmingCharacters(in: .whitespaces)
                    if s.hasPrefix("keys:") {
                        let parsedKeys = s.dropFirst(5).trimmingCharacters(in: .whitespaces)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
                            .filter { !$0.isEmpty }
                        if !parsedKeys.isEmpty { keys = parsedKeys }
                    }
                    if s.hasPrefix("priority:"), let p = Int(s.dropFirst(9).trimmingCharacters(in: .whitespaces)) {
                        priority = p
                    }
                }
            }
        }
        return LoreEntry(
            title: name,
            keys: keys,
            body: body.trimmingCharacters(in: .whitespacesAndNewlines),
            priority: priority
        )
    }
}
