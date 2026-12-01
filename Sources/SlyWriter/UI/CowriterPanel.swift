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
                .padding(14)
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
        .sheet(isPresented: $ws.showPromptPreview) {
            PromptPreviewSheet(action: activeTab)
                .environmentObject(ws)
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
        let badge = ws.activeTargetBadgeLabel ?? "Active File"
        let isAux = ws.activeDocument?.isChapter == false

        if activeTab == .continueProse {
            let offset = (sameDoc ? session.capturedCursorOffset : nil) ?? ws.activeCursorOffset
            let lc = ParagraphContext.lineAndColumn(in: ws.activeBody, utf16Offset: offset)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label("Cursor Target", systemImage: "cursorarrow.rays")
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
                    Text("Ln \(lc.line), Col \(lc.column)")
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
                    Label("Selected Passage", systemImage: "text.quote")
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
                        Button(showContextDetail ? "Hide Context" : "Show Above/Below") {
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
                            Text("Above: \(snap.above)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        if !snap.below.isEmpty {
                            Text("Below: \(snap.below)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                } else {
                    Text("Highlight a passage in the open chapter or story file to target Suggest here.")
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
        guard ns.length > 0 else { return "Empty file — generation starts at beginning." }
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

    // MARK: - Input Region: Steering (§1.2–§1.3)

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
                        Text("Steering")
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
                .help(isInputActive ? "Steering input active" : "Click to expand Steering")
                .accessibilityLabel("Steering section")

                Text(metrics.display)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(overSoftLimit ? .orange : .secondary)
                    .lineLimit(1)
                    .help(overSoftLimit ? "Large steering (> 2,000 units) competes with chapter context." : metrics.tooltip)

                Spacer(minLength: 4)

                Button("Clear") {
                    ws.steering = Steering()
                }
                .font(.caption2)
                .buttonStyle(.borderless)
                .disabled(ws.steering.isEmpty)

                Button {
                    ws.pinScene()
                } label: {
                    Label("Pin", systemImage: "pin")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(ws.currentChapter == nil)
                .help(ws.currentChapter == nil ? "Open a chapter to pin scene-specific steering." : "Save steering to scene/<chapter>.scene.md")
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
                    Text("Write tone guidance, next scene beat, plot notes, or ideas — injected verbatim…")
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
                        .accessibilityLabel("Expand Steering input")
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

    // MARK: - Primary Action Controls

    private var actionControlsBar: some View {
        let estimate = ws.windowEstimate(for: activeTab)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if activeTab == .continueProse {
                    Button {
                        ws.continueProse()
                    } label: {
                        Label("Continue from Cursor", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(ws.busy)
                } else {
                    Button {
                        ws.suggestOnSelection()
                    } label: {
                        Label("Suggest for Selection", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(ws.busy || (ws.activeSelectionSnapshot?.text.isEmpty ?? true))
                }

                Button {
                    ws.showPromptPreview = true
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(.bordered)
                .help("Preview assembled prompt & token estimate")
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                if let estimate {
                    if estimate.isOverWindow {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Text(estimate.badgeText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(estimate.isOverWindow ? .orange : .secondary)
                }

                Spacer(minLength: 4)

                if ws.busy && !ws.isChatBusy {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Generating…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button("Cancel") {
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

    // MARK: - Output Region: Draft & Pinned Scope-Aware Action Row (§1.2–§1.4)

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
                        Text("Draft")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isOutputActive ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasAttempts)
                .help(hasAttempts ? (isOutputActive ? "Draft output active" : "Click to expand Draft") : "No draft generated yet")
                .accessibilityLabel("Draft section")

                if hasAttempts {
                    Stepper(
                        "Attempt \(session.index + 1) of \(session.attempts.count)",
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
                        Label("Regenerate", systemImage: "arrow.clockwise")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(ws.busy)
                }
            }
            .frame(maxWidth: .infinity)

            if isOutputActive, let thinking = session.current?.thinking, !thinking.isEmpty {
                DisclosureGroup("Model Thinking", isExpanded: $showThinking) {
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
                    Text("No draft yet")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(
                        activeTab == .continueProse
                        ? "Drafts appear here without changing your open file until you click Insert, → Notes, or → Inspiration."
                        : "Alternatives appear here without changing your open file until you click Replace, Insert After, or → Notes."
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
                            .accessibilityLabel("Expand Draft output")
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

            // Pinned scope-aware action row — never collapsed (§1.2)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: scope.isSelection ? "selection.pin.in.out" : "doc.plaintext")
                        .font(.caption2)
                        .foregroundStyle(scope.isSelection ? Color.accentColor : .secondary)
                    Text(hasAttempts ? scope.chipLabel : "Generate a draft to enable actions")
                        .font(.caption2.weight(scope.isSelection ? .semibold : .regular))
                        .foregroundStyle(scope.isSelection ? Color.accentColor : .secondary)
                        .lineLimit(1)
                    Spacer()
                }
                .help("Select part of the draft to apply actions only to that selection; with nothing selected, actions apply to the whole draft.")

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
            HStack(spacing: 6) {
                Button {
                    applyDestination(targetText, .insertAtCursor)
                } label: {
                    Label("Insert", systemImage: "text.insert")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("\(scope.chipLabel) — inserts at your cursor in \(ws.activeTargetName ?? "the open file").")

                Button("→ Notes") {
                    applyDestination(targetText, .notes)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("\(scope.chipLabel) — appends to notes/suggestions.md.")

                Button("→ Inspiration") {
                    applyDestination(targetText, .inspiration)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("\(scope.chipLabel) — appends to inspiration/bank.md.")
            }
            .disabled(disabled)
        } else {
            let hasTarget = ws.hasValidSuggestTarget
            let fallbackHint = hasTarget
                ? "Targets the selected passage in \(ws.activeTargetName ?? "the open file")."
                : "Original selection changed — will insert at your cursor instead."

            HStack(spacing: 6) {
                Button {
                    applyDestination(targetText, .replaceSelection)
                } label: {
                    Label("Replace", systemImage: "arrow.triangle.swap")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("\(scope.chipLabel). \(fallbackHint)")

                Button("Insert After") {
                    applyDestination(targetText, .insertAfterSelection)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("\(scope.chipLabel). \(fallbackHint)")

                Button("→ Notes") {
                    applyDestination(targetText, .notes)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("\(scope.chipLabel) — appends to notes/suggestions.md.")
            }
            .disabled(disabled)
        }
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
                TextField("Follow-up steer (e.g. shorter, more tension)", text: $followUpText)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .onSubmit { submitSteer() }
                Button("Steer") {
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
            Text("Cowriter Studio")
                .font(.headline)
            Text("Open or create a novel folder to work with Continue, Suggest, and Chat.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var noDocumentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Open a File")
                .font(.headline)
            Text("Select or create a chapter or story file (such as Worldbook lore, Notes, or Style) in the Navigator to use Continue or Suggest.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if ws.currentChapter == nil {
                Button("Create Chapter 1") { ws.newChapter() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

private struct LayoutIdentifierView: NSViewRepresentable {
    let id: String

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.identifier = NSUserInterfaceItemIdentifier(id)
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let target = NSUserInterfaceItemIdentifier(id)
        if nsView.identifier != target {
            nsView.identifier = target
        }
    }
}
