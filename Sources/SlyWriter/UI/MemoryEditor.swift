import SwiftUI

struct MemoryEditor: View {
    @EnvironmentObject var ws: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var showRawProposed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Story Memory Chart")
                        .font(.title2.bold())
                    Text("`memory/chart.md` — authoritative story state injected into every AI request.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") {
                    _ = ws.saveMemory()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            if let err = ws.memoryError {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(err).font(.caption)
                    Spacer()
                    Button("Dismiss") { ws.memoryError = nil }
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.red.opacity(0.1)))
            }

            if let proposal = ws.memoryProposal {
                proposalReviewView(proposal)
            } else {
                manualEditorView
            }
        }
        .padding()
        .frame(minWidth: 640, minHeight: 480)
    }

    private var manualEditorView: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $ws.memoryBody)
                .font(.monospaced(.body)())
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))

            HStack(spacing: 10) {
                Button("Save Chart") {
                    _ = ws.saveMemory()
                }
                .buttonStyle(.borderedProminent)

                Button {
                    Task { await ws.proposeMemoryUpdate() }
                } label: {
                    Label("Propose Update from Chapter", systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .disabled(ws.memoryBusy || ws.currentChapter == nil)

                if ws.memoryBusy {
                    ProgressView().controlSize(.small)
                    Text("Analyzing chapter…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text(ws.memorySaveStatus.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func proposalReviewView(_ proposal: MemoryProposal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label("Review Proposed Memory Update", systemImage: "doc.text.magnifyingglass")
                    .font(.headline)
                Spacer()
                diffBadge("+\(proposal.addedCount) added", color: .green)
                diffBadge("~\(proposal.modifiedCount) modified", color: .orange)
                diffBadge("-\(proposal.removedCount) removed", color: .red)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))

            if !proposal.hasChanges {
                Text("The AI proposal matches the current memory chart with no changes.")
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

            DisclosureGroup("Inspect Full Proposed Markdown", isExpanded: $showRawProposed) {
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
                Button("Discard Proposal") {
                    ws.discardMemoryProposal()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    ws.applyMemoryProposal()
                } label: {
                    Label("Apply Proposed Update", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func diffRowView(_ entry: MemoryDiffEntry) -> some View {
        let (tag, color): (String, Color) = switch entry.kind {
        case .added: ("ADDED", .green)
        case .modified: ("MODIFIED", .orange)
        case .removed: ("REMOVED", .red)
        case .unchanged: ("UNCHANGED", .secondary)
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
                Text("Before: \(oldLine)")
                    .font(.monospaced(.caption2)())
                    .foregroundStyle(.secondary)
                Text("After:  \(entry.row.rawLine)")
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
}
