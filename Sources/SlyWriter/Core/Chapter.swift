import Foundation

struct Chapter: Identifiable, Hashable {
    let url: URL
    let index: Int?
    let title: String

    var id: URL { url }

    init(url: URL) {
        self.url = url
        let parsed = ChapterIndex.parseName(url.deletingPathExtension().lastPathComponent)
        index = parsed.number
        title = parsed.display
    }
}

struct ChapterNameParts: Equatable {
    let lockedPrefix: String?
    let separator: String
    let title: String

    var hasNumericPrefix: Bool { lockedPrefix != nil }

    func joinedStem(with newTitle: String) -> String {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let prefix = lockedPrefix else { return trimmed }
        if trimmed.isEmpty { return prefix }
        let sep = separator.isEmpty ? " " : separator
        return "\(prefix)\(sep)\(trimmed)"
    }
}

enum ChapterNaming {
    static func filename(number: Int, language: ContentLanguage) -> String {
        switch language {
        case .en: return "chapter \(number).md"
        case .zhHans, .zhHK: return "第\(number)章.md"
        case .de: return "Kapitel \(number).md"
        }
    }

    static func heading(number: Int, language: ContentLanguage) -> String {
        switch language {
        case .en: return "# Chapter \(number)"
        case .zhHans, .zhHK: return "# 第\(number)章"
        case .de: return "# Kapitel \(number)"
        }
    }

    static func sceneSlug(number: Int, language: ContentLanguage) -> String {
        switch language {
        case .en: return "chapter \(number)"
        case .zhHans, .zhHK: return "第\(number)章"
        case .de: return "Kapitel \(number)"
        }
    }

    static func displayPrefix(number: Int, uiLanguage: ResolvedLanguage) -> String {
        switch uiLanguage {
        case .en: return "Chapter \(number)"
        case .zhHans, .zhHK: return "第\(number)章"
        case .de: return "Kapitel \(number)"
        }
    }

