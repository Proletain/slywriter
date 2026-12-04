import SwiftUI

struct PromptPreviewSheet: View {
    @EnvironmentObject var ws: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    let action: CoworkerAction

    var body: some View {
        let bundle = ws.previewBundle(for: action)
        let estimate = bundle.map { ws.evaluateWindow(estimatedPromptTokens: $0.estimatedTokens) }

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.format("promptPreview.title", action.title))
                        .font(.title3.bold())
                    if let bundle, let estimate {
                        HStack(spacing: 10) {
                            Text(estimate.badgeText)
                                .font(.caption.monospacedDigit().weight(estimate.isOverWindow ? .semibold : .regular))
                                .foregroundStyle(estimate.isOverWindow ? .orange : .secondary)
                            if ws.ai.maxTokens > 0 {
                                Text(L10n.format("promptPreview.maxTokens", ws.ai.maxTokens.formatted()))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if !bundle.matchedLorebookTitles.isEmpty {
                                Text(L10n.format("promptPreview.lorebookHits", bundle.matchedLorebookTitles.joined(separator: ", ")))
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                            } else {
                                Text(L10n.string("promptPreview.lorebookNone"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Spacer()
                Button(L10n.string("common.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            if let estimate, estimate.isOverWindow {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(estimate.warningDetail.replacingOccurrences(of: "\n\n", with: " "))
                        .font(.caption)
                    Spacer()
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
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
                Text(L10n.string("promptPreview.empty"))
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(minWidth: 660, minHeight: 520)
    }
}
