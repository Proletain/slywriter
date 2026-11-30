import Foundation

struct NovelSummary: Identifiable, Equatable {
    let url: URL
    let title: String
    let chapterCount: Int
    let modified: Date
    let lastOpened: Date?

    var id: URL { url }
    var folderName: String { url.lastPathComponent }
    /// Recency used for ordering on the home screen.
    var recency: Date { max(lastOpened ?? .distantPast, modified) }
}

enum NovelLibrary {
    static let rootDefaultsKey = "slywriter.libraryRoot"
    static let recentsDefaultsKey = "slywriter.recentOpened"

    /// `~/Documents` of the current user (not hard-coded to any user name).
    static var defaultRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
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

    /// A folder counts as a novel when it has a `project.json` or a `chapters/` directory.
    static func isNovelFolder(_ url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.appendingPathComponent("project.json").path) { return true }
        return fm.fileExists(atPath: url.appendingPathComponent("chapters").path, isDirectory: &isDir) && isDir.boolValue
    }

    static func scan(root: URL, recents: [String: Date] = [:]) -> [NovelSummary] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var out: [NovelSummary] = []
        for url in entries {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true, isNovelFolder(url) else { continue }
            let title = readTitle(url) ?? url.lastPathComponent
            let chapterCount = ChapterIndex.list(in: url).count
            out.append(NovelSummary(
                url: url,
                title: title,
                chapterCount: chapterCount,
                modified: latestModification(url),
                lastOpened: recents[url.standardizedFileURL.path]
            ))
        }
        return out.sorted {
            if $0.recency != $1.recency { return $0.recency > $1.recency }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    static func uniqueFolder(named base: String, in root: URL) -> URL {
        let fm = FileManager.default
        var candidate = root.appendingPathComponent(base, isDirectory: true)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(base) \(n)", isDirectory: true)
            n += 1
        }
        return candidate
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

    private static func readTitle(_ url: URL) -> String? {
        struct Meta: Decodable { let title: String? }
        guard let data = try? Data(contentsOf: url.appendingPathComponent("project.json")),
              let meta = try? JSONDecoder().decode(Meta.self, from: data),
              let title = meta.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty
        else { return nil }
        return title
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
