import AppKit
import SwiftUI

struct CowriterPanel: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var steeringFocusSerial = 0
    @State private var followUpText = ""
    @State private var showContextDetail = false
    @State private var showThinking = false
    @State private var draftSelection = ""
    @State private var clearSelectionSerial = 0

    static let collapsedRegionHeight: CGFloat = 48

    private var activeTab: CoworkerAction { ws.coworkerTab }
    private var session: DraftSession { ws.activeSession }

    private var effectiveRegion: CowriterRegion {
        ws.activeCowriterRegion(for: activeTab)
    }

    private var isInputActive: Bool {
        effectiveRegion == .input
    }

    private var isOutputActive: Bool {
        effectiveRegion == .output && !session.attempts.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            horizontalTabBar
            Divider()
            if ws.project == nil {
                VStack(alignment: .leading, spacing: 0) {
                    noProjectCard
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if activeTab == .chat {
                ChatTabView()
            } else if ws.activeDocument == nil {
                VStack(alignment: .leading, spacing: 0) {
                    noDocumentCard
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    targetContextCard
                    inputRegionSection
                    actionControlsBar
                    errorBanner
                    outputRegionSection
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 16) // §5 / R2: >= 16pt bottom safe clearance from Dock / full-screen edge
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            ws.resetCowriterRegionsOnPaneOpen()
        }
        .onChange(of: ws.continueSession.attempts.count) { oldCount, newCount in
            if newCount > oldCount && newCount > 0 {
                withAnimation(.easeInOut(duration: 0.15)) {
                    ws.setActiveCowriterRegion(.output, for: .continueProse)
                }
            }
        }
        .onChange(of: ws.suggestSession.attempts.count) { oldCount, newCount in
            if newCount > oldCount && newCount > 0 {
                withAnimation(.easeInOut(duration: 0.15)) {
                    ws.setActiveCowriterRegion(.output, for: .suggestOnSelection)
                }
            }
        }
        .onChange(of: ws.coworkerTab) { _, _ in
            draftSelection = ""
            showThinking = false
        }
    }

    private func activateRegion(_ region: CowriterRegion, focusSteering: Bool) {
        let resolved: CowriterRegion = (region == .output && session.attempts.isEmpty) ? .input : region
        if ws.activeCowriterRegion(for: activeTab) != resolved {
            withAnimation(.easeInOut(duration: 0.15)) {
                ws.setActiveCowriterRegion(resolved, for: activeTab)
            }
        }
        if resolved == .input && focusSteering {
            steeringFocusSerial += 1
        }
    }

    // MARK: - Equal-Width Three-Tab Row (§3.1 / D-08)

    private var horizontalTabBar: some View {
        HStack(spacing: 6) {
            ForEach(CoworkerAction.allCases) { tab in
                tabButton(tab)
            }
        }
        .padding(10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func tabButton(_ tab: CoworkerAction) -> some View {
        let isSelected = ws.coworkerTab == tab
        return Button {
            ws.coworkerTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: tab.iconName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                Text(tab.title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isSelected ? Color.accentColor.opacity(0.4) : Color.secondary.opacity(0.16), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tab.subtitle)
        .accessibilityLabel("\(tab.title): \(tab.subtitle)")
    }

    // MARK: - Context Cards

    @ViewBuilder
    private var targetContextCard: some View {
        let sameDoc = session.capturedDocumentURL == nil || session.capturedDocumentURL == ws.activeDocument?.url
        let badge = ws.activeTargetBadgeLabel ?? L10n.string("cowriter.activeFile")
        let isAux = ws.activeDocument?.isChapter == false

        if activeTab == .continueProse {
            let offset = (sameDoc ? session.capturedCursorOffset : nil) ?? ws.activeCursorOffset
            let lc = ParagraphContext.lineAndColumn(in: ws.activeBody, utf16Offset: offset)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label(L10n.string("cowriter.cursorTarget"), systemImage: "cursorarrow.rays")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(badge)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill((isAux ? Color.orange : Color.accentColor).opacity(0.14)))
                        .foregroundStyle(isAux ? Color.orange : Color.accentColor)
                        .lineLimit(1)
                    Spacer()
                    Text(L10n.format("editor.lineCol", lc.line, lc.column))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(cursorSnippetPreview(offset: offset))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        } else {
            let snap = ws.activeSelectionSnapshot ?? (sameDoc ? session.capturedSelection : nil)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Label(L10n.string("cowriter.selectedPassage"), systemImage: "text.quote")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(badge)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill((isAux ? Color.orange : Color.accentColor).opacity(0.14)))
                        .foregroundStyle(isAux ? Color.orange : Color.accentColor)
                        .lineLimit(1)
                    Spacer()
                    if snap != nil {
                        Button(showContextDetail ? L10n.string("cowriter.hideContext") : L10n.string("cowriter.showContext")) {
                            showContextDetail.toggle()
                        }
                        .font(.caption2)
                        .buttonStyle(.link)
                    }
                }
                if let snap, !snap.text.isEmpty {
                    Text(snap.text)
                        .font(.caption)
                        .lineLimit(2)
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.08)))

                    if showContextDetail {
                        if !snap.above.isEmpty {
                            Text(L10n.format("cowriter.above", snap.above))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        if !snap.below.isEmpty {
                            Text(L10n.format("cowriter.below", snap.below))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                } else {
                    Text(L10n.string("cowriter.highlightPrompt"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    private func cursorSnippetPreview(offset: Int) -> String {
        let ns = ws.activeBody as NSString
        guard ns.length > 0 else { return L10n.string("cowriter.emptyFilePreview") }
        let clamped = max(0, min(offset, ns.length))
        let start = max(0, clamped - 70)
        let end = min(ns.length, clamped + 45)
        let before = ns.substring(with: NSRange(location: start, length: clamped - start))
            .replacingOccurrences(of: "\n", with: " ")
        let after = ns.substring(with: NSRange(location: clamped, length: end - clamped))
            .replacingOccurrences(of: "\n", with: " ")
        let prefixDots = start > 0 ? "…" : ""
        let suffixDots = end < ns.length ? "…" : ""
        return "\(prefixDots)\(before) ▎ \(after)\(suffixDots)"
    }

    // MARK: - Input Region: Steering

    private var inputRegionSection: some View {
        let metrics = TextMetrics.measure(ws.steering.text)
        let overSoftLimit = metrics.totalUnits > 2_000
        let collapsed = !isInputActive

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    if isInputActive && !session.attempts.isEmpty {
                        activateRegion(.output, focusSteering: false)
                    } else {
                        activateRegion(.input, focusSteering: true)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isInputActive ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(isInputActive ? Color.accentColor : .secondary)
                            .frame(width: 10)
                        Text(L10n.string("cowriter.steering"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isInputActive ? .primary : .secondary)
                        if !ws.steering.isEmpty {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isInputActive ? L10n.string("cowriter.steering.activeHelp") : L10n.string("cowriter.steering.expandHelp"))
                .accessibilityLabel(L10n.string("cowriter.steering.accessibility"))

                Text(metrics.display)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(overSoftLimit ? .orange : .secondary)
                    .lineLimit(1)
                    .help(overSoftLimit ? L10n.string("cowriter.steering.largeWarning") : metrics.tooltip)

                Spacer(minLength: 4)

                Button(L10n.string("common.clear")) {
                    ws.steering = Steering()
                }
                .font(.caption2)
                .buttonStyle(.borderless)
                .disabled(ws.steering.isEmpty)

                Button {
                    ws.pinScene()
                } label: {
                    Label(L10n.string("cowriter.pin"), systemImage: "pin")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(ws.currentChapter == nil)
                .help(ws.currentChapter == nil ? L10n.string("cowriter.pin.disabledHelp") : L10n.string("cowriter.pin.help"))
            }
            .frame(maxWidth: .infinity)

            ZStack(alignment: .topLeading) {
                let store = ws
                let tab = activeTab
                SteeringTextView(
                    text: $ws.steering.text,
                    isCollapsed: collapsed,
                    focusSerial: steeringFocusSerial,
                    onFocus: {
                        if store.activeCowriterRegion(for: tab) != .input {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                store.setActiveCowriterRegion(.input, for: tab)
                            }
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if ws.steering.text.isEmpty {
                    Text(L10n.string("cowriter.steering.placeholder"))
                        .font(.system(size: 13.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }

                if collapsed {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            activateRegion(.input, focusSteering: true)
                        }
                        .accessibilityLabel(L10n.string("cowriter.steering.expandAccessibility"))
                        .accessibilityAddTraits(.isButton)
                }
            }
            .frame(
                maxWidth: .infinity,
                minHeight: Self.collapsedRegionHeight,
                maxHeight: isInputActive ? .infinity : Self.collapsedRegionHeight
            )
            .overlay(alignment: .bottom) {
                collapseBottomFadeOverlay(
                    color: Color(nsColor: .textBackgroundColor),
                    isCollapsed: collapsed
                )
            }
            .padding(1)
            .clipped()
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isInputActive ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.22),
                        lineWidth: 1
                    )
            )
        }
        .frame(maxWidth: .infinity, maxHeight: isInputActive ? .infinity : nil, alignment: .topLeading)
    }

    // MARK: - Primary Action Controls + Model Popover + Token Ring (§1.4, §4 / R3, R4)

    private var actionControlsBar: some View {
        let estimate = ws.windowEstimate(for: activeTab)
        let task = AITask(coworkerAction: activeTab)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if activeTab == .continueProse {
                    Button {
                        ws.continueProse()
                    } label: {
                        Label(L10n.string("cowriter.continue"), systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(ws.busy)
                    .help(L10n.format("cowriter.continue.help", ws.activeTargetName ?? L10n.string("cowriter.openFile")))
                } else {
                    Button {
                        ws.suggestOnSelection()
                    } label: {
                        Label(L10n.string("cowriter.critiqueSelection"), systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(ws.busy || (ws.activeSelectionSnapshot?.text.isEmpty ?? true))
                    .help(L10n.string("cowriter.critiqueSelection.help"))
                }

                ModelSelectorButton(task: task, includeMaxTokens: true)

                if let estimate {
                    TokenRingGauge(estimate: estimate)
                }
            }
            .frame(maxWidth: .infinity)

            if let estimate, estimate.isOverWindow {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text(L10n.format("cowriter.nearOverWindow", estimate.badgeText))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }

            if ws.busy && !ws.isChatBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(activeTab == .continueProse ? L10n.string("cowriter.generatingProse") : L10n.string("cowriter.reviewingPassage"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.string("common.cancel")) {
                        ws.cancelAI()
                    }
                    .font(.caption2)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Error Banner

    @ViewBuilder
    private var errorBanner: some View {
        if let err = ws.aiError {
            HStack(alignment: .top, spacing: 8) {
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
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.red.opacity(0.1)))
        }
    }

    // MARK: - Output Region: Draft & Enlarged Wrapping Action Row (§2.4, §5 / R1, R2)

    private var outputRegionSection: some View {
        let draftProse = session.current?.prose ?? ""
        let scope = DraftActionScope.resolve(fullText: draftProse, selectedText: draftSelection)
        let isDraftEmpty = draftProse.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasAttempts = !session.attempts.isEmpty
        let collapsed = !isOutputActive

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    guard hasAttempts else { return }
                    if isOutputActive {
                        activateRegion(.input, focusSteering: true)
                    } else {
                        activateRegion(.output, focusSteering: false)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isOutputActive ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(isOutputActive ? Color.accentColor : .secondary)
                            .frame(width: 10)
                        Text(activeTab == .suggestOnSelection ? L10n.string("cowriter.critique") : L10n.string("cowriter.draft"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isOutputActive ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasAttempts)
                .help(hasAttempts ? (isOutputActive ? L10n.string("cowriter.output.activeHelp") : L10n.string("cowriter.output.expandHelp")) : L10n.string("cowriter.output.noneHelp"))
                .accessibilityLabel(L10n.string("cowriter.output.accessibility"))

                if hasAttempts {
                    Stepper(
                        L10n.format("cowriter.attempt", session.index + 1, session.attempts.count),
                        value: Binding(
                            get: { session.index },
                            set: {
                                session.index = $0
                                clearDraftSelection()
                            }
                        ),
                        in: 0 ... max(0, session.attempts.count - 1)
                    )
                    .font(.caption2.monospacedDigit())
                    .controlSize(.mini)
                }

                Spacer(minLength: 4)

                if hasAttempts {
                    Button {
                        ws.regenerate(for: activeTab)
                    } label: {
                        Label(L10n.string("cowriter.regenerate"), systemImage: "arrow.clockwise")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(ws.busy)
                }
            }
            .frame(maxWidth: .infinity)

            if isOutputActive, let thinking = session.current?.thinking, !thinking.isEmpty {
                DisclosureGroup(L10n.string("cowriter.modelThinking"), isExpanded: $showThinking) {
                    ScrollView {
                        Text(thinking)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                }
                .font(.caption2)
            }

            if !hasAttempts {
                VStack(alignment: .leading, spacing: 2) {
                    Text(activeTab == .suggestOnSelection ? L10n.string("cowriter.noCritiqueYet") : L10n.string("cowriter.noDraftYet"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(
                        activeTab == .continueProse
                        ? L10n.string("cowriter.noDraftDetail")
                        : L10n.string("cowriter.noCritiqueDetail")
                    )
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: Self.collapsedRegionHeight, maxHeight: Self.collapsedRegionHeight, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])))
            } else if let draft = session.current {
                ZStack(alignment: .topLeading) {
                    let store = ws
                    let tab = activeTab
                    DraftTextView(
                        text: draft.prose,
                        action: tab,
                        isCollapsed: collapsed,
                        clearSelectionSerial: clearSelectionSerial,
                        onSelectionTextChange: { sel in
                            draftSelection = sel
                            if !sel.isEmpty && store.activeCowriterRegion(for: tab) != .output {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    store.setActiveCowriterRegion(.output, for: tab)
                                }
                            }
                        },
                        onFocus: {
                            if store.activeCowriterRegion(for: tab) != .output {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    store.setActiveCowriterRegion(.output, for: tab)
                                }
                            }
                        }
                    ) { snippet, dest in
                        applyDestination(snippet, dest)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if collapsed {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture {
                                activateRegion(.output, focusSteering: false)
                            }
                            .accessibilityLabel(L10n.string("cowriter.expandOutputAccessibility"))
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .frame(
                    maxWidth: .infinity,
                    minHeight: Self.collapsedRegionHeight,
                    maxHeight: isOutputActive ? .infinity : Self.collapsedRegionHeight
                )
                .overlay(alignment: .bottom) {
                    collapseBottomFadeOverlay(
                        color: Color(nsColor: .controlBackgroundColor),
                        isCollapsed: collapsed
                    )
                }
                .padding(1)
                .clipped()
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isOutputActive ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.22),
                            lineWidth: 1
                        )
                )
            }

            if isOutputActive && hasAttempts {
                followUpSteerSection
            }

            // Pinned scope-aware action row — never collapsed, >= 30pt buttons, wraps on narrow panes (§5 / R2)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: scope.isSelection ? "selection.pin.in.out" : "doc.plaintext")
                        .font(.caption2)
                        .foregroundStyle(scope.isSelection ? Color.accentColor : .secondary)
                    Text(hasAttempts ? scope.chipLabel : L10n.string("cowriter.generateToEnableActions"))
                        .font(.caption2.weight(scope.isSelection ? .semibold : .regular))
                        .foregroundStyle(scope.isSelection ? Color.accentColor : .secondary)
                        .lineLimit(1)
                    Spacer()
                }
                .help(L10n.string("cowriter.actionScope.help"))

                singleActionRow(scope: scope, disabled: ws.busy || !hasAttempts || isDraftEmpty)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LayoutIdentifierView(id: "cowriter.pinnedActionRow"))
        }
        .frame(maxWidth: .infinity, maxHeight: isOutputActive ? .infinity : nil, alignment: .topLeading)
    }

    private func collapseBottomFadeOverlay(color: Color, isCollapsed: Bool) -> some View {
        LinearGradient(
            stops: [
                .init(color: color.opacity(0.0), location: 0.0),
                .init(color: color.opacity(0.85), location: 0.72),
                .init(color: color, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 24)
        .frame(maxWidth: .infinity)
        .opacity(isCollapsed ? 1 : 0)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func singleActionRow(scope: DraftActionScope, disabled: Bool) -> some View {
        let targetText = scope.targetText
        if activeTab == .continueProse {
            WrappingActionRow(spacing: 8, lineSpacing: 8) {
                resultActionButton(
                    title: L10n.string("cowriter.action.insert"),
                    icon: "text.insert",
                    prominent: true,
                    help: L10n.format("cowriter.action.insert.help", scope.chipLabel, ws.activeTargetName ?? L10n.string("cowriter.theOpenFile"))
                ) {
                    applyDestination(targetText, .insertAtCursor)
                }

                resultActionButton(
                    title: L10n.string("cowriter.action.toNotes"),
                    icon: nil,
                    prominent: false,
                    help: L10n.format("cowriter.action.toNotes.help", scope.chipLabel)
                ) {
                    applyDestination(targetText, .notes)
                }

                resultActionButton(
                    title: L10n.string("cowriter.action.toInspiration"),
                    icon: nil,
                    prominent: false,
                    help: L10n.format("cowriter.action.toInspiration.help", scope.chipLabel)
                ) {
                    applyDestination(targetText, .inspiration)
                }
            }
            .disabled(disabled)
        } else {
            // §2.4: Suggest output is editorial critique — → Notes is primary, Insert at Cursor is secondary, no Replace.
            WrappingActionRow(spacing: 8, lineSpacing: 8) {
                resultActionButton(
                    title: L10n.string("cowriter.action.toNotes"),
                    icon: "note.text.badge.plus",
                    prominent: true,
                    help: L10n.format("cowriter.action.critiqueToNotes.help", scope.chipLabel)
                ) {
                    applyDestination(targetText, .notes)
                }

                resultActionButton(
                    title: L10n.string("cowriter.action.insertAtCursor"),
                    icon: "text.insert",
                    prominent: false,
                    help: L10n.format("cowriter.action.quoteAtCursor.help", scope.chipLabel, ws.activeTargetName ?? L10n.string("cowriter.theOpenFile"))
                ) {
                    applyDestination(targetText, .insertAtCursor)
                }
            }
            .disabled(disabled)
        }
    }

    private func resultActionButton(
        title: String,
        icon: String?,
        prominent: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.callout.weight(.medium))
                }
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
            }
        }
        .buttonStyle(CowriterActionButtonStyle(prominent: prominent))
        .controlSize(.regular)
        .help(help)
        .accessibilityLabel(title)
    }

    private func applyDestination(_ snippet: String, _ dest: DraftDestination) {
        switch dest {
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(snippet, forType: .string)
            ws.showFeedback("Copied to clipboard")
        case .insertAtCursor:
            ws.insertContinueProse(snippet)
        case .replaceSelection:
            ws.replaceSelectionWithSuggest(snippet)
        case .insertAfterSelection:
            ws.insertAfterSelectionWithSuggest(snippet)
        case .notes:
            ws.stashNotes(snippet)
        case .inspiration:
            ws.stashInspiration(snippet, from: activeTab)
        }
        clearDraftSelection()
    }

    private func clearDraftSelection() {
        draftSelection = ""
        clearSelectionSerial += 1
    }

    private var followUpSteerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !session.steerHistory.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(session.steerHistory.enumerated()), id: \.offset) { idx, line in
                            HStack(spacing: 4) {
                                Text(line)
                                    .font(.caption2)
                                    .lineLimit(1)
                                Button {
                                    session.removeSteer(at: idx)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                TextField(L10n.string("cowriter.followUpSteer.placeholder"), text: $followUpText)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .onSubmit { submitSteer() }
                Button(L10n.string("cowriter.steer")) {
                    submitSteer()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(ws.busy || followUpText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func submitSteer() {
        let t = followUpText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        followUpText = ""
        ws.steer(t, for: activeTab)
    }

    // MARK: - Empty States

    private var noProjectCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.string("cowriter.noProject.title"))
                .font(.headline)
            Text(L10n.string("cowriter.noProject.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var noDocumentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("cowriter.noDocument.title"))
                .font(.headline)
            Text(L10n.string("cowriter.noDocument.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
            if ws.currentChapter == nil {
                Button(L10n.string("sidebar.createChapter1")) { ws.newChapter() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

private struct CowriterActionButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .frame(minHeight: 30)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        prominent
                        ? Color.accentColor.opacity(configuration.isPressed ? 0.82 : 1.0)
                        : Color(nsColor: .controlBackgroundColor).opacity(configuration.isPressed ? 0.72 : 1.0)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(
                        prominent ? Color.clear : Color.secondary.opacity(0.28),
                        lineWidth: 1
                    )
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
