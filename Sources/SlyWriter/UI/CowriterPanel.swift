import SwiftUI

struct CowriterPanel: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var followUpText = ""
    @State private var showSteering = true
    @State private var showContextDetail = false
    @State private var showThinking = false
    @State private var draftSelection = ""

    private var activeTab: CoworkerAction { ws.coworkerTab }
    private var session: DraftSession { ws.activeSession }

    var body: some View {
        VStack(spacing: 0) {
            stackedTabSwitcher
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if ws.project == nil {
                        noProjectCard
                    } else if ws.currentChapter == nil {
                        noChapterCard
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

    // MARK: - Vertically Stacked Tabs (F2, C8)

    private var stackedTabSwitcher: some View {
        VStack(spacing: 4) {
            tabRow(.continueProse, icon: "text.append")
            tabRow(.suggestOnSelection, icon: "wand.and.stars")
        }
        .padding(10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func tabRow(_ tab: CoworkerAction, icon: String) -> some View {
        let isSelected = ws.coworkerTab == tab
        return Button {
            ws.coworkerTab = tab
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text(tab.title)
                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                    Text(tab.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if tab == .suggestOnSelection, let snap = ws.selectionSnapshot, !snap.text.isEmpty {
                    Text("\(snap.text.count) ch")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.accentColor.opacity(0.35) : Color.secondary.opacity(0.15), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Context Cards

    @ViewBuilder
    private var targetContextCard: some View {
        if activeTab == .continueProse {
            let offset = session.capturedCursorOffset ?? ws.cursorOffset
            let lc = ParagraphContext.lineAndColumn(in: ws.chapterBody, utf16Offset: offset)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Cursor Target", systemImage: "cursorarrow.rays")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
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
            let snap = ws.selectionSnapshot ?? session.capturedSelection
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Selected Passage", systemImage: "text.quote")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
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
                    Text("Highlight a passage in the chapter editor to target Suggest here.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    private func cursorSnippetPreview(offset: Int) -> String {
        let ns = ws.chapterBody as NSString
        guard ns.length > 0 else { return "Empty chapter — generation starts at beginning." }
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
        VStack(alignment: .leading, spacing: 8) {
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
                    .disabled(ws.busy || (ws.selectionSnapshot?.text.isEmpty ?? true))
                }

                Button {
                    ws.showPromptPreview = true
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(.bordered)
                .help("Preview assembled prompt & token estimate")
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

    // MARK: - Draft Results & Destinations

    @ViewBuilder
    private var draftSection: some View {
        if session.attempts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("No draft yet")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(
                    activeTab == .continueProse
                    ? "Drafts appear here without changing your chapter until you click Insert, → Notes, or → Inspiration."
                    : "Alternatives appear here without changing your chapter until you click Replace Selection, Insert After, or → Notes."
                )
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])))
        } else if let draft = session.current {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Stepper(
                        "Attempt \(session.index + 1) of \(session.attempts.count)",
                        value: Binding(
                            get: { session.index },
                            set: { session.index = $0 }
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
                    onSelectionTextChange: { draftSelection = $0 }
                ) { snippet, dest in
                    applyDestination(snippet, dest)
                }
                .frame(minHeight: 190, maxHeight: 300)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))

                // P3: Inline selection bar when user highlights part of the draft
                if !draftSelection.isEmpty {
                    selectionActionBar(snippet: draftSelection)
                } else {
                    Text("Tip: Highlight part of the draft for cherry-pick actions, or use buttons below for the whole block.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                // Whole-result destination buttons (F6, C5)
                wholeResultButtons(prose: draft.prose)

                Divider()

                followUpSteerSection
            }
        }
    }

    private func selectionActionBar(snippet: String) -> some View {
        HStack(spacing: 6) {
            Text("Selected (\(snippet.count) ch):")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Spacer()
            if activeTab == .continueProse {
                Button("Insert") { applyDestination(snippet, .insertAtCursor) }
                Button("→ Notes") { applyDestination(snippet, .notes) }
                Button("→ Inspiration") { applyDestination(snippet, .inspiration) }
            } else {
                Button("Replace") { applyDestination(snippet, .replaceSelection) }
                Button("Insert After") { applyDestination(snippet, .insertAfterSelection) }
                Button("→ Notes") { applyDestination(snippet, .notes) }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(0.1)))
    }

    @ViewBuilder
    private func wholeResultButtons(prose: String) -> some View {
        if activeTab == .continueProse {
            HStack(spacing: 6) {
                Button {
                    ws.insertContinueProse(prose)
                } label: {
                    Label("Insert at Cursor", systemImage: "text.insert")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("→ Notes") {
                    ws.stashNotes(prose)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("→ Inspiration") {
                    ws.stashInspiration(prose, from: .continueProse)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        } else {
            HStack(spacing: 6) {
                Button {
                    ws.replaceSelectionWithSuggest(prose)
                } label: {
                    Label("Replace Selection", systemImage: "arrow.triangle.swap")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Insert After") {
                    ws.insertAfterSelectionWithSuggest(prose)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("→ Notes") {
                    ws.stashNotes(prose)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func applyDestination(_ snippet: String, _ dest: DraftDestination) {
        switch dest {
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
            Text("Open or create a novel folder to draft chapters with Continue and Suggest.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var noChapterCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Open a Chapter")
                .font(.headline)
            Text("Select or create a chapter in chapters/ to run Continue or Suggest against your manuscript.")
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
