import AppKit
import SwiftUI

// MARK: - Compact Model Selector Display & Popover (§1.4, R3, R7, R8)

struct ModelSelectorButton: View {
    @EnvironmentObject var ws: WorkspaceStore
    let task: AITask
    var includeMaxTokens: Bool = false

    @State private var showPopover = false

    private var activeModelID: String {
        ws.ai.model(for: task)
    }

    private var differsFromGlobal: Bool {
        ws.ai.hasTaskOverride(for: task)
    }

    static func truncatedDisplay(_ modelID: String, maxChars: Int = 18) -> String {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxChars else { return trimmed }
        return String(trimmed.prefix(maxChars - 1)) + "…"
    }

    var body: some View {
        Button {
            showPopover.toggle()
        } label: {
            HStack(spacing: 5) {
                if differsFromGlobal {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                }
                Text(Self.truncatedDisplay(activeModelID))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(differsFromGlobal ? "\(task.title) model: \(activeModelID) (custom override)" : "\(task.title) model: \(activeModelID)")
        .accessibilityLabel("\(task.title) model: \(activeModelID)")
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            ModelSelectorPopover(
                task: task,
                includeMaxTokens: includeMaxTokens,
                onDismiss: { showPopover = false }
            )
            .environmentObject(ws)
        }
    }
}

struct ModelSelectorPopover: View {
    @EnvironmentObject var ws: WorkspaceStore
    let task: AITask
    let includeMaxTokens: Bool
    let onDismiss: () -> Void

    @State private var searchOrCustomModel = ""

    private var activeModelID: String {
        ws.ai.model(for: task)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("\(task.title) Model")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ProviderProfile.find(ws.ai.providerID).label)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                TextField("Search or enter custom model ID…", text: $searchOrCustomModel)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .onSubmit { applySearchOrCustomTyped() }
                if !searchOrCustomModel.isEmpty {
                    Button {
                        searchOrCustomModel = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear filter")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
            )

            ModelListPickerSection(
                providerID: ws.ai.providerID,
                selectedModelID: activeModelID,
                filterText: searchOrCustomModel,
                listHeight: ModelListPickerSection.defaultVisibleListHeight,
                onSelectModel: { chosen in
                    ws.selectModel(chosen, for: task)
                    onDismiss()
                },
                onUseForAll: { chosen in
                    ws.useModelForAllFunctions(chosen)
                    onDismiss()
                },
                onUseCustomModel: { customID in
                    ws.selectModel(customID, for: task)
                    searchOrCustomModel = ""
                    onDismiss()
                }
            )

            if includeMaxTokens {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Max output tokens")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField(
                            "Max",
                            value: Binding(
                                get: { ws.ai.maxTokens },
                                set: { ws.setMaxTokens($0) }
                            ),
                            format: .number
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .frame(width: 72)
                    }

                    HStack(spacing: 4) {
                        ForEach([800, 1_200, 2_048, 4_096, 0], id: \.self) { preset in
                            let isCurrent = ws.ai.maxTokens == preset
                            Button(preset == 0 ? "Auto" : "\(preset)") {
                                ws.setMaxTokens(preset)
                            }
                            .font(.caption2.monospacedDigit())
                            .buttonStyle(.bordered)
                            .tint(isCurrent ? .accentColor : nil)
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 300)
    }

    private func applySearchOrCustomTyped() {
        let trimmed = searchOrCustomModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let presets = ModelCatalog.presetModels(for: ws.ai.providerID)
        if let exact = presets.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            ws.selectModel(exact, for: task)
        } else {
            ws.selectModel(trimmed, for: task)
        }
        searchOrCustomModel = ""
        onDismiss()
    }
}

/// Shared 5-row-capped scrollable model list with Favourites → Recent → All Models (§1.4 / R8).
/// Freezes section membership while mounted so starring/unstarring never shifts rows under the pointer until reopened.
struct ModelListPickerSection: View {
    @EnvironmentObject var ws: WorkspaceStore
    let providerID: String
    let selectedModelID: String
    var filterText: String = ""
    var listHeight: CGFloat = ModelListPickerSection.defaultVisibleListHeight
    let onSelectModel: (String) -> Void
    let onUseForAll: (String) -> Void
    var onUseCustomModel: ((String) -> Void)? = nil

