import Foundation

struct TextMetrics: Equatable {
    let cjkChars: Int
    let latinWords: Int
    let nonSpaceChars: Int
    let lines: Int

    var totalUnits: Int { cjkChars + latinWords }

    var display: String {
        let formatter = Self.numberFormatter
        let cjkFormatted = formatter.string(from: NSNumber(value: cjkChars)) ?? "\(cjkChars)"
        let wordFormatted = formatter.string(from: NSNumber(value: latinWords)) ?? "\(latinWords)"
        let wordUnit = latinWords == 1 ? "word" : "words"

        switch (cjkChars > 0, latinWords > 0) {
        case (true, true):
            return "\(cjkFormatted) 字 · \(wordFormatted) \(wordUnit)"
        case (true, false):
            return "\(cjkFormatted) 字"
        case (false, true):
            return "\(wordFormatted) \(wordUnit)"
        case (false, false):
            return "0 words"
        }
    }

    var compactDisplay: String {
        if cjkChars > 0 && latinWords > 0 {
            return "\(cjkChars)字·\(latinWords)w"
        } else if cjkChars > 0 {
            return "\(cjkChars) 字"
        } else if latinWords > 0 {
            return "\(latinWords)w"
        } else {
            return "0"
        }
    }

    var tooltip: String {
        let fmt = Self.numberFormatter
        let charsStr = fmt.string(from: NSNumber(value: nonSpaceChars)) ?? "\(nonSpaceChars)"
        let linesStr = fmt.string(from: NSNumber(value: lines)) ?? "\(lines)"
        return "\(display) · \(charsStr) non-space chars · \(linesStr) lines"
    }

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    static func measure(_ text: String) -> TextMetrics {
        if text.isEmpty {
            return TextMetrics(cjkChars: 0, latinWords: 0, nonSpaceChars: 0, lines: 0)
        }

        var cjk = 0
        var latin = 0
        var nonSpace = 0
        var lines = 1
        var inLatinWord = false

        let scalars = Array(text.unicodeScalars)
        let count = scalars.count

        for i in 0..<count {
            let s = scalars[i]
            if s.value == 0x0A {
                lines += 1
            }

            if s.properties.isWhitespace {
                if inLatinWord {
                    latin += 1
                    inLatinWord = false
                }
                continue
            }

            nonSpace += 1

            if isCJKIdeograph(s) || isCJKPunctuation(s) {
                if inLatinWord {
                    latin += 1
                    inLatinWord = false
                }
                cjk += 1
            } else if isLatinWordCore(s) {
                inLatinWord = true
            } else if inLatinWord && isLatinInternalJoiner(s) {
                // Keep contractions/hyphenated words like "don't" or "state-of-the-art" as 1 word
                // only when followed by another Latin letter/digit.
                let nextIsCore = (i + 1 < count) && isLatinWordCore(scalars[i + 1])
                if !nextIsCore {
                    latin += 1
                    inLatinWord = false
                }
            } else {
                if inLatinWord {
                    latin += 1
                    inLatinWord = false
                }
            }
        }

        if inLatinWord {
            latin += 1
        }

        return TextMetrics(cjkChars: cjk, latinWords: latin, nonSpaceChars: nonSpace, lines: lines)
    }

    private static func isCJKIdeograph(_ s: UnicodeScalar) -> Bool {
        switch s.value {
        case 0x4E00...0x9FFF,     // CJK Unified Ideographs
             0x3400...0x4DBF,     // CJK Extension A
             0xF900...0xFAFF,     // CJK Compatibility Ideographs
             0x20000...0x2FA1F:   // CJK Extensions B–F & Compatibility Supplement
            return true
        default:
            return false
        }
    }

    private static func isCJKPunctuation(_ s: UnicodeScalar) -> Bool {
        switch s.value {
        case 0x3000...0x303F,     // CJK Symbols and Punctuation (、。〈〉《》「」『』【】 etc.)
             0xFF00...0xFFEF:     // Halfwidth and Fullwidth Forms (，。！？：；（）～ etc.)
            // Exclude ASCII-equivalent halfwidth Katakana/Latin if fullwidth range overlaps,
            // though FF01..FF5E are fullwidth ASCII variants used in Chinese prose.
            return s.value != 0x3000 // ideographic space is already caught by isWhitespace
        case 0x2018, 0x2019,      // ‘’
             0x201C, 0x201D,      // “”
             0x2026,              // …
             0x2014,              // —
             0x00B7,              // ·
             0x2022:              // •
            return true
        default:
            return false
        }
    }

    private static func isLatinWordCore(_ s: UnicodeScalar) -> Bool {
        let v = s.value
        if (0x30...0x39).contains(v) { return true } // 0-9
        if (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) { return true } // A-Z, a-z
        if (0x00C0...0x024F).contains(v) && s.properties.isAlphabetic { return true } // Latin Extended
        return false
    }

    private static func isLatinInternalJoiner(_ s: UnicodeScalar) -> Bool {
        s.value == 0x27 || s.value == 0x2D || s.value == 0x2019 // ' or - or ’
    }
}
