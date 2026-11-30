import SwiftUI

struct NavigatorSidebar: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var expandedAreas: Set<ProjectArea> = [.notes, .inspiration, .worldbook]
    @State private var creatingInArea: ProjectArea?
    @State private var newFilename = ""
    @State private var renamingTarget: FileMenuTarget?
    @State private var pendingTrashTarget: FileMenuTarget?

    private enum FileMenuTarget: Identifiable, Equatable {
        case chapter(Chapter)
        case auxiliary(ProjectFileItem)

        var id: URL { url }

        var url: URL {
            switch self {
            case .chapter(let ch): return ch.url
            case .auxiliary(let item): return item.url
            }
        }

        var filename: String { url.lastPathComponent }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let project = ws.project {
                header(project: project)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        chaptersSection
                        Divider().padding(.horizontal, 10)
                        projectAreasSection
                    }
                    .padding(.vertical, 10)
                }
                Divider()
                footer
            } else {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "books.vertical")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text("No Novel Open")
                        .font(.headline)
                    Text("Open or create a project folder to see chapters and story files.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Open Folder…") { ws.requestOpenFolder() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Spacer()
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .background(
            // F2 shortcut to rename the active chapter or file
            Button("") {
                triggerRenameForActiveDocument()
            }
            .keyboardShortcut(KeyEquivalent("\u{F705}"), modifiers: [])
            .hidden()
        )
        .sheet(item: $creatingInArea) { area in
            NewAreaFileSheet(area: area, filename: $newFilename) { name in
                let template: String
                if area == .worldbook {
                    template = """
                    ---
                    keys: [\(name)]
                    priority: 5
                    ---

                    Lore details here.
                    """
                } else {
                    template = "# \(name)\n\n"
                }
                ws.createAuxiliaryFile(in: area, filename: name, initialContent: template)
            }
        }
        .sheet(item: $renamingTarget) { target in
            RenameFileSheet(target: target)
                .environmentObject(ws)
        }
        .confirmationDialog(
            "Move \"\(pendingTrashTarget?.filename ?? "")\" to the Trash?",
            isPresented: Binding(
                get: { pendingTrashTarget != nil },
                set: { if !$0 { pendingTrashTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) {
                guard let target = pendingTrashTarget else { return }
                pendingTrashTarget = nil
                Task {
                    switch target {
                    case .chapter(let ch): await ws.trashChapter(ch)
                    case .auxiliary(let item): await ws.trashAuxiliaryFile(item)
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                pendingTrashTarget = nil
            }
        } message: {
            Text("You can restore the file from the macOS Trash if needed.")
        }
    }

    private func triggerRenameForActiveDocument() {
        guard let active = ws.activeDocument else { return }
        switch active {
        case .chapter(let ch): renamingTarget = .chapter(ch)
        case .auxiliary(let item): renamingTarget = .auxiliary(item)
        }
    }

    private func header(project: NovelProject) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    ws.showRenameOpenNovelSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(project.title)
                            .font(.headline)
                            .lineLimit(1)
                        Image(systemName: "pencil")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Click to rename novel folder")
                .contextMenu {
                    Button("Rename Novel…") { ws.showRenameOpenNovelSheet = true }
                    Button("Reveal in Finder") { ws.revealInFinder(project.root) }
                }

                Spacer()

                Button {
                    ws.newChapter()
                } label: {
                    Label("New Chapter", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Create next chapter in chapters/")
            }

            if ws.isCurrentProjectOutsideLibrary {
                HStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text("Outside library")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Import…") {
                        ws.showImportSheet = true
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.link)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.1)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var chaptersSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Manuscript", systemImage: "book.pages")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(ws.chapters.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)

            if let listErr = ws.chapterListError {
                Label(listErr, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            } else if ws.chapters.isEmpty {
                Button {
                    ws.newChapter()
                } label: {
                    Label("Create Chapter 1", systemImage: "doc.badge.plus")
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, 12)
                .padding(.top, 2)
            } else {
                ForEach(ws.chapters) { ch in
                    let isSelected = ws.activeDocument == .chapter(ch)
                    Button {
                        ws.selectChapter(ch)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isSelected ? "doc.text.fill" : "doc.text")
                                .font(.caption)
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                            Text(ch.title)
                                .font(.callout)
                                .lineLimit(1)
                            Spacer()
                            if let m = ws.chapterMetrics[ch.url] {
                                Text(m.compactDisplay)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 6)
                    .contextMenu {
                        fileContextMenu(for: .chapter(ch))
                    }
                }
            }
        }
    }

    private var projectAreasSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("STORY FILES")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)

            ForEach(ProjectArea.auxiliaryAreas) { area in
                let files = ws.areaFiles[area] ?? []
                let isExpanded = expandedAreas.contains(area)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Button {
                            if isExpanded { expandedAreas.remove(area) }
                            else { expandedAreas.insert(area) }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 10)
                                Image(systemName: area.iconName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(area.title)
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Text("\(files.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if area == .notes || area == .worldbook {
                            Button {
                                newFilename = ""
                                creatingInArea = area
                            } label: {
                                Image(systemName: "plus")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("New file in \(area.folderName)/")
                        } else if area == .memory {
                            Button {
                                ws.showMemorySheet = true
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Open Memory Chart Review")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)

                    if isExpanded {
                        if files.isEmpty {
                            Text("Empty")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 32)
                                .padding(.vertical, 2)
                        } else {
                            ForEach(files) { item in
                                let isSelected = ws.activeDocument == .auxiliary(item)
                                Button {
                                    ws.selectAuxiliaryFile(item)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(item.displayName)
                                            .font(.caption)
                                            .lineLimit(1)
                                            .foregroundStyle(isSelected ? Color.accentColor : .primary)
                                        Spacer()
                                    }
                                    .padding(.leading, 28)
                                    .padding(.trailing, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 6)
                                .contextMenu {
                                    fileContextMenu(for: .auxiliary(item))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Shared native .contextMenu for chapters and auxiliary files (§2.2, §3.4)
    @ViewBuilder
    private func fileContextMenu(for target: FileMenuTarget) -> some View {
        Button("Reveal in Finder") {
            ws.revealInFinder(target.url)
        }
        Button("Rename…") {
            renamingTarget = target
        }
        Button("Duplicate") {
            switch target {
            case .chapter(let ch): ws.duplicateChapter(ch)
            case .auxiliary(let item): ws.duplicateAuxiliaryFile(item)
            }
        }
        Button("Copy Path") {
            ws.copyPath(target.url)
        }

        if case .chapter(let ch) = target {
            Divider()
            Button("New Chapter After") {
                ws.newChapterAfter(ch)
            }
        }

        Divider()
        Button("Move to Trash…", role: .destructive) {
            pendingTrashTarget = target
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(ws.hasAPIKey ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(ws.hasAPIKey ? "\(ProviderProfile.find(ws.ai.providerID).label) ready" : "API key needed")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("Settings (⌘,)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private struct RenameFileSheet: View {
        @EnvironmentObject var ws: WorkspaceStore
        @Environment(\.dismiss) private var dismiss

        let target: FileMenuTarget
        @State private var editableText: String
        @State private var errorMessage: String?

        private let chapterParts: ChapterNameParts?

        init(target: FileMenuTarget) {
            self.target = target
            switch target {
            case .chapter(let ch):
                let stem = ch.url.deletingPathExtension().lastPathComponent
                let parts = ChapterIndex.splitName(stem)
                self.chapterParts = parts
                _editableText = State(initialValue: parts.title)
            case .auxiliary(let item):
                self.chapterParts = nil
                _editableText = State(initialValue: item.url.deletingPathExtension().lastPathComponent)
            }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(chapterParts != nil ? "Rename Chapter" : "Rename File")
                    .font(.headline)

                if let parts = chapterParts, let prefix = parts.lockedPrefix {
                    Text("The chapter number prefix is locked so chapter ordering stays intact.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Text(prefix)
                            .font(.callout.monospaced())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.16)))
                            .foregroundStyle(.secondary)

                        TextField("Chapter title", text: $editableText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { commit() }
                    }

                    if editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Warning: leaving the title empty keeps only \"\(prefix)\".")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                } else {
                    TextField("Filename", text: $editableText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { commit() }

                    if chapterParts != nil {
                        Text("This chapter has no numeric prefix; renaming may change its alphabetical position.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Rename") { commit() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding()
            .frame(width: 400)
        }

        private func commit() {
            do {
                switch target {
                case .chapter(let ch):
                    try ws.renameChapter(ch, newTitle: editableText)
                case .auxiliary(let item):
                    try ws.renameAuxiliaryFile(item, newName: editableText)
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct NewAreaFileSheet: View {
    let area: ProjectArea
    @Binding var filename: String
    var onCreate: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New \(area.title) File")
                .font(.headline)
            Text("Created inside `\(area.folderName)/` as a `.md` file.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("File name (e.g. character-elena)", text: $filename)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Create") {
                    onCreate(filename)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding()
        .frame(width: 340)
    }
}
