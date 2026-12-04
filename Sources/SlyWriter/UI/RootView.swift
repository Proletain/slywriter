import AppKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject var ws: WorkspaceStore
    @AppStorage("slywriter.ui.showNavigator") private var showNavigator = true
    @AppStorage("slywriter.ui.showCowriter") private var showCowriter = true
    @AppStorage("slywriter.ui.navWidth") private var storedNavWidth: Double = 235
    @AppStorage("slywriter.ui.cowriterWidth") private var storedCowriterWidth: Double = 365
    @State private var lastOpenedPane: SecondaryPane = .cowriter
    @State private var isDraggingPane = false

    private enum SecondaryPane { case navigator, cowriter }

    private let minEditorWidth: CGFloat = 380
    private let minNavWidth: CGFloat = 200
    private let idealNavWidth: CGFloat = 235
    private let maxNavWidth: CGFloat = 320
    private let minCowriterWidth: CGFloat = 310
    private let idealCowriterWidth: CGFloat = 365
    private let maxCowriterWidth: CGFloat = 480

    var body: some View {
        GeometryReader { geo in
            let totalWidth = geo.size.width
            let layout = computeLayout(totalWidth: totalWidth)
            ZStack(alignment: .bottom) {
                if ws.project == nil {
                    HomeView()
                } else {
                    HStack(spacing: 0) {
                        if layout.showNav {
                            NavigatorSidebar()
                                .frame(width: layout.navWidth)
                            PaneResizeHandle(
                                edge: .leading,
                                currentWidth: layout.navWidth,
                                minWidth: minNavWidth,
                                maxWidth: min(maxNavWidth, max(minNavWidth, totalWidth - minEditorWidth - (layout.showCowriter ? layout.cowriterWidth : 0))),
                                idealWidth: idealNavWidth,
                                onDraggingChanged: { isDraggingPane = $0 },
                                onWidthChange: { storedNavWidth = Double($0) }
                            )
                        }

                        EditorWorkspaceView()
                            .frame(minWidth: minEditorWidth, maxWidth: .infinity, maxHeight: .infinity)

                        if layout.showCowriter {
                            PaneResizeHandle(
                                edge: .trailing,
                                currentWidth: layout.cowriterWidth,
                                minWidth: minCowriterWidth,
                                maxWidth: min(maxCowriterWidth, max(minCowriterWidth, totalWidth - minEditorWidth - (layout.showNav ? layout.navWidth : 0))),
                                idealWidth: idealCowriterWidth,
                                onDraggingChanged: { isDraggingPane = $0 },
                                onWidthChange: { storedCowriterWidth = Double($0) }
                            )
                            CowriterPanel()
                                .frame(width: layout.cowriterWidth)
                        }
                    }
                }

                // Surface status feedback as a non-shifting floating toast across HomeView and all workspace tabs.
                if let toast = ws.actionFeedback {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(toast)
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 4, y: 2)
                    .padding(.bottom, 16)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if ws.project != nil {
                    Button {
                        ws.closeProject()
                    } label: {
                        Label(L10n.string("root.home"), systemImage: "house")
                    }
                    .help(L10n.string("root.home.help"))

                    Button {
                        toggleNavigator()
                    } label: {
                        Label(L10n.string("app.toggleNavigator"), systemImage: "sidebar.left")
                    }
                    .help(L10n.string("root.toggleNavigator.help"))
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if ws.project != nil {
                    Button {
                        ws.showMemorySheet = true
                    } label: {
                        Label(L10n.string("root.memoryChart"), systemImage: "tablecells")
                    }
                    .help(L10n.string("root.memoryChart.help"))
                }

                SettingsLink {
                    Label(L10n.string("root.settings"), systemImage: "gearshape")
                }
                .help(L10n.string("root.settings.help"))

                if ws.project != nil {
                    Button {
                        toggleCowriter()
                    } label: {
                        Label(L10n.string("app.toggleCowriter"), systemImage: "sidebar.right")
                    }
                    .help(L10n.string("root.toggleCowriter.help"))
                }
            }
        }
        .sheet(isPresented: $ws.showMemorySheet) {
            MemoryEditor()
                .environmentObject(ws)
        }
        .sheet(isPresented: $ws.showRenameOpenNovelSheet) {
            if let proj = ws.project {
                RenameNovelDialog(subject: .openProject(currentName: proj.title))
                    .environmentObject(ws)
            }
        }
        .sheet(isPresented: $ws.showImportSheet) {
            if let proj = ws.project {
                ImportNovelDialog(sourceRoot: proj.root)
                    .environmentObject(ws)
            }
        }
        .alert(item: $ws.globalAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text(L10n.string("common.ok")))
            )
        }
        .alert(item: $ws.pendingOverWindow) { req in
            Alert(
                title: Text(L10n.string("root.overWindow.title")),
                message: Text(req.estimate.warningDetail),
                primaryButton: .default(Text(L10n.string("root.overWindow.sendAnyway"))) {
                    ws.confirmOverWindowSend()
                },
                secondaryButton: .cancel(Text(L10n.string("root.overWindow.cancel"))) {
                    ws.cancelOverWindowSend()
                }
            )
        }
        .task {
            await ws.refreshRemoteModelCatalogOnce()
        }
        .alert(item: $ws.pendingSwitch) { req in
            let isClosingWindow = req.target == .closeWindow
            return Alert(
                title: Text(L10n.string("root.unsavedSwitch.title")),
                message: Text(isClosingWindow
                              ? L10n.format("root.unsavedSwitch.closingMessage", req.errorMessage)
                              : L10n.format("root.unsavedSwitch.switchingMessage", req.errorMessage)),
                primaryButton: .default(Text(L10n.string("editor.retrySave"))) {
                    if ws.flushAllPendingSaves() {
                        ws.cancelPendingSwitch()
                        switch req.target {
                        case .chapter(let ch): ws.selectChapter(ch)
                        case .auxiliary(let item): ws.selectAuxiliaryFile(item)
                        case .openProject(let url): Task { await ws.open(url) }
                        case .closeProject: ws.closeProject()
                        case .closeWindow:
                            ws.closeProject(forceDiscard: true)
                            MainWindowCoordinator.shared.forceCloseMainWindow()
                        }
                    }
                },
                secondaryButton: .destructive(Text(isClosingWindow ? "Discard & Close" : "Discard & Switch")) {
                    ws.resolvePendingSwitchDiscard()
                }
            )
        }
        .onChange(of: ws.openFolderSignal) { _, _ in pickFolder() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            _ = ws.flushAllPendingSaves()
        }
        .onReceive(NotificationCenter.default.publisher(for: .slyToggleNavigator)) { _ in
            toggleNavigator()
        }
        .onReceive(NotificationCenter.default.publisher(for: .slyToggleCowriter)) { _ in
            toggleCowriter()
        }
    }

    private func toggleNavigator() {
        withAnimation(.easeInOut(duration: 0.16)) {
            showNavigator.toggle()
            if showNavigator { lastOpenedPane = .navigator }
        }
    }

    private func toggleCowriter() {
        withAnimation(.easeInOut(duration: 0.16)) {
            showCowriter.toggle()
            if showCowriter { lastOpenedPane = .cowriter }
        }
    }

    private struct PaneLayout {
        let showNav: Bool
        let showCowriter: Bool
        let navWidth: CGFloat
        let cowriterWidth: CGFloat
    }

    private func computeLayout(totalWidth: CGFloat) -> PaneLayout {
        var wantNav = showNavigator
        var wantCowriter = showCowriter

        if !isDraggingPane {
            if wantNav && wantCowriter && totalWidth < (minNavWidth + minEditorWidth + minCowriterWidth) {
                if lastOpenedPane == .cowriter {
                    wantNav = false
                } else {
                    wantCowriter = false
                }
            }
            if wantCowriter && !wantNav && totalWidth < (minEditorWidth + minCowriterWidth) {
                wantCowriter = false
            }
            if wantNav && !wantCowriter && totalWidth < (minNavWidth + minEditorWidth) {
                wantNav = false
            }
        }

        let desiredNav = CGFloat(storedNavWidth)
        let desiredCowriter = CGFloat(storedCowriterWidth)

        let navMaxForWindow = max(minNavWidth, totalWidth - minEditorWidth - (wantCowriter ? minCowriterWidth : 0))
        let navW: CGFloat = wantNav
            ? min(maxNavWidth, min(navMaxForWindow, max(minNavWidth, desiredNav)))
            : 0

        let cowMaxForWindow = max(minCowriterWidth, totalWidth - minEditorWidth - navW)
        let cowW: CGFloat = wantCowriter
            ? min(maxCowriterWidth, min(cowMaxForWindow, max(minCowriterWidth, desiredCowriter)))
            : 0

        return PaneLayout(showNav: wantNav, showCowriter: wantCowriter, navWidth: navW, cowriterWidth: cowW)
    }

    private func pickFolder() {
        Task {
            guard let url = await FolderPicker.chooseDirectory(prompt: "Open", canCreateDirectories: false) else { return }
            await ws.open(url)
        }
    }
}

