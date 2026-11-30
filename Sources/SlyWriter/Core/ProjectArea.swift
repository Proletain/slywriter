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
        case .chapters: return "Active Manuscript"
        case .notes: return "Ideas & Suggestions (never auto-edits chapters)"
        case .inspiration: return "Deferred Continue Prose Bank"
        case .worldbook: return "Keyword-Triggered Lore Entries"
        case .memory: return "Authoritative Story-State Chart"
        case .prompts: return "System & Action Prompt Templates"
        case .scene: return "Pinned Per-Chapter Steering"
        case .style: return "Voice & Prose Examples"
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
