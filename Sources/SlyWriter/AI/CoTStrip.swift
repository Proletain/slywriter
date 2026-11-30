import Foundation

enum CoTStrip {
    struct Parsed: Equatable {
        let prose: String
        let thinking: String?
    }

    static func parse(from raw: String) -> Parsed {
        let pairs: [(open: String, close: String)] = [
            ("<thinking>", "</thinking>"),
            ("<think>", "</think>")
        ]
        for pair in pairs {
            if let closeRange = raw.range(of: pair.close, options: .caseInsensitive) {
                let prose = String(raw[closeRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                let beforeClose = String(raw[..<closeRange.lowerBound])
                let thinking: String
                if let openRange = beforeClose.range(of: pair.open, options: .caseInsensitive) {
                    thinking = String(beforeClose[openRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    thinking = beforeClose.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return Parsed(
                    prose: prose,
                    thinking: thinking.isEmpty ? nil : thinking
                )
            }
        }
        return Parsed(
            prose: raw.trimmingCharacters(in: .whitespacesAndNewlines),
            thinking: nil
        )
    }

    static func prose(from raw: String) -> String {
        parse(from: raw).prose
    }

    static func thinking(from raw: String) -> String? {
        parse(from: raw).thinking
    }
}
