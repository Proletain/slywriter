import AppKit
import SwiftUI

/// Lets app-level Undo/Redo menu commands reach the chapter editor's history even when
/// keyboard focus is in the cowriter pane.
final class EditorUndoRegistry {
    static let shared = EditorUndoRegistry()
    weak var manager: UndoManager?

    /// Cmd-Z. If another editable text view (steering box, notes editor) has focus, let it handle
    /// its own undo; otherwise undo the manuscript, including cowriter insertions.
    func undo() {
        if let other = otherFocusedEditableTextView() {
            other.undoManager?.undo()
        } else {
            manager?.undo()
        }
    }

    func redo() {
        if let other = otherFocusedEditableTextView() {
            other.undoManager?.redo()
        } else {
            manager?.redo()
        }
    }

    private func otherFocusedEditableTextView() -> NSTextView? {
        guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView,
              tv.isEditable, tv.undoManager !== manager else { return nil }
        return tv
    }
}

struct ChapterTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var pendingCursorOffset: Int?
    var fontSize: Double = 15
    var undoableEditSerial: Int = 0
    var onSelectionChange: (Int, NSRange?) -> Void

    static func makeEditorScrollView(fontSize: Double) -> (NSScrollView, NSTextView) {
        // AppKit's own factory wires min/max size, resizing masks and the text container
        // so the text view always fills the clip view (clicks anywhere focus it).
        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.borderType = .noBorder
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = true
        tv.importsGraphics = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        let resolvedFont = NSFont.systemFont(ofSize: CGFloat(fontSize), weight: .regular)
        tv.font = resolvedFont
        tv.textColor = .textColor
        tv.backgroundColor = .textBackgroundColor
        tv.insertionPointColor = .textColor
        tv.textContainerInset = NSSize(width: 24, height: 20)

        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        style.paragraphSpacing = 8
        tv.defaultParagraphStyle = style
        tv.typingAttributes = [
            .font: resolvedFont,
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: style
        ]
        return (scroll, tv)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let (scroll, tv) = Self.makeEditorScrollView(fontSize: fontSize)
        tv.delegate = context.coordinator
        tv.string = text
        context.coordinator.view = tv
        context.coordinator.lastFontSize = fontSize
        DispatchQueue.main.async {
            scroll.window?.makeFirstResponder(tv)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        context.coordinator.onSelectionChange = onSelectionChange

        if context.coordinator.lastFontSize != fontSize {
            context.coordinator.lastFontSize = fontSize
            let resolvedFont = NSFont.systemFont(ofSize: CGFloat(fontSize), weight: .regular)
            tv.font = resolvedFont
            var attrs = tv.typingAttributes
            attrs[.font] = resolvedFont
            tv.typingAttributes = attrs
        }

        let serialChanged = undoableEditSerial != context.coordinator.lastUndoableSerial
        context.coordinator.lastUndoableSerial = undoableEditSerial

        if tv.string != text {
            let force = pendingCursorOffset != nil || serialChanged
            if tv.window?.firstResponder === tv,
               !context.coordinator.isProgrammaticUpdate,
               !force {
                // While the user types, NSTextView is source of truth (avoids eating keystrokes).
                return
            }
            context.coordinator.isProgrammaticUpdate = true
            if serialChanged {
                // Cowriter insert/replace: go through NSTextView's edit path so ⌘Z / ⇧⌘Z cover it.
                Self.applyUndoableChange(to: tv, newText: text, actionName: "Cowriter Edit")
                // Send keyboard focus (and so ⌘Z) back to the manuscript.
                tv.window?.makeFirstResponder(tv)
            } else {
                // Chapter/file switch or external reload: a different document, so old undo
                // steps must not apply to it.
                tv.undoManager?.removeAllActions()
                tv.string = text
            }
            let savedSelection = tv.selectedRange()
            let len = (text as NSString).length
            if let target = pendingCursorOffset {
                let clamped = max(0, min(target, len))
                tv.setSelectedRange(NSRange(location: clamped, length: 0))
                tv.scrollRangeToVisible(NSRange(location: clamped, length: 0))
            } else {
                let loc = max(0, min(savedSelection.location, len))
                let rem = max(0, len - loc)
                tv.setSelectedRange(NSRange(location: loc, length: min(savedSelection.length, rem)))
            }
            context.coordinator.isProgrammaticUpdate = false
        } else if let target = pendingCursorOffset {
            context.coordinator.isProgrammaticUpdate = true
            let len = (tv.string as NSString).length
            let clamped = max(0, min(target, len))
            tv.setSelectedRange(NSRange(location: clamped, length: 0))
            tv.scrollRangeToVisible(NSRange(location: clamped, length: 0))
            context.coordinator.isProgrammaticUpdate = false
        }

        if pendingCursorOffset != nil {
            DispatchQueue.main.async {
                pendingCursorOffset = nil
            }
        }
    }

    /// Applies `newText` as one undoable edit (minimal diff) via the text view's standard
    /// shouldChangeText → textStorage edit → didChangeText sequence.
    static func applyUndoableChange(to tv: NSTextView, newText: String, actionName: String) {
        let edit = TextDiff.minimalEdit(from: tv.string, to: newText)
        guard tv.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        tv.textStorage?.beginEditing()
        tv.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        tv.textStorage?.endEditing()
        tv.didChangeText()
        tv.undoManager?.setActionName(actionName)
    }

    func makeCoordinator() -> Coord {
        Coord(onSelectionChange: onSelectionChange, text: $text)
    }

    final class Coord: NSObject, NSTextViewDelegate {
        var textStorage: NSTextStorage?
        weak var view: NSTextView?
        var onSelectionChange: (Int, NSRange?) -> Void
        @Binding var text: String
        var isProgrammaticUpdate = false
        var lastFontSize: Double = 15
        var lastUndoableSerial = 0
        /// Dedicated to the chapter editor, so other text views (draft card, steering box)
        /// never share or clear its history.
        let editorUndoManager = UndoManager()
        private var undoObservers: [NSObjectProtocol] = []

        init(onSelectionChange: @escaping (Int, NSRange?) -> Void, text: Binding<String>) {
            self.onSelectionChange = onSelectionChange
            _text = text
            super.init()
            EditorUndoRegistry.shared.manager = editorUndoManager
            let nc = NotificationCenter.default
            for name in [NSNotification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                undoObservers.append(nc.addObserver(forName: name, object: editorUndoManager, queue: .main) { [weak self] _ in
                    self?.syncTextFromView()
                })
            }
        }

        deinit {
            undoObservers.forEach(NotificationCenter.default.removeObserver)
        }

        func undoManager(for view: NSTextView) -> UndoManager? { editorUndoManager }

        /// Undo/redo change the text view directly; make sure the model follows.
        func syncTextFromView() {
            guard let tv = view, text != tv.string else { return }
            text = tv.string
        }

        func textDidChange(_ n: Notification) {
            guard !isProgrammaticUpdate, let tv = n.object as? NSTextView else { return }
            let updated = tv.string
            if text != updated {
                text = updated
            }
        }

        func textViewDidChangeSelection(_ n: Notification) {
            guard !isProgrammaticUpdate, let tv = n.object as? NSTextView else { return }
            emitSelection(tv)
        }

        private func emitSelection(_ tv: NSTextView) {
            let r = tv.selectedRange()
            let nsLen = (tv.string as NSString).length
            let loc = max(0, min(r.location, nsLen))
            let len = max(0, min(r.length, nsLen - loc))
            let clamped = NSRange(location: loc, length: len)
            onSelectionChange(loc, len > 0 ? clamped : nil)
        }
    }
}

