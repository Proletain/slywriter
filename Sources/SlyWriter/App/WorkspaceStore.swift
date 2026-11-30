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
        case .alreadyExists(let name): return "A file named \"\(name)\" already exists."
        case .operationFailed(let msg): return msg
        }
    }
}

struct PendingSwitchRequest: Identifiable, Equatable {
    let id = UUID()
    enum Target: Equatable {
        case chapter(Chapter)
        case auxiliary(ProjectFileItem)
        case openProject(URL)
        case closeProject
    }
    let target: Target
    let errorMessage: String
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
    @Published var chapters: [Chapter] = []
    @Published var chapterMetrics: [URL: TextMetrics] = [:]
    @Published var areaFiles: [ProjectArea: [ProjectFileItem]] = [:]

    @Published var activeDocument: ActiveDocument?
    @Published var currentChapter: Chapter?
    @Published var chapterBody = ""
    @Published var currentAuxiliary: ProjectFileItem?
    @Published var auxiliaryBody = ""

    @Published var saveStatus: SaveStatus = .idle
    @Published var pendingSwitch: PendingSwitchRequest?

    @Published var memoryBody = ""
    @Published var memorySaveStatus: SaveStatus = .idle
    @Published var memoryProposal: MemoryProposal?
    @Published var memoryBusy = false
    @Published var memoryError: String?

    @Published var ai = AISettings.load()
    @Published var steering = Steering()
    @Published var coworkerTab: CoworkerAction = .continueProse
    @Published var continueSession = DraftSession()
    @Published var suggestSession = DraftSession()
    @Published var busy = false
    @Published var aiError: String?
    @Published var actionFeedback: String?

    @Published var cursorOffset: Int = 0
    @Published var selectionSnapshot: SelectionContextSnapshot?
    @Published var pendingTextCursorUpdate: Int?
    @Published var undoableEditSerial = 0

    @Published var openFolderSignal = 0
    @Published var showMemorySheet = false
    @Published var showPromptPreview = false

    private var bag = Set<AnyCancellable>()
    private let client = CompletionClient()
    private var activeAITask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var isLoadingDocument = false
    private var chapterDirty = false
    private var auxiliaryDirty = false

    init() {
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
    }

    var root: URL? { project?.root }

    var activeSession: DraftSession {
        coworkerTab == .continueProse ? continueSession : suggestSession
    }

