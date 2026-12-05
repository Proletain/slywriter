import Foundation
import AppKit
import SwiftUI
import XCTest
@testable import SlyWriter

final class SlyWriterTests: XCTestCase {
    func testChapterIndexSortingAndParsing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.ensureLayout(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let names = ["chapter 10.md", "chapter 2.md", "第1章.md", "ch.3-storm.md", "epilogue.md"]
        for n in names {
            try "body".write(to: dir.appendingPathComponent("chapters/\(n)"), atomically: true, encoding: .utf8)
        }

        let listed = try ChapterIndex.list(in: dir)
        XCTAssertEqual(listed.map(\.title), ["第1章", "chapter 2", "ch.3-storm", "chapter 10", "epilogue"])
        XCTAssertEqual(ChapterIndex.nextChapterURL(root: dir, chapters: listed).lastPathComponent, "chapter 11.md")
    }

    func testCursorContextAndInsertionAtMidChapter() {
        let chapter = "Paragraph one.\n\nParagraph three."
        let offset = ("Paragraph one." as NSString).length

        let marked = ParagraphContext.withCursor(chapter, utf16Offset: offset)
        XCTAssertEqual(marked, "Paragraph one.<<<CURSOR>>>\n\nParagraph three.")

        let res = ParagraphContext.insert("Paragraph two.", into: chapter, atUTF16Offset: offset)
        XCTAssertEqual(res.updated, "Paragraph one.\n\nParagraph two.\n\nParagraph three.")
        XCTAssertEqual(res.newCursorOffset, ("Paragraph one.\n\nParagraph two." as NSString).length)
    }

    func testSelectionContextHandlesDuplicateOccurrencesByRange() {
        let chapter = "First.\n\nShe smiled.\n\nMiddle.\n\nShe smiled.\n\nLast."
        let ns = chapter as NSString
        let secondRange = ns.range(of: "She smiled.", options: .backwards)
        let ctx = ParagraphContext.around(full: chapter, nsRange: secondRange, radius: 1)
        XCTAssertNotNil(ctx)
        XCTAssertEqual(ctx?.text, "She smiled.")
        XCTAssertEqual(ctx?.above, "Middle.")
        XCTAssertEqual(ctx?.below, "Last.")

        let replaced = ParagraphContext.replace(range: secondRange, in: chapter, with: "She frowned.")
        XCTAssertEqual(replaced?.updated, "First.\n\nShe smiled.\n\nMiddle.\n\nShe frowned.\n\nLast.")
    }

    func testCoTStripExtractsThinkingAndProse() {
        let raw = "<thinking>Plan the beat carefully.</thinking>\n\nThe lantern flickered."
        let parsed = CoTStrip.parse(from: raw)
        XCTAssertEqual(parsed.thinking, "Plan the beat carefully.")
        XCTAssertEqual(parsed.prose, "The lantern flickered.")
    }

    func testLorebookMatchesKeywordsAndSortsByPriority() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.ensureLayout(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        try """
        ---
        keys: [rain, storm]
        priority: 5
        ---

        Rain lore.
        """.write(to: dir.appendingPathComponent("worldbook/rain.md"), atomically: true, encoding: .utf8)

        try """
        ---
        keys: [harbor]
        priority: 10
        ---

        Harbor lore.
        """.write(to: dir.appendingPathComponent("worldbook/harbor.md"), atomically: true, encoding: .utf8)

        let hits = Lorebook.matchedEntries(root: dir, in: "Rain fell over the quiet harbor.")
        XCTAssertEqual(hits.map(\.title), ["harbor", "rain"])
    }

    func testPromptAssemblerPlacesSystemBeforeSteersAndUsesCursor() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.ensureLayout(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let bundle = PromptAssembler.bundle(.init(
            root: dir,
            action: .continueProse,
            chapter: "Line one.\n\nLine three.",
            cursorOffset: ("Line one." as NSString).length,
            selection: nil,
            above: "",
            below: "",
            steering: Steering(text: "Keep it terse\n\nEnter quietly"),
            steers: ["Make it darker"],
            priorDraftProse: "Draft A"
        ))

        XCTAssertEqual(bundle.messages.first?.role, .system)
        XCTAssertTrue(bundle.messages.first?.content.contains("Keep it terse\n\nEnter quietly") == true)
        XCTAssertFalse(bundle.messages.first?.content.contains("**Guide:**") == true)
        XCTAssertFalse(bundle.messages.first?.content.contains("**Plan:**") == true)
        XCTAssertTrue(bundle.messages[1].content.contains("Line one.<<<CURSOR>>>"))
        XCTAssertEqual(bundle.messages.last?.role, .user)
        XCTAssertTrue(bundle.messages.last?.content.contains("Make it darker") == true)
    }

    func testMemoryDiffIdentifiesAddedModifiedAndRemovedRows() {
        let current = """
        ---
        version: 1
        ---

        # Story memory

        | id | type | subject | fact | chapter | status |
        |----|------|---------|------|---------|--------|
        | 1 | char | Elena | Arrived in town | ch1 | active |
        | 2 | prop | Key | Brass key lost | ch1 | open |
        """

        let proposed = """
        ```markdown
        ---
        version: 1
        ---

        # Story memory

        | id | type | subject | fact | chapter | status |
        |----|------|---------|------|---------|--------|
        | 1 | char | Elena | Arrived in town | ch1 | active |
        | 2 | prop | Key | Found under floorboards | ch2 | resolved |
        | 3 | threat | Flood | Dam cracking | ch2 | active |
        ```
        """

        let proposal = MemoryDiff.buildProposal(current: current, proposedRaw: proposed)
        XCTAssertEqual(proposal.addedCount, 1)
        XCTAssertEqual(proposal.modifiedCount, 1)
        XCTAssertEqual(proposal.removedCount, 0)
        XCTAssertTrue(proposal.hasChanges)
    }

    @MainActor
    func testWorkspaceStoreTransitionsAndDestinationRules() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        XCTAssertNotNil(ws.currentChapter)

        // Edit chapter, switch to auxiliary file, ensure chapter edits flushed to disk
        ws.chapterBody = "# Chapter 1\n\nEdited body."
        let noteItems = ws.areaFiles[.notes] ?? []
        let firstNote = try XCTUnwrap(noteItems.first)
        ws.selectAuxiliaryFile(firstNote)

        let diskChapter = try String(contentsOf: ws.currentChapter!.url, encoding: .utf8)
        XCTAssertEqual(diskChapter, "# Chapter 1\n\nEdited body.")
        XCTAssertEqual(ws.activeDocument, .auxiliary(firstNote))

        // Return to chapter & test Continue insertion at cursor
        ws.returnToActiveChapter()
        XCTAssertTrue(ws.activeDocument?.isChapter == true)
        ws.cursorOffset = ("# Chapter 1" as NSString).length
        ws.insertContinueProse("Inserted opening.")
        XCTAssertTrue(ws.chapterBody.contains("# Chapter 1\n\nInserted opening.\n\nEdited body."))

        // Inspiration blocked for Suggest action
        let bankURL = dir.appendingPathComponent("inspiration/bank.md")
        let beforeBank = try String(contentsOf: bankURL, encoding: .utf8)
        ws.stashInspiration("Should not be saved", from: .suggestOnSelection)
        let afterBlocked = try String(contentsOf: bankURL, encoding: .utf8)
        XCTAssertEqual(beforeBank, afterBlocked)

