import Foundation

enum NovelProjectError: LocalizedError, Equatable {
    case directoryNotFound(String)
    case notADirectory(String)
    case notANovelFolder(String)

    var errorDescription: String? {
        switch self {
        case .directoryNotFound(let path):
            return "Folder does not exist: \(path)"
        case .notADirectory(let name):
            return "\"\(name)\" is a file, not a folder."
        case .notANovelFolder(let name):
            return "\"\(name)\" is not a novel folder (missing chapters/ or project.json)."
        }
    }
}

struct NovelProject: Equatable {
    let root: URL

    /// Folder name is the sole title (D-06 / §2.3).
    var title: String { root.lastPathComponent }

    init(root: URL) {
        self.root = root.standardizedFileURL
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
        _ = try ChapterIndex.list(in: std)
        return NovelProject(root: std)
    }

    /// Scaffolds a novel folder on disk (§1.1): used only by New Novel, Sample Novel, and confirmed Import.
    static func create(at root: URL, seedSample: Bool = false) throws -> NovelProject {
        let std = root.standardizedFileURL
        if seedSample {
            try ProjectBootstrap.seedFullNovel(at: std)
        } else {
            try ProjectBootstrap.ensureLayout(at: std)
            let existing = try ChapterIndex.list(in: std)
            if existing.isEmpty {
                let ch1 = std.appendingPathComponent("chapters/chapter 1.md")
                try "# Chapter 1\n\n".write(to: ch1, atomically: true, encoding: .utf8)
            }
        }
        return NovelProject(root: std)
    }
}