    var hasAPIKey: Bool {
        if ai.providerID == "ollama" { return true }
        guard let k = APIKeyVault.load(provider: ai.providerID) else { return false }
        return !k.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var cursorLineColumn: (line: Int, column: Int) {
        ParagraphContext.lineAndColumn(in: chapterBody, utf16Offset: cursorOffset)
    }

    func requestOpenFolder() { openFolderSignal += 1 }

    // MARK: - Project & File Navigation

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
            let opened = try NovelProject.open(url)
            applyOpenedProject(opened)
        } catch {
            showFeedback("Open failed: \(error.localizedDescription)")
        }
    }

    /// Creates a sample novel as a new folder inside the library location and opens it.
    func createSampleProject() async {
        if project != nil, !flushAllPendingSaves() { return }
        do {
            try FileManager.default.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
            let url = NovelLibrary.uniqueFolder(named: "Sample Novel", in: libraryRoot)
            try ProjectBootstrap.createSampleNovel(at: url)
            applyOpenedProject(try NovelProject.open(url))
            showFeedback("Sample novel created in \(libraryRoot.lastPathComponent)")
        } catch {
            showFeedback("Sample setup failed: \(error.localizedDescription)")
        }
    }

    func refreshLibrary() {
        novels = NovelLibrary.scan(root: libraryRoot, recents: NovelLibrary.loadRecents())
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
        chapterMetrics = [:]
        areaFiles = [:]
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
        continueSession.reset()
        suggestSession.reset()
        steering = Steering()
        memoryProposal = nil
        saveStatus = .idle
    }

    private func applyOpenedProject(_ opened: NovelProject) {
        cancelAI()
        resetWorkspaceState()
        project = opened
        NovelLibrary.recordOpened(opened.root)

        reloadAllIndices()
        loadMemory()
        if let first = chapters.first {
            _ = loadChapter(first)
        }
    }

    func reloadAllIndices() {
        guard let root else { return }
        chapters = ChapterIndex.list(in: root)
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
        if item.area == .memory && item.url.lastPathComponent == "chart.md" {
            // Allow opening in inline editor too, while syncing memoryBody
            loadMemory()
        }
        if activeDocument == .auxiliary(item) { return }
        if !forceDiscard && !flushAllPendingSaves() {
            if case .failed(let msg) = saveStatus {
                pendingSwitch = PendingSwitchRequest(target: .auxiliary(item), errorMessage: msg)
            }
            return
        }
        _ = loadAuxiliaryFile(item)
    }

    func returnToActiveChapter() {
        guard let ch = currentChapter else { return }
        if case .chapter(ch) = activeDocument { return }
        if !flushAllPendingSaves() { return }
        activeDocument = .chapter(ch)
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
            saveStatus = .failed("Could not read \(chapter.url.lastPathComponent): \(error.localizedDescription)")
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
            saveStatus = .saved(Date())
            return true
        } catch {
            isLoadingDocument = false
            saveStatus = .failed("Could not read \(item.displayName): \(error.localizedDescription)")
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
        guard let root else { return }
        if !flushAllPendingSaves() { return }
        let url = ChapterIndex.nextChapterURL(root: root, chapters: chapters)
        let title = url.deletingPathExtension().lastPathComponent.capitalized
        do {
            try "# \(title)\n\n".write(to: url, atomically: true, encoding: .utf8)
            reloadAllIndices()
            if let ch = chapters.first(where: { $0.url == url }) {
                _ = loadChapter(ch)
            }
            showFeedback("Created \(url.lastPathComponent)")
        } catch {
            saveStatus = .failed("Failed to create chapter: \(error.localizedDescription)")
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
        }
    }

    // MARK: - Sidebar File Operations (§2.1, §3.4)

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyPath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        showFeedback("Copied path")
    }

    func newChapterAfter(_ chapter: Chapter) {
        guard let root else { return }
        if !flushAllPendingSaves() { return }
        let targetURL: URL
        if let idx = chapter.index {
            let candidate = root.appendingPathComponent("chapters/chapter \(idx + 1).md")
            targetURL = FileManager.default.fileExists(atPath: candidate.path)
                ? ChapterIndex.nextChapterURL(root: root, chapters: chapters)
                : candidate
        } else {
            targetURL = ChapterIndex.nextChapterURL(root: root, chapters: chapters)
        }
        let title = targetURL.deletingPathExtension().lastPathComponent.capitalized
        do {
            try "# \(title)\n\n".write(to: targetURL, atomically: true, encoding: .utf8)
            reloadAllIndices()
            if let ch = chapters.first(where: { $0.url == targetURL }) {
                _ = loadChapter(ch)
            }
            showFeedback("Created \(targetURL.lastPathComponent)")
        } catch {
            saveStatus = .failed("Failed to create chapter: \(error.localizedDescription)")
        }
    }

    func renameChapter(_ chapter: Chapter, newTitle: String) throws {
        guard let root else { return }
        try validateFilenameComponent(newTitle, allowEmpty: ChapterIndex.splitName(chapter.url.deletingPathExtension().lastPathComponent).hasNumericPrefix)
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

        // Rename matching scene file if present (D-01 / §2.1 #3)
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
        memorySaveStatus = .saved(Date())
    }

    @discardableResult
    func saveMemory() -> Bool {
        guard let root else { return false }
        let url = root.appendingPathComponent("memory/chart.md")
        memorySaveStatus = .saving
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try memoryBody.write(to: url, atomically: true, encoding: .utf8)
            memorySaveStatus = .saved(Date())
            if currentAuxiliary?.url == url {
                isLoadingDocument = true
                auxiliaryBody = memoryBody
                auxiliaryDirty = false
                isLoadingDocument = false
            }
            reloadAllIndices()
            showFeedback("Saved memory chart")
            return true
        } catch {
            memorySaveStatus = .failed(error.localizedDescription)
            return false
        }
    }

    func proposeMemoryUpdate() async {
        guard let root else { return }
        guard hasAPIKey else {
            memoryError = "Add an API key in Settings (⌘,) first."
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
        do {
            let raw = try await client.complete(
                messages: PromptAssembler.memoryRegen(root: root, currentChart: memoryBody, excerpt: excerpt),
                settings: ai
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

    // MARK: - Cowriter AI Actions

    func previewBundle(for action: CoworkerAction) -> PromptBundle? {
        guard let root else { return nil }
        let session = action == .continueProse ? continueSession : suggestSession
        let selSnap = action == .suggestOnSelection ? (selectionSnapshot ?? session.capturedSelection) : nil
        let targetCursor = session.capturedCursorOffset ?? cursorOffset
        let input = PromptAssembler.Input(
            root: root,
            action: action,
            chapter: chapterBody,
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
        guard currentChapter != nil else {
            aiError = "Open a chapter first."
            return
        }
        coworkerTab = .continueProse
        continueSession.reset()
        continueSession.capturedCursorOffset = cursorOffset
        runAI(action: .continueProse, session: continueSession)
    }

    func suggestOnSelection() {
        guard currentChapter != nil else {
            aiError = "Open a chapter first."
            return
        }
        guard let snap = selectionSnapshot, !snap.text.isEmpty else {
            aiError = "Highlight a passage in the chapter editor first."
            return
        }
        coworkerTab = .suggestOnSelection
        suggestSession.reset()
        suggestSession.capturedSelection = snap
        runAI(action: .suggestOnSelection, session: suggestSession)
    }

    func regenerate(for action: CoworkerAction) {
        let session = action == .continueProse ? continueSession : suggestSession
        if action == .continueProse && session.capturedCursorOffset == nil {
            session.capturedCursorOffset = cursorOffset
        }
        if action == .suggestOnSelection && session.capturedSelection == nil {
            guard let snap = selectionSnapshot, !snap.text.isEmpty else {
                aiError = "Highlight a passage in the chapter editor first."
                return
            }
            session.capturedSelection = snap
        }
        runAI(action: action, session: session)
    }

    func steer(_ line: String, for action: CoworkerAction) {
        let session = action == .continueProse ? continueSession : suggestSession
        session.appendSteer(line)
        regenerate(for: action)
    }

    func cancelAI() {
        activeAITask?.cancel()
        activeAITask = nil
        busy = false
    }

    private func runAI(action: CoworkerAction, session: DraftSession) {
        guard let root else { return }
        guard hasAPIKey else {
            aiError = "No API key configured for \(ProviderProfile.find(ai.providerID).label). Open Settings (⌘,)."
            return
        }
        activeAITask?.cancel()
        aiError = nil
        busy = true

        let targetCursor = session.capturedCursorOffset ?? cursorOffset
        let selSnap = action == .suggestOnSelection ? (session.capturedSelection ?? selectionSnapshot) : nil
        let input = PromptAssembler.Input(
            root: root,
            action: action,
            chapter: chapterBody,
            cursorOffset: targetCursor,
            selection: selSnap?.text,
            above: selSnap?.above ?? "",
            below: selSnap?.below ?? "",
            steering: steering,
            steers: session.steerHistory,
            priorDraftProse: session.current?.prose
        )
        let bundle = PromptAssembler.bundle(input)
        let settings = ai

        activeAITask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.busy = false
                self.activeAITask = nil
            }
            do {
                let raw = try await self.client.complete(messages: bundle.messages, settings: settings)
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

    // MARK: - Destination Actions (D4-D7, F4-F6, C4-C5)

    /// Changes the chapter text on behalf of the cowriter. The serial tells the editor to apply
    /// this change through NSTextView's own edit path so it lands on the undo stack (⌘Z / ⇧⌘Z),
    /// instead of replacing the whole string, which would wipe undo history.
    private func applyUndoableBody(_ newBody: String) {
        undoableEditSerial += 1
        chapterBody = newBody
    }

    func insertContinueProse(_ text: String) {
        guard currentChapter != nil else { return }
        let targetOffset = continueSession.capturedCursorOffset ?? cursorOffset
        let res = ParagraphContext.insert(text, into: chapterBody, atUTF16Offset: targetOffset)
        applyUndoableBody(res.updated)
        cursorOffset = res.newCursorOffset
        pendingTextCursorUpdate = res.newCursorOffset
        continueSession.capturedCursorOffset = res.newCursorOffset
        chapterDirty = true
        _ = saveChapterNow()
        let lc = ParagraphContext.lineAndColumn(in: res.updated, utf16Offset: res.newCursorOffset)
        showFeedback("Inserted at line \(lc.line)")
    }

    func replaceSelectionWithSuggest(_ text: String) {
        guard currentChapter != nil else { return }
        guard let targetRange = resolvedSuggestTargetRange() else {
            aiError = "Could not locate the original selected passage (chapter text changed). Select the target passage again or use Insert After."
            return
        }
        guard let res = ParagraphContext.replace(range: targetRange, in: chapterBody, with: text) else {
            aiError = "Selection range is no longer valid."
            return
        }
        applyUndoableBody(res.updated)
        cursorOffset = res.newCursorOffset
        pendingTextCursorUpdate = res.newCursorOffset
        selectionSnapshot = nil
        suggestSession.capturedSelection = nil
        chapterDirty = true
        _ = saveChapterNow()
        showFeedback("Replaced selected passage")
    }

    func insertAfterSelectionWithSuggest(_ text: String) {
        guard currentChapter != nil else { return }
        let fallbackOffset = cursorOffset
        if let targetRange = resolvedSuggestTargetRange(),
           let res = ParagraphContext.insertAfter(range: targetRange, in: chapterBody, text: text) {
            applyUndoableBody(res.updated)
            cursorOffset = res.newCursorOffset
            pendingTextCursorUpdate = res.newCursorOffset
            chapterDirty = true
            _ = saveChapterNow()
            showFeedback("Inserted suggestion after selection")
        } else {
            let res = ParagraphContext.insert(text, into: chapterBody, atUTF16Offset: fallbackOffset)
            applyUndoableBody(res.updated)
            cursorOffset = res.newCursorOffset
            pendingTextCursorUpdate = res.newCursorOffset
            chapterDirty = true
            _ = saveChapterNow()
            showFeedback("Inserted suggestion at cursor")
        }
    }

    private func resolvedSuggestTargetRange() -> NSRange? {
        let ns = chapterBody as NSString
        if let cap = suggestSession.capturedSelection {
            let r = cap.range
            if r.location != NSNotFound,
               r.location >= 0,
               r.location + r.length <= ns.length,
               ns.substring(with: r) == cap.text {
                return r
            }
        }
        if let live = selectionSnapshot, !live.text.isEmpty {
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
        do {
            try FileAppend.append(project: root, relativePath: "notes/suggestions.md", header: stamp(), body: text)
            reloadAllIndices()
            if currentAuxiliary?.url.lastPathComponent == "suggestions.md" && currentAuxiliary?.area == .notes {
                auxiliaryBody = (try? String(contentsOf: currentAuxiliary!.url, encoding: .utf8)) ?? auxiliaryBody
                auxiliaryDirty = false
            }
            showFeedback("Saved to notes/suggestions.md")
        } catch {
            aiError = "Failed to save note: \(error.localizedDescription)"
        }
    }

    func stashInspiration(_ text: String, from action: CoworkerAction) {
        guard action.allowsInspiration else { return }
        guard let root else { return }
        do {
            try FileAppend.append(project: root, relativePath: "inspiration/bank.md", header: stamp(), body: text)
            reloadAllIndices()
            if currentAuxiliary?.url.lastPathComponent == "bank.md" && currentAuxiliary?.area == .inspiration {
                auxiliaryBody = (try? String(contentsOf: currentAuxiliary!.url, encoding: .utf8)) ?? auxiliaryBody
                auxiliaryDirty = false
            }
            showFeedback("Saved to inspiration/bank.md")
        } catch {
            aiError = "Failed to save inspiration: \(error.localizedDescription)"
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

    private func stamp() -> String {
        let ch = currentChapter?.title ?? "—"
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withInternetDateTime]
        return "## \(df.string(from: Date())) · \(ch)"
    }

    private func showFeedback(_ message: String) {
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
