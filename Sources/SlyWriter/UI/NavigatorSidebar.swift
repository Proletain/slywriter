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
                    Text(L10n.string("sidebar.noNovelOpen"))
                        .font(.headline)
                    Text(L10n.string("sidebar.noNovelOpen.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(L10n.string("home.openFolder")) { ws.requestOpenFolder() }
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
            L10n.format("sidebar.trash.confirmTitle", pendingTrashTarget?.filename ?? ""),
            isPresented: Binding(
                get: { pendingTrashTarget != nil },
                set: { if !$0 { pendingTrashTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L10n.string("home.trash.confirmAction"), role: .destructive) {
                guard let target = pendingTrashTarget else { return }
                pendingTrashTarget = nil
                Task {
                    switch target {
                    case .chapter(let ch): await ws.trashChapter(ch)
                    case .auxiliary(let item): await ws.trashAuxiliaryFile(item)
                    }
                }
            }
            Button(L10n.string("common.cancel"), role: .cancel) {
                pendingTrashTarget = nil
            }
        } message: {
            Text(L10n.string("sidebar.trash.confirmMessage"))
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
                .help(L10n.string("sidebar.renameNovel.help"))
                .contextMenu {
                    Button(L10n.string("home.card.rename")) { ws.showRenameOpenNovelSheet = true }
                    Button(L10n.string("common.revealInFinder")) { ws.revealInFinder(project.root) }
                }

                Spacer()

                Button {
                    ws.newChapter()
                } label: {
                    Label(L10n.string("app.newChapter"), systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(L10n.string("sidebar.newChapter.help"))
            }

            if ws.isCurrentProjectOutsideLibrary {
                HStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text(L10n.string("sidebar.outsideLibrary"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.string("sidebar.import")) {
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
                Label(L10n.string("sidebar.manuscript"), systemImage: "book.pages")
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
                    Label(L10n.string("sidebar.createChapter1"), systemImage: "doc.badge.plus")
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
                            Text(ChapterDisplay(chapter: ch).singleLine)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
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
            Text(L10n.string("sidebar.storyFiles"))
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
                            .help(L10n.format("sidebar.newAreaFile.help", area.folderName))
                        } else if area == .memory {
                            Button {
                                ws.showMemorySheet = true
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(L10n.string("sidebar.openMemoryReview.help"))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)

                    if isExpanded {
                        if files.isEmpty {
                            Text(L10n.string("sidebar.empty"))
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
        Button(L10n.string("common.revealInFinder")) {
            ws.revealInFinder(target.url)
        }
        Button(L10n.string("sidebar.context.rename")) {
            renamingTarget = target
        }
        Button(L10n.string("sidebar.context.duplicate")) {
            switch target {
            case .chapter(let ch): ws.duplicateChapter(ch)
            case .auxiliary(let item): ws.duplicateAuxiliaryFile(item)
            }
        }
        Button(L10n.string("sidebar.context.copyPath")) {
            ws.copyPath(target.url)
        }

        if case .chapter(let ch) = target {
            Divider()
            Button(L10n.string("sidebar.context.newChapterAfter")) {
                ws.newChapterAfter(ch)
            }
        }

        Divider()
        Button(L10n.string("home.card.moveToTrash"), role: .destructive) {
            pendingTrashTarget = target
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(ws.hasAPIKey ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(ws.hasAPIKey
                 ? L10n.format("sidebar.providerReady", ProviderProfile.find(ws.ai.providerID).label)
                 : L10n.string("sidebar.apiKeyNeeded"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help(L10n.string("home.settingsShortcut"))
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
                Text(chapterParts != nil ? L10n.string("sidebar.renameSheet.chapterTitle") : L10n.string("sidebar.renameSheet.fileTitle"))
                    .font(.headline)

                if let parts = chapterParts, let prefix = parts.lockedPrefix {
                    Text(L10n.string("sidebar.renameSheet.lockedPrefixNote"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Text(prefix)
                            .font(.callout.monospaced())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.16)))
                            .foregroundStyle(.secondary)

                        TextField(L10n.string("sidebar.renameSheet.chapterPlaceholder"), text: $editableText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { commit() }
                    }

                    if editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(L10n.format("sidebar.renameSheet.emptyTitleWarning", prefix))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                } else {
                    TextField(L10n.string("sidebar.renameSheet.filenamePlaceholder"), text: $editableText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { commit() }

                    if chapterParts != nil {
                        Text(L10n.string("sidebar.renameSheet.noPrefixWarning"))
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
                    Button(L10n.string("common.cancel")) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button(L10n.string("sidebar.renameSheet.renameAction")) { commit() }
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
            Text(L10n.format("sidebar.newAreaFile.title", area.title))
                .font(.headline)
            Text(L10n.format("sidebar.newAreaFile.subtitle", area.folderName))
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(L10n.string("sidebar.newAreaFile.placeholder"), text: $filename)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(L10n.string("common.cancel")) { dismiss() }
                Button(L10n.string("sidebar.newAreaFile.create")) {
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
