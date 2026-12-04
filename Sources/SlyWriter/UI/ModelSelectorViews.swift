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

    private var activeProviderID: String {
        ws.ai.providerID(for: task)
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
        .help(L10n.format("modelSelector.buttonHelp", task.title, activeModelID, ProviderProfile.find(activeProviderID).label))
        .accessibilityLabel(L10n.format("modelSelector.buttonHelp", task.title, activeModelID, ProviderProfile.find(activeProviderID).label))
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

    private var activeTaskProviderID: String {
        ws.ai.providerID(for: task)
    }

    private var visibleProviders: [ProviderProfile] {
        ProviderProfile.visibleCatalog(
            currentProviderID: activeTaskProviderID,
            privateProvidersEnabled: ws.privateProvidersEnabled
        )
    }

    /// Only providers with a valid saved API key (plus Ollama if currently selected for this task or globally).
    private var configuredProviderIDs: [String] {
        visibleProviders
            .filter { profile in
                if profile.id == APIConfig.ollamaProviderID {
                    return activeTaskProviderID == APIConfig.ollamaProviderID || ws.ai.providerID == APIConfig.ollamaProviderID
                }
                return ws.hasToken(for: profile.id)
            }
            .map(\.id)
    }

    var body: some View {
        let activeProviderIDs = configuredProviderIDs
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(L10n.format("modelSelector.headerTitle", task.title))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ProviderProfile.find(activeTaskProviderID).label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
            }

            if activeProviderIDs.isEmpty {
                Text(L10n.string("modelSelector.noKeys"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 12)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField(L10n.string("modelSelector.searchPlaceholder"), text: $searchOrCustomModel)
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
                        .help(L10n.string("modelSelector.clearFilter"))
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
                    providerIDs: activeProviderIDs,
                    selectedProviderID: activeTaskProviderID,
                    selectedModelID: activeModelID,
                    filterText: searchOrCustomModel,
                    listHeight: 220,
                    includeUnavailableFavorites: false,
                    onSelectModel: { chosen, chosenProvider in
                        ws.selectModel(chosen, providerID: chosenProvider, for: task)
                        onDismiss()
                    },
                    onUseForAll: { chosen, chosenProvider in
                        ws.useModelForAllFunctions(chosen, providerID: chosenProvider)
                        onDismiss()
                    },
                    onUseCustomModel: { customID, chosenProvider in
                        ws.selectModel(customID, providerID: chosenProvider, for: task)
                        searchOrCustomModel = ""
                        onDismiss()
                    }
                )
            }

            if includeMaxTokens {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(L10n.string("modelSelector.maxOutputTokens"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField(
                            L10n.string("modelSelector.maxPlaceholder"),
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
                            Button(preset == 0 ? L10n.string("modelSelector.auto") : "\(preset)") {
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
        .frame(width: 316)
    }

    private func applySearchOrCustomTyped() {
        let trimmed = searchOrCustomModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let activeIDs = configuredProviderIDs
        for pid in activeIDs {
            let presets = ModelCatalog.presetModels(for: pid)
            if let exact = presets.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                ws.selectModel(exact, providerID: pid, for: task)
                searchOrCustomModel = ""
                onDismiss()
                return
            }
        }
        guard let fallbackProvider = activeIDs.contains(activeTaskProviderID) ? activeTaskProviderID : activeIDs.first else {
            return
        }
        ws.selectModel(trimmed, providerID: fallbackProvider, for: task)
        searchOrCustomModel = ""
        onDismiss()
    }
}

/// Shared scrollable model list with Favourites → Recent → Provider/All Models (§1.4 / R8).
/// Supports both single-provider mode (Settings) and unified multi-provider mode (chapter popovers).
/// Freezes section membership while mounted so starring/unstarring never shifts rows under the pointer until reopened.
struct ModelListPickerSection: View {
    @EnvironmentObject var ws: WorkspaceStore
    let providerIDs: [String]
    let selectedProviderID: String
    let selectedModelID: String
    var filterText: String = ""
    var listHeight: CGFloat = ModelListPickerSection.defaultVisibleListHeight
    var includeUnavailableFavorites: Bool = true
    let onSelectModel: (_ modelID: String, _ providerID: String) -> Void
    let onUseForAll: (_ modelID: String, _ providerID: String) -> Void
    var onUseCustomModel: ((_ modelID: String, _ providerID: String) -> Void)? = nil

    /// Explicit height for ~5 visible model rows (`5 * 30 = 150` pt + one compact header) so ScrollView never collapses in popovers or grouped Forms.
    static let rowHeight: CGFloat = 30
    static let defaultVisibleListHeight: CGFloat = 172

    private struct FrozenProviderSection: Identifiable {
        let providerID: String
        let models: [String]
        var id: String { providerID }
    }

    @State private var frozenFavorites: [ModelRef] = []
    @State private var frozenRecents: [ModelRef] = []
    @State private var frozenProviderSections: [FrozenProviderSection] = []

    private var isMultiProvider: Bool {
        providerIDs.count > 1
    }

    private var orderedProviderIDs: [String] {
        guard isMultiProvider else { return providerIDs }
        let normSelected = AISettings.normalizeProviderID(selectedProviderID)
        return providerIDs.sorted { lhs, rhs in
            let lNorm = AISettings.normalizeProviderID(lhs)
            let rNorm = AISettings.normalizeProviderID(rhs)
            if (lNorm == normSelected) != (rNorm == normSelected) {
                return lNorm == normSelected
            }
            let lHasKey = ws.hasToken(for: lNorm)
            let rHasKey = ws.hasToken(for: rNorm)
            if lHasKey != rHasKey {
                return lHasKey
            }
            return false
        }
    }

    private func availableSet(for pid: String) -> Set<String> {
        _ = ws.remoteCatalogVersion
        return Set(ModelCatalog.presetModels(for: pid))
    }

    private var trimmedFilter: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matchesFilter(modelID: String, providerID: String) -> Bool {
        guard !trimmedFilter.isEmpty else { return true }
        if modelID.localizedCaseInsensitiveContains(trimmedFilter) {
            return true
        }
        return isMultiProvider && ProviderProfile.find(providerID).label.localizedCaseInsensitiveContains(trimmedFilter)
    }

    var body: some View {
        let _ = ws.remoteCatalogVersion
        let favStore = ws.modelFavorites
        let normSelectedProvider = AISettings.normalizeProviderID(selectedProviderID)
        let hasAnyFavorites = !frozenFavorites.isEmpty || providerIDs.contains { !favStore.favorites(for: $0).isEmpty }
        let visibleFavorites = frozenFavorites.filter { matchesFilter(modelID: $0.modelID, providerID: $0.providerID) }
        let visibleRecents = frozenRecents.filter { matchesFilter(modelID: $0.modelID, providerID: $0.providerID) }
        let visibleSections: [(providerID: String, models: [String])] = frozenProviderSections.compactMap { section in
            let filtered = section.models.filter { matchesFilter(modelID: $0, providerID: section.providerID) }
            return filtered.isEmpty ? nil : (section.providerID, filtered)
        }
        let hasExactPresetMatch = !trimmedFilter.isEmpty && providerIDs.contains { pid in
            availableSet(for: pid).contains(where: { $0.caseInsensitiveCompare(trimmedFilter) == .orderedSame })
        }
        let showCustomRow = !trimmedFilter.isEmpty && !hasExactPresetMatch && onUseCustomModel != nil

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if showCustomRow, let onUseCustomModel {
                    Button {
                        onUseCustomModel(trimmedFilter, normSelectedProvider)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                            Text(L10n.format("modelSelector.useCustomModel", trimmedFilter))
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
                    sectionHeader(L10n.string("modelSelector.section.favourites"))
                    ForEach(visibleFavorites, id: \.self) { ref in
                        let available = availableSet(for: ref.providerID).contains(ref.modelID)
                        ModelPickerRow(
                            providerID: ref.providerID,
                            modelID: ref.modelID,
                            showProviderBadge: isMultiProvider,
                            isSelected: normSelectedProvider == ref.providerID && selectedModelID == ref.modelID,
                            isAvailable: available,
                            favoritesStore: favStore,
                            onSelect: {
                                guard available else { return }
                                onSelectModel(ref.modelID, ref.providerID)
                            },
                            onUseForAll: {
                                guard available else { return }
                                onUseForAll(ref.modelID, ref.providerID)
                            }
                        )
                    }
                }

                if !visibleRecents.isEmpty {
                    sectionHeader(L10n.string("modelSelector.section.recent"))
                        .padding(.top, hasAnyFavorites && !visibleFavorites.isEmpty ? 4 : 0)
                    ForEach(visibleRecents, id: \.self) { ref in
                        ModelPickerRow(
                            providerID: ref.providerID,
                            modelID: ref.modelID,
                            showProviderBadge: isMultiProvider,
                            isSelected: normSelectedProvider == ref.providerID && selectedModelID == ref.modelID,
                            isAvailable: true,
                            favoritesStore: favStore,
                            onSelect: { onSelectModel(ref.modelID, ref.providerID) },
                            onUseForAll: { onUseForAll(ref.modelID, ref.providerID) }
                        )
                    }
                }

                ForEach(Array(visibleSections.enumerated()), id: \.element.providerID) { idx, section in
                    let hasKey = ws.hasToken(for: section.providerID)
                    let headerTitle = isMultiProvider
                        ? ProviderProfile.find(section.providerID).label
                        : L10n.string("modelSelector.section.allModels")
                    let trailingHint: String? = {
                        if isMultiProvider && !hasKey {
                            return L10n.string("modelSelector.noKey")
                        }
                        if idx == 0 && !hasAnyFavorites {
                            return L10n.string("modelSelector.clickStarToPin")
                        }
                        return nil
                    }()
                    sectionHeader(headerTitle, trailingHint: trailingHint)
                        .padding(.top, (idx > 0 || (hasAnyFavorites && !visibleFavorites.isEmpty) || !visibleRecents.isEmpty) ? 4 : 0)

                    ForEach(section.models, id: \.self) { modelID in
                        ModelPickerRow(
                            providerID: section.providerID,
                            modelID: modelID,
                            showProviderBadge: false,
                            isSelected: normSelectedProvider == section.providerID && selectedModelID == modelID,
                            isAvailable: true,
                            favoritesStore: favStore,
                            onSelect: { onSelectModel(modelID, section.providerID) },
                            onUseForAll: { onUseForAll(modelID, section.providerID) }
                        )
                    }
                }

                if !showCustomRow && visibleFavorites.isEmpty && visibleRecents.isEmpty && visibleSections.isEmpty {
                    Text(L10n.string("modelSelector.noMatches"))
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
        .onChange(of: providerIDs) { _, _ in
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
        let ordered = orderedProviderIDs
        var favs: [ModelRef] = []
        var recents: [ModelRef] = []
        var sections: [FrozenProviderSection] = []

        for pid in ordered {
            let normPID = AISettings.normalizeProviderID(pid)
            let all = ModelCatalog.presetModels(for: normPID)
            let allSet = Set(all)
            let pFavs = ws.modelFavorites.favoriteModelIDs(for: normPID)
                .filter { includeUnavailableFavorites || allSet.contains($0) }
                .map { ModelRef(providerID: normPID, modelID: $0) }
            favs.append(contentsOf: pFavs)

            let pRecents = ws.modelFavorites.recentModelIDs(for: normPID)
                .filter { allSet.contains($0) || (normPID == AISettings.normalizeProviderID(selectedProviderID) && $0 == selectedModelID) }
                .map { ModelRef(providerID: normPID, modelID: $0) }
            recents.append(contentsOf: pRecents)
            sections.append(FrozenProviderSection(providerID: normPID, models: all))
        }

        frozenFavorites = favs
        frozenRecents = recents
        frozenProviderSections = sections
    }

    private func refreshCatalogPreservingFavoriteRows() {
        frozenProviderSections = frozenProviderSections.map { section in
            FrozenProviderSection(providerID: section.providerID, models: ModelCatalog.presetModels(for: section.providerID))
        }
    }
}

private struct ModelPickerRow: View {
    let providerID: String
    let modelID: String
    var showProviderBadge: Bool = false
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

                    if showProviderBadge {
                        Text(ProviderProfile.find(providerID).label)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.12)))
                    }

                    Spacer(minLength: 4)

                    if !isAvailable {
                        Text(L10n.string("modelSelector.unavailable"))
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
                Button(L10n.string("modelSelector.useForAll")) {
                    onUseForAll()
                }
                Divider()
            }
            Button(isStarred ? L10n.string("modelSelector.removeFavourite") : L10n.string("modelSelector.addFavourite")) {
                toggleStar()
            }
            .disabled(!canToggleStar)

            Button(L10n.string("modelSelector.copyModelID")) {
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
        .accessibilityLabel(L10n.format("modelSelector.contextUsageAccessibility", percentageText))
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