enum DraftDestination {
    case copy
    case insertAtCursor
    case replaceSelection
    case insertAfterSelection
    case notes
    case inspiration
}

/// Resolves whether draft/reply actions apply to the highlighted selection or the whole block (§5 / D-10).
enum DraftActionScope: Equatable {
    case whole(String)
    case selection(String)

    var targetText: String {
        switch self {
        case .whole(let s), .selection(let s): return s
        }
    }

    var isSelection: Bool {
        if case .selection = self { return true }
        return false
    }

    var chipLabel: String {
        switch self {
        case .whole:
            return "Applies to whole draft"
        case .selection(let s):
            return "Applies to selection · \(TextMetrics.measure(s).display)"
        }
    }

    static func resolve(fullText: String, selectedText: String) -> DraftActionScope {
        let trimmedSel = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSel.isEmpty || selectedText == fullText {
            return .whole(fullText)
        }
        return .selection(selectedText)
    }
}

final class FocusableSteeringNSTextView: NSTextView {
    var isCollapsedRegion: Bool = false
    var onActivateFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            let cb = onActivateFocus
            DispatchQueue.main.async { cb?() }
        }
        return accepted
    }

    override func mouseDown(with event: NSEvent) {
        let cb = onActivateFocus
        DispatchQueue.main.async { cb?() }
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if isCollapsedRegion {
            return
        }
        super.scrollWheel(with: event)
    }
}

