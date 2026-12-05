import AppKit
import SwiftUI

struct MemoryEditor: View {
    private struct CellCoord: Hashable {
        let row: Int
        let col: Int
    }

    let item: ProjectFileItem
    let editorFontSize: Double

    @EnvironmentObject var ws: WorkspaceStore

    @State private var tableDoc: MemoryTableDocument?
    @State private var lastSerializedFromTable = ""
    @State private var showRawProposed = false
    @State private var showAddColumnSheet = false
    @State private var newColumnName = ""
    @FocusState private var focusedCell: CellCoord?

    var body: some View {
        VStack(spacing: 0) {
            if let err = ws.memoryError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(err)
                        .font(.caption)
                    Spacer()
                    Button(L10n.string("common.dismiss")) {
                        ws.memoryError = nil
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.1))
                Divider()
            }

            if let proposal = ws.memoryProposal {
                proposalReviewView(proposal)
            } else {
                editorContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            syncFromAuxiliaryBody(ws.auxiliaryBody)
        }
        .onChange(of: ws.memoryViewMode) { _, newMode in
            if newMode == .table {
                syncFromAuxiliaryBody(ws.auxiliaryBody)
            }
        }
        .onChange(of: ws.auxiliaryBody) { _, newValue in
            guard newValue != lastSerializedFromTable else { return }
            if ws.memoryViewMode == .table {
                syncFromAuxiliaryBody(newValue)
            }
        }
        .sheet(isPresented: $showAddColumnSheet) {
            addColumnSheet
        }
    }

    // MARK: - Inline Editor Content (Table | Markdown)

    @ViewBuilder
    private var editorContent: some View {
        VStack(spacing: 0) {
            if let notice = ws.memoryTableFallbackNotice {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                    Text(L10n.format("memory.tableUnavailable", notice))
                        .font(.caption)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.1))
                Divider()
            }

            actionSubBar

            Divider()

            if ws.memoryViewMode == .table, let doc = tableDoc {
                tableGridView(doc: doc)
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

    private var actionSubBar: some View {
        HStack(spacing: 8) {
            if ws.memoryViewMode == .table, tableDoc != nil {
                Button {
                    mutateTable { $0.addRow() }
                    if let doc = tableDoc, !doc.rows.isEmpty {
                        let targetCol = (doc.headers.first?.lowercased() == "id" && doc.headers.count > 1) ? 1 : 0
                        focusedCell = CellCoord(row: doc.rows.count - 1, col: targetCol)
                    }
                } label: {
                    Label(L10n.string("memory.addRow"), systemImage: "plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    newColumnName = ""
                    showAddColumnSheet = true
                } label: {
                    Label(L10n.string("memory.addColumn"), systemImage: "rectangle.split.3x1")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Text(L10n.string("memory.tableTips"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer()

            if ws.memoryBusy {
                ProgressView()
                    .controlSize(.small)
                Text(L10n.string("memory.analyzingChapter"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task { await ws.proposeMemoryUpdate() }
            } label: {
                Label(L10n.string("memory.proposeUpdate"), systemImage: "sparkles")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(ws.memoryBusy || ws.currentChapter == nil)

            ModelSelectorButton(task: .memory, includeMaxTokens: false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private func tableGridView(doc: MemoryTableDocument) -> some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                // Header row
                HStack(spacing: 0) {
                    Color.clear.frame(width: 32, height: 30)
                    ForEach(Array(doc.headers.enumerated()), id: \.offset) { colIdx, header in
                        HStack(spacing: 4) {
                            TextField(L10n.string("memory.columnPlaceholder"), text: Binding(
                                get: { tableDoc?.headers[safe: colIdx] ?? header },
                                set: { newVal in
                                    mutateTable {
                                        if $0.headers.indices.contains(colIdx) {
                                            $0.headers[colIdx] = newVal
                                        }
                                    }
                                }
                            ))
                            .textFieldStyle(.plain)
                            .font(.caption.weight(.bold))

                            if doc.headers.count > 1 {
                                Button {
                                    mutateTable { $0.removeColumn(at: colIdx) }
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                                .help(L10n.format("memory.removeColumn.help", header))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(width: columnWidth(for: header), alignment: .leading)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .overlay(Rectangle().stroke(Color.secondary.opacity(0.18), lineWidth: 0.5))
                    }
                }

                if doc.rows.isEmpty {
                    Text(L10n.string("memory.noRows"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(16)
                } else {
                    ForEach(Array(doc.rows.enumerated()), id: \.offset) { rowIdx, row in
                        HStack(spacing: 0) {
                            Button {
                                mutateTable { $0.removeRow(at: rowIdx) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 32, height: 28)
                            }
                            .buttonStyle(.plain)
                            .help(L10n.format("memory.deleteRow.help", rowIdx + 1))

                            ForEach(Array(doc.headers.enumerated()), id: \.offset) { colIdx, header in
                                TextField("", text: Binding(
                                    get: { tableDoc?.rows[safe: rowIdx]?[safe: colIdx] ?? (row[safe: colIdx] ?? "") },
                                    set: { newVal in
                                        mutateTable {
                                            if $0.rows.indices.contains(rowIdx),
                                               $0.rows[rowIdx].indices.contains(colIdx) {
                                                $0.rows[rowIdx][colIdx] = newVal
                                            }
                                        }
                                    }
                                ))
                                .textFieldStyle(.plain)
                                .font(.callout)
                                .focused($focusedCell, equals: CellCoord(row: rowIdx, col: colIdx))
                                .onSubmit {
                                    moveFocusVertical(fromRow: rowIdx, col: colIdx)
                                }
                                .onKeyPress(.tab) {
                                    let backwards = NSEvent.modifierFlags.contains(.shift)
                                    moveFocusHorizontal(fromRow: rowIdx, col: colIdx, backwards: backwards)
                                    return .handled
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .frame(width: columnWidth(for: header), alignment: .leading)
                                .background(Color(nsColor: .textBackgroundColor))
                                .overlay(Rectangle().stroke(Color.secondary.opacity(0.15), lineWidth: 0.5))
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }

    // MARK: - Reviewed Proposal View

    private func proposalReviewView(_ proposal: MemoryProposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label(L10n.string("memory.reviewProposal"), systemImage: "doc.text.magnifyingglass")
                    .font(.headline)
                Spacer()
                diffBadge(L10n.format("memory.diff.added", proposal.addedCount), color: .green)
                diffBadge(L10n.format("memory.diff.modified", proposal.modifiedCount), color: .orange)
                diffBadge(L10n.format("memory.diff.removed", proposal.removedCount), color: .red)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))

            if !proposal.hasChanges {
                Text(L10n.string("memory.noChanges"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(proposal.entries) { entry in
                            diffRowView(entry)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            DisclosureGroup(L10n.string("memory.inspectProposedMarkdown"), isExpanded: $showRawProposed) {
                ScrollView {
                    Text(proposal.proposedMarkdown)
                        .font(.monospaced(.caption)())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(maxHeight: 160)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
            }
            .font(.caption)

            HStack {
                Button(L10n.string("memory.discardProposal")) {
                    ws.discardMemoryProposal()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    ws.applyMemoryProposal()
                    syncFromAuxiliaryBody(ws.auxiliaryBody)
                } label: {
                    Label(L10n.string("memory.applyProposal"), systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func diffRowView(_ entry: MemoryDiffEntry) -> some View {
        let (tag, color): (String, Color) = switch entry.kind {
        case .added: (L10n.string("memory.tag.added"), .green)
        case .modified: (L10n.string("memory.tag.modified"), .orange)
        case .removed: (L10n.string("memory.tag.removed"), .red)
        case .unchanged: (L10n.string("memory.tag.unchanged"), .secondary)
        }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(tag)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(color.opacity(0.16)))
                    .foregroundStyle(color)
                Text(entry.row.displayLabel)
                    .font(.caption.weight(.medium))
            }
            if case .modified(let oldLine) = entry.kind {
                Text(L10n.format("memory.diff.before", oldLine))
                    .font(.monospaced(.caption2)())
                    .foregroundStyle(.secondary)
                Text(L10n.format("memory.diff.after", entry.row.rawLine))
                    .font(.monospaced(.caption2)())
            } else if case .added = entry.kind {
                Text(entry.row.rawLine)
                    .font(.monospaced(.caption2)())
            } else if case .removed = entry.kind {
                Text(entry.row.rawLine)
                    .font(.monospaced(.caption2)())
                    .strikethrough()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.06)))
    }

    private func diffBadge(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.caption2.monospacedDigit().weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundStyle(color)
    }

    private var addColumnSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.string("memory.addColumnSheet.title"))
                .font(.headline)
            TextField(L10n.string("memory.addColumnSheet.placeholder"), text: $newColumnName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { commitAddColumn() }
            HStack {
                Spacer()
                Button(L10n.string("common.cancel")) { showAddColumnSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.string("common.add")) { commitAddColumn() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 320)
    }

    // MARK: - Helpers

    private func syncFromAuxiliaryBody(_ markdown: String) {
        switch MemoryTableParser.parse(markdown) {
        case .success(let doc):
            tableDoc = doc
            lastSerializedFromTable = markdown
            ws.memoryTableFallbackNotice = nil
        case .failure(let err):
            tableDoc = nil
            lastSerializedFromTable = ""
            ws.memoryTableFallbackNotice = err.localizedDescription
            if ws.memoryViewMode == .table {
                ws.memoryViewMode = .markdown
            }
        }
    }

    private func mutateTable(_ block: (inout MemoryTableDocument) -> Void) {
        guard var doc = tableDoc else { return }
        block(&doc)
        tableDoc = doc
        let serialized = doc.serialize()
        lastSerializedFromTable = serialized
        ws.auxiliaryBody = serialized
        ws.memoryBody = serialized
    }

    private func commitAddColumn() {
        let name = newColumnName.trimmingCharacters(in: .whitespacesAndNewlines)
        mutateTable { $0.addColumn(named: name.isEmpty ? "notes" : name) }
        showAddColumnSheet = false
    }

    private func columnWidth(for header: String) -> CGFloat {
        switch header.lowercased() {
        case "id": return 56
        case "type", "chapter", "status": return 95
        case "subject": return 125
        case "fact": return 260
        default: return 130
        }
    }

    private func moveFocusHorizontal(fromRow row: Int, col: Int, backwards: Bool) {
        guard let doc = tableDoc, !doc.rows.isEmpty, !doc.headers.isEmpty else { return }
        let colCount = doc.headers.count
        let rowCount = doc.rows.count
        if !backwards {
            if col + 1 < colCount {
                focusedCell = CellCoord(row: row, col: col + 1)
            } else if row + 1 < rowCount {
                focusedCell = CellCoord(row: row + 1, col: 0)
            }
        } else {
            if col - 1 >= 0 {
                focusedCell = CellCoord(row: row, col: col - 1)
            } else if row - 1 >= 0 {
                focusedCell = CellCoord(row: row - 1, col: colCount - 1)
            }
        }
    }

    private func moveFocusVertical(fromRow row: Int, col: Int) {
        guard let doc = tableDoc else { return }
        if row + 1 < doc.rows.count {
            focusedCell = CellCoord(row: row + 1, col: col)
        } else {
            focusedCell = nil
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
