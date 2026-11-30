import Foundation

enum MemoryTableParseError: LocalizedError, Equatable {
    case noTableFound
    case malformedTable(String)

    var errorDescription: String? {
        switch self {
        case .noTableFound:
            return "No markdown table found in memory/chart.md."
        case .malformedTable(let detail):
            return "Markdown table could not be parsed cleanly (\(detail))."
        }
    }
}

struct MemoryTableDocument: Equatable {
    var leadingLines: [String]
    var headers: [String]
    var rows: [[String]]
    var trailingLines: [String]

    mutating func addRow() {
        let width = max(1, headers.count)
        var newRow = Array(repeating: "", count: width)
        if headers.first?.lowercased() == "id" {
            let maxID = rows.compactMap { Int($0.first?.trimmingCharacters(in: .whitespaces) ?? "") }.max() ?? rows.count
            newRow[0] = "\(maxID + 1)"
        }
        rows.append(newRow)
    }

    mutating func removeRow(at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows.remove(at: index)
    }

    mutating func addColumn(named name: String = "column") {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        headers.append(trimmed.isEmpty ? "column \(headers.count + 1)" : trimmed)
        for i in rows.indices {
            rows[i].append("")
        }
    }

    mutating func removeColumn(at index: Int) {
        guard headers.count > 1, headers.indices.contains(index) else { return }
        headers.remove(at: index)
        for i in rows.indices where rows[i].indices.contains(index) {
            rows[i].remove(at: index)
        }
    }

    func serialize() -> String {
        let colCount = max(1, headers.count)
        let escapedHeaders = headers.map(Self.escapeCell)
        let escapedRows = rows.map { row -> [String] in
            var padded = row.map(Self.escapeCell)
            if padded.count < colCount {
                padded.append(contentsOf: Array(repeating: "", count: colCount - padded.count))
            } else if padded.count > colCount {
                padded = Array(padded.prefix(colCount))
            }
            return padded
        }

        var widths = escapedHeaders.map { max(3, $0.count) }
        for r in escapedRows {
            for c in 0..<colCount {
                widths[c] = max(widths[c], r[c].count)
            }
        }

        func formatRow(_ cells: [String]) -> String {
            let parts = (0..<colCount).map { idx in
                let s = cells[idx]
                let padCount = max(0, widths[idx] - s.count)
                return s + String(repeating: " ", count: padCount)
            }
            return "| " + parts.joined(separator: " | ") + " |"
        }

        let headerLine = formatRow(escapedHeaders)
        let separatorLine = "|" + widths.map { String(repeating: "-", count: $0 + 2) }.joined(separator: "|") + "|"
        let dataLines = escapedRows.map(formatRow)

        let allLines = leadingLines + [headerLine, separatorLine] + dataLines + trailingLines
        return allLines.joined(separator: "\n")
    }

    static func escapeCell(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
            .trimmingCharacters(in: .whitespaces)
    }
}

enum MemoryTableParser {
    static func parse(_ markdown: String) -> Result<MemoryTableDocument, MemoryTableParseError> {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var scanStart = 0
        // Skip YAML front matter if present at top of file.
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            if let endIdx = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
                scanStart = endIdx + 1
            } else {
                return .failure(.malformedTable("Unclosed YAML front matter"))
            }
        }

        for idx in scanStart..<lines.count {
            let t = lines[idx].trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                return .failure(.malformedTable("Contains code block"))
            }
        }

        guard let tableStart = (scanStart..<lines.count).first(where: { isPipeCandidate(lines[$0]) }) else {
            return .failure(.noTableFound)
        }

        var tableEnd = tableStart
        while tableEnd + 1 < lines.count && isPipeCandidate(lines[tableEnd + 1]) {
            tableEnd += 1
        }

        // Reject disjoint tables or broken multi-line pipe rows later in the file.
        for idx in (tableEnd + 1)..<lines.count {
            let t = lines[idx].trimmingCharacters(in: .whitespaces)
            if t.contains("|") {
                return .failure(.malformedTable("Disjoint or multi-line pipe content at line \(idx + 1)"))
            }
        }

        // Reject unexpected pipe characters in non-table lines before tableStart too.
        for idx in scanStart..<tableStart {
            let t = lines[idx].trimmingCharacters(in: .whitespaces)
            if t.contains("|") {
                return .failure(.malformedTable("Malformed pipe line before table at line \(idx + 1)"))
            }
        }

        let tableSlice = Array(lines[tableStart...tableEnd])
        guard tableSlice.count >= 2 else {
            return .failure(.malformedTable("Table requires header and separator rows"))
        }

        guard let headers = splitPipeRow(tableSlice[0]), !headers.isEmpty,
              headers.contains(where: { !$0.isEmpty }) else {
            return .failure(.malformedTable("Invalid header row"))
        }

        let colCount = headers.count
        guard let sepCells = splitPipeRow(tableSlice[1]),
              sepCells.count == colCount,
              sepCells.allSatisfy(isSeparatorCell) else {
            return .failure(.malformedTable("Invalid separator row"))
        }

        var rows: [[String]] = []
        for (offset, rawRow) in tableSlice.dropFirst(2).enumerated() {
            guard let cells = splitPipeRow(rawRow) else {
                return .failure(.malformedTable("Invalid pipe syntax on row \(offset + 1)"))
            }
            guard cells.count == colCount else {
                return .failure(.malformedTable("Row \(offset + 1) has \(cells.count) columns, expected \(colCount)"))
            }
            rows.append(cells)
        }

        let leading = Array(lines[0..<tableStart])
        let trailing = (tableEnd + 1 < lines.count) ? Array(lines[(tableEnd + 1)...]) : []
        return .success(MemoryTableDocument(
            leadingLines: leading,
            headers: headers,
            rows: rows,
            trailingLines: trailing
        ))
    }

    private static func isPipeCandidate(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("|")
    }

    private static func isSeparatorCell(_ cell: String) -> Bool {
        guard !cell.isEmpty else { return false }
        var core = cell
        if core.hasPrefix(":") { core.removeFirst() }
        if core.hasSuffix(":") { core.removeLast() }
        return !core.isEmpty && core.allSatisfy { $0 == "-" }
    }

    /// Splits a `| a | b \| c |` row on unescaped pipes and unescapes `\|` -> `|`.
    static func splitPipeRow(_ rawLine: String) -> [String]? {
        let t = rawLine.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("|"), endsWithUnescapedPipe(t), t.count >= 2 else {
            return nil
        }
        let inner = String(t.dropFirst().dropLast())
        var cells: [String] = []
        var current = ""
        var iterator = inner.makeIterator()
        while let ch = iterator.next() {
            if ch == "\\" {
                if let next = iterator.next() {
                    if next == "|" {
                        current.append("|")
                    } else {
                        current.append("\\")
                        current.append(next)
                    }
                } else {
                    current.append("\\")
                }
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func endsWithUnescapedPipe(_ s: String) -> Bool {
        guard s.last == "|" else { return false }
        var backslashes = 0
        for ch in s.dropLast().reversed() {
            if ch == "\\" { backslashes += 1 }
            else { break }
        }
        return backslashes % 2 == 0
    }
}
