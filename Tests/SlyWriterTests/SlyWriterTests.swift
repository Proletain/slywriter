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

        let listed = ChapterIndex.list(in: dir)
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

    func testLibraryScanFindsNovelFoldersAndSortsByRecency() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let a = root.appendingPathComponent("Alpha")
        let b = root.appendingPathComponent("Beta")
        try ProjectBootstrap.createSampleNovel(at: a)
        try ProjectBootstrap.ensureLayout(at: b, title: "Beta Title")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Taxes 2025"), withIntermediateDirectories: true)
        try "x".write(to: root.appendingPathComponent("loose.md"), atomically: true, encoding: .utf8)

        let recents = [b.standardizedFileURL.path: Date().addingTimeInterval(3600)]
        let found = NovelLibrary.scan(root: root, recents: recents)
        XCTAssertEqual(found.map(\.folderName), ["Beta", "Alpha"])
        XCTAssertEqual(found.first?.title, "Beta Title")
        XCTAssertEqual(found.last?.title, "Sample Novel")
        XCTAssertEqual(found.last?.chapterCount, 2)

        XCTAssertEqual(NovelLibrary.uniqueFolder(named: "Alpha", in: root).lastPathComponent, "Alpha 2")
        XCTAssertEqual(NovelLibrary.uniqueFolder(named: "Gamma", in: root).lastPathComponent, "Gamma")
    }

    func testLibraryRootDefaultsToDocumentsAndPersists() throws {
        let suite = UserDefaults(suiteName: "slywriter.tests.\(UUID().uuidString)")!
        XCTAssertEqual(NovelLibrary.loadRoot(suite).standardizedFileURL, NovelLibrary.defaultRoot.standardizedFileURL)
        XCTAssertEqual(NovelLibrary.defaultRoot.lastPathComponent, "Documents")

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
}
