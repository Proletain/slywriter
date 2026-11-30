import Foundation

enum ParagraphContext {
    static func around(full: String, selection: String, radius: Int = 3) -> (above: String, below: String) {
        guard let r = full.range(of: selection) else { return ("", "") }
        let before = String(full[..<r.lowerBound])
        let after = String(full[r.upperBound...])
        return (
            chunks(before).suffix(radius).joined(separator: "\n\n"),
            chunks(after).prefix(radius).joined(separator: "\n\n")
        )
    }

    static func around(full: String, nsRange: NSRange, radius: Int = 3) -> (text: String, above: String, below: String)? {
        let ns = full as NSString
        guard nsRange.location != NSNotFound,
              nsRange.length > 0,
              nsRange.location >= 0,
              nsRange.location + nsRange.length <= ns.length,
              let swiftRange = Range(nsRange, in: full)
        else { return nil }

        let selected = String(full[swiftRange])
        let before = String(full[..<swiftRange.lowerBound])
        let after = String(full[swiftRange.upperBound...])
        return (
            selected,
            chunks(before).suffix(radius).joined(separator: "\n\n"),
            chunks(after).prefix(radius).joined(separator: "\n\n")
        )
    }

    static func withCursor(_ text: String, utf16Offset: Int) -> String {
        if text.contains("<<<CURSOR>>>") { return text }
        let ns = text as NSString
        let clamped = max(0, min(utf16Offset, ns.length))
        guard let splitIndex = Range(NSRange(location: clamped, length: 0), in: text)?.lowerBound else {
            return text + "\n\n<<<CURSOR>>>"
        }
        let before = String(text[..<splitIndex])
        let after = String(text[splitIndex...])
        if after.isEmpty {
            return before.hasSuffix("\n") || before.isEmpty ? "\(before)<<<CURSOR>>>" : "\(before)\n\n<<<CURSOR>>>"
        }
        return "\(before)<<<CURSOR>>>\(after)"
    }

    static func withCursor(_ text: String) -> String {
        withCursor(text, utf16Offset: (text as NSString).length)
    }

    static func insert(_ snippet: String, into full: String, atUTF16Offset offset: Int) -> (updated: String, newCursorOffset: Int) {
        let ns = full as NSString
        let clamped = max(0, min(offset, ns.length))
        let prefix = ns.substring(to: clamped)
        let suffix = ns.substring(from: clamped)
        let trimmedSnippet = snippet.trimmingCharacters(in: .newlines)

        let leadingPad: String
        if prefix.isEmpty || prefix.hasSuffix("\n\n") {
            leadingPad = ""
        } else if prefix.hasSuffix("\n") {
            leadingPad = "\n"
        } else if prefix.hasSuffix(" ") || prefix.hasSuffix("\t") {
            leadingPad = ""
        } else {
            leadingPad = "\n\n"
        }

        let trailingPad: String
        if suffix.isEmpty || suffix.hasPrefix("\n") || suffix.hasPrefix(" ") {
            trailingPad = ""
        } else {
            trailingPad = "\n\n"
        }

        let inserted = leadingPad + trimmedSnippet
        let updated = prefix + inserted + trailingPad + suffix
        let newCursor = (prefix as NSString).length + (inserted as NSString).length
        return (updated, newCursor)
    }

    static func replace(range: NSRange, in full: String, with replacement: String) -> (updated: String, newCursorOffset: Int)? {
        let ns = full as NSString
        guard range.location != NSNotFound,
              range.location >= 0,
              range.location + range.length <= ns.length
        else { return nil }
        let updated = ns.replacingCharacters(in: range, with: replacement)
        let newCursor = range.location + (replacement as NSString).length
        return (updated, newCursor)
    }

    static func insertAfter(range: NSRange, in full: String, text: String) -> (updated: String, newCursorOffset: Int)? {
        let ns = full as NSString
        guard range.location != NSNotFound,
              range.location >= 0,
              range.location + range.length <= ns.length
        else { return nil }
        return insert(text, into: full, atUTF16Offset: range.location + range.length)
    }

    static func lineAndColumn(in text: String, utf16Offset: Int) -> (line: Int, column: Int) {
        let ns = text as NSString
        let clamped = max(0, min(utf16Offset, ns.length))
        let prefix = ns.substring(to: clamped)
        let lines = prefix.components(separatedBy: "\n")
        let line = max(1, lines.count)
        let col = (lines.last?.utf16.count ?? 0) + 1
        return (line, col)
    }

    static func wordCount(in text: String) -> Int {
        TextMetrics.measure(text).totalUnits
    }

    private static func chunks(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
