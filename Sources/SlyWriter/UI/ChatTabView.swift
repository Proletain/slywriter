import AppKit
import SwiftUI

struct ChatTabView: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var inputMessage = ""
    @State private var isComposerFocused = false
    @State private var measuredComposerHeight: CGFloat = AutoGrowingChatInputView.singleLineHeight
    @State private var showRenameSheet = false
    @State private var renameText = ""
    @State private var isNearBottom = true
    @State private var scrollToBottomSerial = 0
    @State private var animateNextScroll = false
    @State private var isAutoPinning = false

    private static let bottomAnchorID = "chat-bottom-anchor"
    private static let composerBottomChromeHeight: CGFloat = 34

    private var messages: [ChatTurn] {
        ws.activeChatSession?.messages ?? []
    }

    private var shouldShowJumpToLatest: Bool {
        !isNearBottom && !messages.isEmpty
    }

    var body: some View {
        GeometryReader { paneGeo in
            let maxComposerTotalHeight = max(120, floor(paneGeo.size.height * 0.50))
            let maxTextHeight = max(
                AutoGrowingChatInputView.threeLineHeight,
                maxComposerTotalHeight - Self.composerBottomChromeHeight
            )

            VStack(spacing: 0) {
                headerBar
                Divider()
                transcriptArea
                Divider()
                excerptSliderBar
                composerCard(maxTextHeight: maxTextHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $showRenameSheet) {
            renameSessionSheet
        }
        .onChange(of: ws.restoredChatDraft) { _, draft in
            if let draft {
                inputMessage = draft
                ws.restoredChatDraft = nil
            }
        }
    }

    // MARK: - Header & Session History Menu

    private var headerBar: some View {
        HStack(spacing: 8) {
            Menu {
                Button {
                    ws.startNewChat()
                } label: {
                    Label(L10n.string("chat.newChat"), systemImage: "plus.bubble")
                }

                if let active = ws.activeChatSession {
                    Button {
                        renameText = active.title
                        showRenameSheet = true
                    } label: {
                        Label(L10n.string("chat.renameChat"), systemImage: "pencil")
                    }

                    if ws.chatSessions.contains(where: { $0.id == active.id }) {
                        Button(role: .destructive) {
                            ws.deleteChatSession(id: active.id)
                        } label: {
                            Label(L10n.string("chat.deleteChat"), systemImage: "trash")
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
                    Text(ws.activeChatSession?.title ?? L10n.string("chat.newChat"))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
            }
            .menuStyle(.borderlessButton)
            .help(L10n.string("chat.history.help"))

            Spacer()

            Button {
                ws.startNewChat()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help(L10n.string("chat.newSession.help"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Single-Scroll Conversation Transcript

    private var transcriptArea: some View {
        GeometryReader { geo in
            let contentWidth = max(180, geo.size.width - 24)
            let maxBubbleWidth = floor(contentWidth * 0.85)

            ScrollViewReader { proxy in
                ZStack(alignment: .bottom) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            TranscriptScrollObserver(
                                scrollToBottomSerial: scrollToBottomSerial,
                                animateScroll: animateNextScroll,
                                isAutoPinning: isAutoPinning,
                                onNearBottomChange: { near in
                                    if !isAutoPinning {
                                        isNearBottom = near
                                    } else if near {
                                        isNearBottom = true
                                    }
                                }
                            )
                            .frame(width: 0, height: 0)

                            if messages.isEmpty && !ws.isChatBusy && ws.chatError == nil {
                                emptyChatCard
                            } else {
                                ForEach(Array(messages.enumerated()), id: \.element.id) { index, turn in
                                    let isFirstAssistantInRun = turn.role == .assistant
                                        && (index == 0 || messages[index - 1].role != .assistant)
                                    ChatBubbleRow(
                                        turn: turn,
                                        showCowriterLabel: isFirstAssistantInRun,
                                        contentWidth: contentWidth,
                                        maxBubbleWidth: maxBubbleWidth
                                    ) { text, dest in
                                        handleBubbleAction(text: text, dest: dest)
                                    }
                                    .id(turn.id)
                                }
                            }

                            if ws.isChatBusy {
                                pendingAssistantBubble(
                                    showCowriterLabel: messages.last?.role != .assistant,
                                    contentWidth: contentWidth,
                                    maxBubbleWidth: maxBubbleWidth
                                )
                                .id("chat-busy-bubble")
                            }

                            if let err = ws.chatError {
                                errorBubble(
                                    message: err,
                                    contentWidth: contentWidth,
                                    maxBubbleWidth: maxBubbleWidth
                                )
                                .id("chat-error-bubble")
                            }

                            Color.clear
                                .frame(height: 1)
                                .id(Self.bottomAnchorID)
                        }
                        .padding(12)
                    }

                    if shouldShowJumpToLatest {
                        jumpToLatestPill {
                            pinToBottom(proxy: proxy, animated: true)
                        }
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .onAppear {
                    pinToBottom(proxy: proxy, animated: false)
                }
                .onChange(of: ws.activeChatSession?.id) { _, _ in
                    pinToBottom(proxy: proxy, animated: false)
                }
                .onChange(of: messages.count) { _, _ in
                    if isNearBottom {
                        pinToBottom(proxy: proxy, animated: true)
                    }
                }
                .onChange(of: ws.isChatBusy) { _, busy in
                    if busy && isNearBottom {
                        pinToBottom(proxy: proxy, animated: true)
                    }
                }
                .onChange(of: ws.chatError) { _, err in
                    if err != nil && isNearBottom {
                        pinToBottom(proxy: proxy, animated: true)
                    }
                }
            }
        }
    }

    private func pinToBottom(proxy: ScrollViewProxy, animated: Bool) {
        isNearBottom = true
        isAutoPinning = true
        animateNextScroll = animated
        scrollToBottomSerial += 1

        let action = {
            if animated {
                withAnimation(.easeOut(duration: 0.16)) {
                    proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
            }
        }
        DispatchQueue.main.async {
            action()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                isAutoPinning = false
            }
        }
    }

    private func jumpToLatestPill(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down")
                    .font(.caption2.weight(.bold))
                Text(L10n.string("chat.jumpToLatest"))
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.secondary.opacity(0.25), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.string("chat.jumpToLatest"))
    }

    private var emptyChatCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.string("chat.empty.title"))
                .font(.subheadline.weight(.semibold))
            Text(L10n.string("chat.empty.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.14), lineWidth: 1))
    }

    private func pendingAssistantBubble(
        showCowriterLabel: Bool,
        contentWidth: CGFloat,
        maxBubbleWidth: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if showCowriterLabel {
                Text(L10n.string("chat.cowriterLabel"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.string("chat.thinking"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Button(L10n.string("common.cancel")) {
                        ws.cancelAI()
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
                )
                .frame(maxWidth: maxBubbleWidth, alignment: .leading)

                Spacer(minLength: max(12, contentWidth - maxBubbleWidth))
            }
        }
    }

    private func errorBubble(
        message: String,
        contentWidth: CGFloat,
        maxBubbleWidth: CGFloat
    ) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                        .padding(.top, 2)
                    Text(message)
                        .font(.system(size: 13))
                        .lineSpacing(2.5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        ws.dismissChatError()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.string("chat.dismissError.help"))
                }

                HStack(spacing: 8) {
                    Button {
                        ws.retryLastChat()
                    } label: {
                        Label(L10n.string("common.retry"), systemImage: "arrow.clockwise")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(ws.busy)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.red.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.red.opacity(0.32), lineWidth: 1)
            )
            .frame(maxWidth: maxBubbleWidth, alignment: .leading)

            Spacer(minLength: max(12, contentWidth - maxBubbleWidth))
        }
    }

    // MARK: - Excerpt Slider Above Composer (§3.1, §4 / R4, R5)

    private var excerptSliderBar: some View {
        let estimate = ws.windowEstimate(for: .chat, draftChatMessage: inputMessage)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(ws.activeDocument?.isChapter == false
                     ? L10n.format("chat.fileExcerpt", ws.activeTargetArea?.title ?? L10n.string("chat.fileFallback"))
                     : L10n.string("chat.manuscriptExcerpt"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(ws.chatContextLimit == 0
                     ? L10n.string("chat.excerptOff")
                     : L10n.format("chat.excerptLimit", ws.chatContextLimit.formatted()))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)

                Spacer()

                if let estimate {
                    TokenRingGauge(estimate: estimate)
                }
            }

            // Standard macOS slider size (full width)
            Slider(
                value: Binding(
                    get: { Double(ws.chatContextLimit) },
                    set: { ws.chatContextLimit = Int($0) }
                ),
                in: 0 ... Double(ChatStore.maxContextChars),
                step: 500
            )
            .frame(maxWidth: .infinity)
            .help(L10n.string("chat.excerptSlider.help"))

            if let estimate, estimate.isOverWindow {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text(L10n.format("chat.overWindow", estimate.badgeText))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(LayoutIdentifierView(id: "chat.excerptSliderBar"))
    }

    // MARK: - Auto-Growing Composer + Model Selector (§3.2–§3.3 / R6, R7)

    private func composerCard(maxTextHeight: CGFloat) -> some View {
        let targetTextHeight = resolvedComposerTextHeight(maxTextHeight: maxTextHeight)
        let shouldScrollInput = measuredComposerHeight > maxTextHeight + 1

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    AutoGrowingChatInputView(
                        text: $inputMessage,
                        allowVerticalScroll: shouldScrollInput,
                        onFocusChange: { focused in
                            withAnimation(.easeInOut(duration: 0.15)) {
                                isComposerFocused = focused
                            }
                        },
                        onMeasuredHeightChange: { newHeight in
                            withAnimation(.easeInOut(duration: 0.15)) {
                                measuredComposerHeight = newHeight
                            }
                        },
                        onSend: {
                            send()
                        }
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: targetTextHeight)

                    if inputMessage.isEmpty {
                        Text(L10n.string("chat.composer.placeholder"))
                            .font(.system(size: 13.5))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 7)
                            .allowsHitTesting(false)
                    }
                }

                // Bottom-right bar: model display to the left of Send / Stop (§3.3 / R7)
                HStack(spacing: 8) {
                    Spacer(minLength: 4)

                    ModelSelectorButton(task: .chat, includeMaxTokens: false)

                    if ws.isChatBusy {
                        Button {
                            ws.cancelAI()
                        } label: {
                            Image(systemName: "stop.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                        .help(L10n.string("chat.stop.help"))
                        .accessibilityLabel(L10n.string("chat.stop.accessibility"))
                    } else {
                        Button {
                            send()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.title3)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(canSend ? Color.accentColor : .secondary)
                        .disabled(!canSend)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(L10n.string("chat.send.help"))
                        .accessibilityLabel(L10n.string("chat.send"))
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 5)
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isComposerFocused ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.22),
                        lineWidth: 1
                    )
            )
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 16)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.easeInOut(duration: 0.15), value: targetTextHeight)
    }

    private func resolvedComposerTextHeight(maxTextHeight: CGFloat) -> CGFloat {
        if inputMessage.isEmpty && !isComposerFocused {
            return AutoGrowingChatInputView.singleLineHeight
        }
        let expanded = max(AutoGrowingChatInputView.threeLineHeight, measuredComposerHeight)
        return min(maxTextHeight, expanded)
    }

    private var canSend: Bool {
        !ws.busy && !inputMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        let msg = inputMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty, !ws.busy else { return }
        inputMessage = ""
        measuredComposerHeight = AutoGrowingChatInputView.singleLineHeight
        ws.sendChatMessage(msg)
    }

    private func handleBubbleAction(text: String, dest: DraftDestination) {
        switch dest {
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            ws.showFeedback(L10n.string("chat.copiedReply"))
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
            Text(L10n.string("chat.renameSheet.title"))
                .font(.headline)
            TextField(L10n.string("chat.renameSheet.placeholder"), text: $renameText)
                .textFieldStyle(.roundedBorder)
                .onSubmit { commitRename() }
            HStack {
                Spacer()
                Button(L10n.string("common.cancel")) { showRenameSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.string("app.save")) { commitRename() }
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

// MARK: - Conversation Bubble Row

struct ChatBubbleRow: View {
    let turn: ChatTurn
    let showCowriterLabel: Bool
    let contentWidth: CGFloat
    let maxBubbleWidth: CGFloat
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
            userBubble
        } else {
            assistantBubble
        }
    }

    private var userBubble: some View {
        HStack(spacing: 0) {
            Spacer(minLength: max(12, contentWidth - maxBubbleWidth))
            Text(turn.content)
                .font(.system(size: 13.5))
                .lineSpacing(3.5)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.accentColor.opacity(0.24), lineWidth: 1)
                )
                .frame(maxWidth: maxBubbleWidth, alignment: .trailing)
        }
    }

    private var assistantBubble: some View {
        let showActions = isHovered || scope.isSelection

        return VStack(alignment: .leading, spacing: 3) {
            if showCowriterLabel {
                Text(L10n.string("chat.cowriterLabel"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    if let thinking = turn.thinking, !thinking.isEmpty {
                        DisclosureGroup(L10n.string("cowriter.modelThinking"), isExpanded: $showThinking) {
                            Text(thinking)
                                .font(.caption)
                                .lineSpacing(2.5)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .padding(.top, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    }

                    BubbleTextView(
                        text: turn.content,
                        clearSelectionSerial: clearSerial,
                        onSelectionTextChange: { selectedSnippet = $0 },
                        onPick: { snippet, dest in
                            onAction(snippet, dest)
                        }
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
                )
                .frame(maxWidth: maxBubbleWidth, alignment: .leading)

                Spacer(minLength: max(12, contentWidth - maxBubbleWidth))
            }

            hoverActionToolbar
                .opacity(showActions ? 1 : 0)
                .allowsHitTesting(showActions)
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            contextMenuButtons
        }
    }

    private var hoverActionToolbar: some View {
        HStack(spacing: 8) {
            if scope.isSelection {
                Text(L10n.string("chat.selectionBadge"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
            }

            actionButton(L10n.string("common.copy"), icon: "doc.on.doc", dest: .copy, help: L10n.format("chat.action.copy.help", scope.chipLabel))
            actionButton(L10n.string("cowriter.action.insert"), icon: "text.insert", dest: .insertAtCursor, help: L10n.format("chat.action.insert.help", scope.chipLabel))
            actionButton(L10n.string("cowriter.action.toNotes"), icon: nil, dest: .notes, help: L10n.format("chat.action.notes.help", scope.chipLabel))
            actionButton(L10n.string("cowriter.action.toInspiration"), icon: nil, dest: .inspiration, help: L10n.format("chat.action.inspiration.help", scope.chipLabel))
        }
        .padding(.leading, 4)
        .frame(height: 18, alignment: .leading)
    }

    private func actionButton(_ label: String, icon: String?, dest: DraftDestination, help: String) -> some View {
        Button {
            trigger(dest)
        } label: {
            HStack(spacing: 3) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .medium))
                }
                Text(label)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private var contextMenuButtons: some View {
        Button(L10n.string("common.copy")) { trigger(.copy) }
        Button(L10n.string("cowriter.action.insertAtCursor")) { trigger(.insertAtCursor) }
        Button(L10n.string("cowriter.action.toNotes")) { trigger(.notes) }
        Button(L10n.string("cowriter.action.toInspiration")) { trigger(.inspiration) }
    }

    private func trigger(_ dest: DraftDestination) {
        let target = scope.targetText
        onAction(target, dest)
        selectedSnippet = ""
        clearSerial += 1
    }
}

// MARK: - Enclosing NSScrollView Viewport Observer

private struct TranscriptScrollObserver: NSViewRepresentable {
    let scrollToBottomSerial: Int
    let animateScroll: Bool
    let isAutoPinning: Bool
    var onNearBottomChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.onNearBottomChange = onNearBottomChange
        context.coordinator.lastSerial = scrollToBottomSerial
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        nsView.onNearBottomChange = onNearBottomChange
        nsView.isAutoPinning = isAutoPinning
        nsView.attachIfNeeded()
        if context.coordinator.lastSerial != scrollToBottomSerial {
            context.coordinator.lastSerial = scrollToBottomSerial
            let animated = animateScroll
            DispatchQueue.main.async {
                nsView.scrollToBottom(animated: animated)
            }
        }
    }

    func makeCoordinator() -> Coord { Coord() }

    final class Coord {
        var lastSerial: Int = 0
    }

    final class ObserverNSView: NSView {
        var onNearBottomChange: ((Bool) -> Void)?
        var isAutoPinning: Bool = false
        private weak var observedScrollView: NSScrollView?
        private var lastReportedNearBottom: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attachIfNeeded()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            attachIfNeeded()
        }

        func attachIfNeeded() {
            guard let sv = enclosingScrollView, sv !== observedScrollView else { return }
            NotificationCenter.default.removeObserver(self)
            observedScrollView = sv
            sv.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(clipBoundsDidChange),
                name: NSView.boundsDidChangeNotification,
                object: sv.contentView
            )
            if let doc = sv.documentView {
                doc.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(docFrameDidChange),
                    name: NSView.frameDidChangeNotification,
                    object: doc
                )
            }
            DispatchQueue.main.async { [weak self] in
                self?.evaluateNearBottom()
            }
        }

        @objc private func clipBoundsDidChange(_ note: Notification) {
            evaluateNearBottom()
        }

        @objc private func docFrameDidChange(_ note: Notification) {
            if isAutoPinning {
                scrollToBottom(animated: false)
            } else {
                evaluateNearBottom()
            }
        }

        func evaluateNearBottom() {
            guard let sv = observedScrollView, let doc = sv.documentView else { return }
            let clipBounds = sv.contentView.bounds
            let docHeight = doc.frame.height
            let near: Bool
            if docHeight <= clipBounds.height + 4 {
                near = true
            } else if doc.isFlipped {
                let distanceFromBottom = docHeight - clipBounds.maxY
                near = distanceFromBottom <= 64
            } else {
                let distanceFromBottom = clipBounds.minY
                near = distanceFromBottom <= 64
            }
            if lastReportedNearBottom != near {
                lastReportedNearBottom = near
                let callback = onNearBottomChange
                DispatchQueue.main.async {
                    callback?(near)
                }
            }
        }

        func scrollToBottom(animated: Bool) {
            guard let sv = observedScrollView, let doc = sv.documentView else { return }
            doc.layoutSubtreeIfNeeded()
            let clipBounds = sv.contentView.bounds
            let docHeight = doc.frame.height
            guard docHeight > clipBounds.height else {
                evaluateNearBottom()
                return
            }
            let targetY = doc.isFlipped ? max(0, docHeight - clipBounds.height) : 0
            let targetPoint = NSPoint(x: clipBounds.origin.x, y: targetY)
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.16
                    sv.contentView.animator().setBoundsOrigin(targetPoint)
                } completionHandler: { [weak self] in
                    sv.reflectScrolledClipView(sv.contentView)
                    self?.evaluateNearBottom()
                }
            } else {
                sv.contentView.scroll(to: targetPoint)
                sv.reflectScrolledClipView(sv.contentView)
                evaluateNearBottom()
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}