    /// Explicit height for ~5 visible model rows (`5 * 30 = 150` pt + one compact header) so ScrollView never collapses in popovers or grouped Forms.
    static let rowHeight: CGFloat = 30
    static let defaultVisibleListHeight: CGFloat = 172

    @State private var frozenProviderID: String = ""
    @State private var frozenFavorites: [String] = []
    @State private var frozenRecents: [String] = []
    @State private var frozenAllModels: [String] = []

    private var availableSet: Set<String> {
        _ = ws.remoteCatalogVersion
        return Set(ModelCatalog.presetModels(for: providerID))
    }

    private var trimmedFilter: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matchesFilter(_ modelID: String) -> Bool {
        trimmedFilter.isEmpty || modelID.localizedCaseInsensitiveContains(trimmedFilter)
    }

    var body: some View {
        let _ = ws.remoteCatalogVersion
        let favStore = ws.modelFavorites
        let hasAnyFavorites = !frozenFavorites.isEmpty || !favStore.favorites(for: providerID).isEmpty
        let visibleFavorites = frozenFavorites.filter(matchesFilter)
        let visibleRecents = frozenRecents.filter(matchesFilter)
        let visibleAll = frozenAllModels.filter(matchesFilter)
        let showCustomRow = !trimmedFilter.isEmpty
            && !availableSet.contains(where: { $0.caseInsensitiveCompare(trimmedFilter) == .orderedSame })
            && onUseCustomModel != nil

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if showCustomRow, let onUseCustomModel {
                    Button {
                        onUseCustomModel(trimmedFilter)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                            Text("Use custom model \"\(trimmedFilter)\"")
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.accentColor.opacity(0.08))
                    )
                }

                if hasAnyFavorites && !visibleFavorites.isEmpty {
                    sectionHeader("Favourites")
                    ForEach(visibleFavorites, id: \.self) { modelID in
                        let available = availableSet.contains(modelID)
                        ModelPickerRow(
                            providerID: providerID,
                            modelID: modelID,
                            isSelected: selectedModelID == modelID,
                            isAvailable: available,
                            favoritesStore: favStore,
                            onSelect: {
                                guard available else { return }
                                onSelectModel(modelID)
                            },
                            onUseForAll: {
                                guard available else { return }
                                onUseForAll(modelID)
                            }
                        )
                    }
                }

                if !visibleRecents.isEmpty {
                    sectionHeader("Recent")
                        .padding(.top, hasAnyFavorites && !visibleFavorites.isEmpty ? 4 : 0)
                    ForEach(visibleRecents, id: \.self) { modelID in
                        ModelPickerRow(
                            providerID: providerID,
                            modelID: modelID,
                            isSelected: selectedModelID == modelID,
                            isAvailable: true,
                            favoritesStore: favStore,
                            onSelect: { onSelectModel(modelID) },
                            onUseForAll: { onUseForAll(modelID) }
                        )
                    }
                }

                if !visibleAll.isEmpty {
                    sectionHeader(
                        "All models",
                        trailingHint: hasAnyFavorites ? nil : "Click ★ to pin"
                    )
                    .padding(.top, (hasAnyFavorites && !visibleFavorites.isEmpty) || !visibleRecents.isEmpty ? 4 : 0)
                    ForEach(visibleAll, id: \.self) { modelID in
                        ModelPickerRow(
                            providerID: providerID,
                            modelID: modelID,
                            isSelected: selectedModelID == modelID,
                            isAvailable: true,
                            favoritesStore: favStore,
                            onSelect: { onSelectModel(modelID) },
                            onUseForAll: { onUseForAll(modelID) }
                        )
                    }
                }

