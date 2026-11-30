import Foundation

struct MemoryRow: Identifiable, Equatable {
    let key: String
    let cells: [String]
    let rawLine: String

    var id: String { key }
    var displayLabel: String {
        if cells.count >= 4 {
            let idPart = cells[0].isEmpty ? "" : "[\(cells[0])] "
            return "\(idPart)\(cells[2]): \(cells[3])"
        }
        return cells.joined(separator: " · ")
    }
}

enum MemoryDiffKind: Equatable {
    case added
    case modified(oldLine: String)
    case removed
    case unchanged
}

struct MemoryDiffEntry: Identifiable, Equatable {
    let id = UUID()
    let kind: MemoryDiffKind
    let row: MemoryRow
}

struct MemoryProposal: Equatable {
    let originalMarkdown: String
    let proposedMarkdown: String
    let entries: [MemoryDiffEntry]

    var addedCount: Int { entries.filter { if case .added = $0.kind { return true }; return false }.count }
    var modifiedCount: Int { entries.filter { if case .modified = $0.kind { return true }; return false }.count }
    var removedCount: Int { entries.filter { if case .removed = $0.kind { return true }; return false }.count }
    var hasChanges: Bool {
        addedCount > 0 || modifiedCount > 0 || removedCount > 0 || originalMarkdown != proposedMarkdown
    }
}

enum MemoryDiff {
    static func buildProposal(current: String, proposedRaw: String) -> MemoryProposal {
        let cleaned = stripFences(proposedRaw)
        let oldRows = parseRows(current)
        let newRows = parseRows(cleaned)

        let oldByKey = Dictionary(oldRows.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let newByKey = Dictionary(newRows.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })

        var entries: [MemoryDiffEntry] = []

        for row in newRows {
            if let old = oldByKey[row.key] {
                if old.cells == row.cells {
                    entries.append(MemoryDiffEntry(kind: .unchanged, row: row))
                } else {
                    entries.append(MemoryDiffEntry(kind: .modified(oldLine: old.rawLine), row: row))
                }
            } else {
                entries.append(MemoryDiffEntry(kind: .added, row: row))
            }
        }

        for row in oldRows where newByKey[row.key] == nil {
            entries.append(MemoryDiffEntry(kind: .removed, row: row))
        }

        return MemoryProposal(
            originalMarkdown: current,
            proposedMarkdown: cleaned,
            entries: entries
        )
    }

    static func parseRows(_ markdown: String) -> [MemoryRow] {
        var rows: [MemoryRow] = []
        var seenHeader = false
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("|"), line.hasSuffix("|") else { continue }
            let inner = line.dropFirst().dropLast()
            let cells = inner.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard !cells.isEmpty else { continue }
            // Skip separator row like |----|---|
            if cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0 == "-" || $0 == ":" } }) {
                seenHeader = true
                continue
            }
            if !seenHeader {
                // First table row is header
                seenHeader = true
                continue
            }
            let key: String
            if !cells[0].isEmpty {
                key = "id:\(cells[0].lowercased())"
            } else if cells.count >= 3 {
                key = "subj:\(cells[1].lowercased())|\(cells[2].lowercased())"
            } else {
                key = "raw:\(line.lowercased())"
            }
            rows.append(MemoryRow(key: key, cells: cells, rawLine: line))
        }
        return rows
    }

    static func stripFences(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        var lines = trimmed.components(separatedBy: .newlines)
        if !lines.isEmpty, lines[0].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            lines.removeFirst()
        }
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces) == "```" {
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