    static func inferContentLanguage(
        from chapters: [Chapter],
        fallback: ContentLanguage = L10n.launchResolvedLanguage.contentLanguage
    ) -> ContentLanguage {
        let zhRegex = try? NSRegularExpression(pattern: #"第[0-9零〇一二两三四五六七八九十百千万]+章"#)
        let deRegex = try? NSRegularExpression(pattern: #"(?i)\bkapitel\s*\d+"#)
        let enRegex = try? NSRegularExpression(pattern: #"(?i)\bchapter\s*\d+"#)

        let stems = chapters.map { $0.url.deletingPathExtension().lastPathComponent }
        if let zhMatch = stems.first(where: { stem in
            let range = NSRange(stem.startIndex..., in: stem)
            return zhRegex?.firstMatch(in: stem, range: range) != nil
        }) {
            let tradHints = CharacterSet(charactersIn: "裡著門開關書畫夢龍鳳歲時雲體風語後萬")
            if zhMatch.unicodeScalars.contains(where: { tradHints.contains($0) }) || fallback == .zhHK {
                return .zhHK
            }
            return .zhHans
        }
        if stems.contains(where: { stem in
            let range = NSRange(stem.startIndex..., in: stem)
            return deRegex?.firstMatch(in: stem, range: range) != nil
        }) {
            return .de
        }
        if stems.contains(where: { stem in
            let range = NSRange(stem.startIndex..., in: stem)
            return enRegex?.firstMatch(in: stem, range: range) != nil
        }) {
            return .en
        }
        return fallback
    }
}

/// Shared localized display helper for chapter rows, editor headers, and Home cards (§9.1).
struct ChapterDisplay: Equatable {
    let prefix: String?
    let name: String

    var label: String {
        prefix ?? name
    }

    var singleLine: String {
        guard let prefix else { return name }
        return name.isEmpty ? prefix : "\(prefix) · \(name)"
    }

    init(chapter: Chapter, uiLanguage: ResolvedLanguage = L10n.launchResolvedLanguage) {
        let stem = chapter.url.deletingPathExtension().lastPathComponent
        let parts = ChapterIndex.splitName(stem)
        if let idx = chapter.index, parts.hasNumericPrefix {
            self.prefix = ChapterNaming.displayPrefix(number: idx, uiLanguage: uiLanguage)
            var cleaned = parts.title.trimmingCharacters(in: .whitespacesAndNewlines)
            while let first = cleaned.first, ["-", "–", "—", "·", ":"].contains(first) {
                cleaned.removeFirst()
                cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            self.name = cleaned
        } else {
            self.prefix = nil
            self.name = stem
        }
    }
}

enum ChapterIndex {
    struct Parsed { let number: Int?; let display: String }

    private static let leadingDigitsRegexIndex = 4
    private static let regexes: [NSRegularExpression] = [
        #"(?i)chapter\s*(\d+)"#,
        #"第([0-9零〇一二两三四五六七八九十百千万]+)章"#,
        #"(?i)ch\.?\s*(\d+)"#,
        #"(?i)kapitel\s*(\d+)"#,
        #"^(\d+)(?:[\s\-_.]|$)"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func parseName(_ name: String) -> Parsed {
        for rx in regexes {
            let r = NSRange(name.startIndex..., in: name)
            guard let m = rx.firstMatch(in: name, range: r), m.numberOfRanges > 1,
                  let cr = Range(m.range(at: 1), in: name),
                  let n = parseChapterNumber(String(name[cr]))
            else { continue }
            return Parsed(number: n, display: name)
        }
        return Parsed(number: nil, display: name)
    }

    static func splitName(_ stem: String) -> ChapterNameParts {
        for (idx, rx) in regexes.enumerated() {
            let r = NSRange(stem.startIndex..., in: stem)
            guard let m = rx.firstMatch(in: stem, range: r),
                  m.numberOfRanges > 1,
                  let numRange = Range(m.range(at: 1), in: stem),
                  parseChapterNumber(String(stem[numRange])) != nil,
                  let fullMatchRange = Range(m.range(at: 0), in: stem)
            else { continue }

            // For the leading-digits regex (`^(\d+)(?:[\s\-_.]|$)`), lock only the digits
            // and keep the delimiter character as the separator.
            if idx == leadingDigitsRegexIndex {
                let prefix = String(stem[numRange])
                let matchedDelimiter = String(stem[numRange.upperBound..<fullMatchRange.upperBound])
                let remainder = String(stem[fullMatchRange.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
                let sep = matchedDelimiter.isEmpty ? " " : matchedDelimiter
                return ChapterNameParts(lockedPrefix: prefix, separator: sep, title: remainder)
            }

            let prefix = String(stem[fullMatchRange])
            let afterPrefix = String(stem[fullMatchRange.upperBound...])
            let leadingWsCount = afterPrefix.prefix(while: { $0.isWhitespace }).count
            let separator = leadingWsCount > 0 ? String(afterPrefix.prefix(leadingWsCount)) : " "
            let remainder = String(afterPrefix.dropFirst(leadingWsCount))
            return ChapterNameParts(lockedPrefix: prefix, separator: separator, title: remainder)
        }

        return ChapterNameParts(lockedPrefix: nil, separator: "", title: stem)
    }

    static func parseChapterNumber(_ token: String) -> Int? {
        if let ascii = Int(token) { return ascii }
        let digits: [Character: Int] = [
            "零": 0, "〇": 0,
            "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
            "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
        ]
        let units: [Character: Int] = ["十": 10, "百": 100, "千": 1_000, "万": 10_000]

        var total = 0
        var section = 0
        var current = 0
        var hasValue = false

        for ch in token {
            if let d = digits[ch] {
                current = d
                hasValue = true
            } else if let u = units[ch] {
                hasValue = true
                if u == 10_000 {
                    section = (section + current) * u
                    total += section
                    section = 0
                    current = 0
                } else {
                    let factor = (current == 0 && u == 10) ? 1 : current
                    section += factor * u
                    current = 0
                }
            } else {
                return nil
            }
        }
        return hasValue ? (total + section + current) : nil
    }

    /// Lists chapters in `root/chapters/`, throwing on permission or I/O errors (§1.4).
    static func list(in root: URL) throws -> [Chapter] {
        let fm = FileManager.default
        _ = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)

        let dir = root.appendingPathComponent("chapters", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }

        let urls = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        return urls
            .filter { ["md", "txt"].contains($0.pathExtension.lowercased()) }
            .map(Chapter.init)
            .sorted { a, b in
                switch (a.index, b.index) {
                case let (.some(x), .some(y)):
                    if x != y { return x < y }
                    return a.title.localizedStandardCompare(b.title) == .orderedAscending
                case (.some, .none): return true
                case (.none, .some): return false
                case (.none, .none): return a.title.localizedStandardCompare(b.title) == .orderedAscending
                }
            }
    }

    static func nextChapterURL(
        root: URL,
        chapters: [Chapter],
        contentLanguage: ContentLanguage = .en
    ) -> URL {
        var n = (chapters.compactMap(\.index).max() ?? 0) + 1
        let fm = FileManager.default
        var candidate = root.appendingPathComponent("chapters/\(ChapterNaming.filename(number: n, language: contentLanguage))")
        while fm.fileExists(atPath: candidate.path) {
            n += 1
            candidate = root.appendingPathComponent("chapters/\(ChapterNaming.filename(number: n, language: contentLanguage))")
        }
        return candidate
    }
}
