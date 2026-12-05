import AppKit
import Combine
import Foundation

enum ActiveDocument: Equatable {
    case chapter(Chapter)
    case auxiliary(ProjectFileItem)

    var url: URL {
        switch self {
        case .chapter(let ch): return ch.url
        case .auxiliary(let item): return item.url
        }
    }

    var isChapter: Bool {
        if case .chapter = self { return true }
        return false
    }
}

enum SaveStatus: Equatable {
    case idle
    case unsaved
    case saving
    case saved(Date)
    case failed(String)

    var label: String {
        switch self {
        case .idle: return "Ready"
        case .unsaved: return "Unsaved changes"
        case .saving: return "Saving…"
        case .saved: return "Saved"
        case .failed(let msg): return "Save failed: \(msg)"
        }
    }
}

enum FileOperationError: LocalizedError {
    case invalidName(String)
    case alreadyExists(String)
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidName(let msg): return msg
        case .alreadyExists(let name): return "A file or folder named \"\(name)\" already exists."
        case .operationFailed(let msg): return msg
        }
    }
}

enum LibraryImportMode: String, CaseIterable, Identifiable {
    case copy
    case move

    var id: String { rawValue }
    var label: String {
        switch self {
        case .copy: return "Copy into Library"
        case .move: return "Move into Library"
        }
    }
}

struct GlobalAlert: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let message: String
}

struct ContextWindowEstimate: Equatable {
    let estimatedPromptTokens: Int
    let reservedOutputTokens: Int
    let spec: ModelWindowSpec

    var exceedsPromptWindow: Bool {
        estimatedPromptTokens > spec.contextWindow
    }

    var exceedsTotalBudget: Bool {
        estimatedPromptTokens + reservedOutputTokens > spec.contextWindow
    }

    var isOverWindow: Bool {
        exceedsPromptWindow || exceedsTotalBudget
    }

    /// Compact `~N / WINDOW tokens` display (§2.4).
    var badgeText: String {
        "~\(estimatedPromptTokens.formatted()) / \(spec.formattedWindow) tokens"
    }

    var warningDetail: String {
        let assumedNote = spec.isAssumed
            ? " (assumed 16K conservative window for custom model \"\(spec.id)\")"
            : " (model \"\(spec.id)\" window: \(spec.contextWindow.formatted()) tokens)"
        let maxOutPart = reservedOutputTokens > 0
            ? " plus \(reservedOutputTokens.formatted()) max_tokens"
            : ""
        return "Prompt is ~\(estimatedPromptTokens.formatted()) tokens\(maxOutPart)\(assumedNote).\n\nMemory and worldbook are never truncated automatically. Lower the Chat excerpt slider, trim Steering, or reduce Max Output Tokens — or click Send Anyway."
    }
}

struct PendingOverWindowRequest: Identifiable, Equatable {
    let id = UUID()
    enum Action: Equatable {
        case draft(CoworkerAction)
        case chat(String)
    }
    let action: Action
    let estimate: ContextWindowEstimate
}

enum CowriterRegion: String, Hashable {
    case input
    case output
}

struct PendingSwitchRequest: Identifiable, Equatable {
    let id = UUID()
    enum Target: Equatable {
        case chapter(Chapter)
        case auxiliary(ProjectFileItem)
        case openProject(URL)
        case closeProject
        case closeWindow
    }
    let target: Target
    let errorMessage: String
}

enum MemoryViewMode: String, CaseIterable, Identifiable {
    case table
    case markdown
    var id: String { rawValue }
    var label: String {
        switch self {
        case .table: return L10n.string("memory.mode.table")
        case .markdown: return L10n.string("memory.mode.markdown")
        }
    }
}

@MainActor
final class WorkspaceStore: ObservableObject {
    @Published var project: NovelProject?
    @Published var libraryRoot: URL = NovelLibrary.loadRoot() {
        didSet {
            NovelLibrary.saveRoot(libraryRoot)
            refreshLibrary()
        }
    }
    @Published var novels: [NovelSummary] = []
    @Published var libraryError: String?

    @Published var chapters: [Chapter] = []
    @Published var chapterListError: String?
    @Published var chapterMetrics: [URL: TextMetrics] = [:]
    @Published var areaFiles: [ProjectArea: [ProjectFileItem]] = [:]

    @Published var activeDocument: ActiveDocument?
    @Published var currentChapter: Chapter?
    @Published var chapterBody = ""
    @Published var currentAuxiliary: ProjectFileItem?
    @Published var auxiliaryBody = ""

    @Published var saveStatus: SaveStatus = .idle
    @Published var pendingSwitch: PendingSwitchRequest?
    @Published var pendingOverWindow: PendingOverWindowRequest?
    @Published var restoredChatDraft: String?
    @Published var remoteCatalogVersion = 0
    @Published var globalAlert: GlobalAlert?

    @Published var memoryBody = ""
    @Published var memoryViewMode: MemoryViewMode = .table
    @Published var memoryTableFallbackNotice: String?
    @Published var memoryProposal: MemoryProposal?
    @Published var memoryBusy = false
    @Published var memoryError: String?

