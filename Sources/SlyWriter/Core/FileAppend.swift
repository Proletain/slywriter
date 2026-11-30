import Foundation

enum FileAppend {
    static func append(project: URL, relativePath: String, header: String, body: String) throws {
        let url = project.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let block = "\n\n\(header)\n\n\(trimmedBody)\n"
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(block.utf8))
        } else {
            let initial = "\(header)\n\n\(trimmedBody)\n"
            try initial.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
