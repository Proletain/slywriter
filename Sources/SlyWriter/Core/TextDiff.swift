import Foundation

enum TextDiff {
    /// Smallest single replacement (UTF-16 range in `old` + replacement string) turning `old` into `new`.
    static func minimalEdit(from old: String, to new: String) -> (range: NSRange, replacement: String) {
        let a = Array(old.utf16)
        let b = Array(new.utf16)
        var prefix = 0
        let maxPrefix = min(a.count, b.count)
        while prefix < maxPrefix, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        let maxSuffix = min(a.count, b.count) - prefix
        while suffix < maxSuffix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }

        // Never split a surrogate pair at either boundary.
        func isLow(_ u: UInt16) -> Bool { (0xDC00...0xDFFF).contains(u) }
        if prefix > 0,
           (prefix < a.count && isLow(a[prefix])) || (prefix < b.count && isLow(b[prefix])) {
            prefix -= 1
        }
        if suffix > 0, suffix <= a.count, isLow(a[a.count - suffix]) { suffix -= 1 }
        suffix = min(suffix, min(a.count, b.count) - prefix)
        let range = NSRange(location: prefix, length: a.count - prefix - suffix)
        let replacement = String(decoding: b[prefix..<(b.count - suffix)], as: UTF16.self)
        return (range, replacement)
    }
}