        ws.stashInspiration("Saved Continue prose", from: .continueProse)
        let afterAllowed = try String(contentsOf: bankURL, encoding: .utf8)
        XCTAssertTrue(afterAllowed.contains("Saved Continue prose"))
    }

    @MainActor
    func testSuggestReplaceAndInsertAfterAndMemoryReview() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        ws.chapterBody = "Opening line.\n\nOld passage.\n\nClosing line."
        let ns = ws.chapterBody as NSString
        let range = ns.range(of: "Old passage.")
        ws.updateEditorState(cursorOffset: range.location, selectionRange: range)

        let snap = try XCTUnwrap(ws.selectionSnapshot)
        ws.suggestSession.capturedSelection = snap
        ws.replaceSelectionWithSuggest("New vivid passage.")
        XCTAssertEqual(ws.chapterBody, "Opening line.\n\nNew vivid passage.\n\nClosing line.")

        // Test insertAfterSelection
        let ns2 = ws.chapterBody as NSString
        let range2 = ns2.range(of: "New vivid passage.")
        ws.updateEditorState(cursorOffset: range2.location, selectionRange: range2)
        ws.suggestSession.capturedSelection = try XCTUnwrap(ws.selectionSnapshot)
        ws.insertAfterSelectionWithSuggest("Follow-up beat.")
        XCTAssertEqual(ws.chapterBody, "Opening line.\n\nNew vivid passage.\n\nFollow-up beat.\n\nClosing line.")

        // Test reviewed memory proposal apply vs discard
        let memURL = dir.appendingPathComponent("memory/chart.md")
        let initialMem = try String(contentsOf: memURL, encoding: .utf8)
        let proposedRaw = """
        ---
        version: 1
        ---

        # Story memory

        | id | type | subject | fact | chapter | status |
        |----|------|---------|------|---------|--------|
        | 1 | weather | Rain | Storm for three days | ch1 | active |
        """
        ws.memoryProposal = MemoryDiff.buildProposal(current: ws.memoryBody, proposedRaw: proposedRaw)
        XCTAssertEqual(try String(contentsOf: memURL, encoding: .utf8), initialMem)

        ws.applyMemoryProposal()
        XCTAssertNil(ws.memoryProposal)
        let savedMem = try String(contentsOf: memURL, encoding: .utf8)
        XCTAssertTrue(savedMem.contains("Storm for three days"))
    }

    @MainActor
    func testEditorAcceptsFocusAndTypingEverywhere() throws {
        let (scroll, tv) = ChapterTextView.makeEditorScrollView(fontSize: 15)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        scroll.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        scroll.layoutSubtreeIfNeeded()

        XCTAssertTrue(tv.isEditable)
        XCTAssertTrue(tv.acceptsFirstResponder)
        // Empty text: a click in the lower blank area must still land on the text view.
        let clip = scroll.contentView
        let lowPoint = NSPoint(x: 300, y: clip.bounds.height - 20)
        let hit = scroll.hitTest(scroll.convert(lowPoint, from: clip))
        XCTAssertTrue(hit === tv, "click in blank area hit \(String(describing: hit))")

        XCTAssertTrue(window.makeFirstResponder(tv))
        tv.insertText("你好 hello", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(tv.string, "你好 hello")
    }

    func testLibraryScanFindsNovelFoldersAndUsesFolderNameAsSoleTitle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let a = root.appendingPathComponent("Alpha")
        let b = root.appendingPathComponent("男娘风华录")
        try ProjectBootstrap.createSampleNovel(at: a)
        try ProjectBootstrap.ensureLayout(at: b)
        // Even if project.json contains a legacy "title" field, folder name wins (§2.3).
        try #"{"title": "Legacy Ignored Title"}"#.write(to: b.appendingPathComponent("project.json"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Taxes 2025"), withIntermediateDirectories: true)
        try "x".write(to: root.appendingPathComponent("loose.md"), atomically: true, encoding: .utf8)

        let recents = [b.standardizedFileURL.path: Date().addingTimeInterval(3600)]
        let found = try NovelLibrary.scan(root: root, recents: recents)
        XCTAssertEqual(found.map(\.folderName), ["男娘风华录", "Alpha"])
        XCTAssertEqual(found.first?.title, "男娘风华录")
        XCTAssertEqual(found.last?.title, "Alpha")
        XCTAssertEqual(found.last?.chapterCount, 2)

        XCTAssertEqual(NovelLibrary.uniqueFolder(named: "Alpha", in: root).lastPathComponent, "Alpha 2")
        XCTAssertEqual(NovelLibrary.uniqueFolder(named: "alpha", in: root).lastPathComponent, "alpha 2")
        XCTAssertEqual(NovelLibrary.uniqueFolder(named: "Gamma", in: root).lastPathComponent, "Gamma")
    }

    func testLibraryRootDefaultsToSlywriterNovelsAndPersists() throws {
        let suite = UserDefaults(suiteName: "slywriter.tests.\(UUID().uuidString)")!
        XCTAssertEqual(NovelLibrary.loadRoot(suite).standardizedFileURL, NovelLibrary.defaultRoot.standardizedFileURL)
        XCTAssertEqual(NovelLibrary.defaultRoot.lastPathComponent, "SlywriterNovels")
        XCTAssertEqual(NovelLibrary.defaultRoot.deletingLastPathComponent().lastPathComponent, "Documents")

        let custom = URL(fileURLWithPath: "/tmp/my-novels", isDirectory: true)
        NovelLibrary.saveRoot(custom, suite)
        XCTAssertEqual(NovelLibrary.loadRoot(suite).path, "/tmp/my-novels")
        NovelLibrary.saveRoot(NovelLibrary.defaultRoot, suite)
        XCTAssertEqual(NovelLibrary.loadRoot(suite).standardizedFileURL, NovelLibrary.defaultRoot.standardizedFileURL)
    }

    @MainActor
    func testCloseProjectSavesEditsAndReturnsHome() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        let chapterURL = try XCTUnwrap(ws.currentChapter?.url)
        ws.chapterBody = "# Chapter 1\n\nUnsaved when going home."
        ws.closeProject()

        XCTAssertNil(ws.project)
        XCTAssertNil(ws.activeDocument)
        XCTAssertEqual(ws.chapterBody, "")
        XCTAssertEqual(try String(contentsOf: chapterURL, encoding: .utf8), "# Chapter 1\n\nUnsaved when going home.")

        // Reopen from the library list works.
        await ws.open(dir)
        XCTAssertEqual(ws.chapterBody, "# Chapter 1\n\nUnsaved when going home.")
    }

    func testMinimalEditDiff() {
        let e1 = TextDiff.minimalEdit(from: "Hello", to: "Hello world")
        XCTAssertEqual(e1.range, NSRange(location: 5, length: 0))
        XCTAssertEqual(e1.replacement, " world")

        let e2 = TextDiff.minimalEdit(from: "A\n\nOld.\n\nZ", to: "A\n\nNew one.\n\nZ")
        let applied = ("A\n\nOld.\n\nZ" as NSString).replacingCharacters(in: e2.range, with: e2.replacement)
        XCTAssertEqual(applied, "A\n\nNew one.\n\nZ")

        let e3 = TextDiff.minimalEdit(from: "😀a", to: "😃a")
        let applied3 = ("😀a" as NSString).replacingCharacters(in: e3.range, with: e3.replacement)
        XCTAssertEqual(applied3, "😃a")
    }

    @MainActor
    func testUndoRedoCoversTypingAndCowriterInsertions() throws {
        let (scroll, tv) = ChapterTextView.makeEditorScrollView(fontSize: 15)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        XCTAssertTrue(window.makeFirstResponder(tv))
        let um = try XCTUnwrap(tv.undoManager)
        um.groupsByEvent = false

        um.beginUndoGrouping()
        tv.insertText("Hello", replacementRange: NSRange(location: 0, length: 0))
        um.endUndoGrouping()

        um.beginUndoGrouping()
        ChapterTextView.applyUndoableChange(to: tv, newText: "Hello\n\nInserted by AI.", actionName: "Cowriter Edit")
        um.endUndoGrouping()
        XCTAssertEqual(tv.string, "Hello\n\nInserted by AI.")

        um.beginUndoGrouping()
        ChapterTextView.applyUndoableChange(to: tv, newText: "Hello\n\nRewritten by AI.", actionName: "Cowriter Edit")
        um.endUndoGrouping()

        um.undo()
        XCTAssertEqual(tv.string, "Hello\n\nInserted by AI.")
        um.undo()
        XCTAssertEqual(tv.string, "Hello")
        um.redo()
        XCTAssertEqual(tv.string, "Hello\n\nInserted by AI.")
        um.redo()
        XCTAssertEqual(tv.string, "Hello\n\nRewritten by AI.")
        um.undo(); um.undo(); um.undo()
        XCTAssertEqual(tv.string, "")
    }

    @MainActor
    func testUndoThroughHostedSwiftUIEditor() throws {
        final class Model: ObservableObject {
            @Published var text = "Hello"
            @Published var serial = 0
            @Published var pending: Int?
        }
        struct Harness: View {
            @ObservedObject var m: Model
            var body: some View {
                ChapterTextView(text: $m.text, pendingCursorOffset: $m.pending,
                                undoableEditSerial: m.serial) { _, _ in }
                    .frame(width: 600, height: 400)
            }
        }
        func findTV(_ v: NSView) -> NSTextView? {
            if let t = v as? NSTextView { return t }
            for s in v.subviews { if let t = findTV(s) { return t } }
            return nil
        }
        func pump(_ s: TimeInterval = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

        let model = Model()
        let host = NSHostingView(rootView: Harness(m: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        pump()
        let tv = try XCTUnwrap(findTV(host))
        XCTAssertTrue(window.makeFirstResponder(tv))
        XCTAssertEqual(tv.string, "Hello")

        // Simulate the cowriter inserting text (store sets serial + body together).
        model.serial += 1
        model.text = "Hello\n\nAI line."
        model.pending = 15
        pump()
        XCTAssertEqual(tv.string, "Hello\n\nAI line.")
        let um = try XCTUnwrap(tv.undoManager)
        XCTAssertTrue(um.canUndo, "insert must be on the undo stack")
        um.undo()
        pump()
        XCTAssertEqual(tv.string, "Hello")
        XCTAssertEqual(model.text, "Hello", "binding must follow undo")
        um.redo()
        pump()
        XCTAssertEqual(tv.string, "Hello\n\nAI line.")
        XCTAssertEqual(model.text, "Hello\n\nAI line.")
    }

    func testSteeringSceneRoundTripAndLegacyMerge() {
        let s = Steering(text: "Use short sentences.\n\nEnter the tavern.\n\nWet cloak")
        let file = s.sceneFileBody()
        XCTAssertTrue(file.contains("pinned_steering: |"))

        var loaded = Steering()
        loaded.loadSceneFile(file)
        XCTAssertEqual(loaded, s)

        // Legacy scene file migration (D-05: Guide -> Plan -> Ideas)
        let legacy = """
        ---
        pinned_guide: "Terse prose"
        pinned_plan: "Meet the informant"
        pinned_ideas: "Rain on cobblestones"
        ---
        """
        var migrated = Steering()
        migrated.loadSceneFile(legacy)
        XCTAssertEqual(migrated.text, "Terse prose\n\nMeet the informant\n\nRain on cobblestones")
    }

    func testTextMetricsDualStandardCounting() {
        let mixed = TextMetrics.measure("第一章 你好，world！")
        XCTAssertEqual(mixed.cjkChars, 7)
        XCTAssertEqual(mixed.latinWords, 1)
        XCTAssertEqual(mixed.display, "7 字 · 1 word")

        let pureCN = TextMetrics.measure("晨雾弥漫，灯火微明。")
        XCTAssertEqual(pureCN.cjkChars, 10)
        XCTAssertEqual(pureCN.latinWords, 0)
        XCTAssertEqual(pureCN.display, "10 字")

        let pureEN = TextMetrics.measure("Rain fell across the harbor, state-of-the-art and don't stop.")
        XCTAssertEqual(pureEN.cjkChars, 0)
        XCTAssertEqual(pureEN.latinWords, 9)
        XCTAssertEqual(pureEN.display, "9 words")

        let punct = TextMetrics.measure("，。！？、；：“”‘’（）《》")
        XCTAssertEqual(punct.cjkChars, 15)
        XCTAssertEqual(punct.latinWords, 0)
        XCTAssertEqual(punct.display, "15 字")
    }

    func testChapterSplitNameLockedPrefix() {
        let cn = ChapterIndex.splitName("第一章 晨雾")
        XCTAssertEqual(cn.lockedPrefix, "第一章")
        XCTAssertEqual(cn.title, "晨雾")
        XCTAssertEqual(cn.joinedStem(with: "晨光"), "第一章 晨光")

        let en = ChapterIndex.splitName("chapter 2 - 雨夜")
        XCTAssertEqual(en.lockedPrefix, "chapter 2")
        XCTAssertEqual(en.title, "- 雨夜")
        XCTAssertEqual(en.joinedStem(with: "- 雪夜"), "chapter 2 - 雪夜")

        let num = ChapterIndex.splitName("03 开端")
        XCTAssertEqual(num.lockedPrefix, "03")
        XCTAssertEqual(num.title, "开端")
        XCTAssertEqual(num.joinedStem(with: "转折"), "03 转折")

        let unnumbered = ChapterIndex.splitName("序章")
        XCTAssertNil(unnumbered.lockedPrefix)
        XCTAssertEqual(unnumbered.title, "序章")
        XCTAssertEqual(unnumbered.joinedStem(with: "引子"), "引子")
    }

    @MainActor
    func testRenameChapterPreservesOrderAndMovesSceneAndRejectsCollision() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.ensureLayout(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        try "ch1".write(to: dir.appendingPathComponent("chapters/第一章 晨雾.md"), atomically: true, encoding: .utf8)
        try "ch2".write(to: dir.appendingPathComponent("chapters/第2章 夜雨.md"), atomically: true, encoding: .utf8)

        let ws = WorkspaceStore()
        await ws.open(dir)
        let ch1 = try XCTUnwrap(ws.chapters.first)
        XCTAssertEqual(ch1.title, "第一章 晨雾")

        ws.steering.text = "Keep fog motif"
        ws.pinScene()
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("scene/第一章 晨雾.scene.md").path))

        try ws.renameChapter(ch1, newTitle: "晨光")
        XCTAssertEqual(ws.chapters.map(\.title), ["第一章 晨光", "第2章 夜雨"])
        XCTAssertEqual(ws.currentChapter?.title, "第一章 晨光")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("scene/第一章 晨光.scene.md").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("scene/第一章 晨雾.scene.md").path))

        // Invalid character rejection
        XCTAssertThrowsError(try ws.renameChapter(ws.currentChapter!, newTitle: "bad/name"))

        // Collision rejection
        let ch2 = ws.chapters[1]
        try "dup".write(to: dir.appendingPathComponent("chapters/第2章 冲突.md"), atomically: true, encoding: .utf8)
        ws.reloadAllIndices()
        XCTAssertThrowsError(try ws.renameChapter(ch2, newTitle: "冲突"))
    }

    @MainActor
    func testOpenIsReadOnlyAndSurfacesGlobalAlertOnInvalidOrUnreadableFolder() async throws {
        let fm = FileManager.default
        let emptyDir = fm.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString)")
        try fm.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: emptyDir) }

        let ws = WorkspaceStore()
        await ws.open(emptyDir)

        // Opening a non-novel folder writes nothing into it and raises globalAlert (§1.1, §1.2).
        XCTAssertNil(ws.project)
        XCTAssertNotNil(ws.globalAlert)
        let contentsAfterRejectedOpen = try fm.contentsOfDirectory(atPath: emptyDir.path)
        XCTAssertTrue(contentsAfterRejectedOpen.isEmpty)

        // Minimal novel with only chapters/ch1.md: open must NOT create notes/, prompts/, or project.json.
        let minimalDir = fm.temporaryDirectory.appendingPathComponent("minimal-\(UUID().uuidString)")
        try fm.createDirectory(at: minimalDir.appendingPathComponent("chapters"), withIntermediateDirectories: true)
        try "Hello chapter.".write(to: minimalDir.appendingPathComponent("chapters/chapter 1.md"), atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: minimalDir) }

        ws.globalAlert = nil
        await ws.open(minimalDir)
        XCTAssertEqual(ws.project?.title, minimalDir.lastPathComponent)
        XCTAssertFalse(fm.fileExists(atPath: minimalDir.appendingPathComponent("project.json").path))
        XCTAssertFalse(fm.fileExists(atPath: minimalDir.appendingPathComponent("notes").path))

        // Permission error on chapters/ throws instead of returning 0 chapters (§1.4)
        let lockedChapters = minimalDir.appendingPathComponent("chapters")
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedChapters.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedChapters.path) }
        if geteuid() != 0 {
            XCTAssertThrowsError(try ChapterIndex.list(in: minimalDir))
        }
    }

    @MainActor
    func testNovelRenameRestoresChapterAndCursorAndHandlesCaseOnlyAndCollision() async throws {
        let fm = FileManager.default
        let libRoot = fm.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString)")
        try fm.createDirectory(at: libRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: libRoot) }

        let ws = WorkspaceStore()
        ws.libraryRoot = libRoot

        await ws.createNewNovel(title: "harbor story", seedSample: false)
        let initialRoot = try XCTUnwrap(ws.project?.root)
        XCTAssertEqual(ws.project?.title, "harbor story")

        // Add chapter 2, open it, set cursor offset and custom chatContextLimit
        ws.newChapter()
        ws.chapterBody = "0123456789ABCDEFG"
        _ = ws.saveChapterNow()
        let ch2Title = try XCTUnwrap(ws.currentChapter?.title)
        ws.cursorOffset = 10
        ws.chatContextLimit = 7_500

        // 1. Case-only rename ("harbor story" -> "Harbor Story")
        try await ws.renameOpenNovel(to: "Harbor Story")
        XCTAssertEqual(ws.project?.title, "Harbor Story")
        XCTAssertEqual(ws.currentChapter?.title, ch2Title)
        XCTAssertEqual(ws.cursorOffset, 10)
        XCTAssertEqual(ws.chatContextLimit, 7_500)
        XCTAssertFalse(fm.fileExists(atPath: initialRoot.lastPathComponent == "Harbor Story" ? "" : "/nonexistent"))

        // 2. Full rename ("Harbor Story" -> "男娘风华录")
        try await ws.renameOpenNovel(to: "男娘风华录")
        XCTAssertEqual(ws.project?.title, "男娘风华录")
        XCTAssertEqual(ws.currentChapter?.title, ch2Title)
        XCTAssertEqual(ws.cursorOffset, 10)
        XCTAssertEqual(ws.chapterBody, "0123456789ABCDEFG")
        XCTAssertEqual(ws.chatContextLimit, 7_500)

        // 3. Collision check against another novel in libraryRoot
        let other = libRoot.appendingPathComponent("Taken Name")
        _ = try NovelProject.create(at: other, seedSample: false)
        do {
            try await ws.renameOpenNovel(to: "taken name")
            XCTFail("Expected collision error")
        } catch {
            XCTAssertEqual(ws.project?.title, "男娘风华录")
            XCTAssertTrue(fm.fileExists(atPath: libRoot.appendingPathComponent("男娘风华录").path))
        }

        // 4. Renaming from a home card moves the folder and opens the renamed project (§2.4, §7)
        ws.closeProject()
        XCTAssertNil(ws.project)
        let cardSummary = try XCTUnwrap(ws.novels.first(where: { $0.title == "Taken Name" }))
        try await ws.renameLibraryNovel(cardSummary, to: "Renamed From Card")
        XCTAssertEqual(ws.project?.title, "Renamed From Card")
        XCTAssertTrue(fm.fileExists(atPath: libRoot.appendingPathComponent("Renamed From Card").path))
    }

    @MainActor
    func testImportIntoLibraryCopiesOnlyNovelEntries() async throws {
        let fm = FileManager.default
        let fakeDocs = fm.temporaryDirectory.appendingPathComponent("FakeDocs-\(UUID().uuidString)")
        let libRoot = fakeDocs.appendingPathComponent("SlywriterNovels")
        try fm.createDirectory(at: libRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fakeDocs) }

        // Simulate a novel sitting directly at FakeDocs root alongside unrelated folders
        try fm.createDirectory(at: fakeDocs.appendingPathComponent("chapters"), withIntermediateDirectories: true)
        try "# Ch1\n\nRoot manuscript.".write(to: fakeDocs.appendingPathComponent("chapters/chapter 1.md"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: fakeDocs.appendingPathComponent("Taxes 2025"), withIntermediateDirectories: true)
        try "tax".write(to: fakeDocs.appendingPathComponent("Taxes 2025/return.txt"), atomically: true, encoding: .utf8)

        let ws = WorkspaceStore()
        ws.libraryRoot = libRoot
        await ws.open(fakeDocs)
        XCTAssertTrue(ws.isCurrentProjectOutsideLibrary)

        try await ws.importIntoLibrary(sourceRoot: fakeDocs, mode: .copy)
        XCTAssertFalse(ws.isCurrentProjectOutsideLibrary)
        let importedRoot = try XCTUnwrap(ws.project?.root)
        XCTAssertEqual(importedRoot.deletingLastPathComponent().standardizedFileURL, libRoot.standardizedFileURL)
        XCTAssertFalse(fm.fileExists(atPath: importedRoot.appendingPathComponent("Taxes 2025").path))
        XCTAssertTrue(fm.fileExists(atPath: fakeDocs.appendingPathComponent("Taxes 2025/return.txt").path))
        XCTAssertEqual(ws.chapterBody, "# Ch1\n\nRoot manuscript.")
    }

    @MainActor
    func testDraftActionScopeAndSuggestFallback() async throws {
        let draft = "First line.\n\nSecond line."
        XCTAssertEqual(DraftActionScope.resolve(fullText: draft, selectedText: ""), .whole(draft))
        XCTAssertEqual(DraftActionScope.resolve(fullText: draft, selectedText: "   \n "), .whole(draft))
        XCTAssertEqual(DraftActionScope.resolve(fullText: draft, selectedText: draft), .whole(draft))
        XCTAssertEqual(DraftActionScope.resolve(fullText: draft, selectedText: "Second line."), .selection("Second line."))
        XCTAssertTrue(DraftActionScope.resolve(fullText: draft, selectedText: "你好").chipLabel.contains("2 字"))

        // Suggest Replace falls back to insert-at-cursor when original chapter selection changed (§5.3)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = try NovelProject.create(at: dir, seedSample: false)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        ws.chapterBody = "Alpha.\n\nBeta."
        ws.suggestSession.capturedSelection = SelectionContextSnapshot(
            range: NSRange(location: 0, length: 5),
            text: "NonMatchingOldText",
            above: "",
            below: ""
        )
        ws.selectionSnapshot = nil
        ws.cursorOffset = ("Alpha." as NSString).length
        ws.replaceSelectionWithSuggest("Inserted fallback.")
        XCTAssertEqual(ws.chapterBody, "Alpha.\n\nInserted fallback.\n\nBeta.")
    }

    @MainActor
    func testChatPersistenceResumeAndContextSlider() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        var s1 = ChatStore.makeNewSession(now: Date(timeIntervalSince1970: 1_700_000_000))
        s1.title = "Older Chat"
        s1.messages = [ChatTurn(role: .user, content: "Hello")]
        try ChatStore.save(s1, in: dir)

        var s2 = ChatStore.makeNewSession(now: Date(timeIntervalSince1970: 1_700_000_100), existingIDs: [s1.id])
        s2.title = "Latest Chat"
        s2.updatedAt = Date(timeIntervalSince1970: 1_700_000_200)
        s2.messages = [
            ChatTurn(role: .user, content: "Tell me about the rain"),
            ChatTurn(role: .assistant, content: "The storm has lasted three days.")
        ]
        try ChatStore.save(s2, in: dir)

        let ws = WorkspaceStore()
        await ws.open(dir)
        // Automatically resumes latest session (§3.3)
        XCTAssertEqual(ws.activeChatSession?.id, s2.id)
        XCTAssertEqual(ws.chatSessions.map(\.id), [s2.id, s1.id])

        // Context slider caps ONLY manuscript excerpt while keeping memory & worldbook full (§3.4)
        ws.chapterBody = "0123456789ABCDEFGHIJ rain"
        ws.cursorOffset = 20 // right after 'J'
        ws.chatContextLimit = 5

        let bundle = try XCTUnwrap(ws.previewBundle(for: .chat))
        let sys = bundle.messages.first?.content ?? ""
        XCTAssertTrue(sys.contains("FGHIJ"))
        XCTAssertFalse(sys.contains("0123456789ABCDE"))
        XCTAssertTrue(sys.contains("### Story memory"))
        XCTAssertTrue(sys.contains("## Lorebook"))

        // Slider = 0 omits chapter excerpt completely
        ws.chatContextLimit = 0
        let zeroBundle = try XCTUnwrap(ws.previewBundle(for: .chat))
        XCTAssertFalse(zeroBundle.messages.first?.content.contains("### Manuscript Excerpt") == true)
        XCTAssertTrue(zeroBundle.messages.first?.content.contains("### Story memory") == true)

        // New Chat starts empty
        ws.startNewChat()
        XCTAssertTrue(ws.activeChatSession?.messages.isEmpty == true)
    }

    func testMemoryTableParserRoundTripPipeEscapingAndFallback() throws {
        let initial = ProjectBootstrap.DefaultFiles.defaultMemory
        var doc = try MemoryTableParser.parse(initial).get()
        XCTAssertEqual(doc.headers, ["id", "type", "subject", "fact", "chapter", "status"])
        XCTAssertTrue(doc.rows.isEmpty)

        doc.addRow()
        doc.rows[0] = ["1", "char", "Elena", "Carries watch | broken", "ch1", "active"]
        doc.addColumn(named: "notes")
        doc.rows[0][6] = "Key clue"

        let serialized = doc.serialize()
        XCTAssertTrue(serialized.contains("Carries watch \\| broken"))
        XCTAssertTrue(serialized.contains("version: 1"))

        let reparsed = try MemoryTableParser.parse(serialized).get()
        XCTAssertEqual(reparsed.headers.count, 7)
        XCTAssertEqual(reparsed.rows[0][3], "Carries watch | broken")
        XCTAssertEqual(reparsed.rows[0][6], "Key clue")

        // Prose-only and malformed tables fail cleanly so UI falls back to Markdown mode (§4.2)
        let proseOnly = "# Story memory\n\nElena arrived in town during the storm."
        if case .success = MemoryTableParser.parse(proseOnly) {
            XCTFail("Expected prose-only memory file to fall back to Markdown")
        }

        let malformed = """
        | id | subject |
        |----|---------|
        | 1 | too | many | cells |
        """
        if case .success = MemoryTableParser.parse(malformed) {
            XCTFail("Expected mismatched column row to fall back to Markdown")
        }
    }

    @MainActor
    func testStoryFileLoreContinueSuggestAndChatIntegration() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        let originalChapterText = ws.chapterBody

        let wbItems = ws.areaFiles[.worldbook] ?? []
        let heroItem = try XCTUnwrap(wbItems.first(where: { $0.displayName == "hero.md" }))
        ws.selectAuxiliaryFile(heroItem)

        XCTAssertEqual(ws.activeTargetArea, .worldbook)
        XCTAssertEqual(ws.activeTargetName, "hero.md")

        // Ensure hero.md mentions "rain" so rain-omen matches, while hero.md itself is not duplicated in ## Lorebook
        ws.auxiliaryBody = "---\nkeys: [she, 女主]\npriority: 8\n---\n\nWatches the rain from the upper room."
        let endOffset = (ws.auxiliaryBody as NSString).length
        ws.updateAuxiliaryEditorState(cursorOffset: endOffset, selectionRange: nil)

        // 1. Continue prompt on Worldbook file uses Worldbook role guidance & <<<CURSOR>>>
        let continueBundle = try XCTUnwrap(ws.previewBundle(for: .continueProse))
        let sys = continueBundle.messages[0].content
        let usr = continueBundle.messages[1].content
        XCTAssertTrue(sys.contains("Worldbook / Lorebook entry (`hero.md`)"))
        XCTAssertTrue(continueBundle.matchedLorebookTitles.contains("rain-omen"))
        XCTAssertFalse(continueBundle.matchedLorebookTitles.contains("hero"))
        XCTAssertTrue(usr.contains("### Worldbook (hero.md)"))
        XCTAssertTrue(usr.contains("<<<CURSOR>>>"))

        // 2. Insert Continue prose updates hero.md undoably and leaves chapter untouched
        let prevSerial = ws.auxiliaryUndoableEditSerial
        ws.insertContinueProse("Carries a silver key.")
        XCTAssertEqual(ws.auxiliaryUndoableEditSerial, prevSerial + 1)
        XCTAssertTrue(ws.auxiliaryBody.contains("Carries a silver key."))
        XCTAssertEqual(ws.chapterBody, originalChapterText)
        let savedLoreOnDisk = try String(contentsOf: heroItem.url, encoding: .utf8)
        XCTAssertTrue(savedLoreOnDisk.contains("Carries a silver key."))

        // 3. Suggest Replace & Insert After on Worldbook selection
        let nsLore = ws.auxiliaryBody as NSString
        let selRange = nsLore.range(of: "Carries a silver key.")
        ws.updateAuxiliaryEditorState(cursorOffset: selRange.location, selectionRange: selRange)
        let suggestBundle = try XCTUnwrap(ws.previewBundle(for: .suggestOnSelection))
        XCTAssertTrue(suggestBundle.messages[1].content.contains("### Target File: Worldbook (hero.md)"))
        XCTAssertTrue(suggestBundle.messages[1].content.contains("Carries a silver key."))

        ws.suggestSession.capturedDocumentURL = heroItem.url
        ws.suggestSession.capturedSelection = try XCTUnwrap(ws.activeSelectionSnapshot)
        ws.replaceSelectionWithSuggest("Guards a tarnished brass key.")
        XCTAssertTrue(ws.auxiliaryBody.contains("Guards a tarnished brass key."))
        XCTAssertFalse(ws.auxiliaryBody.contains("Carries a silver key."))
        XCTAssertEqual(ws.chapterBody, originalChapterText)

        // 4. Chat excerpt reflects the open Worldbook file
        ws.chatContextLimit = 4_000
        let chatBundle = try XCTUnwrap(ws.previewBundle(for: .chat))
        XCTAssertTrue(chatBundle.messages[0].content.contains("### Active Worldbook Excerpt (hero.md"))
    }

    func testDZMMPresetV1AndV2PayloadsSSEParserAndModelCatalog() throws {
        let profile = ProviderProfile.find("dzmm")
        XCTAssertEqual(profile.label, "DZMM")
        XCTAssertTrue(profile.isThirdPartyProxy)
        XCTAssertEqual(profile.models.first, "x-apex-surge-0505-16k")
        XCTAssertTrue(profile.models.contains("x-apex-dash-0826-128k"))
        XCTAssertTrue(profile.models.contains("nalang-turbo-1115"))

        // Legacy "sillytraven" providerID auto-migrates to "dzmm", and missing maxTokens defaults to 1200
        let legacyJSON = #"{"providerID":"sillytraven","model":"custom-model-v1"}"#.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(AISettings.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.providerID, "dzmm")
        XCTAssertEqual(decodedLegacy.maxTokens, 1_200)
        XCTAssertEqual(decodedLegacy.dzmmMode, .v1OpenAI)
        XCTAssertEqual(decodedLegacy.model, "custom-model-v1")

        // 1. DZMM v1 OpenAI-compatible payload & endpoint
        let v1Settings = AISettings(providerID: "dzmm", model: "x-apex-surge-0505-16k", maxTokens: 800, dzmmMode: .v1OpenAI)
        XCTAssertEqual(
            CompletionClient.resolvedEndpoint(for: v1Settings).absoluteString,
            "https://api.sillytraven.dev/api/ai/v1/chat/completions"
        )
        let pV1 = CompletionClient.makePayload(
            messages: [ChatMessage(role: .user, content: "你好")],
            settings: v1Settings
        )
        XCTAssertEqual(pV1.stream, true)
        XCTAssertEqual(pV1.temperature, 0.7)
        XCTAssertEqual(pV1.max_tokens, 800)
        XCTAssertEqual(pV1.top_p, 0.35)
        XCTAssertEqual(pV1.repetition_penalty, 1.05)

        let pZeroMax = CompletionClient.makePayload(
            messages: [ChatMessage(role: .user, content: "Hi")],
            settings: AISettings(providerID: "dzmm", model: "x-apex-surge-0505-16k", maxTokens: 0)
        )
        let jsonZeroMax = String(data: try JSONEncoder().encode(pZeroMax), encoding: .utf8)!
        XCTAssertFalse(jsonZeroMax.contains("max_tokens"))

        // 2. DZMM v2 Card-Chat endpoint & structured card/context conversion
        let v2Settings = AISettings(providerID: "dzmm", model: "x-apex-surge-0505-16k", maxTokens: 800, dzmmMode: .v2CardChat)
        XCTAssertEqual(
            CompletionClient.resolvedEndpoint(for: v2Settings).absoluteString,
            "https://api.sillytraven.dev/api/ai/v2/chat/completions"
        )
        let sysContent = """
        You are a disciplined literary cowriter.

        ---

        Maintain third-person limited POV.

        ---

        ## Lorebook (matched entries)
        Ailin guards the lighthouse on Shattered Reef.

        ---

        ### Story memory (persistent facts — obey strictly)
        | Key | Value |
        |---|---|
        | Weather | Stormy |
        """
        let cardPayload = CompletionClient.makeDZMMCardPayload(
            messages: [
                ChatMessage(role: .system, content: sysContent),
                ChatMessage(role: .assistant, content: "上一幕刚刚结束。"),
                ChatMessage(role: .user, content: "请继续写下一段。")
            ],
            settings: v2Settings,
            conversationID: "conv_test_01",
            requestID: "req_test_01",
            userID: "user_test_01"
        )
        XCTAssertEqual(cardPayload.style, "standard")
        XCTAssertEqual(cardPayload.conversation_id, "conv_test_01")
        XCTAssertEqual(cardPayload.request_id, "req_test_01")
        XCTAssertEqual(cardPayload.user_id, "user_test_01")
        XCTAssertEqual(cardPayload.temperature, 0.8)
        XCTAssertEqual(cardPayload.max_tokens, 800)
        XCTAssertTrue(cardPayload.card.system_prompt.contains("disciplined literary cowriter"))
        XCTAssertEqual(cardPayload.context.count, 2)
        XCTAssertEqual(cardPayload.context[0].title, "Lorebook (matched entries)")
        XCTAssertTrue(cardPayload.context[0].content.contains("Shattered Reef"))
        XCTAssertEqual(cardPayload.messages.map(\.role), ["assistant", "user"])

        // 3. SSE stream parser & standard JSON fallback
        let sseStream = """
        data: {"choices":[{"delta":{"role":"assistant"}}]}

        data: {"choices":[{"delta":{"content":"海风呼啸着"}}]}

        data: {"choices":[{"delta":{"content":"掠过灯塔。"}}]}

        data: [DONE]
        """.data(using: .utf8)!
        let parsedSSE = try CompletionClient.parseResponse(data: sseStream, contentType: "text/event-stream")
        XCTAssertEqual(parsedSSE, "海风呼啸着掠过灯塔。")

        let plainJSON = #"{"choices":[{"message":{"content":"OK"}}]}"#.data(using: .utf8)!
        XCTAssertEqual(try CompletionClient.parseResponse(data: plainJSON, contentType: "application/json"), "OK")

        // 4. ModelCatalog windows, suffix inference, & authenticated remote model cache
        let suite = UserDefaults(suiteName: "slywriter.catalog.\(UUID().uuidString)")!
        XCTAssertEqual(ModelCatalog.windowSpec(for: "x-apex-surge-0505-16k", defaults: suite).contextWindow, 16_384)
        XCTAssertEqual(ModelCatalog.windowSpec(for: "x-apex-dash-0826-128k", defaults: suite).contextWindow, 131_072)
        XCTAssertFalse(ModelCatalog.windowSpec(for: "x-apex-dash-0826-128k", defaults: suite).isAssumed)
        XCTAssertEqual(ModelCatalog.windowSpec(for: "brand-new-64k", defaults: suite).contextWindow, 65_536)

        let unknownSpec = ModelCatalog.windowSpec(for: "brand-new-unknown-model", defaults: suite)
        XCTAssertEqual(unknownSpec.contextWindow, 16_384)
        XCTAssertTrue(unknownSpec.isAssumed)
        XCTAssertEqual(unknownSpec.formattedWindow, "16K*")

        let endpoints = ModelCatalog.candidateModelEndpoints(customBaseURL: nil).map(\.absoluteString)
        XCTAssertEqual(
            endpoints,
            [
                "https://api.sillytraven.dev/api/ai/v2/models",
                "https://api.sillytraven.dev/api/ai/v1/models"
            ]
        )

        let remotePayload = """
        {
          "data": [
            {"id": "x-apex-surge-0505-16k", "name": "Surge 16K"},
            {"id": "x-apex-omega-64k", "name": "Omega 64K", "context_window": 65536}
          ]
        }
        """.data(using: .utf8)!
        let parsedRemote = try ModelCatalog.parseRemoteModels(from: remotePayload)
        ModelCatalog.saveCachedDZMMModels(parsedRemote, suite)

        let presets = ModelCatalog.presetModels(for: "dzmm", defaults: suite)
        XCTAssertEqual(presets.first, "x-apex-surge-0505-16k")
        XCTAssertTrue(presets.contains("x-apex-omega-64k"))
        XCTAssertEqual(ModelCatalog.windowSpec(for: "x-apex-omega-64k", defaults: suite).contextWindow, 65_536)
    }

    @MainActor
    func testContextWindowGuardWarnsBeforeSendingAndAccepts128KChapter() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)

        // 1. 128K DZMM model comfortably fits a full chapter + memory + worldbook
        ws.ai = AISettings(providerID: "dzmm", model: "x-apex-dash-0826-128k", maxTokens: 4_096)
        ws.chapterBody = String(repeating: "The storm battered the harbor walls. ", count: 800) // ~30k chars (~8.5k tokens)
        let okEstimate = try XCTUnwrap(ws.windowEstimate(for: .continueProse))
        XCTAssertFalse(okEstimate.isOverWindow)
        XCTAssertTrue(okEstimate.badgeText.contains("/ 128K tokens"))

        // 2. Over-window prompt raises pre-send confirmation without mutating chat session on disk
        // Use ollama providerID so hasAPIKey is true without touching Keychain, with a custom unknown model (16K assumed)
        ws.ai = AISettings(providerID: "ollama", model: "custom-small-model", maxTokens: 4_096)
        ws.steering.text = String(repeating: "Detailed worldbuilding steering note. ", count: 1_500) // pushes prompt > 16K tokens

        ws.sendChatMessage("Does this exceed the window?")
        XCTAssertNotNil(ws.pendingOverWindow, "Expected pre-send warning before network call")
        XCTAssertFalse(ws.busy)
        XCTAssertTrue(ws.chatSessions.isEmpty, "Session should not be written before user confirms over-window send")

        ws.cancelOverWindowSend()
        XCTAssertNil(ws.pendingOverWindow)
        XCTAssertEqual(ws.restoredChatDraft, "Does this exceed the window?")
    }

    @MainActor
    func testChatBubblesRenderFullHeightWithoutNestedScrollAndScopeSelection() async throws {
        func collectSubviews<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
            var found: [T] = []
            if let match = root as? T { found.append(match) }
            for sub in root.subviews {
                found.append(contentsOf: collectSubviews(of: type, in: sub))
            }
            return found
        }
        func pump(_ s: TimeInterval = 0.25) {
            RunLoop.main.run(until: Date().addingTimeInterval(s))
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        ws.coworkerTab = .chat

        let longParagraph = "The lantern light trembled across the wet cobblestones as Ailin traced the salt-stained map. "
        let twoThousandCharReply = "KEY_OPENING_PHRASE. " + String(repeating: longParagraph, count: 24) + "\n\nFinal beat at the harbor gate."
        XCTAssertGreaterThan(twoThousandCharReply.count, 2_000)

        var session = ChatStore.makeNewSession()
        session.title = "Harbor Brainstorm"
        session.messages = [
            ChatTurn(role: .user, content: "Give me a detailed harbor beat."),
            ChatTurn(role: .assistant, content: twoThousandCharReply, thinking: "Checking lantern motifs.")
        ]
        try ChatStore.save(session, in: dir)
        ws.selectChatSession(session)

        let host = NSHostingView(rootView: ChatTabView().environmentObject(ws))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 365, height: 680),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        pump(0.35)

        let scrollViews = collectSubviews(of: NSScrollView.self, in: host)
        let bubbleTextViews = collectSubviews(of: IntrinsicBubbleNSTextView.self, in: host)

        XCTAssertEqual(bubbleTextViews.count, 1, "Expected one rendered IntrinsicBubbleNSTextView for the assistant reply")
        let bubbleTV = try XCTUnwrap(bubbleTextViews.first)

        // 1. No nested NSScrollView inside the bubble; its enclosingScrollView is the outer transcript ScrollView (distinct from the composer's NSScrollView)
        let composerScroll = collectSubviews(of: ChatComposerNSTextView.self, in: host).first?.enclosingScrollView
        let transcriptScrollViews = scrollViews.filter { $0 !== composerScroll }
        XCTAssertTrue(collectSubviews(of: NSScrollView.self, in: bubbleTV).isEmpty)
        XCTAssertEqual(transcriptScrollViews.count, 1, "Transcript must have only one scroll surface (no nested bubble scroller)")
        XCTAssertTrue(bubbleTV.enclosingScrollView === transcriptScrollViews.first)

        // 2. 2,000+ char reply expands to its full laid-out height (well above the old 280pt cap)
        XCTAssertGreaterThan(bubbleTV.frame.height, 500, "Long reply must render in full without 280pt height cap")

        // 3. Selecting text inside the bubble scopes actions (e.g. Insert at Cursor) to that selection only
        let targetPhrase = "KEY_OPENING_PHRASE."
        let range = (bubbleTV.string as NSString).range(of: targetPhrase)
        XCTAssertNotEqual(range.location, NSNotFound)
        bubbleTV.setSelectedRange(range)
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: bubbleTV)
        pump(0.05)

        let menu = try XCTUnwrap(bubbleTV.menu)
        let insertItem = try XCTUnwrap(menu.items.first(where: { $0.title == "Insert at Cursor" }))
        _ = insertItem.target?.perform(insertItem.action)
        pump(0.05)

        XCTAssertTrue(ws.chapterBody.contains(targetPhrase))
        XCTAssertFalse(ws.chapterBody.contains("Final beat at the harbor gate."), "Only the selected phrase should be inserted")
        XCTAssertEqual(bubbleTV.selectedRange().length, 0, "Selection should clear after action")
    }

    @MainActor
    func testChatErrorBubbleAndRetryWithoutDuplicatingUserTurn() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        ws.ai = AISettings(providerID: "ollama", model: "qwen2.5", maxTokens: 800)

        var attempt = 0
        ws.client.transportOverride = { _, _, _ in
            attempt += 1
            if attempt == 1 {
                throw CompletionClient.ClientError.http("HTTP 502: Bad Gateway")
            }
            return "<think>Replanning beat</think>The foghorn sounded twice across the pier."
        }

        // First attempt fails -> sets chatError, keeps user turn on session
        ws.sendChatMessage("What happens at the pier?")
        for _ in 0 ..< 30 where ws.isChatBusy {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertEqual(attempt, 1)
        XCTAssertNotNil(ws.chatError)
        XCTAssertEqual(ws.activeChatSession?.messages.count, 1)
        XCTAssertEqual(ws.activeChatSession?.messages.first?.role, .user)

        // Retry succeeds -> clears chatError, appends assistant reply without duplicating user turn
        ws.retryLastChat()
        for _ in 0 ..< 30 where ws.isChatBusy {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertEqual(attempt, 2)
        XCTAssertNil(ws.chatError)
        XCTAssertEqual(ws.activeChatSession?.messages.count, 2)
        XCTAssertEqual(ws.activeChatSession?.messages.first?.role, .user)
        XCTAssertEqual(ws.activeChatSession?.messages.last?.role, .assistant)
        XCTAssertEqual(ws.activeChatSession?.messages.last?.content, "The foghorn sounded twice across the pier.")
        XCTAssertEqual(ws.activeChatSession?.messages.last?.thinking, "Replanning beat")
    }

    @MainActor
    func testWindowLifecycleCloseFlushSaveFailureAndDockReopen() async throws {
        func pump(_ s: TimeInterval = 0.08) {
            RunLoop.main.run(until: Date().addingTimeInterval(s))
        }

        let coord = MainWindowCoordinator.shared
        coord.resetForTesting()
        defer { coord.resetForTesting() }

        let appDelegate = SlyWriterAppDelegate()
        XCTAssertFalse(
            appDelegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared),
            "⌘W closing the last window must never terminate the app"
        )

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        let chapterURL = try XCTUnwrap(ws.currentChapter?.url)

        // Single-window scene simulator mirroring SwiftUI Window("slywriter", id: "main")
        var createdMainWindows: [NSWindow] = []
        let presentSingleMainWindow: () -> NSWindow = {
            if let existing = createdMainWindows.first(where: { $0.isVisible || $0.isMiniaturized }) {
                return existing
            }
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            w.isReleasedWhenClosed = false
            let title = ws.project.map { "slywriter — \($0.title)" } ?? "slywriter"
            coord.attach(window: w, workspace: ws, title: title)
            w.makeKeyAndOrderFront(nil)
            createdMainWindows.append(w)
            return w
        }
        coord.openWindowAction = { id in
            XCTAssertEqual(id, MainWindowCoordinator.mainWindowID)
            _ = presentSingleMainWindow()
        }
        defer {
            for w in createdMainWindows { w.orderOut(nil) }
        }

        // 1. Make an unsaved edit and press ⌘W (performClose) -> flushes to disk, resets to Home, closes window
        let win1 = presentSingleMainWindow()
        XCTAssertTrue(win1.isVisible)
        ws.chapterBody += "\n\nFLUSHED_BEFORE_CMD_W."
        win1.performClose(nil)
        pump()

        XCTAssertFalse(win1.isVisible, "Main window should close on ⌘W")
        XCTAssertNil(ws.project, "Closing window ends session so reopen lands at Home")
        let diskAfterClose = try String(contentsOf: chapterURL, encoding: .utf8)
        XCTAssertTrue(diskAfterClose.contains("FLUSHED_BEFORE_CMD_W."))

        // 2. Settings window open + main window closed -> Dock click (hasVisibleWindows: true) restores main window at Home
        let settingsWindow = NSWindow(
            contentRect: NSRect(x: 50, y: 50, width: 520, height: 380),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.makeKeyAndOrderFront(nil)
        defer { settingsWindow.orderOut(nil) }

        _ = appDelegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: true)
        pump()

        let win2 = try XCTUnwrap(coord.findMainWindow())
        XCTAssertTrue(win2.isVisible, "Dock click must restore main window even when Settings window is visible")
        XCTAssertNil(ws.project, "Reopened main window starts at Home")

        // 3. Repeated ⌘W / Dock cycles never accumulate multiple visible main windows
        for _ in 0 ..< 3 {
            coord.findMainWindow()?.performClose(nil)
            pump(0.03)
            XCTAssertNil(coord.findMainWindow())
            _ = appDelegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false)
            pump(0.03)
            let visibleMains = createdMainWindows.filter { $0.isVisible }
            XCTAssertEqual(visibleMains.count, 1, "At most one main window may be visible after repeated ⌘W / Dock cycles")
        }

        // 4. Save failure on ⌘W cancels close and surfaces PendingSwitchRequest(.closeWindow)
        await ws.open(dir)
        let activeWin = try XCTUnwrap(coord.findMainWindow())
        let chaptersDir = chapterURL.deletingLastPathComponent()
        ws.chapterBody += "\n\nUNSAVED_READONLY_LINE."
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: chaptersDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: chaptersDir.path) }

        activeWin.performClose(nil)
        pump()

        XCTAssertTrue(activeWin.isVisible, "Window close must be cancelled when flushing pending saves fails")
        XCTAssertEqual(ws.pendingSwitch?.target, .closeWindow)

        // Restore write permission -> Retry Save succeeds and closes window cleanly
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: chaptersDir.path)
        XCTAssertTrue(ws.flushAllPendingSaves())
        ws.cancelPendingSwitch()
        ws.closeProject(forceDiscard: true)
        coord.forceCloseMainWindow()
        pump()
        XCTAssertFalse(activeWin.isVisible)
    }

    @MainActor
    func testCowriterFocusDrivenRegionsExpandCollapseScrollbarsAndTabPersistence() async throws {
        func collectSubviews<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
            var found: [T] = []
            if let match = root as? T { found.append(match) }
            for sub in root.subviews {
                found.append(contentsOf: collectSubviews(of: type, in: sub))
            }
            return found
        }
        func pump(_ s: TimeInterval = 0.22) async throws {
            try await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        ws.coworkerTab = .continueProse

        let host = NSHostingView(rootView: CowriterPanel().environmentObject(ws))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 540),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        try await pump()

        // 1. Opening with no draft -> Input is active and fills available vertical space; pinned action row is visible inside bounds
        XCTAssertEqual(ws.activeCowriterRegion(for: .continueProse), .input)
        let actionRowID = NSUserInterfaceItemIdentifier("cowriter.pinnedActionRow")
        let initialActionRow = try XCTUnwrap(
            collectSubviews(of: NSView.self, in: host).first(where: { $0.identifier == actionRowID }),
            "Pinned action row must stay visible even before a draft exists"
        )
        XCTAssertGreaterThan(initialActionRow.frame.height, 28)
        XCTAssertTrue(host.bounds.intersects(initialActionRow.convert(initialActionRow.bounds, to: host)))

        // 2. New draft arrives -> automatically expands Output and collapses Input to ~48pt
        let longDraft = String(repeating: "Rain hammered the slate roofs above the lantern-lit alley. ", count: 35)
        ws.continueSession.push(action: .continueProse, prose: longDraft, thinking: nil, raw: longDraft)
        try await pump(0.28)

        XCTAssertEqual(ws.activeCowriterRegion(for: .continueProse), .output)
        let draftTV = try XCTUnwrap(collectSubviews(of: FocusableDraftNSTextView.self, in: host).first)
        let draftScroll = try XCTUnwrap(draftTV.enclosingScrollView)
        XCTAssertTrue(draftScroll.hasVerticalScroller, "Active Output region must show a vertical scrollbar")
        XCTAssertGreaterThan(draftScroll.frame.height, 140, "Active Output region must expand to fill the pane")
        XCTAssertGreaterThan(draftScroll.frame.width, 330, "Output region must span full pane width")

        // Find Steering's NSScrollView (distinct from Draft's NSScrollView)
        let steeringTV = try XCTUnwrap(collectSubviews(of: FocusableSteeringNSTextView.self, in: host).first)
        let steeringScroll = try XCTUnwrap(steeringTV.enclosingScrollView)
        XCTAssertFalse(steeringScroll.hasVerticalScroller, "Collapsed Input region must show no scrollbar")
        XCTAssertLessThanOrEqual(steeringScroll.frame.height, 56, "Inactive Input region must collapse to ~1.5 lines (~48pt)")
        XCTAssertGreaterThan(steeringScroll.frame.width, 330, "Input region must span full pane width")

        // 3. Window height resize -> active Output absorbs the delta while collapsed Input stays fixed
        let prevDraftHeight = draftScroll.frame.height
        let prevSteeringHeight = steeringScroll.frame.height
        window.setContentSize(NSSize(width: 380, height: 700))
        try await pump(0.2)
        XCTAssertGreaterThan(draftScroll.frame.height, prevDraftHeight + 120, "Active region must absorb window height growth")
        XCTAssertEqual(steeringScroll.frame.height, prevSteeringHeight, accuracy: 2.0, "Collapsed region height must remain fixed")

        // 4. Focusing Steering -> expands Input (with scrollbar) and collapses Output (hiding Output scrollbar, keeping action row visible)
        _ = window.makeFirstResponder(steeringTV)
        try await pump(0.28)

        XCTAssertEqual(ws.activeCowriterRegion(for: .continueProse), .input)
        XCTAssertTrue(steeringScroll.hasVerticalScroller, "Active Input region must show a vertical scrollbar")
        XCTAssertGreaterThan(steeringScroll.frame.height, 220, "Active Input region must expand to fill the pane")
        XCTAssertLessThanOrEqual(draftScroll.frame.height, 56, "Collapsed Output region must shrink to ~48pt")
        XCTAssertFalse(draftScroll.hasVerticalScroller, "Collapsed Output region must show no scrollbar")
        let collapsedActionRow = try XCTUnwrap(
            collectSubviews(of: NSView.self, in: host).first(where: { $0.identifier == actionRowID }),
            "Action row stays visible when Output is collapsed"
        )
        XCTAssertGreaterThan(collapsedActionRow.frame.height, 28)
        XCTAssertTrue(host.bounds.contains(collapsedActionRow.convert(collapsedActionRow.bounds, to: host)))

        // 5. Clicking/focusing Draft -> expands Output again, and selection keeps Output active
        _ = window.makeFirstResponder(draftTV)
        try await pump(0.28)
        XCTAssertEqual(ws.activeCowriterRegion(for: .continueProse), .output)
        XCTAssertTrue(draftScroll.hasVerticalScroller)
        XCTAssertFalse(steeringScroll.hasVerticalScroller)
        XCTAssertGreaterThan(draftScroll.frame.height, 220)

        draftTV.setSelectedRange(NSRange(location: 0, length: 12))
        NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: draftTV)
        try await pump(0.1)
        XCTAssertEqual(ws.activeCowriterRegion(for: .continueProse), .output, "Selecting inside draft must not collapse Output")

        // 6. Switching Continue <-> Suggest preserves each tab's last active region (defaulting to Input when empty)
        ws.setActiveCowriterRegion(.input, for: .continueProse)
        ws.coworkerTab = .suggestOnSelection
        try await pump(0.1)
        XCTAssertEqual(ws.activeCowriterRegion(for: .suggestOnSelection), .input, "Empty Suggest tab defaults to Input")

        ws.suggestSession.push(action: .suggestOnSelection, prose: "Suggested sharper dialogue.", thinking: nil, raw: "Suggested sharper dialogue.")
        try await pump(0.15)
        XCTAssertEqual(ws.activeCowriterRegion(for: .suggestOnSelection), .output, "New Suggest draft activates Output on Suggest")

        ws.coworkerTab = .continueProse
        try await pump(0.1)
        XCTAssertEqual(ws.activeCowriterRegion(for: .continueProse), .input, "Switching back to Continue preserves Continue's last active region (.input)")

        ws.coworkerTab = .suggestOnSelection
        try await pump(0.1)
        XCTAssertEqual(ws.activeCowriterRegion(for: .suggestOnSelection), .output, "Switching back to Suggest preserves Suggest's last active region (.output)")
    }

    @MainActor
    func testPerFunctionModelsFavoritesCapAndRequestRouting() async throws {
        let suiteName = "slywriter.favs.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: suiteName)!
        defer { suite.removePersistentDomain(forName: suiteName) }

        // 1. Per-function model assignment & "Use for all functions"
        var settings = AISettings(providerID: "dzmm", model: "x-apex-surge-0505-16k")
        settings.setModel("x-apex-dash-0826-128k", for: .continueProse)
        settings.setModel("nalang-max-0826", for: .suggest)
        settings.setModel("x-apex-pulse-0731-128k", for: .chat)
        settings.setModel("x-apex-xl-1110", for: .memory)

        XCTAssertEqual(settings.model(for: .continueProse), "x-apex-dash-0826-128k")
        XCTAssertEqual(settings.model(for: .suggest), "nalang-max-0826")
        XCTAssertEqual(settings.model(for: .chat), "x-apex-pulse-0731-128k")
        XCTAssertEqual(settings.model(for: .memory), "x-apex-xl-1110")
        XCTAssertTrue(settings.hasTaskOverride(for: .chat))

        settings.useModelForAllFunctions("nalang-turbo-1115")
        for task in AITask.allCases {
            XCTAssertEqual(settings.model(for: task), "nalang-turbo-1115")
            XCTAssertFalse(settings.hasTaskOverride(for: task))
        }

        // 2. ModelFavorites ordering, provider scoping, recents, and 10-item cap
        let favs = ModelFavorites(defaults: suite)
        for i in 1 ... 10 {
            let res = favs.toggleFavorite(providerID: "dzmm", modelID: "model-\(i)")
            XCTAssertEqual(res, .added)
        }
        XCTAssertTrue(favs.isAtCap(for: "dzmm"))
        XCTAssertEqual(favs.favoriteModelIDs(for: "dzmm").first, "model-10", "Most recently starred must appear first")

        // 11th favourite is refused
        XCTAssertEqual(favs.toggleFavorite(providerID: "dzmm", modelID: "model-11"), .refusedFull)
        XCTAssertFalse(favs.canAddFavorite(providerID: "dzmm", modelID: "model-11"))
        // Other providers have their own scoped favourites
        XCTAssertEqual(favs.toggleFavorite(providerID: "deepseek", modelID: "deepseek-chat"), .added)

        // Recents exclude favourites and cap at 5
        for i in 1 ... 7 {
            favs.recordRecent(providerID: "deepseek", modelID: "recent-\(i)")
        }
        favs.recordRecent(providerID: "deepseek", modelID: "deepseek-chat")
        let recents = favs.recentModelIDs(for: "deepseek")
        XCTAssertEqual(recents.count, 5)
        XCTAssertFalse(recents.contains("deepseek-chat"))
        XCTAssertEqual(recents.first, "recent-7")

        // Persistence across reload keeps unavailable favourites intact until unstarred
        let reloaded = ModelFavorites(defaults: suite)
        XCTAssertEqual(reloaded.favoriteModelIDs(for: "dzmm").count, 10)
        XCTAssertEqual(reloaded.toggleFavorite(providerID: "dzmm", modelID: "model-10"), .removed)
        XCTAssertEqual(reloaded.favoriteModelIDs(for: "dzmm").count, 9)

        // 3. End-to-end request routing uses task-specific models
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        ws.ai = AISettings(
            providerID: "ollama",
            model: "default-m",
            maxTokens: 512,
            taskModels: [
                "continue": "continue-m",
                "suggest": "suggest-m",
                "chat": "chat-m",
                "memory": "memory-m"
            ]
        )

        var seenModels: [String] = []
        ws.client.transportOverride = { _, reqSettings, _ in
            seenModels.append(reqSettings.model)
            return "| id | type | subject | fact | chapter | status |\n|---|---|---|---|---|---|\n| 1 | char | Hero | Ready | 1 | ok |"
        }

        ws.continueProse()
        while ws.busy { try await Task.sleep(nanoseconds: 15_000_000) }

        ws.selectionSnapshot = SelectionContextSnapshot(
            range: NSRange(location: 0, length: 10),
            text: "The rain",
            above: "",
            below: ""
        )
        ws.suggestOnSelection()
        while ws.busy { try await Task.sleep(nanoseconds: 15_000_000) }

        ws.sendChatMessage("Check chat model")
        while ws.isChatBusy { try await Task.sleep(nanoseconds: 15_000_000) }

        await ws.proposeMemoryUpdate()

        XCTAssertEqual(seenModels, ["continue-m", "suggest-m", "chat-m", "memory-m"])
    }

    @MainActor
    func testSuggestCritiquePromptMigrationAndNoReplaceMenu() async throws {
        let fm = FileManager.default

        // 1. Fresh project seeds critique prompt with Strengths / Weaknesses / Suggestions
        let freshDir = fm.temporaryDirectory.appendingPathComponent("fresh-\(UUID().uuidString)")
        try ProjectBootstrap.createSampleNovel(at: freshDir)
        defer { try? fm.removeItem(at: freshDir) }

        let seededSuggest = try String(contentsOf: freshDir.appendingPathComponent("prompts/presets/suggest.md"), encoding: .utf8)
        XCTAssertTrue(seededSuggest.contains("Strengths"))
        XCTAssertTrue(seededSuggest.contains("Weaknesses"))
        XCTAssertTrue(seededSuggest.contains("Suggestions"))

        let bundle = PromptAssembler.bundle(.init(
            root: freshDir,
            action: .suggestOnSelection,
            chapter: "Above.\n\nSelected line.\n\nBelow.",
            cursorOffset: 0,
            selection: "Selected line.",
            above: "Above.",
            below: "Below.",
            steering: Steering(),
            steers: [],
            priorDraftProse: nil
        ))
        let userPrompt = bundle.messages.last?.content ?? ""
        XCTAssertTrue(userPrompt.contains("<<<CONTEXT_ABOVE>>>"))
        XCTAssertTrue(userPrompt.contains("<<<SELECTION>>>"))
        XCTAssertTrue(userPrompt.contains("<<<CONTEXT_BELOW>>>"))
        XCTAssertTrue(userPrompt.contains("Strengths"))

        // 2. Untouched legacy suggest.md is automatically migrated on open
        let legacyDir = fm.temporaryDirectory.appendingPathComponent("legacy-\(UUID().uuidString)")
        try ProjectBootstrap.createSampleNovel(at: legacyDir)
        defer { try? fm.removeItem(at: legacyDir) }
        let legacySuggestURL = legacyDir.appendingPathComponent("prompts/presets/suggest.md")
        try ProjectBootstrap.DefaultFiles.legacySuggestPreset.write(to: legacySuggestURL, atomically: true, encoding: .utf8)

        let ws = WorkspaceStore()
        await ws.open(legacyDir)
        let migratedText = try String(contentsOf: legacySuggestURL, encoding: .utf8)
        XCTAssertEqual(migratedText, ProjectBootstrap.DefaultFiles.defaultSuggestPreset)

        // 3. Customised suggest.md is preserved untouched and surfaces a one-time notice
        let customDir = fm.temporaryDirectory.appendingPathComponent("custom-\(UUID().uuidString)")
        try ProjectBootstrap.createSampleNovel(at: customDir)
        defer { try? fm.removeItem(at: customDir) }
        let customSuggestURL = customDir.appendingPathComponent("prompts/presets/suggest.md")
        let customPrompt = "My custom editorial checklist for <<<SELECTION>>>."
        try customPrompt.write(to: customSuggestURL, atomically: true, encoding: .utf8)

        await ws.open(customDir)
        XCTAssertEqual(try String(contentsOf: customSuggestURL, encoding: .utf8), customPrompt)
        XCTAssertTrue(ws.actionFeedback?.contains("suggest") == true)

        // 4. Suggest DraftTextView context menu offers → Notes and Insert at Cursor, never Replace
        ws.coworkerTab = .suggestOnSelection
        ws.suggestSession.push(action: .suggestOnSelection, prose: "1. Strengths: vivid rhythm.", thinking: nil, raw: "1. Strengths: vivid rhythm.")
        let host = NSHostingView(rootView: CowriterPanel().environmentObject(ws))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        win.contentView = host
        win.makeKeyAndOrderFront(nil)
        defer { win.orderOut(nil) }
        try await Task.sleep(nanoseconds: 150_000_000)

        func findDraftTV(_ v: NSView) -> FocusableDraftNSTextView? {
            if let m = v as? FocusableDraftNSTextView { return m }
            for s in v.subviews { if let f = findDraftTV(s) { return f } }
            return nil
        }
        let suggestTV = try XCTUnwrap(findDraftTV(host))
        let menuTitles = (suggestTV.menu?.items ?? []).map(\.title)
        XCTAssertTrue(menuTitles.contains("→ Notes"))
        XCTAssertTrue(menuTitles.contains("Insert at Cursor"))
        XCTAssertFalse(menuTitles.contains("Replace"), "Suggest must not offer Replace Selection")
    }

    @MainActor
    func testTokenRingThresholdsChatComposerAutoGrowAndActionRowWrapping() async throws {
        // 1. TokenRingGauge colour thresholds (<60% normal, 60-85% warning, >=85% critical)
        let spec100 = ModelWindowSpec(id: "test-100k", contextWindow: 100_000, isAssumed: false)
        let lowEst = ContextWindowEstimate(estimatedPromptTokens: 40_000, reservedOutputTokens: 5_000, spec: spec100)
        let warnEst = ContextWindowEstimate(estimatedPromptTokens: 60_000, reservedOutputTokens: 5_000, spec: spec100)
        let critEst = ContextWindowEstimate(estimatedPromptTokens: 82_000, reservedOutputTokens: 5_000, spec: spec100)

        XCTAssertEqual(TokenRingGauge.severity(for: TokenRingGauge.usageFraction(for: lowEst)), .normal)
        XCTAssertEqual(TokenRingGauge.severity(for: TokenRingGauge.usageFraction(for: warnEst)), .warning)
        XCTAssertEqual(TokenRingGauge.severity(for: TokenRingGauge.usageFraction(for: critEst)), .critical)

        // 2. Chat slider sits above composer; composer opens to 3 lines on focus and caps at <= 50% pane height
        func collectSubviews<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
            var found: [T] = []
            if let match = root as? T { found.append(match) }
            for sub in root.subviews { found.append(contentsOf: collectSubviews(of: type, in: sub)) }
            return found
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = WorkspaceStore()
        await ws.open(dir)
        ws.coworkerTab = .chat

        let chatHost = NSHostingView(rootView: ChatTabView().environmentObject(ws))
        let chatWin = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 365, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        chatWin.contentView = chatHost
        chatWin.makeKeyAndOrderFront(nil)
        defer { chatWin.orderOut(nil) }
        try await Task.sleep(nanoseconds: 200_000_000)

        let sliderBarID = NSUserInterfaceItemIdentifier("chat.excerptSliderBar")
        let sliderBar = try XCTUnwrap(collectSubviews(of: NSView.self, in: chatHost).first(where: { $0.identifier == sliderBarID }))
        let composerTV = try XCTUnwrap(collectSubviews(of: ChatComposerNSTextView.self, in: chatHost).first)
        let composerScroll = try XCTUnwrap(composerTV.enclosingScrollView)

        // In window coordinates (origin at bottom-left), higher Y = further up on screen
        let sliderRectInWin = sliderBar.convert(sliderBar.bounds, to: nil)
        let composerRectInWin = composerScroll.convert(composerScroll.bounds, to: nil)
        XCTAssertGreaterThanOrEqual(sliderRectInWin.minY, composerRectInWin.maxY, "Excerpt slider must sit above the chat composer")

        // Unfocused empty -> compact single line; focusing opens to 3 lines (~68pt)
        XCTAssertLessThanOrEqual(composerScroll.frame.height, 42)
        _ = chatWin.makeFirstResponder(composerTV)
        try await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertGreaterThanOrEqual(composerScroll.frame.height, 64, "Focusing composer must open it to 3 lines")

        // Entering huge multi-line text grows composer and caps it at <= 50% of pane height with internal scrolling
        composerTV.string = String(repeating: "Long plot brainstorm line wrapping across the chat composer.\n", count: 30)
        composerTV.didChangeText()
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertLessThanOrEqual(composerScroll.frame.height, 300, "Composer must cap at <= 50% of pane height")
        XCTAssertGreaterThan(composerScroll.frame.height, 150)
        XCTAssertTrue(composerScroll.hasVerticalScroller, "Composer must scroll internally once capped")

        // 3. Narrow Cowriter pane wraps result-action buttons >= 30pt tall and keeps >= 16pt bottom clearance
        ws.coworkerTab = .continueProse
        ws.continueSession.push(action: .continueProse, prose: "Draft prose.", thinking: nil, raw: "Draft prose.")
        let cowHost = NSHostingView(rootView: CowriterPanel().frame(width: 220).environmentObject(ws))
        let narrowWin = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        narrowWin.contentView = cowHost
        narrowWin.makeKeyAndOrderFront(nil)
        defer { narrowWin.orderOut(nil) }
        try await Task.sleep(nanoseconds: 200_000_000)

        let actionRowID = NSUserInterfaceItemIdentifier("cowriter.pinnedActionRow")
        let actionRow = try XCTUnwrap(collectSubviews(of: NSView.self, in: cowHost).first(where: { $0.identifier == actionRowID }))
        // Wrapped two-row action footer is >= 80pt tall (chip + 2 rows of >=30pt buttons)
        XCTAssertGreaterThanOrEqual(actionRow.frame.height, 80, "Narrow pane must wrap action buttons onto two rows instead of shrinking")
        let rowInWin = actionRow.convert(actionRow.bounds, to: nil)
        XCTAssertGreaterThanOrEqual(rowInWin.minY, 15.5, "Action row must keep >= 16pt clearance from the bottom edge")
    }

    @MainActor
    func testModelSelectorPopoverAndSettingsScrollViewDoNotCollapseWhenFavoritesEmpty() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let secretsURL = dir.appendingPathComponent("secrets.json")
        let store = SecretsStore(fileURL: secretsURL) { _ in [:] }
        let ws = WorkspaceStore(secretsStore: store, privateProvidersEnabled: false)
        await ws.open(dir)
        ws.updateAPIToken("sk-test-deepseek", for: "deepseek")
        let suiteName = "SlyWriterTests.\(UUID().uuidString)"
        let isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }
        ws.modelFavorites = ModelFavorites(defaults: isolatedDefaults)

        func findScrollViews(in view: NSView) -> [NSScrollView] {
            var result: [NSScrollView] = []
            if let sv = view as? NSScrollView { result.append(sv) }
            for sub in view.subviews {
                result.append(contentsOf: findScrollViews(in: sub))
            }
            return result
        }

        // 1. ModelSelectorPopover renders its model ScrollView at non-collapsed height (>= 140pt)
        let popHost = NSHostingView(
            rootView: ModelSelectorPopover(task: .continueProse, includeMaxTokens: true, onDismiss: {})
                .environmentObject(ws)
        )
        let popWin = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 420),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        popWin.contentView = popHost
        popWin.makeKeyAndOrderFront(nil)
        defer { popWin.orderOut(nil) }
        try await Task.sleep(nanoseconds: 200_000_000)

        let popScroll = try XCTUnwrap(findScrollViews(in: popHost).first)
        XCTAssertGreaterThanOrEqual(
            popScroll.frame.height,
            140,
            "ModelSelectorPopover model ScrollView must not collapse when favourites are empty"
        )

        // 2. SettingsPane renders its grouped form and an uncollapsed model list ScrollView (~180pt)
        let settingsHost = NSHostingView(rootView: SettingsPane().environmentObject(ws))
        let settingsWin = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 650),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        settingsWin.contentView = settingsHost
        settingsWin.makeKeyAndOrderFront(nil)
        defer { settingsWin.orderOut(nil) }
        try await Task.sleep(nanoseconds: 250_000_000)

        let settingsScrolls = findScrollViews(in: settingsHost)
        let modelListScroll = settingsScrolls.first(where: { $0.frame.height >= 160 && $0.frame.height <= 220 })
        XCTAssertNotNil(
            modelListScroll,
            "SettingsPane must render an explicit-height (~180pt) model list ScrollView instead of collapsing"
        )
    }

    @MainActor
    func testSecretsStoreMigrationPermissionsCorruptBackupAndWriteFailure() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("secrets-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let secretsURL = dir.appendingPathComponent("SlyWriter/secrets.json")

        // 1. First launch without secrets.json -> runs legacy Keychain migration once, normalizes sillytraven -> dzmm, sets 0700/0600
        var keychainCalls = 0
        let store1 = SecretsStore(fileURL: secretsURL) { _ in
            keychainCalls += 1
            return [
                "sillytraven": "sk-legacy-dzmm",
                "deepseek": "sk-ds-123"
            ]
        }
        XCTAssertEqual(keychainCalls, 1)
        XCTAssertTrue(store1.didMigrateLegacyKeychainOnInit)
        XCTAssertEqual(store1.token(for: "dzmm"), "sk-legacy-dzmm")
        XCTAssertEqual(store1.token(for: "deepseek"), "sk-ds-123")
        XCTAssertFalse(store1.privateProvidersVisible)

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: secretsURL.deletingLastPathComponent().path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: secretsURL.path)
        XCTAssertEqual((dirAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertEqual((fileAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // 2. Second launch when secrets.json exists -> Keychain loader is NEVER called again
        var secondKeychainCalls = 0
        let store2 = SecretsStore(fileURL: secretsURL) { _ in
            secondKeychainCalls += 1
            return ["openai": "should-not-import"]
        }
        XCTAssertEqual(secondKeychainCalls, 0)
        XCTAssertNil(store2.token(for: "openai"))
        XCTAssertEqual(store2.token(for: "deepseek"), "sk-ds-123")

        // 3. Corrupt secrets.json -> backed up to secrets.json.bak, surfaces error, starts with empty keys
        try Data("{not-valid-json".utf8).write(to: secretsURL)
        let storeCorrupt = SecretsStore(fileURL: secretsURL) { _ in [:] }
        XCTAssertNotNil(storeCorrupt.lastError)
        XCTAssertNil(storeCorrupt.token(for: "deepseek"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secretsURL.appendingPathExtension("bak").path))

        // 4. Write failure keeps in-memory token in WorkspaceStore and surfaces secretsStorageError
        let blockerFile = dir.appendingPathComponent("not-a-directory")
        try Data("blocker".utf8).write(to: blockerFile)
        let failingURL = blockerFile.appendingPathComponent("secrets.json")
        let failingStore = SecretsStore(fileURL: failingURL) { _ in [:] }
        let ws = WorkspaceStore(secretsStore: failingStore, privateProvidersEnabled: false)
        let wrote = ws.updateAPIToken("sk-in-memory-only", for: "deepseek")
        XCTAssertFalse(wrote)
        XCTAssertEqual(ws.token(for: "deepseek"), "sk-in-memory-only")
        XCTAssertNotNil(ws.secretsStorageError)
    }

    func testProviderVisibilityPrecedenceDefaultProviderAndGrandfathering() {
        // 1. Default provider is public (deepseek), never dzmm
        XCTAssertEqual(APIConfig.defaultProviderID, "deepseek")
        XCTAssertEqual(AISettings().providerID, "deepseek")

        // 2. Fresh install hides dzmm
        let freshVisible = ProviderProfile.visibleCatalog(currentProviderID: "deepseek", privateProvidersEnabled: false)
        XCTAssertFalse(freshVisible.contains(where: { $0.id == APIConfig.dzmmProviderID }))
        XCTAssertEqual(freshVisible.first?.id, "deepseek")

        // 3. Visibility precedence: env overrides file in both directions
        XCTAssertFalse(FeatureFlags.resolvePrivateProvidersEnabled(environment: [:], fileFlag: false))
        XCTAssertTrue(FeatureFlags.resolvePrivateProvidersEnabled(environment: [:], fileFlag: true))
        XCTAssertTrue(FeatureFlags.resolvePrivateProvidersEnabled(
            environment: [FeatureFlags.privateProviderEnvKey: "1"],
            fileFlag: false
        ))
        XCTAssertFalse(FeatureFlags.resolvePrivateProvidersEnabled(
            environment: [FeatureFlags.privateProviderEnvKey: "0"],
            fileFlag: true
        ))

        // 4. Grandfathering: saved dzmm stays visible until user switches away
        let grandfathered = ProviderProfile.visibleCatalog(currentProviderID: APIConfig.dzmmProviderID, privateProvidersEnabled: false)
        XCTAssertTrue(grandfathered.contains(where: { $0.id == APIConfig.dzmmProviderID }))
        let afterSwitch = ProviderProfile.visibleCatalog(currentProviderID: "deepseek", privateProvidersEnabled: false)
        XCTAssertFalse(afterSwitch.contains(where: { $0.id == APIConfig.dzmmProviderID }))
    }

    @MainActor
    func testCrossProviderTaskSelectionAndRouting() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cross-provider-\(UUID().uuidString)")
        try ProjectBootstrap.createSampleNovel(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }

        let secretsURL = dir.appendingPathComponent("secrets.json")
        let store = SecretsStore(fileURL: secretsURL) { _ in [:] }
        store.setToken("sk-dzmm-token", for: APIConfig.dzmmProviderID)
        store.setToken("sk-deepseek-token", for: "deepseek")

        let ws = WorkspaceStore(secretsStore: store, privateProvidersEnabled: true)
        ws.ai = AISettings(providerID: APIConfig.dzmmProviderID, model: "x-apex-surge-0505-16k")
        await ws.open(dir)

        // Switch only Chat to DeepSeek without changing global DZMM provider
        ws.selectModel("deepseek-chat", providerID: "deepseek", for: .chat)
        XCTAssertEqual(ws.ai.providerID, APIConfig.dzmmProviderID)
        XCTAssertEqual(ws.ai.providerID(for: .chat), "deepseek")
        XCTAssertEqual(ws.ai.model(for: .chat), "deepseek-chat")
        XCTAssertEqual(ws.ai.providerID(for: .continueProse), APIConfig.dzmmProviderID)
        XCTAssertTrue(ws.ai.hasTaskOverride(for: .chat))

        let resolvedChat = ws.ai.withResolvedModel(for: .chat)
        XCTAssertEqual(resolvedChat.providerID, "deepseek")
        XCTAssertEqual(resolvedChat.model, "deepseek-chat")
        XCTAssertEqual(ws.token(for: resolvedChat.providerID), "sk-deepseek-token")

        let resolvedContinue = ws.ai.withResolvedModel(for: .continueProse)
        XCTAssertEqual(resolvedContinue.providerID, APIConfig.dzmmProviderID)
        XCTAssertEqual(ws.token(for: resolvedContinue.providerID), "sk-dzmm-token")

        // Use for all functions switches global provider + model and clears per-task overrides
        ws.useModelForAllFunctions("deepseek-reasoner", providerID: "deepseek")
        XCTAssertEqual(ws.ai.providerID, "deepseek")
        XCTAssertEqual(ws.ai.model, "deepseek-reasoner")
        XCTAssertFalse(ws.ai.hasTaskOverride(for: .chat))
        XCTAssertEqual(ws.ai.providerID(for: .continueProse), "deepseek")
    }

    func testAppLanguageResolutionAndMapping() {
        XCTAssertEqual(AppLanguage.resolve(override: .system, preferredLanguages: ["zh-HK"]), .zhHK)
        XCTAssertEqual(AppLanguage.resolve(override: .system, preferredLanguages: ["zh-Hant-TW"]), .zhHK)
        XCTAssertEqual(AppLanguage.resolve(override: .system, preferredLanguages: ["zh-MO"]), .zhHK)
        XCTAssertEqual(AppLanguage.resolve(override: .system, preferredLanguages: ["zh-Hans-CN"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolve(override: .system, preferredLanguages: ["zh-SG"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolve(override: .system, preferredLanguages: ["de-DE"]), .de)
        XCTAssertEqual(AppLanguage.resolve(override: .system, preferredLanguages: ["fr-FR"]), .en)
        XCTAssertEqual(AppLanguage.resolve(override: .de, preferredLanguages: ["zh-Hans"]), .de)
        XCTAssertEqual(AppLanguage.resolve(override: .zhHK, preferredLanguages: ["en-US"]), .zhHK)
    }

    func testLocalizationKeyParityAcrossAllFourBundles() throws {
        var tables: [ResolvedLanguage: [String: String]] = [:]
        for lang in ResolvedLanguage.allCases {
            let bundle = L10n.bundle(for: lang)
            let url = try XCTUnwrap(bundle.url(forResource: "Localizable", withExtension: "strings"))
            let dict = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
            tables[lang] = dict
        }

        let enKeys = Set(try XCTUnwrap(tables[.en]).keys)
        XCTAssertFalse(enKeys.isEmpty)
        for lang in ResolvedLanguage.allCases where lang != .en {
            let keys = Set(try XCTUnwrap(tables[lang]).keys)
            XCTAssertEqual(keys, enKeys, "Key mismatch in \(lang.rawValue).lproj")
        }

        // Verify no unindexed %@ or %d format specifiers exist in any translation
        for (lang, dict) in tables {
            for (key, value) in dict {
                XCTAssertFalse(value.contains("%@"), "Use positional %1$@ in \(lang.rawValue) key \(key)")
                XCTAssertFalse(value.contains("%d"), "Use positional %1$d in \(lang.rawValue) key \(key)")
            }
        }
    }

    func testChapterNamingDisplayInferenceAndKapitelSorting() throws {
        XCTAssertEqual(ChapterNaming.filename(number: 3, language: .en), "chapter 3.md")
        XCTAssertEqual(ChapterNaming.filename(number: 3, language: .zhHans), "第3章.md")
        XCTAssertEqual(ChapterNaming.filename(number: 3, language: .zhHK), "第3章.md")
        XCTAssertEqual(ChapterNaming.filename(number: 3, language: .de), "Kapitel 3.md")
        XCTAssertEqual(ChapterNaming.heading(number: 3, language: .de), "# Kapitel 3")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chap-lang-\(UUID().uuidString)")
        let chaptersDir = dir.appendingPathComponent("chapters", isDirectory: true)
        try FileManager.default.createDirectory(at: chaptersDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try "# K10".write(to: chaptersDir.appendingPathComponent("Kapitel 10.md"), atomically: true, encoding: .utf8)
        try "# K2".write(to: chaptersDir.appendingPathComponent("Kapitel 2 - Regen.md"), atomically: true, encoding: .utf8)
        try "# Prolog".write(to: chaptersDir.appendingPathComponent("Prolog.md"), atomically: true, encoding: .utf8)

        let listed = try ChapterIndex.list(in: dir)
        XCTAssertEqual(listed.map(\.index), [2, 10, nil])
        XCTAssertEqual(ChapterNaming.inferContentLanguage(from: listed, fallback: .en), .de)

        let chZh = Chapter(url: chaptersDir.appendingPathComponent("第1章 晨雾.md"))
        XCTAssertEqual(ChapterDisplay(chapter: chZh, uiLanguage: .zhHans).singleLine, "第1章 · 晨雾")
        XCTAssertEqual(ChapterDisplay(chapter: chZh, uiLanguage: .en).singleLine, "Chapter 1 · 晨雾")
        XCTAssertEqual(ChapterDisplay(chapter: chZh, uiLanguage: .de).singleLine, "Kapitel 1 · 晨雾")

        let unnumbered = Chapter(url: chaptersDir.appendingPathComponent("序章.md"))
        XCTAssertEqual(ChapterDisplay(chapter: unnumbered, uiLanguage: .en).singleLine, "序章")
    }

    @MainActor
    func testDismissibleHintsPersistenceAndHomeTrash() async throws {
        let libDir = FileManager.default.temporaryDirectory.appendingPathComponent("trash-lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: libDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: libDir) }

        let ws = WorkspaceStore()
        ws.libraryRoot = libDir
        ws.restoreDismissedHints()
        XCTAssertFalse(ws.isHintDismissed("auxiliary.notes"))
        ws.dismissHint("auxiliary.notes")
        XCTAssertTrue(ws.isHintDismissed("auxiliary.notes"))
        ws.restoreDismissedHints()
        XCTAssertFalse(ws.isHintDismissed("auxiliary.notes"))

        // Create German novel, open it, then move to Trash
        await ws.createNewNovel(title: "Hafenregen", seedSample: false, contentLanguage: .de)
        let projectRoot = try XCTUnwrap(ws.project?.root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("chapters/Kapitel 1.md").path))

        var recycledURLs: [URL] = []
        ws.recycleOverride = { url in
            recycledURLs.append(url)
            try FileManager.default.removeItem(at: url)
        }
        let summary = try XCTUnwrap(ws.novels.first(where: { $0.url.standardizedFileURL == projectRoot.standardizedFileURL }))
        await ws.trashNovel(summary)

        XCTAssertEqual(recycledURLs, [projectRoot.standardizedFileURL])
        XCTAssertNil(ws.project)
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectRoot.path))
        XCTAssertFalse(ws.novels.contains(where: { $0.url.standardizedFileURL == projectRoot.standardizedFileURL }))
    }

    func testNoHardcodedEnglishUILiteralsOrUnusedLocalizationKeys() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourcesRoot = repoRoot.appendingPathComponent("Sources/SlyWriter", isDirectory: true)

        let enBundle = L10n.bundle(for: .en)
        let enURL = try XCTUnwrap(enBundle.url(forResource: "Localizable", withExtension: "strings"))
        let enDict = try XCTUnwrap(NSDictionary(contentsOf: enURL) as? [String: String])

        let fm = FileManager.default
        let enumerator = try XCTUnwrap(fm.enumerator(at: sourcesRoot, includingPropertiesForKeys: nil))
        var swiftFiles: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            swiftFiles.append(url)
        }

        let uiLiteralRegex = try NSRegularExpression(
            pattern: #"(?:Text|Button|Label|\.help|\.accessibilityLabel)\(\s*"([^"\n]*[A-Za-z][^"\n]*)"#
        )
        let allowedLiterals: Set<String> = ["slywriter"]
        let l10nCallRegex = try NSRegularExpression(
            pattern: #"L10n\.(?:string|format)\(\s*(?:language:\s*[^,]+,\s*)?"([^"]+)""#
        )

        var usedKeys: Set<String> = []
        var unlocalizedHits: [String] = []

        for fileURL in swiftFiles {
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            let range = NSRange(content.startIndex..., in: content)

            for match in l10nCallRegex.matches(in: content, range: range) {
                if let keyRange = Range(match.range(at: 1), in: content) {
                    usedKeys.insert(String(content[keyRange]))
                }
            }

            let relPath = fileURL.path.replacingOccurrences(of: sourcesRoot.path + "/", with: "")
            if relPath.hasPrefix("UI/") || relPath.hasPrefix("App/") {
                for match in uiLiteralRegex.matches(in: content, range: range) {
                    if let litRange = Range(match.range(at: 1), in: content) {
                        let literal = String(content[litRange])
                        let stripped = literal.replacingOccurrences(of: #"\\\([^)]*\)"#, with: "", options: .regularExpression)
                        if stripped.range(of: "[A-Za-z]", options: .regularExpression) != nil && !allowedLiterals.contains(literal) {
                            unlocalizedHits.append("\(relPath): \"\(literal)\"")
                        }
                    }
                }
            }
        }

        XCTAssertTrue(unlocalizedHits.isEmpty, "Found hardcoded English UI literals: \(unlocalizedHits.joined(separator: ", "))")

        let definedKeys = Set(enDict.keys)
        let missingKeys = usedKeys.subtracting(definedKeys).sorted()
        let unusedKeys = definedKeys.subtracting(usedKeys).sorted()
        XCTAssertTrue(missingKeys.isEmpty, "Keys used in Swift but missing in en.lproj: \(missingKeys)")
        XCTAssertTrue(unusedKeys.isEmpty, "Unused keys in Localizable.strings: \(unusedKeys)")
    }

    // MARK: - Inline Memory Chart Page Integration

    @MainActor
    func testMemoryChartIntegratesInlineIntoEditPageWithModeSwitchingAndFlush() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try ProjectBootstrap.seedFullNovel(at: dir)

        let ws = WorkspaceStore()
        await ws.open(dir)

        let chartItem = try XCTUnwrap((ws.areaFiles[.memory] ?? []).first { $0.url.lastPathComponent == "chart.md" })

        ws.openMemoryChart()
        XCTAssertEqual(ws.activeDocument, .auxiliary(chartItem))
        XCTAssertEqual(ws.memoryViewMode, .table)
        XCTAssertNil(ws.memoryTableFallbackNotice)

        // Mutate table and write to auxiliaryBody (same path as inline MemoryEditor)
        var doc = try MemoryTableParser.parse(ws.auxiliaryBody).get()
        doc.addRow()
        doc.rows[0][2] = "Broken watch"
        doc.rows[0][3] = "Stopped at 3:14"
        ws.auxiliaryBody = doc.serialize()

        // Switching back to active chapter flushes chart.md automatically
        ws.returnToActiveChapter()
        let savedOnDisk = try String(contentsOf: chartItem.url, encoding: .utf8)
        XCTAssertTrue(savedOnDisk.contains("Broken watch"))
        XCTAssertTrue(savedOnDisk.contains("Stopped at 3:14"))

        // Reopen chart.md and verify mode switching + malformed Markdown fallback
        ws.selectAuxiliaryFile(chartItem)
        XCTAssertEqual(ws.memoryViewMode, .table)

        ws.setMemoryViewMode(.markdown)
        XCTAssertEqual(ws.memoryViewMode, .markdown)

        ws.auxiliaryBody = "Just freeform notes without a Markdown table."
        ws.setMemoryViewMode(.table)
        XCTAssertEqual(ws.memoryViewMode, .markdown, "Malformed table must stay in Markdown mode")
        XCTAssertNotNil(ws.memoryTableFallbackNotice)

        // Applying an AI proposal updates auxiliaryBody in place
        let proposed = doc.serialize()
        ws.memoryProposal = MemoryDiff.buildProposal(current: ws.auxiliaryBody, proposedRaw: proposed)
        ws.applyMemoryProposal()
        XCTAssertNil(ws.memoryProposal)
        XCTAssertTrue(ws.auxiliaryBody.contains("Broken watch"))
    }

    // MARK: - §11 Story Files & Area Localization

    func testLocalizedAreaTitlesAndRolesAcrossBundles() throws {
        let bundle = L10n.bundle(for: .zhHK)
        for area in ProjectArea.allCases {
            let titleKey = "area.\(area.rawValue).title"
            let roleKey = "area.\(area.rawValue).role"
            let title = bundle.localizedString(forKey: titleKey, value: nil, table: nil)
            let role = bundle.localizedString(forKey: roleKey, value: nil, table: nil)
            XCTAssertFalse(title.isEmpty)
            XCTAssertFalse(role.isEmpty)
            XCTAssertNotEqual(title, titleKey)
            XCTAssertNotEqual(role, roleKey)
        }
    }

    func testStoryFileTemplatesLocalizeHumanTextAndKeepCanonicalHeaders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try ProjectBootstrap.seedFullNovel(at: dir, contentLanguage: .zhHK)

        let notes = try String(contentsOf: dir.appendingPathComponent("notes/suggestions.md"), encoding: .utf8)
        XCTAssertTrue(notes.hasPrefix("# 筆記"))

        let inspiration = try String(contentsOf: dir.appendingPathComponent("inspiration/bank.md"), encoding: .utf8)
        XCTAssertTrue(inspiration.hasPrefix("# 靈感（未使用的續寫）"))

        let memoryText = try String(contentsOf: dir.appendingPathComponent("memory/chart.md"), encoding: .utf8)
        XCTAssertTrue(memoryText.contains("# 故事記憶"))
        XCTAssertTrue(memoryText.contains("version: 1"))
        XCTAssertTrue(memoryText.contains("| id | type | subject | fact | chapter | status |"))
        let parsedDoc = try MemoryTableParser.parse(memoryText).get()
        XCTAssertEqual(parsedDoc.headers, ["id", "type", "subject", "fact", "chapter", "status"])

        let worldbookTemplate = StoryFileTemplates.template(for: .worldbook, name: "hero", contentLanguage: .zhHK)
        XCTAssertTrue(worldbookTemplate.contains("keys: [hero]"))
        XCTAssertTrue(worldbookTemplate.contains("priority: 5"))
        XCTAssertTrue(worldbookTemplate.contains("在此填寫設定詳情。"))

        let mainPrompt = try String(contentsOf: dir.appendingPathComponent("prompts/main.md"), encoding: .utf8)
        XCTAssertTrue(mainPrompt.contains("You help write fiction."))
    }
}
