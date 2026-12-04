import SwiftUI

struct NewNovelDialog: View {
    @EnvironmentObject var ws: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppLanguage.askContentLanguageKey) private var askContentLanguage = true
    @AppStorage(AppLanguage.defaultContentLanguageKey) private var defaultContentLanguageRaw = L10n.launchResolvedLanguage.contentLanguage.rawValue

    @State private var title = L10n.string("novelDialog.new.defaultTitle")
    @State private var seedSample = true
    @State private var contentLanguage: ContentLanguage = L10n.launchResolvedLanguage.contentLanguage

    private var validationError: String? {
        do {
            _ = try NovelLibrary.sanitizeNovelName(title, fallback: L10n.string("novelDialog.new.defaultTitle"))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("novelDialog.new.title"))
                .font(.title3.bold())

            Text(L10n.format("novelDialog.new.subtitle", (ws.libraryRoot.path as NSString).abbreviatingWithTildeInPath))
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string("novelDialog.new.fieldLabel"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField(L10n.string("novelDialog.new.fieldPlaceholder"), text: $title)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { create() }
            }

            if askContentLanguage {
                Picker(L10n.string("novelDialog.new.contentLanguage"), selection: $contentLanguage) {
                    ForEach(ContentLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
            }

            Toggle(L10n.string("novelDialog.new.includeSample"), isOn: $seedSample)
                .font(.callout)

            if let err = validationError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(L10n.string("common.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.string("novelDialog.new.create")) { create() }
                    .buttonStyle(.borderedProminent)
                    .disabled(validationError != nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            contentLanguage = askContentLanguage
                ? L10n.launchResolvedLanguage.contentLanguage
                : (ContentLanguage(rawValue: defaultContentLanguageRaw) ?? L10n.launchResolvedLanguage.contentLanguage)
        }
    }

    private func create() {
        guard validationError == nil else { return }
        let chosenTitle = title
        let includeSample = seedSample
        let chosenLang = askContentLanguage
            ? contentLanguage
            : (ContentLanguage(rawValue: defaultContentLanguageRaw) ?? L10n.launchResolvedLanguage.contentLanguage)
        dismiss()
        Task {
            await ws.createNewNovel(title: chosenTitle, seedSample: includeSample, contentLanguage: chosenLang)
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
            Text(L10n.string("novelDialog.rename.title"))
                .font(.title3.bold())

            Text(L10n.string("novelDialog.rename.subtitle"))
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField(L10n.string("novelDialog.rename.placeholder"), text: $name)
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
                Button(L10n.string("common.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(busy)
                Button(L10n.string("sidebar.renameSheet.renameAction")) { commit() }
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
            Text(L10n.string("novelDialog.import.title"))
                .font(.title3.bold())

            Text(L10n.string("novelDialog.import.subtitle"))
                .font(.caption)
                .foregroundStyle(.secondary)

            Text((sourceRoot.path as NSString).abbreviatingWithTildeInPath)
                .font(.monospaced(.caption)())
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))

            Picker(L10n.string("novelDialog.import.method"), selection: $mode) {
                ForEach(LibraryImportMode.allCases) { m in
                    Text(m.label).tag(m)
                }
            }
            .pickerStyle(.radioGroup)

            Text(L10n.format("novelDialog.import.targetFolder", (destPreview.path as NSString).abbreviatingWithTildeInPath))
                .font(.caption2)
                .foregroundStyle(.secondary)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(L10n.string("common.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(busy)
                Button(mode == .copy ? L10n.string("novelDialog.import.copyAndOpen") : L10n.string("novelDialog.import.moveAndOpen")) {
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
