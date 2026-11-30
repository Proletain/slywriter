import SwiftUI

struct NewNovelDialog: View {
    @EnvironmentObject var ws: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var title = "My Novel"
    @State private var seedSample = true

    private var validationError: String? {
        do {
            _ = try NovelLibrary.sanitizeNovelName(title, fallback: "My Novel")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Novel")
                .font(.title3.bold())

            Text("Creates a novel folder inside `\((ws.libraryRoot.path as NSString).abbreviatingWithTildeInPath)`. The folder name is the novel's title.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("Novel title (folder name)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("e.g. 男娘风华录 or Harbor Rain", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { create() }
            }

            Toggle("Include starter sample chapters & worldbook", isOn: $seedSample)
                .font(.callout)

            if let err = validationError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create Novel") { create() }
                    .buttonStyle(.borderedProminent)
                    .disabled(validationError != nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func create() {
        guard validationError == nil else { return }
        let chosenTitle = title
        let includeSample = seedSample
        dismiss()
        Task {
            await ws.createNewNovel(title: chosenTitle, seedSample: includeSample)
        }
    }
}

struct RenameNovelDialog: View {
    enum Subject {
        case openProject(currentName: String)
        case libraryCard(NovelSummary)

        var currentName: String {
            switch self {
            case .openProject(let name): return name
            case .libraryCard(let novel): return novel.title
            }
        }
    }

    @EnvironmentObject var ws: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    let subject: Subject
    @State private var name: String
    @State private var submitError: String?
    @State private var busy = false

    init(subject: Subject) {
        self.subject = subject
        _name = State(initialValue: subject.currentName)
    }

    private var liveValidationError: String? {
        do {
            _ = try NovelLibrary.sanitizeNovelName(name, fallback: subject.currentName)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Novel")
                .font(.title3.bold())

            Text("Renames the novel's folder on disk. All chapters, prompts, lorebook entries, and cursor state are preserved.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Novel folder name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onChange(of: name) { _, _ in submitError = nil }
                .onSubmit { commit() }

            if let err = liveValidationError ?? submitError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(busy)
                Button("Rename") { commit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || liveValidationError != nil)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func commit() {
        guard liveValidationError == nil else { return }
        busy = true
        submitError = nil
        Task {
            defer { busy = false }
            do {
                switch subject {
                case .openProject:
                    try await ws.renameOpenNovel(to: name)
                case .libraryCard(let summary):
                    try await ws.renameLibraryNovel(summary, to: name)
                }
                dismiss()
            } catch {
                submitError = error.localizedDescription
            }
        }
    }
}

struct ImportNovelDialog: View {
    @EnvironmentObject var ws: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    let sourceRoot: URL
    @State private var mode: LibraryImportMode = .copy
    @State private var errorMessage: String?
    @State private var busy = false

    var body: some View {
        let destPreview = NovelLibrary.uniqueFolder(
            named: (try? NovelLibrary.sanitizeNovelName(sourceRoot.lastPathComponent, fallback: "Imported Novel")) ?? "Imported Novel",
            in: ws.libraryRoot
        )

        VStack(alignment: .leading, spacing: 14) {
            Text("Import Novel into Library")
                .font(.title3.bold())

            Text("Imports `chapters/`, `notes/`, `inspiration/`, `memory/`, `worldbook/`, `prompts/`, `scene/`, `style/`, `chat/`, and `project.json` from:")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text((sourceRoot.path as NSString).abbreviatingWithTildeInPath)
                .font(.monospaced(.caption)())
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))

            Picker("Method", selection: $mode) {
                ForEach(LibraryImportMode.allCases) { m in
                    Text(m.label).tag(m)
                }
            }
            .pickerStyle(.radioGroup)

            Text("Target folder: `\((destPreview.path as NSString).abbreviatingWithTildeInPath)` (you can rename the novel afterwards).")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(busy)
                Button(mode == .copy ? "Copy & Open" : "Move & Open") {
                    runImport()
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func runImport() {
        busy = true
        errorMessage = nil
        Task {
            defer { busy = false }
            do {
                try await ws.importIntoLibrary(sourceRoot: sourceRoot, mode: mode)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
