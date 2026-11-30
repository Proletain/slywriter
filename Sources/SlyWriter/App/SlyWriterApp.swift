import SwiftUI

@main
struct SlyWriterApp: App {
    @StateObject private var workspace = WorkspaceStore()
    @AppStorage("slywriter.editor.fontSize") private var editorFontSize: Double = 15

    var body: some Scene {
        WindowGroup(workspace.project.map { "slywriter — \($0.title)" } ?? "slywriter") {
            RootView()
                .environmentObject(workspace)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 1280, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chapter") { workspace.newChapter() }
                    .keyboardShortcut("N", modifiers: [.command])
                    .disabled(workspace.project == nil)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { _ = workspace.saveActiveDocumentNow() }
                    .keyboardShortcut("S", modifiers: [.command])
                    .disabled(workspace.activeDocument == nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { EditorUndoRegistry.shared.undo() }
                    .keyboardShortcut("z", modifiers: [.command])
                Button("Redo") { EditorUndoRegistry.shared.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("Project") {
                Button("Back to Home") { workspace.closeProject() }
                    .keyboardShortcut("H", modifiers: [.command, .shift])
                    .disabled(workspace.project == nil)
                Button("Open Folder…") { workspace.requestOpenFolder() }
                    .keyboardShortcut("O", modifiers: [.command, .shift])
                Divider()
                Button("Memory Chart…") { workspace.showMemorySheet = true }
                    .keyboardShortcut("M", modifiers: [.command])
                    .disabled(workspace.project == nil)
            }
            CommandGroup(after: .toolbar) {
                Button("Toggle Navigator") {
                    NotificationCenter.default.post(name: .slyToggleNavigator, object: nil)
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button("Toggle Cowriter") {
                    NotificationCenter.default.post(name: .slyToggleCowriter, object: nil)
                }
                .keyboardShortcut("2", modifiers: [.command, .option])

                Divider()

                Button("Zoom In") {
                    editorFontSize = min(28, editorFontSize + 1)
                }
                .keyboardShortcut("+", modifiers: [.command])

                Button("Zoom Out") {
                    editorFontSize = max(11, editorFontSize - 1)
                }
                .keyboardShortcut("-", modifiers: [.command])

                Button("Actual Size") {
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
