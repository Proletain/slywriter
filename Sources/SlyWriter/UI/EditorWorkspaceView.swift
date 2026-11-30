import AppKit
import SwiftUI

struct EditorWorkspaceView: View {
    @EnvironmentObject var ws: WorkspaceStore
    @AppStorage("slywriter.editor.fontSize") private var editorFontSize: Double = 15

    var body: some View {
        Group {
            if ws.project == nil {
                EmptyView() // RootView shows HomeView when no project is open
            } else if case .chapter(let ch) = ws.activeDocument {
                chapterEditor(chapter: ch)
            } else if case .auxiliary(let item) = ws.activeDocument {
                auxiliaryEditor(item: item)
            } else {
                noDocumentState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func chapterEditor(chapter: Chapter) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(chapter.title, systemImage: "book.pages")
                    .font(.headline)
                    .lineLimit(1)

                Text("Chapter")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    .foregroundStyle(Color.accentColor)

                Spacer()

                let lc = ws.cursorLineColumn
                Text("Ln \(lc.line), Col \(lc.column)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Text("·")
                    .foregroundStyle(.tertiary)

                let metrics = TextMetrics.measure(ws.chapterBody)
                Text(metrics.display)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help(metrics.tooltip)

                saveStatusPill
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.7))

            Divider()

            if let snap = ws.selectionSnapshot, !snap.text.isEmpty {
                selectionReadyBar(charCount: snap.text.count)
            }

            if case .failed(let msg) = ws.saveStatus {
                saveErrorBanner(message: msg)
            }

            ChapterTextView(
                text: $ws.chapterBody,
                pendingCursorOffset: $ws.pendingTextCursorUpdate,
                fontSize: editorFontSize,
                undoableEditSerial: ws.undoableEditSerial
            ) { cursor, range in
                ws.updateEditorState(cursorOffset: cursor, selectionRange: range)
            }
            .id(chapter.url)
        }
    }

    private func auxiliaryEditor(item: ProjectFileItem) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(item.displayName, systemImage: item.area.iconName)
                    .font(.headline)
                    .lineLimit(1)

                Text(item.area.title)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                    .foregroundStyle(Color.orange)

                Spacer()

                let lc = ws.auxiliaryCursorLineColumn
                Text("Ln \(lc.line), Col \(lc.column)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Text("·")
                    .foregroundStyle(.tertiary)

                let metrics = TextMetrics.measure(ws.auxiliaryBody)
                Text(metrics.display)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help(metrics.tooltip)

                if ws.currentChapter != nil {
                    Button {
                        ws.returnToActiveChapter()
                    } label: {
                        Label("Back to Chapter", systemImage: "arrow.uturn.backward")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                saveStatusPill
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.7))

            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(item.relativePath) — \(item.area.roleDescription)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if item.area == .memory {
                    Button("Open Table / Diff Editor…") {
                        ws.showMemorySheet = true
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.07))

            Divider()

            if let snap = ws.auxiliarySelectionSnapshot, !snap.text.isEmpty {
                selectionReadyBar(charCount: snap.text.count)
            }

            if case .failed(let msg) = ws.saveStatus {
                saveErrorBanner(message: msg)
            }

            ChapterTextView(
                text: $ws.auxiliaryBody,
                pendingCursorOffset: $ws.pendingAuxiliaryCursorUpdate,
                fontSize: editorFontSize,
                undoableEditSerial: ws.auxiliaryUndoableEditSerial
            ) { cursor, range in
                ws.updateAuxiliaryEditorState(cursorOffset: cursor, selectionRange: range)
            }
            .id(item.url)
        }
    }

    private func selectionReadyBar(charCount: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "text.cursor")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text("\(charCount) chars selected — ready for Suggest")
                    .font(.caption)
                Spacer()
                if ws.coworkerTab != .suggestOnSelection {
                    Button("Open Suggest") {
                        ws.coworkerTab = .suggestOnSelection
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.08))
            Divider()
        }
    }

    private var saveStatusPill: some View {
        Group {
            switch ws.saveStatus {
            case .idle:
                EmptyView()
            case .unsaved:
                Text("Editing…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            case .saving:
                Text("Saving…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            case .saved:
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
            case .failed:
                Label("Save Error", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }

    private func saveErrorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text("Could not save file: \(message)")
                .font(.caption)
            Spacer()
            Button("Retry Save") {
                _ = ws.saveActiveDocumentNow()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.1))
    }

    private var noDocumentState: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("No File Selected")
                .font(.title3.bold())
            Text("Create your first chapter or choose any story file in the Navigator.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Create Chapter 1") {
                ws.newChapter()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
