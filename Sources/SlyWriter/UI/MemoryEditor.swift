import AppKit
import SwiftUI

struct MemoryEditor: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case table
        case markdown
        var id: String { rawValue }
        var label: String {
            switch self {
            case .table: return L10n.string("memory.mode.table")
            case .markdown: return L10n.string("memory.mode.markdown")
            }
        }
    }

    private struct CellCoord: Hashable {
        let row: Int
        let col: Int
    }

    @EnvironmentObject var ws: WorkspaceStore
    @Environment(\.dismiss) private var dismiss

    @State private var mode: Mode = .table
    @State private var tableDoc: MemoryTableDocument?
    @State private var fallbackNotice: String?
    @State private var showRawProposed = false
    @State private var showAddColumnSheet = false
    @State private var newColumnName = ""
    @FocusState private var focusedCell: CellCoord?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if let err = ws.memoryError {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(err).font(.caption)
                    Spacer()
                    Button(L10n.string("common.dismiss")) { ws.memoryError = nil }
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.red.opacity(0.1)))
            }

            if let proposal = ws.memoryProposal {
                proposalReviewView(proposal)
            } else {
                editorContent
            }
        }
        .padding(16)
        .frame(minWidth: 760, minHeight: 520)
        .onAppear {
            parseAndSelectInitialMode()
        }
        .sheet(isPresented: $showAddColumnSheet) {
            addColumnSheet
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string("memory.title"))
                    .font(.title2.bold())
                Text(L10n.string("memory.subtitle"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if ws.memoryProposal == nil {
                Picker(L10n.string("memory.view"), selection: Binding(
                    get: { mode },
                    set: { switchMode(to: $0) }
                )) {
                    ForEach(Mode.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
            }

            Button(L10n.string("common.done")) {
                syncTableToMarkdownIfNeeded()
                _ = ws.saveMemory()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: - Editor Content (Table | Markdown)

    @ViewBuilder
    private var editorContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let notice = fallbackNotice {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                    Text(L10n.format("memory.tableUnavailable", notice))
                        .font(.caption)
                    Spacer()
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.1)))
            }

            if mode == .table, tableDoc != nil {
                tableGridView
            } else {
                TextEditor(text: $ws.memoryBody)
                    .font(.monospaced(.body)())
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
            }

            footerToolbar
        }
    }

    private var tableGridView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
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

                Spacer()

                Text(L10n.string("memory.tableTips"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if let doc = tableDoc {
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 0) {
                        // Header row
                        HStack(spacing: 0) {
                            Color.clear.frame(width: 30, height: 30)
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
                                            .frame(width: 30, height: 28)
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
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
            }
        }
    }

    private var footerToolbar: some View {
        HStack(spacing: 10) {
            Button(L10n.string("memory.saveChart")) {
                syncTableToMarkdownIfNeeded()
                _ = ws.saveMemory()
            }
            .buttonStyle(.borderedProminent)

            Button {
                syncTableToMarkdownIfNeeded()
                Task { await ws.proposeMemoryUpdate() }
            } label: {
                Label(L10n.string("memory.proposeUpdate"), systemImage: "sparkles")
            }
            .buttonStyle(.bordered)
            .disabled(ws.memoryBusy || ws.currentChapter == nil)

            ModelSelectorButton(task: .memory, includeMaxTokens: false)

            if ws.memoryBusy {
                ProgressView().controlSize(.small)
                Text(L10n.string("memory.analyzingChapter"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(ws.memorySaveStatus.label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Reviewed Proposal View

    private func proposalReviewView(_ proposal: MemoryProposal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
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
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(proposal.entries) { entry in
                            diffRowView(entry)
                        }
                    }
                }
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
                    // Refresh parsed grid after applying AI proposal (§4.2 / §7).
                    parseAndSelectInitialMode()
                } label: {
                    Label(L10n.string("memory.applyProposal"), systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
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

    private func parseAndSelectInitialMode() {
        switch MemoryTableParser.parse(ws.memoryBody) {
        case .success(let doc):
            tableDoc = doc
            fallbackNotice = nil
            mode = .table
        case .failure(let err):
            tableDoc = nil
            fallbackNotice = err.localizedDescription
            mode = .markdown
        }
    }

    private func switchMode(to newMode: Mode) {
        if newMode == .markdown {
            syncTableToMarkdownIfNeeded()
            fallbackNotice = nil
            mode = .markdown
        } else {
            switch MemoryTableParser.parse(ws.memoryBody) {
            case .success(let doc):
                tableDoc = doc
                fallbackNotice = nil
                mode = .table
            case .failure(let err):
                tableDoc = nil
                fallbackNotice = err.localizedDescription
                mode = .markdown
            }
        }
    }

    private func mutateTable(_ block: (inout MemoryTableDocument) -> Void) {
        guard var doc = tableDoc else { return }
        block(&doc)
        tableDoc = doc
        ws.memoryBody = doc.serialize()
    }

    private func syncTableToMarkdownIfNeeded() {
        if mode == .table, let doc = tableDoc {
            ws.memoryBody = doc.serialize()
        }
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
