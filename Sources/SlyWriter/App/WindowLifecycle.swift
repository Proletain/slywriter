import AppKit
import SwiftUI

@MainActor
final class MainWindowCoordinator {
    static let shared = MainWindowCoordinator()
    static let mainWindowID = "main"
    static let windowIdentifier = NSUserInterfaceItemIdentifier("slywriter.main")

    weak var workspace: WorkspaceStore?
    weak var mainWindow: NSWindow?
    var openWindowAction: ((String) -> Void)?

    private var delegateProxy: MainWindowDelegateProxy?
    private(set) var hasPresentedInitialMainWindow = false
    private var pendingMakeKeyOnAttach = false
    private var forceCloseOnce = false
    var isTerminating = false

    func attach(window: NSWindow, workspace: WorkspaceStore, title: String) {
        self.workspace = workspace
        self.mainWindow = window
        self.hasPresentedInitialMainWindow = true

        if window.identifier != Self.windowIdentifier {
            window.identifier = Self.windowIdentifier
        }
        if window.title != title {
            window.title = title
        }

        if !(window.delegate is MainWindowDelegateProxy) {
            let proxy = MainWindowDelegateProxy()
            proxy.forwardingDelegate = window.delegate
            proxy.coordinator = self
            self.delegateProxy = proxy
            window.delegate = proxy
        }

        if pendingMakeKeyOnAttach {
            pendingMakeKeyOnAttach = false
            DispatchQueue.main.async {
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
                NSApp?.activate()
            }
        }
    }

    /// Returns the active or minimized main window if one currently exists (excludes closed windows).
    func findMainWindow() -> NSWindow? {
        if let mainWindow, (mainWindow.isVisible || mainWindow.isMiniaturized) {
            return mainWindow
        }
        return NSApp?.windows.first { win in
            win.identifier == Self.windowIdentifier && (win.isVisible || win.isMiniaturized)
        }
    }

    /// True when at least one standard app window (main or Settings) is visible and not minimized.
    var hasAnyVisibleAppWindow: Bool {
        (NSApp?.windows ?? []).contains { win in
            win.isVisible && !win.isMiniaturized && win.canBecomeKey && !(win is NSPanel)
        }
    }

    /// Restores or recreates the single main window and brings it front and key (§4.2–§4.4).
    func reopenMainWindow() {
        if let win = findMainWindow() {
            if win.isMiniaturized {
                win.deminiaturize(nil)
            }
            win.makeKeyAndOrderFront(nil)
            NSApp?.activate()
            return
        }

        // Main window is closed — ensure session is cleanly at Home before reopening.
        if let ws = workspace, ws.project != nil {
            if ws.flushAllPendingSaves() {
                ws.closeProject(forceDiscard: true)
            }
        }

        pendingMakeKeyOnAttach = true
        openWindowAction?(Self.mainWindowID)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let win = self.findMainWindow() {
                self.pendingMakeKeyOnAttach = false
                if win.isMiniaturized {
                    win.deminiaturize(nil)
                }
                win.makeKeyAndOrderFront(nil)
            }
            NSApp?.activate()
        }
    }

    /// Intercepts ⌘W / close button to flush pending saves and return to Home; cancels close on save failure (§4.3).
    func handleWindowShouldClose(_ sender: NSWindow) -> Bool {
        if isTerminating || forceCloseOnce {
            forceCloseOnce = false
            if !isTerminating {
                workspace?.closeProject(forceDiscard: true)
                sender.title = "slywriter"
            }
            return true
        }

        guard let ws = workspace else { return true }
        if !ws.flushAllPendingSaves() {
            let errMsg: String
            if case .failed(let msg) = ws.saveStatus {
                errMsg = msg
            } else {
                errMsg = "Could not save your changes before closing."
            }
            ws.pendingSwitch = PendingSwitchRequest(target: .closeWindow, errorMessage: errMsg)
            return false
        }

        ws.closeProject(forceDiscard: true)
        sender.title = "slywriter"
        return true
    }

    func handleWindowWillClose(_ window: NSWindow) {
        if !isTerminating, let ws = workspace, ws.project != nil {
            _ = ws.flushAllPendingSaves()
            ws.closeProject(forceDiscard: true)
        }
        if window === mainWindow {
            if let proxy = delegateProxy, window.delegate === proxy {
                window.delegate = proxy.forwardingDelegate
            }
            mainWindow = nil
            delegateProxy = nil
        }
    }

    func forceCloseMainWindow() {
        forceCloseOnce = true
        mainWindow?.performClose(nil)
    }

    func resetForTesting() {
        workspace = nil
        mainWindow = nil
        delegateProxy = nil
        openWindowAction = nil
        hasPresentedInitialMainWindow = false
        pendingMakeKeyOnAttach = false
        forceCloseOnce = false
        isTerminating = false
    }
}

@MainActor
final class MainWindowDelegateProxy: NSObject, NSWindowDelegate {
    weak var forwardingDelegate: (any NSWindowDelegate)?
    weak var coordinator: MainWindowCoordinator?

    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return forwardingDelegate?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let fwd = forwardingDelegate, fwd.responds(to: aSelector) {
            return fwd
        }
        return super.forwardingTarget(for: aSelector)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let coordinator, !coordinator.handleWindowShouldClose(sender) {
            return false
        }
        return forwardingDelegate?.windowShouldClose?(sender) ?? true
    }

    func windowWillClose(_ notification: Notification) {
        if let win = notification.object as? NSWindow {
            coordinator?.handleWindowWillClose(win)
        }
        forwardingDelegate?.windowWillClose?(notification)
    }
}

final class SlyWriterAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            MainWindowCoordinator.shared.reopenMainWindow()
        }
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated {
            let coord = MainWindowCoordinator.shared
            if coord.hasPresentedInitialMainWindow && !coord.hasAnyVisibleAppWindow {
                coord.reopenMainWindow()
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let coord = MainWindowCoordinator.shared
            if let ws = coord.workspace, !ws.flushAllPendingSaves() {
                coord.reopenMainWindow()
                let errMsg: String
                if case .failed(let msg) = ws.saveStatus {
                    errMsg = msg
                } else {
                    errMsg = "Could not save pending changes before quitting."
                }
                ws.presentError("Could Not Save Before Quitting", errMsg)
                return .terminateCancel
            }
            coord.isTerminating = true
            return .terminateNow
        }
    }
}

struct MainWindowBridgeView: View {
    @ObservedObject var workspace: WorkspaceStore
    @Environment(\.openWindow) private var openWindow

    private var windowTitle: String {
        workspace.project.map { "slywriter — \($0.title)" } ?? "slywriter"
    }

    var body: some View {
        MainWindowAccessor(workspace: workspace, title: windowTitle)
            .frame(width: 0, height: 0)
            .onAppear {
                let action = openWindow
                MainWindowCoordinator.shared.workspace = workspace
                MainWindowCoordinator.shared.openWindowAction = { id in
                    action(id: id)
                }
            }
    }
}

struct MainWindowAccessor: NSViewRepresentable {
    let workspace: WorkspaceStore
    let title: String

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.onWindowAttached = { window in
            MainWindowCoordinator.shared.attach(window: window, workspace: workspace, title: title)
        }
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.onWindowAttached = { window in
            MainWindowCoordinator.shared.attach(window: window, workspace: workspace, title: title)
        }
        if let window = nsView.window {
            MainWindowCoordinator.shared.attach(window: window, workspace: workspace, title: title)
        }
    }

    final class AnchorView: NSView {
        var onWindowAttached: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindowAttached?(window)
            }
        }
    }
}
