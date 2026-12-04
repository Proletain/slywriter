import SwiftUI

@main
struct SlyWriterApp: App {
    @NSApplicationDelegateAdaptor(SlyWriterAppDelegate.self) private var appDelegate
    @StateObject private var workspace = WorkspaceStore()
    @AppStorage("slywriter.editor.fontSize") private var editorFontSize: Double = 15

    var body: some Scene {
        Window("slywriter", id: MainWindowCoordinator.mainWindowID) {
            RootView()
                .environmentObject(workspace)
                .frame(minWidth: 820, minHeight: 560)
                .background(MainWindowBridgeView(workspace: workspace))
        }
        .defaultSize(width: 1280, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L10n.string("app.newChapter")) { workspace.newChapter() }
                    .keyboardShortcut("n", modifiers: [.command])
                    .disabled(workspace.project == nil)

                Button(L10n.string("app.openFolder")) { workspace.requestOpenFolder() }
                    .keyboardShortcut("o", modifiers: [.command])
            }
            CommandGroup(replacing: .saveItem) {
                Button(L10n.string("app.save")) { _ = workspace.saveActiveDocumentNow() }
                    .keyboardShortcut("s", modifiers: [.command])
                    .disabled(workspace.activeDocument == nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button(L10n.string("app.undo")) { EditorUndoRegistry.shared.undo() }
                    .keyboardShortcut("z", modifiers: [.command])
                Button(L10n.string("app.redo")) { EditorUndoRegistry.shared.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu(L10n.string("app.menu.project")) {
                Button(L10n.string("app.backToHome")) { workspace.closeProject() }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                    .disabled(workspace.project == nil)

                Button(L10n.string("app.openFolder")) { workspace.requestOpenFolder() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])

                Button(L10n.string("app.renameNovel")) { workspace.showRenameOpenNovelSheet = true }
                    .disabled(workspace.project == nil)

                if workspace.isCurrentProjectOutsideLibrary {
                    Button(L10n.string("app.importIntoLibrary")) { workspace.showImportSheet = true }
                }

                Divider()

                Button(L10n.string("app.memoryChart")) { workspace.showMemorySheet = true }
                    .keyboardShortcut("m", modifiers: [.command])
                    .disabled(workspace.project == nil)
            }
            CommandGroup(after: .toolbar) {
                Button(L10n.string("app.toggleNavigator")) {
                    NotificationCenter.default.post(name: .slyToggleNavigator, object: nil)
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button(L10n.string("app.toggleCowriter")) {
                    NotificationCenter.default.post(name: .slyToggleCowriter, object: nil)
                }
                .keyboardShortcut("2", modifiers: [.command, .option])

                Divider()

                Button(L10n.string("app.zoomIn")) {
                    editorFontSize = min(28, editorFontSize + 1)
                }
                .keyboardShortcut("+", modifiers: [.command])

                Button(L10n.string("app.zoomOut")) {
                    editorFontSize = max(11, editorFontSize - 1)
                }
                .keyboardShortcut("-", modifiers: [.command])

                Button(L10n.string("app.actualSize")) {
                    editorFontSize = 15
                }
                .keyboardShortcut("0", modifiers: [.command])
            }
        }
        Settings {
            SettingsPane()
                .environmentObject(workspace)
        }
    }
}