                if !showCustomRow && visibleFavorites.isEmpty && visibleRecents.isEmpty && visibleAll.isEmpty {
                    Text("No matching models")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 10)
                }
            }
            .padding(4)
        }
        .scrollIndicators(.visible)
        .frame(height: listHeight)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        )
        .onAppear {
            captureFrozenSnapshot()
        }
        .onChange(of: providerID) { _, _ in
            captureFrozenSnapshot()
        }
        .onChange(of: ws.remoteCatalogVersion) { _, _ in
            refreshCatalogPreservingFavoriteRows()
        }
    }

    private func sectionHeader(_ title: String, trailingHint: String? = nil) -> some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.tertiary)
            Spacer()
            if let trailingHint {
                Text(trailingHint)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
    }

    private func captureFrozenSnapshot() {
        let favs = ws.modelFavorites.favoriteModelIDs(for: providerID)
        let all = ModelCatalog.presetModels(for: providerID)
        let allSet = Set(all)
        let recents = ws.modelFavorites.recentModelIDs(for: providerID)
            .filter { allSet.contains($0) || $0 == selectedModelID }

        frozenProviderID = providerID
        frozenFavorites = favs
        frozenRecents = recents
        frozenAllModels = all
    }

    private func refreshCatalogPreservingFavoriteRows() {
        frozenAllModels = ModelCatalog.presetModels(for: providerID)
    }
}

private struct ModelPickerRow: View {
    let providerID: String
    let modelID: String
    let isSelected: Bool
    let isAvailable: Bool
    @ObservedObject var favoritesStore: ModelFavorites
    let onSelect: () -> Void
    let onUseForAll: () -> Void

    @State private var isRowHovered = false
    @State private var isStarHovered = false
    @State private var starScale: CGFloat = 1.0

    private var isStarred: Bool {
        favoritesStore.isFavorite(providerID: providerID, modelID: modelID)
    }

    private var canToggleStar: Bool {
        favoritesStore.canAddFavorite(providerID: providerID, modelID: modelID)
    }

    private var windowLabel: String {
        let spec = ModelCatalog.windowSpec(for: modelID)
        return spec.formattedWindow
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                onSelect()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                        .opacity(isSelected ? 1 : 0)
                        .frame(width: 12)

                    Text(modelID)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(isAvailable ? .primary : .secondary)

                    Spacer(minLength: 4)

                    if !isAvailable {
                        Text("Unavailable")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    } else {
                        Text(windowLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isAvailable)
            .opacity(isAvailable ? 1.0 : 0.6)

            // Separate trailing star button (>= 24x24 hit target, never closes popover or switches model)
            Button {
                toggleStar()
            } label: {
                Image(systemName: isStarred ? "star.fill" : "star")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isStarred ? Color.yellow : Color.primary)
                    .opacity(isStarred ? 1.0 : (isStarHovered || isRowHovered ? 1.0 : 0.30))
                    .scaleEffect(starScale)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canToggleStar)
            .onHover { isStarHovered = $0 }
            .help(
                !canToggleStar
                ? ModelFavorites.fullTooltip
                : (isStarred ? "Remove from Favourites" : "Add to Favourites")
            )
            .accessibilityLabel(isStarred ? "Unfavourite \(modelID)" : "Favourite \(modelID)")
            .accessibilityAddTraits(isStarred ? [.isButton, .isSelected] : [.isButton])
        }
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .frame(height: ModelListPickerSection.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isRowHovered ? Color.accentColor.opacity(0.10) : Color.clear)
        )
        .onHover { isRowHovered = $0 }
        .contextMenu {
            if isAvailable {
                Button("Use for all functions") {
                    onUseForAll()
                }
                Divider()
            }
            Button(isStarred ? "Remove Favourite" : "Add to Favourites") {
                toggleStar()
            }
            .disabled(!canToggleStar)

            Button("Copy model ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(modelID, forType: .string)
            }
        }
    }

    private func toggleStar() {
        guard canToggleStar else { return }
        withAnimation(.easeOut(duration: 0.08)) {
            starScale = 0.9
        }
        _ = favoritesStore.toggleFavorite(providerID: providerID, modelID: modelID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.6)) {
                starScale = 1.0
            }
        }
    }
}

