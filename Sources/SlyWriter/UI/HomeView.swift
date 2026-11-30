import AppKit
import SwiftUI

/// Main menu: shows the novels found in `~/Documents/SlywriterNovels` (or custom library root).
struct HomeView: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var showNewNovelSheet = false
    @State private var renamingNovel: NovelSummary?
    @State private var importSourceURL: URL?

    private let columns = [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                actions
                novelSection
                howItWorks
                apiKeyNote
            }
            .padding(36)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear { ws.refreshLibrary() }
        .sheet(isPresented: $showNewNovelSheet) {
            NewNovelDialog()
                .environmentObject(ws)
        }
        .sheet(item: $renamingNovel) { summary in
            RenameNovelDialog(subject: .libraryCard(summary))
                .environmentObject(ws)
        }
        .sheet(isPresented: Binding(
            get: { importSourceURL != nil },
            set: { if !$0 { importSourceURL = nil } }
        )) {
            if let src = importSourceURL {
                ImportNovelDialog(sourceRoot: src)
                    .environmentObject(ws)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("slywriter")
                .font(.largeTitle.bold())
            Text("Your manuscript lives on disk; AI is your cowriter.")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                showNewNovelSheet = true
            } label: {
                Label("New Novel…", systemImage: "plus.rectangle.on.folder")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .help("Create a new novel folder inside \(ws.libraryRoot.path)")

            Button {
                ws.requestOpenFolder()
            } label: {
                Label("Open Folder…", systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help("Open an existing novel folder read-only (⌘O)")

            Button {
                chooseFolderToImport()
            } label: {
                Label("Import into Library…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help("Copy or move an existing novel folder into \(ws.libraryRoot.lastPathComponent)")

            Spacer()

            Button {
                ws.refreshLibrary()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Rescan the library folder")
        }
    }

    private var novelSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Your Novels")
                    .font(.headline)
                Spacer()
                Text(abbreviated(ws.libraryRoot))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(ws.libraryRoot.path)
                SettingsLink {
                    Text("Change…").font(.caption)
                }
                .buttonStyle(.link)
            }

            if let libError = ws.libraryError {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text("Couldn't read library folder")
                            .font(.callout.weight(.semibold))
                    }
                    Text(libError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button("Retry") { ws.refreshLibrary() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        SettingsLink { Text("Change Library Folder…") }
                            .controlSize(.small)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.red.opacity(0.3), lineWidth: 1))
            } else if ws.novels.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No novels found in this library yet.")
                        .font(.callout.weight(.medium))
                    Text("Every sub-folder in `\(abbreviated(ws.libraryRoot))` with `chapters/` or `project.json` appears here. Click New Novel… to create one, or Import into Library… if you already have a novel folder elsewhere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5])))
                .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(ws.novels) { novel in
                        NovelCard(
                            novel: novel,
                            open: { Task { await ws.open(novel.url) } },
                            rename: { renamingNovel = novel }
                        )
                    }
                }
            }
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How it works").font(.headline)
            step("1", "Write in plain files", "Each novel is a folder in SlywriterNovels/; chapters live in chapters/ and autosave as you type.")
            step("2", "Continue, Suggest, or Chat", "Write forward from your cursor, revise a highlighted passage, or discuss plot and lore in Chat.")
            step("3", "You decide where text goes", "AI output never alters your manuscript until you click Insert, Replace, → Notes, or → Inspiration.")
        }
    }

    private func step(_ n: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(n)
                .font(.callout.bold())
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.16)))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var apiKeyNote: some View {
        HStack(spacing: 10) {
            Image(systemName: ws.hasAPIKey ? "checkmark.seal.fill" : "key.fill")
                .foregroundStyle(ws.hasAPIKey ? .green : .orange)
            Text(ws.hasAPIKey
                 ? "\(ProviderProfile.find(ws.ai.providerID).label) key is saved in Keychain."
                 : "Add your API key once in Settings before using the Cowriter.")
                .font(.callout)
            Spacer()
            SettingsLink { Text("Settings (⌘,)") }
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor)))
    }

    private func chooseFolderToImport() {
        Task {
            guard let url = await FolderPicker.chooseDirectory(prompt: "Select Novel Folder", canCreateDirectories: false) else { return }
            guard NovelLibrary.isNovelFolder(url) else {
                ws.presentError("Not a Novel Folder", "\"\(url.lastPathComponent)\" does not contain a chapters/ folder or project.json.")
                return
            }
            importSourceURL = url
        }
    }

    private func abbreviated(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}

private struct NovelCard: View {
    let novel: NovelSummary
    let open: () -> Void
    let rename: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "book.closed.fill")
                        .foregroundStyle(Color.accentColor)
                    Text(novel.title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                }
                if let err = novel.readError {
                    Label("Couldn't read chapters: \(err)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    let count = novel.chapterCount ?? 0
                    HStack(spacing: 6) {
                        Text("\(count) chapter\(count == 1 ? "" : "s")")
                        Text("·")
                        Text(novel.recency, style: .relative)
                        Text("ago")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(hovering ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.18), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open") { open() }
            Button("Rename Novel…") { rename() }
            Divider()
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([novel.url])
            }
        }
        .help(novel.url.path)
    }
}
