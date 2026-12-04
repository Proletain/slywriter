import Foundation

enum NovelProjectError: LocalizedError, Equatable {
    case directoryNotFound(String)
    case notADirectory(String)
    case notANovelFolder(String)

    var errorDescription: String? {
        switch self {
        case .directoryNotFound(let path):
            return L10n.format("error.project.directoryNotFound", path)
        case .notADirectory(let name):
            return L10n.format("error.project.notADirectory", name)
        case .notANovelFolder(let name):
            return L10n.format("error.project.notANovelFolder", name)
        }
    }
}

struct ProjectMetadata: Codable, Equatable {
    var version: Int
    var contentLanguage: ContentLanguage?

    init(version: Int = 1, contentLanguage: ContentLanguage? = nil) {
        self.version = version
        self.contentLanguage = contentLanguage
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        contentLanguage = try c.decodeIfPresent(ContentLanguage.self, forKey: .contentLanguage)
    }
}

struct NovelProject: Equatable {
    let root: URL
    let contentLanguage: ContentLanguage

    /// Folder name is the sole title (D-06 / §2.3).
    var title: String { root.lastPathComponent }

    init(root: URL, contentLanguage: ContentLanguage = L10n.launchResolvedLanguage.contentLanguage) {
        self.root = root.standardizedFileURL
        self.contentLanguage = contentLanguage
    }

    static func readMetadata(at root: URL) -> ProjectMetadata? {
        let url = root.appendingPathComponent("project.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ProjectMetadata.self, from: data)
    }

    static func saveContentLanguage(_ language: ContentLanguage, at root: URL) throws {
        let url = root.appendingPathComponent("project.json")
        var meta = readMetadata(at: root) ?? ProjectMetadata()
        meta.contentLanguage = language
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(meta)
        try data.write(to: url, options: .atomic)
    }

    /// Read-only load (§1.1): never writes directories or files into `root`.
    static func load(_ root: URL) throws -> NovelProject {
        let fm = FileManager.default
        let std = root.standardizedFileURL
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: std.path, isDirectory: &isDir) else {
            throw NovelProjectError.directoryNotFound(std.path)
        }
        guard isDir.boolValue else {
            throw NovelProjectError.notADirectory(std.lastPathComponent)
        }
        // Verify read permission on the root directory (never swallow TCC/POSIX errors).
        _ = try fm.contentsOfDirectory(at: std, includingPropertiesForKeys: nil)

        guard NovelLibrary.isNovelFolder(std) else {
            throw NovelProjectError.notANovelFolder(std.lastPathComponent)
        }
        // Verify chapters/ is readable if present.
        let chapters = try ChapterIndex.list(in: std)
        let metadata = readMetadata(at: std)
        let resolvedContentLang = metadata?.contentLanguage
            ?? ChapterNaming.inferContentLanguage(from: chapters)
        return NovelProject(root: std, contentLanguage: resolvedContentLang)
    }

    /// Scaffolds a novel folder on disk (§1.1): used only by New Novel, Sample Novel, and confirmed Import.
    static func create(
        at root: URL,
        seedSample: Bool = false,
        contentLanguage: ContentLanguage = L10n.launchResolvedLanguage.contentLanguage
    ) throws -> NovelProject {
        let std = root.standardizedFileURL
        if seedSample {
            try ProjectBootstrap.seedFullNovel(at: std, contentLanguage: contentLanguage)
        } else {
            try ProjectBootstrap.ensureLayout(at: std, contentLanguage: contentLanguage)
            let existing = try ChapterIndex.list(in: std)
            if existing.isEmpty {
                let ch1 = std.appendingPathComponent("chapters/\(ChapterNaming.filename(number: 1, language: contentLanguage))")
                let heading = ChapterNaming.heading(number: 1, language: contentLanguage)
                try "\(heading)\n\n".write(to: ch1, atomically: true, encoding: .utf8)
            }
        }
        return NovelProject(root: std, contentLanguage: contentLanguage)
    }
}
