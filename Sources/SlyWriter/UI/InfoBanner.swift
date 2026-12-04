import SwiftUI

/// Shared dismissible informational banner persisted in `UserDefaults` (`slywriter.dismissedHints`) (§9.2).
struct InfoBanner: View {
    @EnvironmentObject var ws: WorkspaceStore
    let hintID: String
    let message: String
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        if !ws.isHintDismissed(hintID) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if let actionTitle, let onAction {
                    Button(actionTitle) {
                        onAction()
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
                Button {
                    ws.dismissHint(hintID)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.string("common.dismissHint"))
                .accessibilityLabel(L10n.string("common.dismissHint"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.07))
        }
    }
}
