import Foundation

struct NovelProject: Equatable {
    let root: URL
    var title: String

    static func open(_ root: URL) throws -> NovelProject {
        try ProjectBootstrap.ensureLayout(at: root)
        return readMeta(at: root)
    }

    private static func readMeta(at root: URL) -> NovelProject {
        let json = root.appendingPathComponent("project.json")
        guard let data = try? Data(contentsOf: json),
              let meta = try? JSONDecoder().decode(Meta.self, from: data)
        else { return NovelProject(root: root, title: root.lastPathComponent) }
        return NovelProject(root: root, title: meta.title ?? root.lastPathComponent)
    }

    private struct Meta: Decodable { let title: String? }
}