    @Published var ai = AISettings.load()
    @Published var modelFavorites = ModelFavorites()
    @Published private(set) var apiTokens: [String: String] = [:]
    @Published private(set) var secretsStorageError: String?
    @Published var dismissedHints: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "slywriter.dismissedHints") ?? [])
    let secretsStore: TokenStoring
    let privateProvidersEnabled: Bool
    @Published var steering = Steering()
    @Published var coworkerTab: CoworkerAction = .continueProse
    @Published private(set) var cowriterTabRegions: [CoworkerAction: CowriterRegion] = [:]
    @Published var continueSession = DraftSession()
    @Published var suggestSession = DraftSession()
    @Published var chatSessions: [ChatSessionRecord] = []
    @Published var activeChatSession: ChatSessionRecord?
    @Published var chatContextLimit: Int = ChatStore.defaultContextChars {
        didSet {
            guard !isLoadingProjectSettings, let root else { return }
            ChatStore.saveContextLimit(chatContextLimit, for: root)
        }
    }

    @Published var busy = false
    @Published var isChatBusy = false
    @Published var aiError: String?
    @Published var chatError: String?
    @Published var actionFeedback: String?

    @Published var cursorOffset: Int = 0
    @Published var selectionSnapshot: SelectionContextSnapshot?
    @Published var pendingTextCursorUpdate: Int?
    @Published var undoableEditSerial = 0

    @Published var auxiliaryCursorOffset: Int = 0
    @Published var auxiliarySelectionSnapshot: SelectionContextSnapshot?
    @Published var pendingAuxiliaryCursorUpdate: Int?
    @Published var auxiliaryUndoableEditSerial = 0

    @Published var openFolderSignal = 0
    @Published var showPromptPreview = false
    @Published var showImportSheet = false
    @Published var showRenameOpenNovelSheet = false

    private var bag = Set<AnyCancellable>()
    var client = CompletionClient()
    var recycleOverride: ((URL) async throws -> Void)?
    private var activeAITask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var lastFailedChatInput: String?
    private var isLoadingDocument = false
    private var isLoadingProjectSettings = false
    private var didFetchRemoteModelsThisLaunch = false
    private var chapterDirty = false
    private var auxiliaryDirty = false

    init(
        secretsStore: TokenStoring = SecretsStore.shared,
        privateProvidersEnabled: Bool? = nil
    ) {
        self.secretsStore = secretsStore
        self.privateProvidersEnabled = privateProvidersEnabled ?? FeatureFlags.resolvePrivateProvidersEnabled(
            fileFlag: secretsStore.privateProvidersVisible
        )
        $chapterBody
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, !self.isLoadingDocument, self.currentChapter != nil else { return }
                self.chapterDirty = true
                if self.activeDocument?.isChapter == true {
                    self.saveStatus = .unsaved
                }
            }
            .store(in: &bag)

        $chapterBody
            .dropFirst()
            .debounce(for: .milliseconds(700), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.chapterDirty else { return }
                _ = self.saveChapterNow()
            }
            .store(in: &bag)

        $auxiliaryBody
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, !self.isLoadingDocument, self.currentAuxiliary != nil else { return }
                self.auxiliaryDirty = true
                if self.activeDocument?.isChapter == false {
                    self.saveStatus = .unsaved
                }
            }
            .store(in: &bag)

        $auxiliaryBody
            .dropFirst()
            .debounce(for: .milliseconds(700), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.auxiliaryDirty else { return }
                _ = self.saveAuxiliaryNow()
            }
            .store(in: &bag)

        continueSession.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        suggestSession.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        modelFavorites.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)

        loadTokensOnceAtLaunch()
    }

    /// Reads API tokens once at launch into memory from `SecretsStore` so changing models/settings never hits disk or Keychain (§1.3).
    private func loadTokensOnceAtLaunch() {
        var loaded: [String: String] = [:]
        for spec in APIConfig.providers where spec.id != APIConfig.ollamaProviderID {
            if let tok = secretsStore.token(for: spec.id)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !tok.isEmpty {
                loaded[spec.id] = tok
            }
        }
        apiTokens = loaded
        secretsStorageError = secretsStore.lastError
    }

    var root: URL? { project?.root }

    var isCurrentProjectOutsideLibrary: Bool {
        guard let p = project else { return false }
        return !NovelLibrary.isInsideLibrary(p.root, libraryRoot: libraryRoot)
    }

    var activeSession: DraftSession {
        coworkerTab == .suggestOnSelection ? suggestSession : continueSession
    }

    /// Resolves the active Cowriter region (`input` vs `output`) for `tab` (§1.2).
    func activeCowriterRegion(for tab: CoworkerAction? = nil) -> CowriterRegion {
        let targetTab = tab ?? coworkerTab
        let targetSession = targetTab == .suggestOnSelection ? suggestSession : continueSession
        guard !targetSession.attempts.isEmpty else {
            return .input
        }
        return cowriterTabRegions[targetTab] ?? .output
    }

    func setActiveCowriterRegion(_ region: CowriterRegion, for tab: CoworkerAction? = nil) {
        let targetTab = tab ?? coworkerTab
        guard targetTab != .chat else { return }
        let targetSession = targetTab == .suggestOnSelection ? suggestSession : continueSession
        if region == .output && targetSession.attempts.isEmpty {
            cowriterTabRegions[targetTab] = .input
        } else {
            cowriterTabRegions[targetTab] = region
        }
    }

    func resetCowriterRegionsOnPaneOpen() {
        cowriterTabRegions.removeAll()
    }

    var apiToken: String? {
        token(for: ai.providerID)
    }

    func token(for providerID: String) -> String? {
        let norm = AISettings.normalizeProviderID(providerID)
        return apiTokens[norm]
    }

    func hasToken(for providerID: String) -> Bool {
        let norm = AISettings.normalizeProviderID(providerID)
        if norm == APIConfig.ollamaProviderID { return true }
        guard let t = apiTokens[norm] else { return false }
        return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Updates the API token in memory and `secrets.json` ONLY when explicitly edited by the user (§1.3, §1.5).
    /// Keeps the in-memory value and surfaces `secretsStorageError` if writing fails.
    @discardableResult
    func updateAPIToken(_ rawToken: String, for providerID: String? = nil) -> Bool {
        let norm = AISettings.normalizeProviderID(providerID ?? ai.providerID)
        guard norm != APIConfig.ollamaProviderID else { return true }
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            apiTokens.removeValue(forKey: norm)
        } else {
            apiTokens[norm] = trimmed
        }
        let ok = secretsStore.setToken(trimmed, for: norm)
        secretsStorageError = secretsStore.lastError
        return ok
    }

    func selectModel(_ modelID: String, providerID: String? = nil, for task: AITask) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let targetProvider = AISettings.normalizeProviderID(providerID ?? ai.providerID)
        ai.setModel(trimmed, providerID: targetProvider, for: task)
        ai.save()
        modelFavorites.recordRecent(providerID: targetProvider, modelID: trimmed)
    }

    func useModelForAllFunctions(_ modelID: String, providerID: String? = nil) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let targetProvider = AISettings.normalizeProviderID(providerID ?? ai.providerID)
        ai.useModelForAllFunctions(trimmed, providerID: targetProvider)
        ai.save()
        modelFavorites.recordRecent(providerID: targetProvider, modelID: trimmed)
    }

    func setMaxTokens(_ value: Int) {
        ai.maxTokens = max(0, value)
        ai.save()
    }

    var hasAPIKey: Bool {
        hasToken(for: ai.providerID)
    }

    var cursorLineColumn: (line: Int, column: Int) {
        ParagraphContext.lineAndColumn(in: chapterBody, utf16Offset: cursorOffset)
    }

    var auxiliaryCursorLineColumn: (line: Int, column: Int) {
        ParagraphContext.lineAndColumn(in: auxiliaryBody, utf16Offset: auxiliaryCursorOffset)
    }

    var activeTargetArea: ProjectArea? {
        switch activeDocument {
        case .chapter: return .chapters
        case .auxiliary(let item): return item.area
        case .none: return nil
        }
    }

    var activeTargetName: String? {
        switch activeDocument {
        case .chapter(let ch): return ch.title
        case .auxiliary(let item): return item.displayName
        case .none: return nil
        }
    }

    var activeTargetBadgeLabel: String? {
        switch activeDocument {
        case .chapter(let ch): return "Chapter · \(ch.title)"
        case .auxiliary(let item): return "\(item.area.title) · \(item.displayName)"
        case .none: return nil
        }
    }

    var activeBody: String {
        switch activeDocument {
        case .chapter: return chapterBody
        case .auxiliary: return auxiliaryBody
        case .none: return ""
        }
    }

    var activeCursorOffset: Int {
        switch activeDocument {
        case .chapter: return cursorOffset
        case .auxiliary: return auxiliaryCursorOffset
        case .none: return 0
        }
    }

    var activeSelectionSnapshot: SelectionContextSnapshot? {
        switch activeDocument {
        case .chapter: return selectionSnapshot
        case .auxiliary: return auxiliarySelectionSnapshot
        case .none: return nil
        }
    }

    var hasValidSuggestTarget: Bool {
        resolvedSuggestTargetRange() != nil
    }

    func requestOpenFolder() { openFolderSignal += 1 }

    func presentError(_ title: String, _ message: String) {
        globalAlert = GlobalAlert(title: title, message: message)
    }

    func refreshRemoteModelCatalogOnce() async {
        guard !didFetchRemoteModelsThisLaunch else { return }
        didFetchRemoteModelsThisLaunch = true
        await refreshRemoteModelCatalogNow()
    }

    @discardableResult
    func refreshRemoteModelCatalogNow() async -> Int? {
        let dzmmToken = token(for: APIConfig.dzmmProviderID)
        let custom = ai.providerID == APIConfig.dzmmProviderID ? ai.customBaseURL : nil
        do {
            let fetched = try await ModelCatalog.refreshDZMMModels(token: dzmmToken, customBaseURL: custom)
            remoteCatalogVersion += 1
            return fetched.isEmpty ? nil : fetched.count
        } catch {
            remoteCatalogVersion += 1
            return nil
        }
    }

    func evaluateWindow(estimatedPromptTokens: Int, for task: AITask = .continueProse) -> ContextWindowEstimate {
        let spec = ModelCatalog.windowSpec(for: ai.model(for: task))
        return ContextWindowEstimate(
            estimatedPromptTokens: estimatedPromptTokens,
            reservedOutputTokens: ai.maxTokens,
            spec: spec
        )
    }

    func windowEstimate(for action: CoworkerAction, draftChatMessage: String? = nil) -> ContextWindowEstimate? {
        guard let root else { return nil }
        let task = AITask(coworkerAction: action)
        if action == .chat {
            var turns = activeChatSession?.messages ?? []
            if let draft = draftChatMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !draft.isEmpty {
                turns.append(ChatTurn(role: .user, content: draft))
            }
            let bundle = PromptAssembler.chatBundle(.init(
                root: root,
                targetArea: activeTargetArea ?? .chapters,
                targetName: activeTargetName ?? "Chapter",
                chapter: activeBody,
                cursorOffset: activeCursorOffset,
                chapterContextLimit: chatContextLimit,
                steering: steering,
                turns: turns
            ))
            return evaluateWindow(estimatedPromptTokens: bundle.estimatedTokens, for: task)
        }
        guard let bundle = previewBundle(for: action) else { return nil }
        return evaluateWindow(estimatedPromptTokens: bundle.estimatedTokens, for: task)
    }

    func confirmOverWindowSend() {
        guard let pending = pendingOverWindow else { return }
        pendingOverWindow = nil
        switch pending.action {
        case .draft(let action):
            let session = action == .continueProse ? continueSession : suggestSession
            runAI(action: action, session: session, allowOverWindow: true)
        case .chat(let rawText):
            sendChatMessage(rawText, allowOverWindow: true)
        }
    }

    func cancelOverWindowSend() {
        guard let pending = pendingOverWindow else { return }
        pendingOverWindow = nil
        if case .chat(let rawText) = pending.action {
            restoredChatDraft = rawText
        }
    }

    // MARK: - Library, Open, Create, Rename & Import

    /// Read-only open (§1.1): writes nothing into `url`.
    func open(_ url: URL, forceDiscardOnSaveError: Bool = false) async {
        if project != nil && !forceDiscardOnSaveError {
            if !flushAllPendingSaves() {
                if case .failed(let msg) = saveStatus {
                    pendingSwitch = PendingSwitchRequest(target: .openProject(url), errorMessage: msg)
                }
                return
            }
        }
        do {
            let loaded = try NovelProject.load(url)
            applyOpenedProject(loaded, autoOpenFirstChapter: true)
        } catch {
            presentError("Could Not Open Folder", error.localizedDescription)
        }
    }

    func isHintDismissed(_ id: String) -> Bool {
        dismissedHints.contains(id)
    }

    func dismissHint(_ id: String, defaults: UserDefaults = .standard) {
        dismissedHints.insert(id)
        defaults.set(Array(dismissedHints).sorted(), forKey: "slywriter.dismissedHints")
    }

    func restoreDismissedHints(defaults: UserDefaults = .standard) {
        dismissedHints.removeAll()
        defaults.removeObject(forKey: "slywriter.dismissedHints")
    }

    /// Creates a new novel `<libraryRoot>/<sanitized title>/` and opens it (§2.2).
    func createNewNovel(
        title: String,
        seedSample: Bool,
        contentLanguage: ContentLanguage = AppLanguage.defaultContentLanguage()
    ) async {
        if project != nil, !flushAllPendingSaves() { return }
        do {
            let safeName = try NovelLibrary.sanitizeNovelName(title, fallback: seedSample ? "Sample Novel" : "My Novel")
            try NovelLibrary.ensureRootExists(libraryRoot)
            let url = NovelLibrary.uniqueFolder(named: safeName, in: libraryRoot)
            let created = try NovelProject.create(at: url, seedSample: seedSample, contentLanguage: contentLanguage)
            applyOpenedProject(created, autoOpenFirstChapter: true)
            refreshLibrary()
            showFeedback(L10n.format("home.created.feedback", created.title))
        } catch {
            presentError(L10n.string("error.createNovel.title"), error.localizedDescription)
        }
    }

    func createSampleProject(contentLanguage: ContentLanguage = AppLanguage.defaultContentLanguage()) async {
        await createNewNovel(title: L10n.string("home.sampleNovelDefaultTitle"), seedSample: true, contentLanguage: contentLanguage)
    }

    /// Moves a novel folder from the Home screen to the system Trash (§9.4).
    func trashNovel(_ summary: NovelSummary) async {
        let targetURL = summary.url.standardizedFileURL
        if project?.root.standardizedFileURL == targetURL {
            cancelAI()
            guard flushAllPendingSaves() else {
                let detail: String
                if case .failed(let msg) = saveStatus { detail = msg }
                else { detail = L10n.string("error.saveBeforeTrash") }
                presentError(L10n.string("home.trash.errorTitle"), detail)
                return
            }
            resetWorkspaceState()
            project = nil
            chapters = []
            chapterListError = nil
            chapterMetrics = [:]
            areaFiles = [:]
            chatSessions = []
            activeChatSession = nil
        }
        do {
            try await recycleToTrash(targetURL)
            NovelLibrary.removeRecent(targetURL)
            refreshLibrary()
            showFeedback(L10n.format("home.trash.feedback", summary.title))
        } catch {
            presentError(L10n.string("home.trash.errorTitle"), error.localizedDescription)
        }
    }

    func refreshLibrary() {
        do {
            if !FileManager.default.fileExists(atPath: libraryRoot.path) {
                try NovelLibrary.ensureRootExists(libraryRoot)
            }
            novels = try NovelLibrary.scan(root: libraryRoot, recents: NovelLibrary.loadRecents())
            libraryError = nil
        } catch {
            novels = []
            libraryError = "Couldn't read library folder (\(libraryRoot.path)): \(error.localizedDescription)"
        }
    }

    /// Renames the currently open novel folder, reloads the project, and restores active document & cursor (§2.4 / D-07).
    func renameOpenNovel(to rawName: String) async throws {
        guard let currentProject = project else { return }
        let oldRoot = currentProject.root.standardizedFileURL
        let newName = try NovelLibrary.sanitizeNovelName(rawName, fallback: oldRoot.lastPathComponent)
        if newName == oldRoot.lastPathComponent { return }

        cancelAI()
        guard flushAllPendingSaves() else {
            let detail: String
            if case .failed(let msg) = saveStatus { detail = msg }
            else { detail = "Could not save pending changes before renaming." }
            presentError("Save Failed Before Rename", detail)
            throw FileOperationError.operationFailed(detail)
        }

        let activeRelPath = relativePath(of: activeDocument?.url, under: oldRoot)
        let activeWasChapter = activeDocument?.isChapter == true
        let currentChapterRelPath = relativePath(of: currentChapter?.url, under: oldRoot)
        let savedCursor = cursorOffset
        let savedAuxCursor = auxiliaryCursorOffset

        let newRoot = try performFolderRename(from: oldRoot, newFolderName: newName)
        do {
            let reopened = try NovelProject.load(newRoot)
            ChatStore.migrateContextLimit(from: oldRoot, to: newRoot)
            NovelLibrary.renameRecent(from: oldRoot, to: newRoot)

            applyOpenedProject(reopened, autoOpenFirstChapter: false)

            // Restore active chapter and cursor offset (§2.4 #7)
            if let chRel = currentChapterRelPath {
                let targetChURL = newRoot.appendingPathComponent(chRel).standardizedFileURL
                if let restoredCh = chapters.first(where: { $0.url.standardizedFileURL == targetChURL }) {
                    _ = loadChapter(restoredCh)
                    let clamped = max(0, min(savedCursor, (chapterBody as NSString).length))
                    cursorOffset = clamped
                    pendingTextCursorUpdate = clamped
                }
            }

            // Restore auxiliary file if one was active
            if !activeWasChapter, let auxRel = activeRelPath {
                let targetAuxURL = newRoot.appendingPathComponent(auxRel).standardizedFileURL
                let allAux = areaFiles.values.joined()
                if let restoredAux = allAux.first(where: { $0.url.standardizedFileURL == targetAuxURL }) {
                    _ = loadAuxiliaryFile(restoredAux)
                    let clampedAux = max(0, min(savedAuxCursor, (auxiliaryBody as NSString).length))
                    auxiliaryCursorOffset = clampedAux
                    pendingAuxiliaryCursorUpdate = clampedAux
                }
            }

            if activeDocument == nil, let first = chapters.first {
                _ = loadChapter(first)
            }

            refreshLibrary()
            showFeedback("Renamed novel to \"\(newRoot.lastPathComponent)\"")
        } catch {
            // Roll back folder move on reload failure so project is never left half-moved (§2.4).
            try? FileManager.default.moveItem(at: newRoot, to: oldRoot)
            throw error
        }
    }

    /// Renames a novel directly from a home screen card (§2.4).
    func renameLibraryNovel(_ novel: NovelSummary, to rawName: String) async throws {
        if project?.root.standardizedFileURL == novel.url.standardizedFileURL {
            try await renameOpenNovel(to: rawName)
            return
        }
        let oldRoot = novel.url.standardizedFileURL
        let newName = try NovelLibrary.sanitizeNovelName(rawName, fallback: oldRoot.lastPathComponent)
        if newName == oldRoot.lastPathComponent { return }

        let newRoot = try performFolderRename(from: oldRoot, newFolderName: newName)
        do {
            let reopened = try NovelProject.load(newRoot)
            ChatStore.migrateContextLimit(from: oldRoot, to: newRoot)
            NovelLibrary.renameRecent(from: oldRoot, to: newRoot)
            applyOpenedProject(reopened, autoOpenFirstChapter: true)
            refreshLibrary()
            showFeedback("Renamed novel to \"\(newRoot.lastPathComponent)\"")
        } catch {
            try? FileManager.default.moveItem(at: newRoot, to: oldRoot)
            throw error
        }
    }

    private func performFolderRename(from oldRoot: URL, newFolderName: String) throws -> URL {
        let fm = FileManager.default
        let parent = oldRoot.deletingLastPathComponent().standardizedFileURL
        let newRoot = parent.appendingPathComponent(newFolderName, isDirectory: true).standardizedFileURL

        if oldRoot.lastPathComponent == newFolderName { return oldRoot }

        let isCaseOnly = oldRoot.lastPathComponent.lowercased() == newFolderName.lowercased()
        if !isCaseOnly {
            let siblings = (try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
            if siblings.contains(where: { $0.lastPathComponent.lowercased() == newFolderName.lowercased() })
                || fm.fileExists(atPath: newRoot.path) {
                throw FileOperationError.alreadyExists(newFolderName)
            }
            try fm.moveItem(at: oldRoot, to: newRoot)
            return newRoot
        } else {
            // Two-hop move on case-insensitive APFS (§2.4 #4)
            let tempRoot = parent.appendingPathComponent(".\(newFolderName).tmp-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try fm.moveItem(at: oldRoot, to: tempRoot)
            do {
                try fm.moveItem(at: tempRoot, to: newRoot)
                return newRoot
            } catch {
                try? fm.moveItem(at: tempRoot, to: oldRoot)
                throw error
            }
        }
    }

    /// Imports an external novel folder into `libraryRoot` via Copy or Move (§2.5).
    func importIntoLibrary(sourceRoot: URL, mode: LibraryImportMode) async throws {
        if project != nil {
            cancelAI()
            guard flushAllPendingSaves() else {
                throw FileOperationError.operationFailed("Could not save pending changes before importing.")
            }
        }

        let fm = FileManager.default
        let stdSource = sourceRoot.standardizedFileURL
        guard NovelLibrary.isNovelFolder(stdSource) else {
            throw NovelProjectError.notANovelFolder(stdSource.lastPathComponent)
        }

        try NovelLibrary.ensureRootExists(libraryRoot)
        let folderBase = try NovelLibrary.sanitizeNovelName(stdSource.lastPathComponent, fallback: "Imported Novel")
        let targetRoot = NovelLibrary.uniqueFolder(named: folderBase, in: libraryRoot)

        try fm.createDirectory(at: targetRoot, withIntermediateDirectories: true)
        var movedPairs: [(from: URL, to: URL)] = []

        do {
            for entryName in ProjectBootstrap.importableEntryNames {
                let srcItem = stdSource.appendingPathComponent(entryName)
                guard fm.fileExists(atPath: srcItem.path) else { continue }
                // Guard against accidentally moving libraryRoot into itself when stdSource is ~/Documents
                if srcItem.standardizedFileURL.path == libraryRoot.standardizedFileURL.path {
                    continue
                }
                let dstItem = targetRoot.appendingPathComponent(entryName)
                switch mode {
                case .copy:
                    try fm.copyItem(at: srcItem, to: dstItem)
                case .move:
                    try fm.moveItem(at: srcItem, to: dstItem)
                    movedPairs.append((from: srcItem, to: dstItem))
                }
            }

            // Confirmed import is allowed to scaffold missing standard folders (§1.1 / §2.5).
            let imported = try NovelProject.create(at: targetRoot, seedSample: false)

            // If Move emptied a dedicated folder (and it's not Home or Documents), remove the empty shell.
            if mode == .move {
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.standardizedFileURL
                let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL
                if stdSource != docs && stdSource != home {
                    let remaining = (try? fm.contentsOfDirectory(at: stdSource, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                    if remaining.isEmpty {
                        try? fm.removeItem(at: stdSource)
                    }
                }
            }

            applyOpenedProject(imported, autoOpenFirstChapter: true)
            refreshLibrary()
            showFeedback("Imported into library as \"\(imported.title)\"")
        } catch {
            // Roll back any moved items and clean up targetRoot
            for pair in movedPairs.reversed() {
                try? fm.moveItem(at: pair.to, to: pair.from)
            }
            try? fm.removeItem(at: targetRoot)
            throw error
        }
    }

    private func relativePath(of fileURL: URL?, under baseRoot: URL) -> String? {
        guard let fileURL else { return nil }
        let prefix = baseRoot.standardizedFileURL.path + "/"
        let full = fileURL.standardizedFileURL.path
        guard full.hasPrefix(prefix) else { return nil }
        return String(full.dropFirst(prefix.count))
    }

    /// Back to the home screen. Pending edits are saved first; a failed save asks before discarding.
    func closeProject(forceDiscard: Bool = false) {
        guard project != nil else { return }
        if !forceDiscard, !flushAllPendingSaves() {
            if case .failed(let msg) = saveStatus {
                pendingSwitch = PendingSwitchRequest(target: .closeProject, errorMessage: msg)
            }
            return
        }
        cancelAI()
        resetWorkspaceState()
        project = nil
        chapters = []
        chapterListError = nil
        chapterMetrics = [:]
        areaFiles = [:]
        chatSessions = []
        activeChatSession = nil
        refreshLibrary()
    }

    private func resetWorkspaceState() {
        activeDocument = nil
        currentChapter = nil
        currentAuxiliary = nil
        chapterDirty = false
        auxiliaryDirty = false
        isLoadingDocument = true
        chapterBody = ""
        auxiliaryBody = ""
        isLoadingDocument = false
        cursorOffset = 0
        selectionSnapshot = nil
        auxiliaryCursorOffset = 0
        auxiliarySelectionSnapshot = nil
        continueSession.reset()
        suggestSession.reset()
        cowriterTabRegions.removeAll()
        steering = Steering()
        memoryProposal = nil
        aiError = nil
        chatError = nil
        lastFailedChatInput = nil
        saveStatus = .idle
    }

    private func applyOpenedProject(_ opened: NovelProject, autoOpenFirstChapter: Bool) {
        cancelAI()
        resetWorkspaceState()
        project = opened
        NovelLibrary.recordOpened(opened.root)

        isLoadingProjectSettings = true
        chatContextLimit = ChatStore.loadContextLimit(for: opened.root)
        isLoadingProjectSettings = false

        migrateSuggestPresetIfNeeded(in: opened.root)
        reloadChatSessions(selectLatestIfNil: true)
        reloadAllIndices()
        loadMemory()
        if autoOpenFirstChapter, let first = chapters.first {
            _ = loadChapter(first)
        }
    }

    /// Migrates an untouched legacy `suggest.md` to the new critique default, leaving customised files intact (§2.3).
    private func migrateSuggestPresetIfNeeded(in root: URL, defaults: UserDefaults = .standard) {
        let suggestURL = root.appendingPathComponent("prompts/presets/suggest.md")
        guard FileManager.default.fileExists(atPath: suggestURL.path),
              let existing = try? String(contentsOf: suggestURL, encoding: .utf8)
        else { return }

        let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTrimmed = ProjectBootstrap.DefaultFiles.defaultSuggestPreset.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != newTrimmed else { return }

        if trimmed == ProjectBootstrap.DefaultFiles.legacySuggestPreset {
            try? ProjectBootstrap.DefaultFiles.defaultSuggestPreset.write(to: suggestURL, atomically: true, encoding: .utf8)
        } else {
            let noticeKey = "slywriter.suggestPromptMigratedNotice.v1." + root.standardizedFileURL.path
            if !defaults.bool(forKey: noticeKey) {
                defaults.set(true, forKey: noticeKey)
                showFeedback("Default suggest prompt changed — kept your custom suggest.md")
            }
        }
    }

    func reloadAllIndices() {
        guard let root else { return }
        do {
            chapters = try ChapterIndex.list(in: root)
            chapterListError = nil
        } catch {
            chapters = []
            chapterListError = "Couldn't read chapters/: \(error.localizedDescription)"
            presentError("Could Not Read Chapters", error.localizedDescription)
        }

        var metricsMap: [URL: TextMetrics] = [:]
        for ch in chapters {
            if let text = try? String(contentsOf: ch.url, encoding: .utf8) {
                metricsMap[ch.url] = TextMetrics.measure(text)
            }
        }
        chapterMetrics = metricsMap

        var map: [ProjectArea: [ProjectFileItem]] = [:]
        for area in ProjectArea.auxiliaryAreas {
            map[area] = ProjectFileIndex.listFiles(in: root, area: area)
        }
        areaFiles = map
    }

    func selectChapter(_ chapter: Chapter, forceDiscard: Bool = false) {
        if activeDocument == .chapter(chapter) { return }
        if !forceDiscard && !flushAllPendingSaves() {
            if case .failed(let msg) = saveStatus {
                pendingSwitch = PendingSwitchRequest(target: .chapter(chapter), errorMessage: msg)
            }
            return
        }
        _ = loadChapter(chapter)
    }

    func selectAuxiliaryFile(_ item: ProjectFileItem, forceDiscard: Bool = false) {
        if activeDocument == .auxiliary(item) { return }
        if !forceDiscard && !flushAllPendingSaves() {
            if case .failed(let msg) = saveStatus {
                pendingSwitch = PendingSwitchRequest(target: .auxiliary(item), errorMessage: msg)
            }
            return
        }
        _ = loadAuxiliaryFile(item)
    }

    func openMemoryChart() {
        guard let root else { return }
        let chartURL = root.appendingPathComponent("memory/chart.md")
        if !FileManager.default.fileExists(atPath: chartURL.path) {
            let lang = project?.contentLanguage ?? AppLanguage.defaultContentLanguage()
            let initial = StoryFileTemplates.template(for: .memory, contentLanguage: lang)
            try? FileManager.default.createDirectory(at: chartURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? initial.write(to: chartURL, atomically: true, encoding: .utf8)
            reloadAllIndices()
        }
        if let item = (areaFiles[.memory] ?? []).first(where: { $0.url.standardizedFileURL == chartURL.standardizedFileURL })
            ?? (areaFiles[.memory] ?? []).first {
            selectAuxiliaryFile(item)
        }
    }

    func setMemoryViewMode(_ newMode: MemoryViewMode) {
        switch newMode {
        case .markdown:
            memoryTableFallbackNotice = nil
            memoryViewMode = .markdown
        case .table:
            switch MemoryTableParser.parse(auxiliaryBody) {
            case .success:
                memoryTableFallbackNotice = nil
                memoryViewMode = .table
            case .failure(let err):
                memoryTableFallbackNotice = err.localizedDescription
                memoryViewMode = .markdown
            }
        }
    }

    func returnToActiveChapter() {
        guard let ch = currentChapter else { return }
        if case .chapter(ch) = activeDocument { return }
        if !flushAllPendingSaves() { return }
        activeDocument = .chapter(ch)
        continueSession.reset()
        suggestSession.reset()
        saveStatus = chapterDirty ? .unsaved : .saved(Date())
    }

    func resolvePendingSwitchDiscard() {
        guard let req = pendingSwitch else { return }
        pendingSwitch = nil
        chapterDirty = false
        auxiliaryDirty = false
        saveStatus = .idle
        switch req.target {
        case .chapter(let ch):
            _ = loadChapter(ch)
        case .auxiliary(let item):
            _ = loadAuxiliaryFile(item)
        case .openProject(let url):
            Task { await open(url, forceDiscardOnSaveError: true) }
        case .closeProject:
            closeProject(forceDiscard: true)
        case .closeWindow:
            closeProject(forceDiscard: true)
            MainWindowCoordinator.shared.forceCloseMainWindow()
        }
    }

    func cancelPendingSwitch() {
        pendingSwitch = nil
    }

    @discardableResult
    private func loadChapter(_ chapter: Chapter) -> Bool {
        do {
            let content = try String(contentsOf: chapter.url, encoding: .utf8)
            isLoadingDocument = true
            currentChapter = chapter
            activeDocument = .chapter(chapter)
            chapterBody = content
            chapterDirty = false
            isLoadingDocument = false

            let endOffset = (content as NSString).length
            cursorOffset = endOffset
            pendingTextCursorUpdate = endOffset
            selectionSnapshot = nil
            continueSession.reset()
            suggestSession.reset()
            loadScene(for: chapter)
            saveStatus = .saved(Date())
            return true
        } catch {
            isLoadingDocument = false
            let msg = "Could not read \(chapter.url.lastPathComponent): \(error.localizedDescription)"
            saveStatus = .failed(msg)
            presentError("Could Not Read Chapter", msg)
            return false
        }
    }

    @discardableResult
    private func loadAuxiliaryFile(_ item: ProjectFileItem) -> Bool {
        do {
            let content = try String(contentsOf: item.url, encoding: .utf8)
            isLoadingDocument = true
            currentAuxiliary = item
            activeDocument = .auxiliary(item)
            auxiliaryBody = content
            auxiliaryDirty = false
            isLoadingDocument = false

            if item.area == .memory && item.url.lastPathComponent == "chart.md" {
                memoryBody = content
                switch MemoryTableParser.parse(content) {
                case .success:
                    memoryViewMode = .table
                    memoryTableFallbackNotice = nil
                case .failure(let err):
                    memoryViewMode = .markdown
                    memoryTableFallbackNotice = err.localizedDescription
                }
            }

            let endOffset = (content as NSString).length
            auxiliaryCursorOffset = endOffset
            pendingAuxiliaryCursorUpdate = endOffset
            auxiliarySelectionSnapshot = nil
            continueSession.reset()
            suggestSession.reset()
            saveStatus = .saved(Date())
            return true
        } catch {
            isLoadingDocument = false
            let msg = "Could not read \(item.displayName): \(error.localizedDescription)"
            saveStatus = .failed(msg)
            presentError("Could Not Read File", msg)
            return false
        }
    }

    // MARK: - Saving & File Creation

    @discardableResult
    func flushAllPendingSaves() -> Bool {
        var ok = true
        if chapterDirty {
            ok = saveChapterNow() && ok
        }
        if auxiliaryDirty {
            ok = saveAuxiliaryNow() && ok
        }
        return ok
    }

    @discardableResult
    func saveActiveDocumentNow() -> Bool {
        guard let doc = activeDocument else { return true }
        switch doc {
        case .chapter: return saveChapterNow()
        case .auxiliary: return saveAuxiliaryNow()
        }
    }

    @discardableResult
    func saveChapterNow() -> Bool {
        guard let ch = currentChapter else { return true }
        if activeDocument?.isChapter == true {
            saveStatus = .saving
        }
        do {
            try chapterBody.write(to: ch.url, atomically: true, encoding: .utf8)
            chapterDirty = false
            chapterMetrics[ch.url] = TextMetrics.measure(chapterBody)
            if activeDocument?.isChapter == true {
                saveStatus = .saved(Date())
            }
            return true
        } catch {
            if activeDocument?.isChapter == true {
                saveStatus = .failed(error.localizedDescription)
            }
            return false
        }
    }

    @discardableResult
    func saveAuxiliaryNow() -> Bool {
        guard let item = currentAuxiliary else { return true }
        if activeDocument?.isChapter == false {
            saveStatus = .saving
        }
        do {
            try auxiliaryBody.write(to: item.url, atomically: true, encoding: .utf8)
            auxiliaryDirty = false
            if item.area == .memory && item.url.lastPathComponent == "chart.md" {
                memoryBody = auxiliaryBody
            }
            if activeDocument?.isChapter == false {
                saveStatus = .saved(Date())
            }
            return true
        } catch {
            if activeDocument?.isChapter == false {
                saveStatus = .failed(error.localizedDescription)
            }
            return false
        }
    }

    func newChapter() {
        guard let root, let project else { return }
        if !flushAllPendingSaves() { return }
        let lang = project.contentLanguage
        let nextIndex = (chapters.compactMap(\.index).max() ?? 0) + 1
        let url = ChapterIndex.nextChapterURL(root: root, chapters: chapters, contentLanguage: lang)
        let parsedNum = ChapterIndex.parseName(url.deletingPathExtension().lastPathComponent).number ?? nextIndex
        let heading = ChapterNaming.heading(number: parsedNum, language: lang)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "\(heading)\n\n".write(to: url, atomically: true, encoding: .utf8)
            reloadAllIndices()
            if let ch = chapters.first(where: { $0.url == url }) {
                _ = loadChapter(ch)
            }
            showFeedback(L10n.format("editor.createdChapter.feedback", url.lastPathComponent))
        } catch {
            let msg = L10n.format("error.createChapter.detail", error.localizedDescription)
            saveStatus = .failed(msg)
            presentError(L10n.string("error.createChapter.title"), error.localizedDescription)
        }
    }

    func createAuxiliaryFile(in area: ProjectArea, filename: String, initialContent: String) {
        guard let root else { return }
        let sanitized = filename
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !sanitized.isEmpty else { return }
        let finalName = sanitized.hasSuffix(".md") ? sanitized : "\(sanitized).md"
        let url = root.appendingPathComponent(area.folderName, isDirectory: true).appendingPathComponent(finalName)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                try initialContent.write(to: url, atomically: true, encoding: .utf8)
            }
            reloadAllIndices()
            if let item = (areaFiles[area] ?? []).first(where: { $0.url == url }) {
                selectAuxiliaryFile(item)
            }
            showFeedback("Created \(area.folderName)/\(finalName)")
        } catch {
            saveStatus = .failed("Failed to create file: \(error.localizedDescription)")
            presentError("Create File Failed", error.localizedDescription)
        }
    }

    // MARK: - Sidebar File Operations

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyPath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        showFeedback("Copied path")
    }

    func newChapterAfter(_ chapter: Chapter) {
        guard let root, let project else { return }
        if !flushAllPendingSaves() { return }
        let lang = project.contentLanguage
        let targetURL: URL
        if let idx = chapter.index {
            let candidate = root.appendingPathComponent("chapters/\(ChapterNaming.filename(number: idx + 1, language: lang))")
            targetURL = FileManager.default.fileExists(atPath: candidate.path)
                ? ChapterIndex.nextChapterURL(root: root, chapters: chapters, contentLanguage: lang)
                : candidate
        } else {
            targetURL = ChapterIndex.nextChapterURL(root: root, chapters: chapters, contentLanguage: lang)
        }
        let parsedNum = ChapterIndex.parseName(targetURL.deletingPathExtension().lastPathComponent).number ?? ((chapters.compactMap(\.index).max() ?? 0) + 1)
        let heading = ChapterNaming.heading(number: parsedNum, language: lang)
        do {
            try FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "\(heading)\n\n".write(to: targetURL, atomically: true, encoding: .utf8)
            reloadAllIndices()
            if let ch = chapters.first(where: { $0.url == targetURL }) {
                _ = loadChapter(ch)
            }
            showFeedback(L10n.format("editor.createdChapter.feedback", targetURL.lastPathComponent))
        } catch {
            let msg = L10n.format("error.createChapter.detail", error.localizedDescription)
            saveStatus = .failed(msg)
            presentError(L10n.string("error.createChapter.title"), error.localizedDescription)
        }
    }

    func renameChapter(_ chapter: Chapter, newTitle: String) throws {
        guard let root else { return }
        try validateFilenameComponent(
            newTitle,
            allowEmpty: ChapterIndex.splitName(chapter.url.deletingPathExtension().lastPathComponent).hasNumericPrefix
        )
        guard flushAllPendingSaves() else {
            throw FileOperationError.operationFailed("Could not save pending edits before renaming.")
        }

        let oldURL = chapter.url
        let oldStem = oldURL.deletingPathExtension().lastPathComponent
        let parts = ChapterIndex.splitName(oldStem)
        let newStem = parts.joinedStem(with: newTitle)
        if newStem.isEmpty {
            throw FileOperationError.invalidName("Filename cannot be empty.")
        }
        let ext = oldURL.pathExtension
        let newFilename = ext.isEmpty ? newStem : "\(newStem).\(ext)"
        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(newFilename)

        if newURL == oldURL { return }
        if FileManager.default.fileExists(atPath: newURL.path) {
            throw FileOperationError.alreadyExists(newFilename)
        }

        try FileManager.default.moveItem(at: oldURL, to: newURL)

        let oldScene = root.appendingPathComponent("scene/\(oldStem).scene.md")
        let newScene = root.appendingPathComponent("scene/\(newStem).scene.md")
        if FileManager.default.fileExists(atPath: oldScene.path),
           !FileManager.default.fileExists(atPath: newScene.path) {
            try? FileManager.default.moveItem(at: oldScene, to: newScene)
        }

        let wasCurrentChapter = (currentChapter?.url == oldURL)
        let wasActiveDoc = (activeDocument == .chapter(chapter))
        reloadAllIndices()

        if let updatedChapter = chapters.first(where: { $0.url == newURL }) {
            if wasCurrentChapter { currentChapter = updatedChapter }
            if wasActiveDoc { activeDocument = .chapter(updatedChapter) }
        }
        showFeedback("Renamed to \(newFilename)")
    }

    func renameAuxiliaryFile(_ item: ProjectFileItem, newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        try validateFilenameComponent(trimmed, allowEmpty: false)
        guard flushAllPendingSaves() else {
            throw FileOperationError.operationFailed("Could not save pending edits before renaming.")
        }

        let oldURL = item.url
        let oldExt = oldURL.pathExtension
        let hasExt = !(trimmed as NSString).pathExtension.isEmpty
        let finalName = (!hasExt && !oldExt.isEmpty) ? "\(trimmed).\(oldExt)" : trimmed
        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(finalName)

        if newURL == oldURL { return }
        if FileManager.default.fileExists(atPath: newURL.path) {
            throw FileOperationError.alreadyExists(finalName)
        }

        try FileManager.default.moveItem(at: oldURL, to: newURL)

        let wasCurrentAux = (currentAuxiliary?.url == oldURL)
        let wasActiveDoc = (activeDocument == .auxiliary(item))
        reloadAllIndices()

        if let updated = (areaFiles[item.area] ?? []).first(where: { $0.url == newURL }) {
            if wasCurrentAux { currentAuxiliary = updated }
            if wasActiveDoc { activeDocument = .auxiliary(updated) }
        }
        showFeedback("Renamed to \(finalName)")
    }

    func duplicateChapter(_ chapter: Chapter) {
        guard flushAllPendingSaves() else { return }
        let destURL = uniqueCopyURL(for: chapter.url)
        do {
            try FileManager.default.copyItem(at: chapter.url, to: destURL)
            reloadAllIndices()
            showFeedback("Duplicated as \(destURL.lastPathComponent)")
        } catch {
            saveStatus = .failed("Duplicate failed: \(error.localizedDescription)")
            presentError("Duplicate Failed", error.localizedDescription)
        }
    }

    func duplicateAuxiliaryFile(_ item: ProjectFileItem) {
        guard flushAllPendingSaves() else { return }
        let destURL = uniqueCopyURL(for: item.url)
        do {
            try FileManager.default.copyItem(at: item.url, to: destURL)
            reloadAllIndices()
            showFeedback("Duplicated as \(destURL.lastPathComponent)")
        } catch {
            saveStatus = .failed("Duplicate failed: \(error.localizedDescription)")
            presentError("Duplicate Failed", error.localizedDescription)
        }
    }

    func trashChapter(_ chapter: Chapter) async {
        guard flushAllPendingSaves() else { return }
        do {
            try await recycleToTrash(chapter.url)
            let wasCurrent = (currentChapter?.url == chapter.url)
            let wasActive = (activeDocument == .chapter(chapter))
            reloadAllIndices()
            if wasCurrent {
                currentChapter = nil
                chapterDirty = false
                isLoadingDocument = true
                chapterBody = ""
                isLoadingDocument = false
                cursorOffset = 0
                selectionSnapshot = nil
                steering = Steering()
            }
            if wasActive {
                if let next = chapters.first {
                    _ = loadChapter(next)
                } else {
                    activeDocument = nil
                    saveStatus = .idle
                }
            }
            showFeedback("Moved \(chapter.url.lastPathComponent) to Trash")
        } catch {
            saveStatus = .failed("Move to Trash failed: \(error.localizedDescription)")
            presentError("Move to Trash Failed", error.localizedDescription)
        }
    }

    func trashAuxiliaryFile(_ item: ProjectFileItem) async {
        guard flushAllPendingSaves() else { return }
        do {
            try await recycleToTrash(item.url)
            let wasCurrent = (currentAuxiliary?.url == item.url)
            let wasActive = (activeDocument == .auxiliary(item))
            reloadAllIndices()
            if wasCurrent {
                currentAuxiliary = nil
                auxiliaryDirty = false
                isLoadingDocument = true
                auxiliaryBody = ""
                isLoadingDocument = false
                auxiliaryCursorOffset = 0
                auxiliarySelectionSnapshot = nil
            }
            if wasActive {
                if let ch = currentChapter {
                    activeDocument = .chapter(ch)
                    saveStatus = chapterDirty ? .unsaved : .saved(Date())
                } else {
                    activeDocument = nil
                    saveStatus = .idle
                }
            }
            showFeedback("Moved \(item.url.lastPathComponent) to Trash")
        } catch {
            saveStatus = .failed("Move to Trash failed: \(error.localizedDescription)")
            presentError("Move to Trash Failed", error.localizedDescription)
        }
    }

    private func validateFilenameComponent(_ raw: String, allowEmpty: Bool) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && !allowEmpty {
            throw FileOperationError.invalidName("Filename cannot be empty.")
        }
        if trimmed == "." || trimmed == ".." {
            throw FileOperationError.invalidName("Invalid filename.")
        }
        let forbidden = CharacterSet(charactersIn: "/:").union(.controlCharacters)
        if trimmed.rangeOfCharacter(from: forbidden) != nil {
            throw FileOperationError.invalidName("Filename cannot contain '/', ':', or control characters.")
        }
    }

    private func uniqueCopyURL(for url: URL) -> URL {
        let dir = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let fm = FileManager.default

        var suffix = " copy"
        var index = 1
        while true {
            let name = ext.isEmpty ? "\(stem)\(suffix)" : "\(stem)\(suffix).\(ext)"
            let candidate = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
            suffix = " copy \(index)"
        }
    }

    private func recycleToTrash(_ url: URL) async throws {
        if let recycleOverride {
            try await recycleOverride(url)
            return
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.recycle([url]) { _, error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            }
        }
    }

    // MARK: - Scene Steering

    private func loadScene(for chapter: Chapter) {
        guard let root else { return }
        let slug = chapter.url.deletingPathExtension().lastPathComponent
        let scene = root.appendingPathComponent("scene/\(slug).scene.md")
        if let raw = try? String(contentsOf: scene, encoding: .utf8) {
            steering.loadSceneFile(raw)
        } else {
            steering = Steering()
        }
    }

    func pinScene() {
        guard let root, let ch = currentChapter else { return }
        let slug = ch.url.deletingPathExtension().lastPathComponent
        let scene = root.appendingPathComponent("scene/\(slug).scene.md")
        do {
            try FileManager.default.createDirectory(at: scene.deletingLastPathComponent(), withIntermediateDirectories: true)
            try steering.sceneFileBody().write(to: scene, atomically: true, encoding: .utf8)
            reloadAllIndices()
            showFeedback("Pinned steering to \(slug).scene.md")
        } catch {
            aiError = "Could not pin scene: \(error.localizedDescription)"
        }
    }

    // MARK: - Memory Chart & Reviewed Updates

    func loadMemory() {
        guard let root else { return }
        let url = root.appendingPathComponent("memory/chart.md")
        memoryBody = (try? String(contentsOf: url, encoding: .utf8)) ?? ProjectBootstrap.DefaultFiles.defaultMemory
    }

    @discardableResult
    func saveMemory() -> Bool {
        guard let root else { return false }
        let url = root.appendingPathComponent("memory/chart.md")
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try memoryBody.write(to: url, atomically: true, encoding: .utf8)
            if let aux = currentAuxiliary,
               aux.url.standardizedFileURL == url.standardizedFileURL {
                isLoadingDocument = true
                auxiliaryBody = memoryBody
                auxiliaryDirty = false
                isLoadingDocument = false
                auxiliaryUndoableEditSerial += 1
                if case .success = MemoryTableParser.parse(memoryBody) {
                    memoryTableFallbackNotice = nil
                    memoryViewMode = .table
                }
                if activeDocument == .auxiliary(aux) {
                    saveStatus = .saved(Date())
                }
            }
            reloadAllIndices()
            showFeedback("Saved memory chart")
            return true
        } catch {
            if currentAuxiliary?.url.standardizedFileURL == url.standardizedFileURL && activeDocument?.isChapter == false {
                saveStatus = .failed(error.localizedDescription)
            }
            presentError("Save Memory Failed", error.localizedDescription)
            return false
        }
    }

    func proposeMemoryUpdate() async {
        guard let root else { return }
        if let aux = currentAuxiliary,
           aux.area == .memory,
           aux.url.lastPathComponent == "chart.md" {
            if auxiliaryDirty {
                _ = saveAuxiliaryNow()
            } else {
                memoryBody = auxiliaryBody
            }
        } else {
            loadMemory()
        }
        let memoryProvider = ai.providerID(for: .memory)
        guard hasToken(for: memoryProvider) else {
            memoryError = "Add an API key for \(ProviderProfile.find(memoryProvider).label) in Settings (⌘,) first."
            return
        }
        guard !chapterBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            memoryError = "Open a chapter with prose first."
            return
        }
        memoryBusy = true
        memoryError = nil
        defer { memoryBusy = false }

        let excerpt = String(chapterBody.prefix(12_000))
        let requestSettings = ai.withResolvedModel(for: .memory)
        let token = token(for: requestSettings.providerID)
        do {
            let raw = try await client.complete(
                messages: PromptAssembler.memoryRegen(root: root, currentChart: memoryBody, excerpt: excerpt),
                settings: requestSettings,
                apiToken: token,
                conversationID: "memory_regen"
            )
            let proposal = MemoryDiff.buildProposal(current: memoryBody, proposedRaw: raw)
            memoryProposal = proposal
        } catch {
            memoryError = error.localizedDescription
        }
    }

    func applyMemoryProposal() {
        guard let proposal = memoryProposal else { return }
        memoryBody = proposal.proposedMarkdown
        if saveMemory() {
            memoryProposal = nil
            showFeedback("Applied reviewed memory chart update")
        }
    }

    func discardMemoryProposal() {
        memoryProposal = nil
    }

    // MARK: - Chat Sessions (§3)

    func reloadChatSessions(selectLatestIfNil: Bool = false) {
        guard let root else { return }
        chatSessions = ChatStore.listSessions(in: root)
        if let activeID = activeChatSession?.id,
           let refreshed = chatSessions.first(where: { $0.id == activeID }) {
            activeChatSession = refreshed
        } else if selectLatestIfNil {
            activeChatSession = chatSessions.first
        }
    }

    func startNewChat() {
        cancelAI()
        let ids = Set(chatSessions.map(\.id))
        activeChatSession = ChatStore.makeNewSession(existingIDs: ids)
        aiError = nil
        chatError = nil
        lastFailedChatInput = nil
    }

    func selectChatSession(_ session: ChatSessionRecord) {
        cancelAI()
        activeChatSession = session
        aiError = nil
        chatError = nil
        lastFailedChatInput = nil
    }

    func dismissChatError() {
        chatError = nil
        aiError = nil
    }

    func renameChatSession(id: String, newTitle: String) {
        guard let root else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var target: ChatSessionRecord?
        if var active = activeChatSession, active.id == id {
            active.title = trimmed
            active.updatedAt = Date()
            activeChatSession = active
            target = active
        } else if var found = chatSessions.first(where: { $0.id == id }) {
            found.title = trimmed
            found.updatedAt = Date()
            target = found
        }
        guard let record = target else { return }
        do {
            try ChatStore.save(record, in: root)
            reloadChatSessions()
        } catch {
            presentError("Could Not Save Chat", error.localizedDescription)
        }
    }

    func deleteChatSession(id: String) {
        guard let root else { return }
        cancelAI()
        do {
            try ChatStore.delete(sessionID: id, in: root)
            let wasActive = (activeChatSession?.id == id)
            chatSessions = ChatStore.listSessions(in: root)
            if wasActive {
                activeChatSession = chatSessions.first
            }
            chatError = nil
            lastFailedChatInput = nil
            showFeedback("Deleted chat session")
        } catch {
            presentError("Could Not Delete Chat", error.localizedDescription)
        }
    }

    func sendChatMessage(_ rawText: String, allowOverWindow: Bool = false) {
        guard let root else { return }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let chatProvider = ai.providerID(for: .chat)
        guard hasToken(for: chatProvider) else {
            let msg = "No API key configured for \(ProviderProfile.find(chatProvider).label). Open Settings (⌘,)."
            lastFailedChatInput = trimmed
            aiError = msg
            chatError = msg
            return
        }

        // Pre-send context-window check BEFORE mutating disk session (§2.4).
        var previewTurns = activeChatSession?.messages ?? []
        previewTurns.append(ChatTurn(role: .user, content: trimmed))
        let previewBundle = PromptAssembler.chatBundle(.init(
            root: root,
            targetArea: activeTargetArea ?? .chapters,
            targetName: activeTargetName ?? "Chapter",
            chapter: activeBody,
            cursorOffset: activeCursorOffset,
            chapterContextLimit: chatContextLimit,
            steering: steering,
            turns: previewTurns
        ))
        let estimate = evaluateWindow(estimatedPromptTokens: previewBundle.estimatedTokens, for: .chat)
        if !allowOverWindow && estimate.isOverWindow {
            pendingOverWindow = PendingOverWindowRequest(action: .chat(trimmed), estimate: estimate)
            return
        }

        activeAITask?.cancel()
        aiError = nil
        chatError = nil
        lastFailedChatInput = nil

        var session = activeChatSession ?? ChatStore.makeNewSession(existingIDs: Set(chatSessions.map(\.id)))
        let now = Date()
        let userTurn = ChatTurn(role: .user, content: trimmed, ts: now)
        session.messages.append(userTurn)
        if session.title == "New Chat" && session.messages.count == 1 {
            session.title = ChatStore.deriveTitle(from: trimmed)
        }
        session.updatedAt = now
        activeChatSession = session

        do {
            try ChatStore.save(session, in: root)
            reloadChatSessions()
        } catch {
            let msg = "Could not persist chat: \(error.localizedDescription)"
            aiError = msg
            chatError = msg
            return
        }

        executeChatCompletion(for: session, bundle: previewBundle)
    }

    func retryLastChat() {
        guard let root, !busy else { return }
        if let unsent = lastFailedChatInput, !unsent.isEmpty {
            sendChatMessage(unsent, allowOverWindow: true)
            return
        }
        guard let session = activeChatSession, session.messages.last?.role == .user else {
            chatError = nil
            aiError = nil
            return
        }
        let chatProvider = ai.providerID(for: .chat)
        guard hasToken(for: chatProvider) else {
            let msg = "No API key configured for \(ProviderProfile.find(chatProvider).label). Open Settings (⌘,)."
            aiError = msg
            chatError = msg
            return
        }

        let bundle = PromptAssembler.chatBundle(.init(
            root: root,
            targetArea: activeTargetArea ?? .chapters,
            targetName: activeTargetName ?? "Chapter",
            chapter: activeBody,
            cursorOffset: activeCursorOffset,
            chapterContextLimit: chatContextLimit,
            steering: steering,
            turns: session.messages
        ))
        activeAITask?.cancel()
        aiError = nil
        chatError = nil
        executeChatCompletion(for: session, bundle: bundle)
    }

    private func executeChatCompletion(for session: ChatSessionRecord, bundle: PromptBundle) {
        busy = true
        isChatBusy = true
        let settings = ai.withResolvedModel(for: .chat)
        let token = token(for: settings.providerID)
        let sessionID = session.id

        activeAITask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.busy = false
                self.isChatBusy = false
                self.activeAITask = nil
            }
            do {
                let raw = try await self.client.complete(
                    messages: bundle.messages,
                    settings: settings,
                    apiToken: token,
                    conversationID: "chat_\(sessionID)"
                )
                if Task.isCancelled { return }
                let parsed = CoTStrip.parse(from: raw)
                guard let currentRoot = self.root else { return }
                var updated = self.activeChatSession?.id == sessionID
                    ? self.activeChatSession!
                    : session
                updated.messages.append(ChatTurn(
                    role: .assistant,
                    content: parsed.prose,
                    thinking: parsed.thinking,
                    ts: Date()
                ))
                updated.updatedAt = Date()
                try ChatStore.save(updated, in: currentRoot)
                if self.activeChatSession?.id == sessionID {
                    self.activeChatSession = updated
                }
                self.reloadChatSessions()
            } catch is CancellationError {
                return
            } catch {
                let msg = error.localizedDescription
                self.aiError = msg
                self.chatError = msg
            }
        }
    }

    // MARK: - Cowriter AI Actions

    func previewBundle(for action: CoworkerAction) -> PromptBundle? {
        guard let root else { return nil }
        if action == .chat {
            let turns = activeChatSession?.messages ?? []
            return PromptAssembler.chatBundle(.init(
                root: root,
                targetArea: activeTargetArea ?? .chapters,
                targetName: activeTargetName ?? "Chapter",
                chapter: activeBody,
                cursorOffset: activeCursorOffset,
                chapterContextLimit: chatContextLimit,
                steering: steering,
                turns: turns
            ))
        }
        let session = action == .continueProse ? continueSession : suggestSession
        let sameDoc = session.capturedDocumentURL == nil || session.capturedDocumentURL == activeDocument?.url
        let selSnap = action == .suggestOnSelection
            ? (activeSelectionSnapshot ?? (sameDoc ? session.capturedSelection : nil))
            : nil
        let targetCursor = (sameDoc ? session.capturedCursorOffset : nil) ?? activeCursorOffset
        let input = PromptAssembler.Input(
            root: root,
            action: action,
            targetArea: activeTargetArea ?? .chapters,
            targetName: activeTargetName ?? "Document",
            targetURL: activeDocument?.url,
            chapter: activeBody,
            cursorOffset: targetCursor,
            selection: selSnap?.text,
            above: selSnap?.above ?? "",
            below: selSnap?.below ?? "",
            steering: steering,
            steers: session.steerHistory,
            priorDraftProse: session.current?.prose
        )
        return PromptAssembler.bundle(input)
    }

    func continueProse() {
        guard let doc = activeDocument else {
            aiError = "Open a chapter or story file first."
            return
        }
        coworkerTab = .continueProse
        continueSession.reset()
        continueSession.capturedDocumentURL = doc.url
        continueSession.capturedCursorOffset = activeCursorOffset
        runAI(action: .continueProse, session: continueSession)
    }

    func suggestOnSelection() {
        guard let doc = activeDocument else {
            aiError = "Open a chapter or story file first."
            return
        }
        guard let snap = activeSelectionSnapshot, !snap.text.isEmpty else {
            aiError = "Highlight a passage in the editor first."
            return
        }
        coworkerTab = .suggestOnSelection
        suggestSession.reset()
        suggestSession.capturedDocumentURL = doc.url
        suggestSession.capturedSelection = snap
        runAI(action: .suggestOnSelection, session: suggestSession)
    }

    func regenerate(for action: CoworkerAction) {
        guard action != .chat else { return }
        guard let doc = activeDocument else {
            aiError = "Open a chapter or story file first."
            return
        }
        let session = action == .continueProse ? continueSession : suggestSession
        if session.capturedDocumentURL != doc.url {
            session.capturedDocumentURL = doc.url
            session.capturedCursorOffset = nil
            session.capturedSelection = nil
        }
        if action == .continueProse && session.capturedCursorOffset == nil {
            session.capturedCursorOffset = activeCursorOffset
        }
        if action == .suggestOnSelection && session.capturedSelection == nil {
            guard let snap = activeSelectionSnapshot, !snap.text.isEmpty else {
                aiError = "Highlight a passage in the editor first."
                return
            }
            session.capturedSelection = snap
        }
        runAI(action: action, session: session)
    }

    func steer(_ line: String, for action: CoworkerAction) {
        guard action != .chat else { return }
        let session = action == .continueProse ? continueSession : suggestSession
        session.appendSteer(line)
        regenerate(for: action)
    }

    func cancelAI() {
        activeAITask?.cancel()
        activeAITask = nil
        busy = false
        isChatBusy = false
    }

    private func runAI(action: CoworkerAction, session: DraftSession, allowOverWindow: Bool = false) {
        guard let root else { return }
        let task = AITask(coworkerAction: action)
        let taskProvider = ai.providerID(for: task)
        guard hasToken(for: taskProvider) else {
            aiError = "No API key configured for \(ProviderProfile.find(taskProvider).label). Open Settings (⌘,)."
            return
        }

        let sameDoc = session.capturedDocumentURL == nil || session.capturedDocumentURL == activeDocument?.url
        let targetCursor = (sameDoc ? session.capturedCursorOffset : nil) ?? activeCursorOffset
        let selSnap = action == .suggestOnSelection
            ? ((sameDoc ? session.capturedSelection : nil) ?? activeSelectionSnapshot)
            : nil
        let input = PromptAssembler.Input(
            root: root,
            action: action,
            targetArea: activeTargetArea ?? .chapters,
            targetName: activeTargetName ?? "Document",
            targetURL: activeDocument?.url,
            chapter: activeBody,
            cursorOffset: targetCursor,
            selection: selSnap?.text,
            above: selSnap?.above ?? "",
            below: selSnap?.below ?? "",
            steering: steering,
            steers: session.steerHistory,
            priorDraftProse: session.current?.prose
        )
        let bundle = PromptAssembler.bundle(input)
        let estimate = evaluateWindow(estimatedPromptTokens: bundle.estimatedTokens, for: task)
        if !allowOverWindow && estimate.isOverWindow {
            pendingOverWindow = PendingOverWindowRequest(action: .draft(action), estimate: estimate)
            return
        }

        activeAITask?.cancel()
        aiError = nil
        busy = true
        let settings = ai.withResolvedModel(for: task)
        let token = token(for: settings.providerID)
        let convID = "draft_\((activeTargetName ?? "doc").replacingOccurrences(of: " ", with: "_"))"

        activeAITask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.busy = false
                self.activeAITask = nil
            }
            do {
                let raw = try await self.client.complete(
                    messages: bundle.messages,
                    settings: settings,
                    apiToken: token,
                    conversationID: convID
                )
                if Task.isCancelled { return }
                let parsed = CoTStrip.parse(from: raw)
                session.push(action: action, prose: parsed.prose, thinking: parsed.thinking, raw: raw)
            } catch is CancellationError {
                return
            } catch {
                self.aiError = error.localizedDescription
            }
        }
    }

    // MARK: - Destination Actions (Chapters & Story Files)

    /// Applies an AI edit to the currently open document through NSTextView's undoable path (⌘Z / ⇧⌘Z).
    private func applyActiveDocumentEdit(newBody: String, newCursorOffset: Int) {
        guard let doc = activeDocument else { return }
        switch doc {
        case .chapter:
            undoableEditSerial += 1
            chapterBody = newBody
            cursorOffset = newCursorOffset
            pendingTextCursorUpdate = newCursorOffset
            chapterDirty = true
            _ = saveChapterNow()
        case .auxiliary:
            auxiliaryUndoableEditSerial += 1
            auxiliaryBody = newBody
            auxiliaryCursorOffset = newCursorOffset
            pendingAuxiliaryCursorUpdate = newCursorOffset
            auxiliaryDirty = true
            _ = saveAuxiliaryNow()
        }
    }

    func insertContinueProse(_ text: String) {
        guard let doc = activeDocument else {
            presentError("No Open File", "Open a chapter or story file before inserting text.")
            return
        }
        let sameDoc = continueSession.capturedDocumentURL == nil || continueSession.capturedDocumentURL == doc.url
        let targetOffset = (coworkerTab == .continueProse && sameDoc)
            ? (continueSession.capturedCursorOffset ?? activeCursorOffset)
            : activeCursorOffset
        let res = ParagraphContext.insert(text, into: activeBody, atUTF16Offset: targetOffset)
        applyActiveDocumentEdit(newBody: res.updated, newCursorOffset: res.newCursorOffset)
        if coworkerTab == .continueProse {
            continueSession.capturedDocumentURL = doc.url
            continueSession.capturedCursorOffset = res.newCursorOffset
        }
        let lc = ParagraphContext.lineAndColumn(in: res.updated, utf16Offset: res.newCursorOffset)
        showFeedback("Inserted at line \(lc.line)")
    }

    func replaceSelectionWithSuggest(_ text: String) {
        guard activeDocument != nil else { return }
        if let targetRange = resolvedSuggestTargetRange(),
           let res = ParagraphContext.replace(range: targetRange, in: activeBody, with: text) {
            applyActiveDocumentEdit(newBody: res.updated, newCursorOffset: res.newCursorOffset)
            selectionSnapshot = nil
            auxiliarySelectionSnapshot = nil
            suggestSession.capturedSelection = nil
            showFeedback("Replaced selected passage")
        } else {
            // §5.3: if selection is gone, fall back to insert-at-cursor.
            let res = ParagraphContext.insert(text, into: activeBody, atUTF16Offset: activeCursorOffset)
            applyActiveDocumentEdit(newBody: res.updated, newCursorOffset: res.newCursorOffset)
            showFeedback("Target passage changed — inserted at cursor")
        }
    }

    func insertAfterSelectionWithSuggest(_ text: String) {
        guard activeDocument != nil else { return }
        let fallbackOffset = activeCursorOffset
        if let targetRange = resolvedSuggestTargetRange(),
           let res = ParagraphContext.insertAfter(range: targetRange, in: activeBody, text: text) {
            applyActiveDocumentEdit(newBody: res.updated, newCursorOffset: res.newCursorOffset)
            showFeedback("Inserted suggestion after selection")
        } else {
            let res = ParagraphContext.insert(text, into: activeBody, atUTF16Offset: fallbackOffset)
            applyActiveDocumentEdit(newBody: res.updated, newCursorOffset: res.newCursorOffset)
            showFeedback("Inserted suggestion at cursor")
        }
    }

    private func resolvedSuggestTargetRange() -> NSRange? {
        let ns = activeBody as NSString
        let sameDoc = suggestSession.capturedDocumentURL == nil || suggestSession.capturedDocumentURL == activeDocument?.url
        if sameDoc, let cap = suggestSession.capturedSelection {
            let r = cap.range
            if r.location != NSNotFound,
               r.location >= 0,
               r.location + r.length <= ns.length,
               ns.substring(with: r) == cap.text {
                return r
            }
        }
        if let live = activeSelectionSnapshot, !live.text.isEmpty {
            let r = live.range
            if r.location != NSNotFound,
               r.location >= 0,
               r.location + r.length <= ns.length {
                return r
            }
        }
        return nil
    }

    func stashNotes(_ text: String) {
        guard let root else { return }
        if currentAuxiliary?.url.lastPathComponent == "suggestions.md" && currentAuxiliary?.area == .notes && auxiliaryDirty {
            _ = saveAuxiliaryNow()
        }
        do {
            try FileAppend.append(project: root, relativePath: "notes/suggestions.md", header: stamp(), body: text)
            reloadAllIndices()
            if currentAuxiliary?.url.lastPathComponent == "suggestions.md" && currentAuxiliary?.area == .notes,
               let reloaded = try? String(contentsOf: currentAuxiliary!.url, encoding: .utf8) {
                auxiliaryUndoableEditSerial += 1
                auxiliaryBody = reloaded
                auxiliaryDirty = false
                saveStatus = .saved(Date())
            }
            showFeedback("Saved to notes/suggestions.md")
        } catch {
            aiError = "Failed to save note: \(error.localizedDescription)"
            presentError("Save Note Failed", error.localizedDescription)
        }
    }

    func stashInspiration(_ text: String, from action: CoworkerAction) {
        guard action.allowsInspiration else { return }
        guard let root else { return }
        if currentAuxiliary?.url.lastPathComponent == "bank.md" && currentAuxiliary?.area == .inspiration && auxiliaryDirty {
            _ = saveAuxiliaryNow()
        }
        do {
            try FileAppend.append(project: root, relativePath: "inspiration/bank.md", header: stamp(), body: text)
            reloadAllIndices()
            if currentAuxiliary?.url.lastPathComponent == "bank.md" && currentAuxiliary?.area == .inspiration,
               let reloaded = try? String(contentsOf: currentAuxiliary!.url, encoding: .utf8) {
                auxiliaryUndoableEditSerial += 1
                auxiliaryBody = reloaded
                auxiliaryDirty = false
                saveStatus = .saved(Date())
            }
            showFeedback("Saved to inspiration/bank.md")
        } catch {
            aiError = "Failed to save inspiration: \(error.localizedDescription)"
            presentError("Save Inspiration Failed", error.localizedDescription)
        }
    }

    // MARK: - Cursor & Selection Updates

    func updateEditorState(cursorOffset: Int, selectionRange: NSRange?) {
        self.cursorOffset = cursorOffset
        if let range = selectionRange, range.length > 0,
           let ctx = ParagraphContext.around(full: chapterBody, nsRange: range) {
            selectionSnapshot = SelectionContextSnapshot(
                range: range,
                text: ctx.text,
                above: ctx.above,
                below: ctx.below
            )
        } else {
            selectionSnapshot = nil
        }
    }

    func updateAuxiliaryEditorState(cursorOffset: Int, selectionRange: NSRange?) {
        self.auxiliaryCursorOffset = cursorOffset
        if let range = selectionRange, range.length > 0,
           let ctx = ParagraphContext.around(full: auxiliaryBody, nsRange: range) {
            auxiliarySelectionSnapshot = SelectionContextSnapshot(
                range: range,
                text: ctx.text,
                above: ctx.above,
                below: ctx.below
            )
        } else {
            auxiliarySelectionSnapshot = nil
        }
    }

    private func stamp() -> String {
        let label = activeTargetBadgeLabel ?? currentChapter?.title ?? "—"
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withInternetDateTime]
        return "## \(df.string(from: Date())) · \(label)"
    }

    func showFeedback(_ message: String) {
        actionFeedback = message
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled {
                self?.actionFeedback = nil
            }
        }
    }
}
