import AppKit
import SwiftUI

/// Main menu: shows the novels found in `~/Documents/SlywriterNovels` (or custom library root).
struct HomeView: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var showNewNovelSheet = false
    @State private var renamingNovel: NovelSummary?
    @State private var trashingNovel: NovelSummary?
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
        .alert(
            L10n.format("home.trash.confirmTitle", trashingNovel?.title ?? ""),
            isPresented: Binding(
                get: { trashingNovel != nil },
                set: { if !$0 { trashingNovel = nil } }
            ),
            presenting: trashingNovel
        ) { target in
            Button(L10n.string("common.cancel"), role: .cancel) {
                trashingNovel = nil
            }
            Button(L10n.string("home.trash.confirmAction"), role: .destructive) {
                trashingNovel = nil
                Task { await ws.trashNovel(target) }
            }
        } message: { target in
            Text(L10n.format("home.trash.confirmMessage", target.url.path))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("slywriter")
                .font(.largeTitle.bold())
            Text(L10n.string("home.tagline"))
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                showNewNovelSheet = true
            } label: {
                Label(L10n.string("home.newNovel"), systemImage: "plus.rectangle.on.folder")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .help(L10n.format("home.newNovel.help", ws.libraryRoot.path))

            Button {
                ws.requestOpenFolder()
            } label: {
                Label(L10n.string("home.openFolder"), systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help(L10n.string("home.openFolder.help"))

            Button {
                chooseFolderToImport()
            } label: {
                Label(L10n.string("home.importIntoLibrary"), systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help(L10n.format("home.importIntoLibrary.help", ws.libraryRoot.lastPathComponent))

            Spacer()

            Button {
                ws.refreshLibrary()
            } label: {
                Label(L10n.string("common.refresh"), systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help(L10n.string("home.refresh.help"))
        }
    }

    private var novelSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.string("home.yourNovels"))
                    .font(.headline)
                Spacer()
                Text(abbreviated(ws.libraryRoot))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(ws.libraryRoot.path)
                SettingsLink {
                    Text(L10n.string("home.change")).font(.caption)
                }
                .buttonStyle(.link)
            }

            if let libError = ws.libraryError {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(L10n.string("home.libraryError.title"))
                            .font(.callout.weight(.semibold))
                    }
                    Text(libError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button(L10n.string("common.retry")) { ws.refreshLibrary() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        SettingsLink { Text(L10n.string("home.libraryError.changeFolder")) }
                            .controlSize(.small)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.red.opacity(0.3), lineWidth: 1))
            } else if ws.novels.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.string("home.empty.title"))
                        .font(.callout.weight(.medium))
                    Text(L10n.format("home.empty.detail", abbreviated(ws.libraryRoot)))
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
                            rename: { renamingNovel = novel },
                            moveToTrash: { trashingNovel = novel }
                        )
                    }
                }
            }
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string("home.howItWorks.title")).font(.headline)
            step("1", L10n.string("home.howItWorks.step1.title"), L10n.string("home.howItWorks.step1.detail"))
            step("2", L10n.string("home.howItWorks.step2.title"), L10n.string("home.howItWorks.step2.detail"))
            step("3", L10n.string("home.howItWorks.step3.title"), L10n.string("home.howItWorks.step3.detail"))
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
                 ? L10n.format("home.apiKey.saved", ProviderProfile.find(ws.ai.providerID).label)
                 : L10n.string("home.apiKey.missing"))
                .font(.callout)
            Spacer()
            SettingsLink { Text(L10n.string("home.settingsShortcut")) }
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor)))
    }

    private func chooseFolderToImport() {
        Task {
            guard let url = await FolderPicker.chooseDirectory(prompt: L10n.string("home.importPicker.prompt"), canCreateDirectories: false) else { return }
            guard NovelLibrary.isNovelFolder(url) else {
                ws.presentError(L10n.string("home.importPicker.notNovelTitle"), L10n.format("home.importPicker.notNovelMessage", url.lastPathComponent))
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
    let moveToTrash: () -> Void
    @State private var hovering = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        f.locale = L10n.launchResolvedLanguage.locale
        return f
    }()

    /// Coarse recency: never shows seconds, refreshes at most once a minute.
    private func recencyText(at now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(novel.recency))
        if seconds < 60 { return L10n.string("home.recency.justNow") }
        if seconds < 3_600 { return L10n.format("home.recency.minAgo", Int(seconds / 60)) }
        if seconds < 86_400 { return L10n.format("home.recency.hoursAgo", Int(seconds / 3_600)) }
        if seconds < 172_800 { return L10n.string("home.recency.yesterday") }
        return Self.dateFormatter.string(from: novel.recency)
    }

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
                    Label(L10n.format("home.card.readError", err), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    let count = novel.chapterCount ?? 0
                    HStack(spacing: 6) {
                        Text(count == 1
                            ? L10n.format("home.card.chapterSingular", count)
                            : L10n.format("home.card.chapterPlural", count))
                        Text("·")
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            Text(recencyText(at: context.date))
                        }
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
            Button(L10n.string("home.card.open")) { open() }
            Button(L10n.string("home.card.rename")) { rename() }
            Divider()
            Button(L10n.string("common.revealInFinder")) {
                NSWorkspace.shared.activateFileViewerSelecting([novel.url])
            }
            Divider()
            Button(L10n.string("home.card.moveToTrash"), role: .destructive) {
                moveToTrash()
            }
        }
        .help(novel.url.path)
    }
}