struct SteeringTextView: NSViewRepresentable {
    @Binding var text: String
    var isCollapsed: Bool = false
    var focusSerial: Int = 0
    var onFocus: (() -> Void)? = nil

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 140))
        scroll.hasVerticalScroller = !isCollapsed
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor

        let storage = NSTextStorage()
        context.coordinator.textStorage = storage
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv = FocusableSteeringNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 140), textContainer: container)
        tv.minSize = NSSize(width: 0, height: 48)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isCollapsedRegion = isCollapsed
        tv.onActivateFocus = onFocus
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = true
        tv.importsGraphics = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        let resolvedFont = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        tv.font = resolvedFont
        tv.textColor = .textColor
        tv.backgroundColor = .textBackgroundColor
        tv.insertionPointColor = .textColor
        tv.textContainerInset = NSSize(width: 10, height: 8)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.setAccessibilityLabel(L10n.string("cowriter.steering.accessibility"))
        tv.string = text
        tv.delegate = context.coordinator
        scroll.documentView = tv

        context.coordinator.view = tv
        context.coordinator.lastFocusSerial = focusSerial
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? FocusableSteeringNSTextView else { return }
        if scroll.hasVerticalScroller != !isCollapsed {
            scroll.hasVerticalScroller = !isCollapsed
        }
        tv.isCollapsedRegion = isCollapsed
        tv.onActivateFocus = onFocus
        if !context.coordinator.wasCollapsed && isCollapsed, tv.window?.firstResponder === tv {
            tv.window?.makeFirstResponder(nil)
        }
        context.coordinator.wasCollapsed = isCollapsed

        if tv.string != text && !context.coordinator.isProgrammaticSync {
            if tv.window?.firstResponder !== tv {
                context.coordinator.isProgrammaticSync = true
                tv.string = text
                context.coordinator.isProgrammaticSync = false
            } else if text.isEmpty {
                // Handle explicit Clear button while focused
                context.coordinator.isProgrammaticSync = true
                tv.string = ""
                context.coordinator.isProgrammaticSync = false
            }
        }

        if context.coordinator.lastFocusSerial != focusSerial {
            context.coordinator.lastFocusSerial = focusSerial
            DispatchQueue.main.async {
                tv.window?.makeFirstResponder(tv)
            }
        }
    }

    func makeCoordinator() -> Coord { Coord(parent: self) }

    final class Coord: NSObject, NSTextViewDelegate {
        var parent: SteeringTextView
        var textStorage: NSTextStorage?
        weak var view: NSTextView?
        var lastFocusSerial: Int = 0
        var wasCollapsed = false
        var isProgrammaticSync = false

        init(parent: SteeringTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticSync, let tv = view else { return }
            let updated = tv.string
            let onFocus = parent.onFocus
            parent.text = updated
            DispatchQueue.main.async {
                onFocus?()
            }
        }
    }
}

final class FocusableDraftNSTextView: NSTextView {
    var isCollapsedRegion: Bool = false
    var onActivateFocus: (() -> Void)?

