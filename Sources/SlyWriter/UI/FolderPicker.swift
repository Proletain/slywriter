import AppKit
import Foundation

enum FolderPicker {
    /// Presents a directory chooser on the key window (sheet when possible).
    @MainActor
    static func chooseDirectory(prompt: String, canCreateDirectories: Bool = true) async -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.prompt = prompt
        panel.message = "Select a folder for your novel project"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = canCreateDirectories
        panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first

        let window = NSApp.keyWindow
            ?? NSApp.mainWindow
            ?? NSApp.windows.first { $0.isVisible }

        if let window {
            return await withCheckedContinuation { cont in
                panel.beginSheetModal(for: window) { response in
                    cont.resume(returning: response == .OK ? panel.url : nil)
                }
            }
        }

        let response = panel.runModal()
        return response == .OK ? panel.url : nil
    }
}