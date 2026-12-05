import Foundation

enum ProjectArea: String, CaseIterable, Identifiable, Hashable {
    case chapters
    case notes
    case inspiration
    case worldbook
    case memory
    case prompts
    case scene
    case style

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chapters: return L10n.string("area.chapters.title")
        case .notes: return L10n.string("area.notes.title")
        case .inspiration: return L10n.string("area.inspiration.title")
        case .worldbook: return L10n.string("area.worldbook.title")
        case .memory: return L10n.string("area.memory.title")
        case .prompts: return L10n.string("area.prompts.title")
        case .scene: return L10n.string("area.scene.title")
        case .style: return L10n.string("area.style.title")
        }
    }

    /// Canonical English area name for AI prompt templates (never localized).
    var canonicalTitle: String {
        switch self {
        case .chapters: return "Chapters"
        case .notes: return "Notes"
        case .inspiration: return "Inspiration"
        case .worldbook: return "Worldbook"
        case .memory: return "Memory"
        case .prompts: return "Prompts"
        case .scene: return "Scene Steering"
        case .style: return "Style"
        }
    }

    var roleDescription: String {
        switch self {
        case .chapters: return L10n.string("area.chapters.role")
        case .notes: return L10n.string("area.notes.role")
        case .inspiration: return L10n.string("area.inspiration.role")
        case .worldbook: return L10n.string("area.worldbook.role")
        case .memory: return L10n.string("area.memory.role")
        case .prompts: return L10n.string("area.prompts.role")
        case .scene: return L10n.string("area.scene.role")
        case .style: return L10n.string("area.style.role")
        }
    }

    var iconName: String {
        switch self {
        case .chapters: return "book.pages"
        case .notes: return "note.text"
        case .inspiration: return "sparkles"
        case .worldbook: return "globe.americas"
        case .memory: return "tablecells"
        case .prompts: return "text.bubble"
        case .scene: return "pin"
        case .style: return "paintbrush"
        }
    }

    var folderName: String { rawValue }

    static var auxiliaryAreas: [ProjectArea] {
        [.notes, .inspiration, .worldbook, .memory, .prompts, .scene, .style]
    }
}

struct ProjectFileItem: Identifiable, Hashable {
    let url: URL
    let area: ProjectArea
    let relativePath: String
    let displayName: String

    var id: URL { url }
}

enum ProjectFileIndex {
    static func listFiles(in root: URL, area: ProjectArea) -> [ProjectFileItem] {
        let baseDir = root.appendingPathComponent(area.folderName, isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: baseDir.path),
              let enumerator = fm.enumerator(
                at: baseDir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
              )
        else { return [] }

        var items: [ProjectFileItem] = []
        let basePrefix = baseDir.standardizedFileURL.path + "/"
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let ext = fileURL.pathExtension.lowercased()
            guard ["md", "txt", "json"].contains(ext) else { continue }
            let stdPath = fileURL.standardizedFileURL.path
            let relInArea = stdPath.hasPrefix(basePrefix)
                ? String(stdPath.dropFirst(basePrefix.count))
                : fileURL.lastPathComponent
            let relPath = "\(area.folderName)/\(relInArea)"
            items.append(ProjectFileItem(
                url: fileURL,
                area: area,
                relativePath: relPath,
                displayName: relInArea
            ))
        }

        return items.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }
}
