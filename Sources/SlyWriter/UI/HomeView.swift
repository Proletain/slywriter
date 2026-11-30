import AppKit
import SwiftUI

/// Main menu: shows the novels found in the library folder and lets the user pick one.
struct HomeView: View {
    @EnvironmentObject var ws: WorkspaceStore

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
                Task { await ws.createSampleProject() }
            } label: {
                Label("Create Sample Novel", systemImage: "sparkles.rectangle.stack")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .help("Creates a ready-to-edit novel folder in \(ws.libraryRoot.path)")

            Button {
                ws.requestOpenFolder()
            } label: {
                Label("Open Folder…", systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help("Open a novel folder stored somewhere else")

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

            if ws.novels.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No novels found in this folder yet.")
                        .font(.callout.weight(.medium))
                    Text("Every sub-folder with a chapters/ folder or project.json shows up here. Create a sample novel to start, or change the library location in Settings.")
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
                        NovelCard(novel: novel) {
                            Task { await ws.open(novel.url) }
                        }
                    }
                }
            }
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How it works").font(.headline)
            step("1", "Write in plain files", "Chapters live in chapters/ and autosave as you type.")
            step("2", "Ask with Continue or Suggest", "Put the cursor where text should go, or highlight a passage, then use the Cowriter pane.")
            step("3", "You decide where text goes", "Drafts never change your chapter until you click Insert, → Notes, or → Inspiration.")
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

    private func abbreviated(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}

private struct NovelCard: View {
    let novel: NovelSummary
    let open: () -> Void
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
                Text(novel.folderName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(novel.chapterCount) chapter\(novel.chapterCount == 1 ? "" : "s")")
                    Text("·")
                    Text(novel.recency, style: .relative)
                    Text("ago")
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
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
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([novel.url])
            }
        }
        .help(novel.url.path)
    }
}