private struct PaneResizeHandle: View {
    enum Edge { case leading, trailing }

    let edge: Edge
    let currentWidth: CGFloat
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let idealWidth: CGFloat
    let onDraggingChanged: (Bool) -> Void
    let onWidthChange: (CGFloat) -> Void

    @State private var dragStartWidth: CGFloat?
    @State private var isHovered = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isHovered || dragStartWidth != nil ? Color.accentColor.opacity(0.45) : Color(nsColor: .separatorColor))
                .frame(width: isHovered || dragStartWidth != nil ? 2 : 1)
        }
        .frame(width: 6)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth == nil {
                        dragStartWidth = currentWidth
                        onDraggingChanged(true)
                    }
                    let base = dragStartWidth ?? currentWidth
                    let signedDelta = edge == .leading ? value.translation.width : -value.translation.width
                    let clamped = min(maxWidth, max(minWidth, base + signedDelta))
                    onWidthChange(clamped)
                }
                .onEnded { _ in
                    dragStartWidth = nil
                    onDraggingChanged(false)
                }
        )
        .onTapGesture(count: 2) {
            onWidthChange(min(maxWidth, max(minWidth, idealWidth)))
        }
        .help(L10n.string("root.divider.help"))
    }
}

extension Notification.Name {
    static let slyToggleNavigator = Notification.Name("slywriter.toggleNavigator")
    static let slyToggleCowriter = Notification.Name("slywriter.toggleCowriter")
}
