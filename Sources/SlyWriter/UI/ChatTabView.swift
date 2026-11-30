import AppKit
import SwiftUI

struct ChatTabView: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var inputMessage = ""
    @State private var showRenameSheet = false
    @State private var renameText = ""

    private var messages: [ChatTurn] {
        ws.activeChatSession?.messages ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            transcriptArea
            feedbackArea
            Divider()
            composerAndSlider
        }
        .sheet(isPresented: $showRenameSheet) {
            renameSessionSheet
        }
    }

    // MARK: - Header & Session History Menu

    private var headerBar: some View {
        HStack(spacing: 8) {
            Menu {
                Button {
                    ws.startNewChat()
                } label: {
                    Label("New Chat", systemImage: "plus.bubble")
                }

                if let active = ws.activeChatSession {
                    Button {
                        renameText = active.title
                        showRenameSheet = true
                    } label: {
                        Label("Rename Chat…", systemImage: "pencil")
                    }

                    if ws.chatSessions.contains(where: { $0.id == active.id }) {
                        Button(role: .destructive) {
                            ws.deleteChatSession(id: active.id)
                        } label: {
                            Label("Delete Chat", systemImage: "trash")
                        }
                    }
                }

                if !ws.chatSessions.isEmpty {
                    Divider()
                    ForEach(ws.chatSessions) { session in
                        Button {
                            ws.selectChatSession(session)
                        } label: {
                            let prefix = (session.id == ws.activeChatSession?.id) ? "✓ " : ""
                            Text("\(prefix)\(session.title) · \(Self.shortDate.string(from: session.updatedAt))")
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption)
                    Text(ws.activeChatSession?.title ?? "New Chat")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
            }
            .menuStyle(.borderlessButton)
            .help("Switch, rename, or delete saved chats")

            Spacer()

            Button {
                ws.startNewChat()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("Start a new chat session")

            Button {
                ws.showPromptPreview = true
            } label: {
                Image(systemName: "eye")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("Preview assembled chat prompt & token estimate")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Transcript

    private var transcriptArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if messages.isEmpty {
                        emptyChatCard
                    } else {
                        ForEach(messages) { turn in
                            ChatBubbleRow(turn: turn) { text, dest in
                                handleBubbleAction(text: text, dest: dest)
                            }
                            .id(turn.id)
                        }
                    }

                    if ws.busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Thinking…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Cancel") {
                                ws.cancelAI()
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(.horizontal, 8)
                        .id("chat-busy-indicator")
                    }
                }
                .padding(12)
            }
            .onChange(of: messages.count) { _, _ in
                if let lastID = messages.last?.id {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
    }

    private var emptyChatCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Cowriter Chat")
                .font(.subheadline.weight(.semibold))
            Text("Brainstorm plot beats, test dialogue, or ask questions about your world. Prompts, worldbook entries, memory chart, style, and steering are always included in full; the slider below controls how much chapter prose before your cursor is sent.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }

    @ViewBuilder
    private var feedbackArea: some View {
        if let err = ws.aiError {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                Text(err)
                    .font(.caption)
                    .lineLimit(3)
                Spacer()
                Button {
                    ws.aiError = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.red.opacity(0.1))
        } else if let toast = ws.actionFeedback {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                Text(toast)
                    .font(.caption)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.green.opacity(0.1))
        }
    }

    // MARK: - Composer & Chapter-Context Slider (§3.4)

    private var composerAndSlider: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message cowriter…", text: $inputMessage, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout)
                    .lineLimit(1 ... 5)
                    .onSubmit {
                        if !NSEvent.modifierFlags.contains(.shift) {
                            send()
                        }
                    }

                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(canSend ? Color.accentColor : .secondary)
                .disabled(!canSend)
                .help("Send message")
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Manuscript excerpt")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(ws.chatContextLimit == 0 ? "Off (0 chars)" : "Up to \(ws.chatContextLimit.formatted()) chars before cursor")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { Double(ws.chatContextLimit) },
                        set: { ws.chatContextLimit = Int($0) }
                    ),
                    in: 0 ... Double(ChatStore.maxContextChars),
                    step: 500
                )
                .controlSize(.mini)
                .help("Caps only the chapter excerpt sent with Chat. Prompts, memory chart, worldbook, style, and steering are always included in full.")
            }
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var canSend: Bool {
        !ws.busy && !inputMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        let msg = inputMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty, !ws.busy else { return }
        inputMessage = ""
        ws.sendChatMessage(msg)
    }

    private func handleBubbleAction(text: String, dest: DraftDestination) {
        switch dest {
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            ws.showFeedback("Copied reply")
        case .insertAtCursor:
            ws.insertContinueProse(text)
        case .notes:
            ws.stashNotes(text)
        case .inspiration:
            ws.stashInspiration(text, from: .chat)
        case .replaceSelection, .insertAfterSelection:
            ws.insertContinueProse(text)
        }
    }

    private var renameSessionSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename Chat Session")
                .font(.headline)
            TextField("Chat title", text: $renameText)
                .textFieldStyle(.roundedBorder)
                .onSubmit { commitRename() }
            HStack {
                Spacer()
                Button("Cancel") { showRenameSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { commitRename() }
                    .buttonStyle(.borderedProminent)
                    .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private func commitRename() {
        if let id = ws.activeChatSession?.id {
            ws.renameChatSession(id: id, newTitle: renameText)
        }
        showRenameSheet = false
    }

    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()
}

private struct ChatBubbleRow: View {
    let turn: ChatTurn
    let onAction: (String, DraftDestination) -> Void
    @State private var showThinking = false
    @State private var isHovered = false
    @State private var selectedSnippet = ""
    @State private var clearSerial = 0

    private var scope: DraftActionScope {
        DraftActionScope.resolve(fullText: turn.content, selectedText: selectedSnippet)
    }

    var body: some View {
        if turn.role == .user {
            HStack {
                Spacer(minLength: 28)
                Text(turn.content)
                    .font(.callout)
                    .textSelection(.enabled)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.16)))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Cowriter")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if scope.isSelection {
                        Text("Selection active")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                    }
                    Spacer()
                    Menu {
                        bubbleButtons
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.caption)
                            .foregroundStyle(isHovered || scope.isSelection ? .primary : .secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(scope.chipLabel)
                }

                if let thinking = turn.thinking, !thinking.isEmpty {
                    DisclosureGroup("Model Thinking", isExpanded: $showThinking) {
                        Text(thinking)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption2)
                }

                DraftTextView(
                    text: turn.content,
                    action: .chat,
                    clearSelectionSerial: clearSerial,
                    onSelectionTextChange: { selectedSnippet = $0 },
                    onPick: { snippet, dest in
                        onAction(snippet, dest)
                    }
                )
                .frame(minHeight: estimatedBubbleHeight(turn.content), maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.16), lineWidth: 1))
            .onHover { isHovered = $0 }
            .contextMenu {
                bubbleButtons
            }
        }
    }

    @ViewBuilder
    private var bubbleButtons: some View {
        Button("Copy") { trigger(.copy) }
        Button("Insert at Cursor") { trigger(.insertAtCursor) }
        Button("→ Notes") { trigger(.notes) }
        Button("→ Inspiration") { trigger(.inspiration) }
    }

    private func trigger(_ dest: DraftDestination) {
        let target = scope.targetText
        onAction(target, dest)
        selectedSnippet = ""
        clearSerial += 1
    }

    private func estimatedBubbleHeight(_ text: String) -> CGFloat {
        let lineBreaks = text.components(separatedBy: "\n").count
        let wrappedLines = max(lineBreaks, Int(ceil(Double(max(1, text.count)) / 36.0)))
        return min(240, max(54, CGFloat(wrappedLines * 20 + 20)))
    }
}
