import Foundation

struct NovelSummary: Identifiable, Equatable {
    let url: URL
    let chapterCount: Int?
    let readError: String?
    let modified: Date
    let lastOpened: Date?

    var id: URL { url }
    /// Folder name is the sole title (D-06 / §2.3).
    var title: String { url.lastPathComponent }
    var folderName: String { url.lastPathComponent }
    /// Recency used for ordering on the home screen.
    var recency: Date { max(lastOpened ?? .distantPast, modified) }
}

enum NovelLibrary {
    static let rootDefaultsKey = "slywriter.libraryRoot"
    static let recentsDefaultsKey = "slywriter.recentOpened"
    static let defaultFolderName = "SlywriterNovels"

    /// `~/Documents/SlywriterNovels` of the current user (D-06 / §2.2).
    static var defaultRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
        return docs.appendingPathComponent(defaultFolderName, isDirectory: true)
    }

    static func loadRoot(_ defaults: UserDefaults = .standard) -> URL {
        if let path = defaults.string(forKey: rootDefaultsKey), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return defaultRoot
    }

    static func saveRoot(_ url: URL?, _ defaults: UserDefaults = .standard) {
        if let url, url.standardizedFileURL != defaultRoot.standardizedFileURL {
            defaults.set(url.path, forKey: rootDefaultsKey)
        } else {
            defaults.removeObject(forKey: rootDefaultsKey)
        }
    }

    static func ensureRootExists(_ root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// A folder counts as a novel when it has a `project.json` or a `chapters/` directory.
    static func isNovelFolder(_ url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.appendingPathComponent("project.json").path) { return true }
        return fm.fileExists(atPath: url.appendingPathComponent("chapters").path, isDirectory: &isDir) && isDir.boolValue
    }

    static func isInsideLibrary(_ projectURL: URL, libraryRoot: URL) -> Bool {
        projectURL.standardizedFileURL.deletingLastPathComponent().path == libraryRoot.standardizedFileURL.path
    }

    /// Scans `root` for novel folders, throwing on permission/I/O errors (§1.4).
    static func scan(root: URL, recents: [String: Date] = [:]) throws -> [NovelSummary] {
        let fm = FileManager.default
        let entries = try fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )

        var out: [NovelSummary] = []
        for url in entries {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true, isNovelFolder(url) else { continue }
            let count: Int?
            let errText: String?
            do {
                count = try ChapterIndex.list(in: url).count
                errText = nil
            } catch {
                count = nil
                errText = error.localizedDescription
            }
            out.append(NovelSummary(
                url: url.standardizedFileURL,
                chapterCount: count,
                readError: errText,
                modified: latestModification(url),
                lastOpened: recents[url.standardizedFileURL.path]
            ))
        }
        return out.sorted {
            if $0.recency != $1.recency { return $0.recency > $1.recency }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    /// Validates and sanitizes a novel folder name created or renamed in-app (§2.3).
    static func sanitizeNovelName(_ raw: String, fallback: String) throws -> String {
        if raw.contains("\0") || raw.contains("/") || raw.contains(":") {
            throw FileOperationError.invalidName("Novel name cannot contain '/', ':', or null characters.")
        }
        if raw.rangeOfCharacter(from: .controlCharacters) != nil {
            throw FileOperationError.invalidName("Novel name cannot contain control characters.")
        }
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if trimmed == "." || trimmed == ".." {
            throw FileOperationError.invalidName("Invalid novel name.")
        }
        if trimmed.isEmpty {
            return fallback
        }
        if trimmed.count > 100 {
            throw FileOperationError.invalidName("Novel name must be 100 characters or fewer.")
        }
        return trimmed
    }

    static func uniqueFolder(named base: String, in root: URL) -> URL {
        let fm = FileManager.default
        let existingLower = Set(
            ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
                .map { $0.lastPathComponent.lowercased() }
        )
        var candidateName = base
        var n = 2
        while existingLower.contains(candidateName.lowercased())
            || fm.fileExists(atPath: root.appendingPathComponent(candidateName).path) {
            candidateName = "\(base) \(n)"
            n += 1
        }
        return root.appendingPathComponent(candidateName, isDirectory: true)
    }

    static func loadRecents(_ defaults: UserDefaults = .standard) -> [String: Date] {
        guard let raw = defaults.dictionary(forKey: recentsDefaultsKey) as? [String: Double] else { return [:] }
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    static func recordOpened(_ url: URL, _ defaults: UserDefaults = .standard) {
        var raw = (defaults.dictionary(forKey: recentsDefaultsKey) as? [String: Double]) ?? [:]
        raw[url.standardizedFileURL.path] = Date().timeIntervalSince1970
        defaults.set(raw, forKey: recentsDefaultsKey)
    }

    static func renameRecent(from oldURL: URL, to newURL: URL, _ defaults: UserDefaults = .standard) {
        var raw = (defaults.dictionary(forKey: recentsDefaultsKey) as? [String: Double]) ?? [:]
        raw.removeValue(forKey: oldURL.standardizedFileURL.path)
        raw[newURL.standardizedFileURL.path] = Date().timeIntervalSince1970
        defaults.set(raw, forKey: recentsDefaultsKey)
    }

    static func removeRecent(_ url: URL, _ defaults: UserDefaults = .standard) {
        var raw = (defaults.dictionary(forKey: recentsDefaultsKey) as? [String: Double]) ?? [:]
        raw.removeValue(forKey: url.standardizedFileURL.path)
        defaults.set(raw, forKey: recentsDefaultsKey)
    }

    private static func latestModification(_ url: URL) -> Date {
        let fm = FileManager.default
        var latest = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        let chapters = url.appendingPathComponent("chapters", isDirectory: true)
        if let files = try? fm.contentsOfDirectory(at: chapters, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for f in files {
                if let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, d > latest {
                    latest = d
                }
            }
        }
        return latest
    }
}