// MARK: - Compact Hollow Token Ring Gauge (§4 / R4)

struct TokenRingGauge: View {
    let estimate: ContextWindowEstimate

    @State private var isHovered = false

    static func usageFraction(for estimate: ContextWindowEstimate) -> Double {
        let denom = Double(max(1, estimate.spec.contextWindow))
        let used = Double(max(0, estimate.estimatedPromptTokens + estimate.reservedOutputTokens))
        return min(1.0, max(0.0, used / denom))
    }

    enum Severity: Equatable {
        case normal
        case warning
        case critical
    }

    static func severity(for fraction: Double) -> Severity {
        if fraction >= 0.85 { return .critical }
        if fraction >= 0.60 { return .warning }
        return .normal
    }

    private var fraction: Double {
        Self.usageFraction(for: estimate)
    }

    private var ringColor: Color {
        switch Self.severity(for: fraction) {
        case .normal: return .secondary
        case .warning: return .orange
        case .critical: return .red
        }
    }

    private var showPercentageLabel: Bool {
        isHovered || fraction >= 0.85
    }

    private var percentageText: String {
        let pct = Int(round(fraction * 100))
        return "\(pct)%\(estimate.spec.isAssumed ? "*" : "")"
    }

    private var tooltipText: String {
        let maxPart = estimate.reservedOutputTokens > 0
            ? " · max_tokens \(estimate.reservedOutputTokens.formatted())"
            : " · max_tokens auto"
        let assumedNote = estimate.spec.isAssumed ? " (* assumed 16K window)" : ""
        return "~\(estimate.estimatedPromptTokens.formatted()) / \(estimate.spec.formattedWindow) tokens\(maxPart)\(assumedNote)"
    }

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: max(0.03, fraction))
                    .stroke(
                        ringColor,
                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 15, height: 15)

            if showPercentageLabel {
                Text(percentageText)
                    .font(.caption2.monospacedDigit().weight(fraction >= 0.85 ? .semibold : .regular))
                    .foregroundStyle(ringColor)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .help(tooltipText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context window usage \(percentageText)")
        .accessibilityValue(tooltipText)
    }
}

// MARK: - Wrapping Result-Action Row Layout (§5 / R2)

struct WrappingActionRow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = computeRows(maxWidth: proposal.width ?? .infinity, subviews: subviews)
        guard !rows.isEmpty else { return .zero }

        var totalHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        for (idx, row) in rows.enumerated() {
            if idx > 0 { totalHeight += lineSpacing }
            totalHeight += row.height
            maxRowWidth = max(maxRowWidth, row.width)
        }
        let finalWidth = proposal.width.map { $0.isFinite ? max(maxRowWidth, min($0, maxRowWidth)) : maxRowWidth } ?? maxRowWidth
        return CGSize(width: finalWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for item in row.items {
                let yOffset = (row.height - item.size.height) / 2
                item.subview.place(
                    at: CGPoint(x: x, y: y + yOffset),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct PlacedItem {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct Row {
        var items: [PlacedItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        let limit = maxWidth.isFinite && maxWidth > 1 ? maxWidth : .infinity

        for subview in subviews {
            let natural = subview.sizeThatFits(.unspecified)
            let itemWidth = natural.width
            let nextWidth = current.items.isEmpty ? itemWidth : (current.width + spacing + itemWidth)

            if !current.items.isEmpty && nextWidth > limit {
                rows.append(current)
                current = Row(
                    items: [PlacedItem(subview: subview, size: natural)],
                    width: itemWidth,
                    height: natural.height
                )
            } else {
                current.items.append(PlacedItem(subview: subview, size: natural))
                current.width = nextWidth
                current.height = max(current.height, natural.height)
            }
        }
        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

struct LayoutIdentifierView: NSViewRepresentable {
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
