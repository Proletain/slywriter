import SwiftUI

struct PromptPreviewSheet: View {
    @EnvironmentObject var ws: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    let action: CoworkerAction

    var body: some View {
        let bundle = ws.previewBundle(for: action)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Prompt Preview · \(action.title)")
                        .font(.title3.bold())
                    if let bundle {
                        HStack(spacing: 10) {
                            Text("~\(bundle.estimatedTokens) estimated tokens")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if !bundle.matchedLorebookTitles.isEmpty {
                                Text("Lorebook hits: \(bundle.matchedLorebookTitles.joined(separator: ", "))")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                            } else {
                                Text("Lorebook hits: none")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            if let bundle {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(bundle.messages.enumerated()), id: \.offset) { idx, msg in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(idx + 1). \(msg.role.rawValue.uppercased())")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(msg.role == .system ? Color.accentColor : .secondary)
                                Text(msg.content)
                                    .font(.monospaced(.caption)())
                                    .textSelection(.enabled)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                            }
                        }
                    }
                }
            } else {
                Text("Open a project and chapter to preview the prompt.")
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(minWidth: 640, minHeight: 500)
    }
}
