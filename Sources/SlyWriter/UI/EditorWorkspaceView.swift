import AppKit
import SwiftUI

struct EditorWorkspaceView: View {
    @EnvironmentObject var ws: WorkspaceStore
    @AppStorage("slywriter.editor.fontSize") private var editorFontSize: Double = 15
    @State private var isEditingChapterName = false
    @State private var chapterNameDraft = ""
    @State private var chapterRenameError: String?
    @FocusState private var chapterNameFocused: Bool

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
        let display = ChapterDisplay(chapter: chapter)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if isEditingChapterName {
                    HStack(spacing: 6) {
                        Image(systemName: "book.pages")
                            .foregroundStyle(.secondary)
                        if let prefix = display.prefix {
                            Text("\(prefix) ·")
                                .font(.headline)
                                .foregroundStyle(.secondary)
                        }
                        TextField(L10n.string("editor.chapterNamePlaceholder"), text: $chapterNameDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.headline)
                            .frame(minWidth: 120, maxWidth: 240)
                            .focused($chapterNameFocused)
                            .onSubmit { commitChapterRename(chapter) }
                            .onExitCommand { cancelChapterRename() }

                        Button {
                            commitChapterRename(chapter)
                        } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)

                        Button {
                            cancelChapterRename()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        beginChapterRename(chapter)
                    } label: {
                        HStack(spacing: 6) {
                            Label(display.singleLine, systemImage: "book.pages")
                                .font(.headline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "pencil")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.string("editor.clickToRenameChapter"))
                }

                Text(L10n.string("editor.chapterBadge"))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    .foregroundStyle(Color.accentColor)

                Spacer()

                let lc = ws.cursorLineColumn
                Text(L10n.format("editor.lineCol", lc.line, lc.column))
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
            .onChange(of: chapter.url) { _, _ in
                isEditingChapterName = false
                chapterRenameError = nil
            }
        }
    }

    private func beginChapterRename(_ chapter: Chapter) {
        chapterNameDraft = ChapterDisplay(chapter: chapter).name
        chapterRenameError = nil
        isEditingChapterName = true
        chapterNameFocused = true
    }

    private func cancelChapterRename() {
        isEditingChapterName = false
        chapterRenameError = nil
    }

    private func commitChapterRename(_ chapter: Chapter) {
        do {
            try ws.renameChapter(chapter, newTitle: chapterNameDraft)
            isEditingChapterName = false
            chapterRenameError = nil
        } catch {
            chapterRenameError = error.localizedDescription
            ws.presentError(L10n.string("error.createChapter.title"), error.localizedDescription)
        }
    }

    private func auxiliaryEditor(item: ProjectFileItem) -> some View {
        let isMemoryChart = item.area == .memory && item.url.lastPathComponent == "chart.md"

        return VStack(spacing: 0) {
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

                if isMemoryChart && ws.memoryProposal == nil {
                    Picker(L10n.string("memory.view"), selection: Binding(
                        get: { ws.memoryViewMode },
                        set: { ws.setMemoryViewMode($0) }
                    )) {
                        ForEach(MemoryViewMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 156)
                }

                if !isMemoryChart || ws.memoryViewMode == .markdown {
                    let lc = ws.auxiliaryCursorLineColumn
                    Text(L10n.format("editor.lineCol", lc.line, lc.column))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Text("·")
                        .foregroundStyle(.tertiary)
                }

                let metrics = TextMetrics.measure(ws.auxiliaryBody)
                Text(metrics.display)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help(metrics.tooltip)

                if ws.currentChapter != nil {
                    Button {
                        ws.returnToActiveChapter()
                    } label: {
                        Label(L10n.string("editor.backToChapter"), systemImage: "arrow.uturn.backward")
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

            InfoBanner(
                hintID: "auxiliary.\(item.area.rawValue)",
                message: "\(item.relativePath) — \(item.area.roleDescription)"
            )

            Divider()

            if (!isMemoryChart || ws.memoryViewMode == .markdown),
               let snap = ws.auxiliarySelectionSnapshot,
               !snap.text.isEmpty {
                selectionReadyBar(charCount: snap.text.count)
            }

            if case .failed(let msg) = ws.saveStatus {
                saveErrorBanner(message: msg)
            }

            if isMemoryChart {
                MemoryEditor(item: item, editorFontSize: editorFontSize)
            } else {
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
    }

    private func selectionReadyBar(charCount: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "text.cursor")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text(L10n.format("editor.selectionReady", charCount))
                    .font(.caption)
                Spacer()
                if ws.coworkerTab != .suggestOnSelection {
                    Button(L10n.string("editor.openSuggest")) {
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
                Text(L10n.string("editor.status.editing"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            case .saving:
                Text(L10n.string("editor.status.saving"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            case .saved:
                Label(L10n.string("editor.status.saved"), systemImage: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
            case .failed:
                Label(L10n.string("editor.status.saveError"), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }

    private func saveErrorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(L10n.format("editor.saveErrorBanner", message))
                .font(.caption)
            Spacer()
            Button(L10n.string("editor.retrySave")) {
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
            Text(L10n.string("editor.noFileSelected.title"))
                .font(.title3.bold())
            Text(L10n.string("editor.noFileSelected.detail"))
                .font(.callout)
                .foregroundStyle(.secondary)
            Button(L10n.string("sidebar.createChapter1")) {
                ws.newChapter()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
