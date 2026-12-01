import Foundation

struct ModelRef: Codable, Equatable, Hashable, Identifiable {
    let providerID: String
    let modelID: String

    var id: String { "\(providerID)::\(modelID)" }
}

/// Dedicated UI store for starred and recently used models per provider (§1.4 / R8).
/// Stored in `UserDefaults` (`slywriter.modelFavorites.v1`), separate from `AISettings`.
@MainActor
final class ModelFavorites: ObservableObject {
    static let storageKey = "slywriter.modelFavorites.v1"
    static let maxFavoritesPerProvider = 10
    static let maxRecentsPerProvider = 5
    static let fullTooltip = "Favourites are full (10)"

    enum ToggleOutcome: Equatable {
        case added
        case removed
        case refusedFull
    }

    private struct PersistedPayload: Codable {
        var favorites: [ModelRef] = []
        var recents: [ModelRef] = []
    }

    @Published private(set) var allFavorites: [ModelRef] = []
    @Published private(set) var allRecents: [ModelRef] = []

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func favorites(for providerID: String) -> [ModelRef] {
        let norm = AISettings.normalizeProviderID(providerID)
        return allFavorites.filter { $0.providerID == norm }
    }

    func favoriteModelIDs(for providerID: String) -> [String] {
        favorites(for: providerID).map(\.modelID)
    }

    /// Recent models for `providerID` (up to 5), excluding any currently favourited models.
    func recentModelIDs(for providerID: String) -> [String] {
        let norm = AISettings.normalizeProviderID(providerID)
        let favSet = Set(favoriteModelIDs(for: norm))
        return Array(
            allRecents
                .filter { $0.providerID == norm && !favSet.contains($0.modelID) }
                .map(\.modelID)
                .prefix(Self.maxRecentsPerProvider)
        )
    }

    func isFavorite(providerID: String, modelID: String) -> Bool {
        let ref = normalizedRef(providerID: providerID, modelID: modelID)
        return allFavorites.contains(ref)
    }

    func isAtCap(for providerID: String) -> Bool {
        favorites(for: providerID).count >= Self.maxFavoritesPerProvider
    }

    func canAddFavorite(providerID: String, modelID: String) -> Bool {
        if isFavorite(providerID: providerID, modelID: modelID) {
            return true
        }
        return !isAtCap(for: providerID)
    }

    @discardableResult
    func toggleFavorite(providerID: String, modelID: String) -> ToggleOutcome {
        let ref = normalizedRef(providerID: providerID, modelID: modelID)
        guard !ref.modelID.isEmpty else { return .removed }

        if let idx = allFavorites.firstIndex(of: ref) {
            allFavorites.remove(at: idx)
            persist()
            return .removed
        }

        guard !isAtCap(for: ref.providerID) else {
            return .refusedFull
        }

        // Most recently starred goes first (§1.4).
        allFavorites.insert(ref, at: 0)
        persist()
        return .added
    }

    func recordRecent(providerID: String, modelID: String) {
        let ref = normalizedRef(providerID: providerID, modelID: modelID)
        guard !ref.modelID.isEmpty else { return }
        allRecents.removeAll { $0 == ref }
        allRecents.insert(ref, at: 0)

        // Cap recents per provider so storage stays bounded.
        var counts: [String: Int] = [:]
        allRecents = allRecents.filter { item in
            let next = (counts[item.providerID] ?? 0) + 1
            counts[item.providerID] = next
            return next <= (Self.maxRecentsPerProvider + Self.maxFavoritesPerProvider)
        }
        persist()
    }

    private func normalizedRef(providerID: String, modelID: String) -> ModelRef {
        ModelRef(
            providerID: AISettings.normalizeProviderID(providerID),
            modelID: modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode(PersistedPayload.self, from: data)
        else { return }
        allFavorites = decoded.favorites
        allRecents = decoded.recents
    }

    private func persist() {
        let payload = PersistedPayload(favorites: allFavorites, recents: allRecents)
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