    override var acceptsFirstResponder: Bool { isSelectable }

    override func becomeFirstResponder() -> Bool {
        if isEditable || selectedRange().length > 0 {
            _ = super.becomeFirstResponder()
        }
        guard isSelectable else { return false }
        let cb = onActivateFocus
        DispatchQueue.main.async { cb?() }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let cb = onActivateFocus
        DispatchQueue.main.async { cb?() }
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if isCollapsedRegion {
            return
        }
        super.scrollWheel(with: event)
    }
}

struct DraftTextView: NSViewRepresentable {
    let text: String
    let action: CoworkerAction
    var isCollapsed: Bool = false
    var clearSelectionSerial: Int = 0
    var onSelectionTextChange: (String) -> Void
    var onFocus: (() -> Void)? = nil
    var onPick: (String, DraftDestination) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        scroll.hasVerticalScroller = !isCollapsed
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .controlBackgroundColor

        let storage = NSTextStorage()
        context.coordinator.textStorage = storage
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv = FocusableDraftNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 180), textContainer: container)
        tv.minSize = NSSize(width: 0, height: 48)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isCollapsedRegion = isCollapsed
        tv.onActivateFocus = onFocus
        if !context.coordinator.wasCollapsed && isCollapsed, tv.window?.firstResponder === tv {
            tv.window?.makeFirstResponder(nil)
        }
        context.coordinator.wasCollapsed = isCollapsed
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = false
        tv.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        tv.textColor = .textColor
        tv.backgroundColor = .controlBackgroundColor
        tv.textContainerInset = NSSize(width: 10, height: 8)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.setAccessibilityLabel(L10n.string("cowriter.output.accessibility"))
        tv.string = text
        tv.delegate = context.coordinator
        scroll.documentView = tv

        context.coordinator.view = tv
        context.coordinator.onPick = onPick
        context.coordinator.onSelectionTextChange = onSelectionTextChange
        context.coordinator.lastClearSerial = clearSelectionSerial
        tv.menu = buildMenu(for: action, target: context.coordinator)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? FocusableDraftNSTextView else { return }
        if scroll.hasVerticalScroller != !isCollapsed {
            scroll.hasVerticalScroller = !isCollapsed
        }
        tv.isCollapsedRegion = isCollapsed
        tv.onActivateFocus = onFocus
        if !context.coordinator.wasCollapsed && isCollapsed, tv.window?.firstResponder === tv {
            tv.window?.makeFirstResponder(nil)
        }
        context.coordinator.wasCollapsed = isCollapsed
        context.coordinator.onPick = onPick
        context.coordinator.onSelectionTextChange = onSelectionTextChange
        if context.coordinator.lastAction != action {
            context.coordinator.lastAction = action
            tv.menu = buildMenu(for: action, target: context.coordinator)
        }
        if tv.string != text {
            tv.string = text
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            context.coordinator.lastReportedSelection = ""
            DispatchQueue.main.async { onSelectionTextChange("") }
        } else if context.coordinator.lastClearSerial != clearSelectionSerial {
            context.coordinator.lastClearSerial = clearSelectionSerial
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            context.coordinator.lastReportedSelection = ""
            DispatchQueue.main.async { onSelectionTextChange("") }
        }
    }

    func makeCoordinator() -> Coord { Coord(lastAction: action) }

    private func buildMenu(for action: CoworkerAction, target: Coord) -> NSMenu {
        let menu = NSMenu()
        let items: [(String, Selector)]
        switch action {
        case .continueProse:
            items = [
                ("Insert", #selector(Coord.insertAtCursor)),
                ("→ Notes", #selector(Coord.notes)),
                ("→ Inspiration", #selector(Coord.inspire)),
                ("Copy", #selector(Coord.copyText))
            ]
        case .suggestOnSelection:
            items = [
                ("→ Notes", #selector(Coord.notes)),
                ("Insert at Cursor", #selector(Coord.insertAtCursor)),
                ("Copy", #selector(Coord.copyText))
            ]
        case .chat:
            items = [
                ("Copy", #selector(Coord.copyText)),
                ("Insert at Cursor", #selector(Coord.insertAtCursor)),
                ("→ Notes", #selector(Coord.notes)),
                ("→ Inspiration", #selector(Coord.inspire))
            ]
        }
        for (title, sel) in items {
            let item = menu.addItem(withTitle: title, action: sel, keyEquivalent: "")
            item.target = target
        }
        return menu
    }

    final class Coord: NSObject, NSTextViewDelegate {
        var textStorage: NSTextStorage?
        weak var view: NSTextView?
        var lastAction: CoworkerAction
        var lastClearSerial: Int = 0
        var wasCollapsed = false
        var lastReportedSelection: String = ""
        var onPick: ((String, DraftDestination) -> Void)?
        var onSelectionTextChange: ((String) -> Void)?

        init(lastAction: CoworkerAction) {
            self.lastAction = lastAction
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            let current = sel()
            guard current != lastReportedSelection else { return }
            lastReportedSelection = current
            let cb = onSelectionTextChange
            DispatchQueue.main.async { cb?(current) }
        }

        private func sel() -> String {
            guard let tv = view else { return "" }
            let r = tv.selectedRange()
            let ns = tv.string as NSString
            guard r.location != NSNotFound, r.length > 0, r.location + r.length <= ns.length else {
                return ""
            }
            return ns.substring(with: r)
        }

        private func dispatch(_ dest: DraftDestination) {
            guard let tv = view else { return }
            let scope = DraftActionScope.resolve(fullText: tv.string, selectedText: sel())
            guard !scope.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            onPick?(scope.targetText, dest)
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            onSelectionTextChange?("")
        }

        @objc func copyText() { dispatch(.copy) }
        @objc func insertAtCursor() { dispatch(.insertAtCursor) }
        @objc func replaceSelection() { dispatch(.replaceSelection) }
        @objc func insertAfterSelection() { dispatch(.insertAfterSelection) }
        @objc func notes() { dispatch(.notes) }
        @objc func inspire() { dispatch(.inspiration) }
    }
}

// MARK: - Self-Sizing Non-Scrolling Bubble Text View (Chat §3.2)

final class IntrinsicBubbleNSTextView: NSTextView {
    override var intrinsicContentSize: NSSize {
        guard let layoutManager = self.layoutManager,
              let textContainer = self.textContainer else {
            return super.intrinsicContentSize
        }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        return NSSize(
            width: ceil(used.width + textContainerInset.width * 2),
            height: max(20, ceil(used.height + textContainerInset.height * 2))
        )
    }

    override func layout() {
        if let tc = textContainer, bounds.width > 1 {
            let targetWidth = max(1, bounds.width - textContainerInset.width * 2)
            if abs(tc.containerSize.width - targetWidth) > 0.5 {
                tc.containerSize = NSSize(width: targetWidth, height: .greatestFiniteMagnitude)
                invalidateIntrinsicContentSize()
            }
        }
        super.layout()
    }

    override func scrollWheel(with event: NSEvent) {
        // Forward all scroll events directly to the outer transcript ScrollView.
        nextResponder?.scrollWheel(with: event)
    }
}

struct BubbleTextView: NSViewRepresentable {
    let text: String
    var clearSelectionSerial: Int = 0
    var onSelectionTextChange: (String) -> Void
    var onPick: (String, DraftDestination) -> Void

    func makeNSView(context: Context) -> IntrinsicBubbleNSTextView {
        let storage = NSTextStorage()
        context.coordinator.textStorage = storage
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)

        let container = NSTextContainer(size: NSSize(width: 260, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layout.addTextContainer(container)

        let tv = IntrinsicBubbleNSTextView(frame: .zero, textContainer: container)
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.delegate = context.coordinator

        applyAttributedText(text, to: tv)
        context.coordinator.view = tv
        context.coordinator.lastRenderedText = text
        context.coordinator.lastClearSerial = clearSelectionSerial
        context.coordinator.onPick = onPick
        context.coordinator.onSelectionTextChange = onSelectionTextChange
        tv.menu = buildChatMenu(target: context.coordinator)
        return tv
    }

    func updateNSView(_ tv: IntrinsicBubbleNSTextView, context: Context) {
        context.coordinator.onPick = onPick
        context.coordinator.onSelectionTextChange = onSelectionTextChange

        if context.coordinator.lastRenderedText != text {
            context.coordinator.lastRenderedText = text
            applyAttributedText(text, to: tv)
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            tv.invalidateIntrinsicContentSize()
            DispatchQueue.main.async { onSelectionTextChange("") }
        } else if context.coordinator.lastClearSerial != clearSelectionSerial {
            context.coordinator.lastClearSerial = clearSelectionSerial
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            DispatchQueue.main.async { onSelectionTextChange("") }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: IntrinsicBubbleNSTextView, context: Context) -> CGSize {
        guard let layoutManager = nsView.layoutManager,
              let textContainer = nsView.textContainer else {
            return CGSize(width: proposal.width ?? 200, height: 20)
        }

        let insetW = nsView.textContainerInset.width * 2
        let insetH = nsView.textContainerInset.height * 2

        if let proposedW = proposal.width {
            if proposedW <= 1 {
                return CGSize(width: 0, height: 20)
            }
            if proposedW.isFinite {
                let targetWidth = max(1, proposedW - insetW)
                textContainer.containerSize = NSSize(width: targetWidth, height: .greatestFiniteMagnitude)
                layoutManager.ensureLayout(for: textContainer)
                let used = layoutManager.usedRect(for: textContainer)
                let measuredW = min(proposedW, ceil(used.width + insetW + 1))
                let measuredH = max(20, ceil(used.height + insetH))
                return CGSize(width: measuredW, height: measuredH)
            }
        }

        textContainer.containerSize = NSSize(width: 4_000 as CGFloat, height: CGFloat.greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        return CGSize(
            width: ceil(used.width + insetW + 1),
            height: max(20, ceil(used.height + insetH))
        )
    }

    func makeCoordinator() -> Coord { Coord() }

    private func applyAttributedText(_ string: String, to tv: NSTextView) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.5
        paragraph.paragraphSpacing = 4

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        tv.textStorage?.setAttributedString(NSAttributedString(string: string, attributes: attrs))
    }

    private func buildChatMenu(target: Coord) -> NSMenu {
        let menu = NSMenu()
        let items: [(String, Selector)] = [
            ("Copy", #selector(Coord.copyText)),
            ("Insert at Cursor", #selector(Coord.insertAtCursor)),
            ("→ Notes", #selector(Coord.notes)),
            ("→ Inspiration", #selector(Coord.inspire))
        ]
        for (title, sel) in items {
            let item = menu.addItem(withTitle: title, action: sel, keyEquivalent: "")
            item.target = target
        }
        return menu
    }

    final class Coord: NSObject, NSTextViewDelegate {
        var textStorage: NSTextStorage?
        weak var view: NSTextView?
        var lastRenderedText: String = ""
        var lastClearSerial: Int = 0
        var onPick: ((String, DraftDestination) -> Void)?
        var onSelectionTextChange: ((String) -> Void)?

        func textViewDidChangeSelection(_ notification: Notification) {
            onSelectionTextChange?(sel())
        }

        private func sel() -> String {
            guard let tv = view else { return "" }
            let r = tv.selectedRange()
            let ns = tv.string as NSString
            guard r.location != NSNotFound, r.length > 0, r.location + r.length <= ns.length else {
                return ""
            }
            return ns.substring(with: r)
        }

        private func dispatch(_ dest: DraftDestination) {
            guard let tv = view else { return }
            let scope = DraftActionScope.resolve(fullText: tv.string, selectedText: sel())
            guard !scope.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            onPick?(scope.targetText, dest)
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            onSelectionTextChange?("")
        }

        @objc func copyText() { dispatch(.copy) }
        @objc func insertAtCursor() { dispatch(.insertAtCursor) }
        @objc func notes() { dispatch(.notes) }
        @objc func inspire() { dispatch(.inspiration) }
    }
}

// MARK: - Auto-Growing Chat Composer Input (§3.2 / R6)

final class ChatComposerNSTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?
    var onSubmitShortcut: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            let cb = onFocusChange
            DispatchQueue.main.async { cb?(true) }
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            let cb = onFocusChange
            DispatchQueue.main.async { cb?(false) }
        }
        return resigned
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command && (event.charactersIgnoringModifiers == "\r" || event.keyCode == 36 || event.keyCode == 76) {
            onSubmitShortcut?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct AutoGrowingChatInputView: NSViewRepresentable {
    @Binding var text: String
    let allowVerticalScroll: Bool
    var onFocusChange: (Bool) -> Void
    var onMeasuredHeightChange: (CGFloat) -> Void
    var onSend: () -> Void

    static let singleLineHeight: CGFloat = 34
    static let threeLineHeight: CGFloat = 68

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 280, height: Self.singleLineHeight))
        scroll.hasVerticalScroller = allowVerticalScroll
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let storage = NSTextStorage()
        context.coordinator.textStorage = storage
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 260, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)

        let tv = ChatComposerNSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: Self.singleLineHeight), textContainer: container)
        tv.minSize = NSSize(width: 0, height: Self.singleLineHeight)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = true
        tv.importsGraphics = false
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        tv.font = font
        tv.defaultParagraphStyle = paragraph
        tv.typingAttributes = [
            .font: font,
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: paragraph
        ]
        tv.textColor = .textColor
        tv.insertionPointColor = .textColor
        tv.textContainerInset = NSSize(width: 6, height: 7)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.setAccessibilityLabel(L10n.string("chat.composer.accessibility"))

        tv.onFocusChange = onFocusChange
        tv.onSubmitShortcut = onSend
        tv.string = text
        tv.delegate = context.coordinator
        scroll.documentView = tv

        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coord.clipFrameDidChange),
            name: NSView.frameDidChangeNotification,
            object: scroll.contentView
        )

        context.coordinator.view = tv
        context.coordinator.onMeasuredHeightChange = onMeasuredHeightChange
        DispatchQueue.main.async {
            context.coordinator.recalculateHeight()
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? ChatComposerNSTextView else { return }
        if scroll.hasVerticalScroller != allowVerticalScroll {
            scroll.hasVerticalScroller = allowVerticalScroll
        }
        tv.onFocusChange = onFocusChange
        tv.onSubmitShortcut = onSend
        context.coordinator.parent = self
        context.coordinator.onMeasuredHeightChange = onMeasuredHeightChange

        if tv.string != text && !context.coordinator.isProgrammaticSync {
            context.coordinator.isProgrammaticSync = true
            tv.string = text
            context.coordinator.isProgrammaticSync = false
            context.coordinator.recalculateHeight()
        }
    }

    func makeCoordinator() -> Coord { Coord(parent: self) }

    final class Coord: NSObject, NSTextViewDelegate {
        var parent: AutoGrowingChatInputView
        var textStorage: NSTextStorage?
        weak var view: NSTextView?
        var onMeasuredHeightChange: ((CGFloat) -> Void)?
        var lastReportedHeight: CGFloat = 0
        var isProgrammaticSync = false

        init(parent: AutoGrowingChatInputView) {
            self.parent = parent
        }

        @objc func clipFrameDidChange(_ note: Notification) {
            recalculateHeight()
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticSync, let tv = view else { return }
            parent.text = tv.string
            recalculateHeight()
        }

        func recalculateHeight() {
            guard let tv = view,
                  let layout = tv.layoutManager,
                  let container = tv.textContainer else { return }
            layout.ensureLayout(for: container)
            let used = layout.usedRect(for: container)
            let measured = max(
                AutoGrowingChatInputView.singleLineHeight,
                ceil(used.height + tv.textContainerInset.height * 2 + 2)
            )
            guard abs(measured - lastReportedHeight) > 0.5 else { return }
            lastReportedHeight = measured
            let cb = onMeasuredHeightChange
            DispatchQueue.main.async {
                cb?(measured)
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}
