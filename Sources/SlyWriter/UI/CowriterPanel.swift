import AppKit
import SwiftUI

struct CowriterPanel: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var followUpText = ""
    @State private var showSteering = true
    @State private var showContextDetail = false
    @State private var showThinking = false
    @State private var draftSelection = ""
    @State private var clearSelectionSerial = 0

    private var activeTab: CoworkerAction { ws.coworkerTab }
    private var session: DraftSession { ws.activeSession }

    var body: some View {
        VStack(spacing: 0) {
            horizontalTabBar
            Divider()
            if ws.project == nil {
                ScrollView {
                    noProjectCard.padding(14)
                }
            } else if activeTab == .chat {
                ChatTabView()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if ws.activeDocument == nil {
                            noDocumentCard
                        } else {
                            targetContextCard
                            steeringSection
                            actionControlsBar
                            feedbackBanners
                            draftSection
                        }
                    }
                    .padding(14)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: ws.coworkerTab) { _, _ in
            draftSelection = ""
            showThinking = false
        }
        .sheet(isPresented: $ws.showPromptPreview) {
            PromptPreviewSheet(action: activeTab)
                .environmentObject(ws)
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
            VStack(alignment: .leading, spacing: 6) {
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
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        } else {
            let snap = ws.activeSelectionSnapshot ?? (sameDoc ? session.capturedSelection : nil)
            VStack(alignment: .leading, spacing: 6) {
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
                        .lineLimit(4)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.08)))

                    if showContextDetail {
                        if !snap.above.isEmpty {
                            Text("Above: \(snap.above)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                        if !snap.below.isEmpty {
                            Text("Below: \(snap.below)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                } else {
                    Text("Highlight a passage in the open chapter or story file to target Suggest here.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(10)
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

    // MARK: - Steering

    private var steeringSection: some View {
        let metrics = TextMetrics.measure(ws.steering.text)
        let overSoftLimit = metrics.totalUnits > 2_000

        return DisclosureGroup(isExpanded: $showSteering) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $ws.steering.text)
                        .font(.callout)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 120, idealHeight: 160, maxHeight: 260)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color(nsColor: .textBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                        )

                    if ws.steering.text.isEmpty {
                        Text("Write tone guidance, next scene beat, plot notes, or ideas — injected verbatim…")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }
                }

                HStack(spacing: 8) {
                    Text(metrics.display)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(overSoftLimit ? .orange : .secondary)
                        .help(overSoftLimit ? "Large steering (> 2,000 units) competes with chapter context." : metrics.tooltip)

                    Spacer()

                    Button("Clear") {
                        ws.steering = Steering()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .disabled(ws.steering.isEmpty)

                    Button {
                        ws.pinScene()
                    } label: {
                        Label("Pin to Scene", systemImage: "pin")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(ws.currentChapter == nil)
                    .help(ws.currentChapter == nil ? "Open a chapter to pin scene-specific steering." : "Save steering to scene/<chapter>.scene.md")
                }
            }
            .padding(.top, 6)
        } label: {
            HStack {
                Text("Steering")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if !ws.steering.isEmpty {
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                }
            }
        }
    }

    // MARK: - Primary Action Controls

    private var actionControlsBar: some View {
        let estimate = ws.windowEstimate(for: activeTab)
        return VStack(alignment: .leading, spacing: 6) {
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

            if let estimate {
                HStack(spacing: 5) {
                    if estimate.isOverWindow {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Text(estimate.badgeText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(estimate.isOverWindow ? .orange : .secondary)
                    Spacer()
                }
            }

            if ws.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Generating \(activeTab.title.lowercased()) draft…")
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
            }
        }
    }

    // MARK: - Feedback Banners

    @ViewBuilder
    private var feedbackBanners: some View {
        if let err = ws.aiError {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                Text(err)
                    .font(.caption)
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
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.red.opacity(0.1)))
        }

        if let toast = ws.actionFeedback {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                Text(toast)
                    .font(.caption)
                Spacer()
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.green.opacity(0.1)))
        }
    }

    // MARK: - Draft Results & Single Scope-Aware Action Row (§5 / D-10)

    @ViewBuilder
    private var draftSection: some View {
        if session.attempts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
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
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])))
        } else if let draft = session.current {
            let scope = DraftActionScope.resolve(fullText: draft.prose, selectedText: draftSelection)
            let isDraftEmpty = draft.prose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

            VStack(alignment: .leading, spacing: 10) {
                HStack {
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
                    .font(.caption.monospacedDigit())

                    Spacer()

                    Button {
                        ws.regenerate(for: activeTab)
                    } label: {
                        Label("Regenerate", systemImage: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(ws.busy)
                }

                if let thinking = draft.thinking, !thinking.isEmpty {
                    DisclosureGroup("Model Thinking", isExpanded: $showThinking) {
                        Text(thinking)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                    }
                    .font(.caption)
                }

                DraftTextView(
                    text: draft.prose,
                    action: activeTab,
                    clearSelectionSerial: clearSelectionSerial,
                    onSelectionTextChange: { draftSelection = $0 }
                ) { snippet, dest in
                    applyDestination(snippet, dest)
                }
                .frame(minHeight: 190, maxHeight: 300)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))

                // Scope chip + single scope-aware action row (§5.2)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: scope.isSelection ? "selection.pin.in.out" : "doc.plaintext")
                            .font(.caption2)
                            .foregroundStyle(scope.isSelection ? Color.accentColor : .secondary)
                        Text(scope.chipLabel)
                            .font(.caption2.weight(scope.isSelection ? .semibold : .regular))
                            .foregroundStyle(scope.isSelection ? Color.accentColor : .secondary)
                        Spacer()
                    }
                    .help("Select part of the draft to apply actions only to that selection; with nothing selected, actions apply to the whole draft.")

                    singleActionRow(scope: scope, disabled: ws.busy || isDraftEmpty)
                }

                Divider()

                followUpSteerSection
            }
        }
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
                Text("Active session steers:")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(Array(session.steerHistory.enumerated()), id: \.offset) { idx, line in
                    HStack(spacing: 6) {
                        Text(line)
                            .font(.caption2)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            session.removeSteer(at: idx)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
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
