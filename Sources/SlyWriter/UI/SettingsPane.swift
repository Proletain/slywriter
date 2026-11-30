import AppKit
import SwiftUI

struct SettingsPane: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var key = ""
    @State private var status = ""
    @State private var testing = false

    private var profile: ProviderProfile { ProviderProfile.find(ws.ai.providerID) }

    var body: some View {
        Form {
            Section("Novel library") {
                HStack {
                    Text((ws.libraryRoot.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(ws.libraryRoot.path)
                    Spacer()
                    Button("Choose…") { chooseLibrary() }
                    Button("Reset") { ws.libraryRoot = NovelLibrary.defaultRoot }
                        .disabled(ws.libraryRoot.standardizedFileURL == NovelLibrary.defaultRoot.standardizedFileURL)
                }
                Text("Default is ~/Documents/SlywriterNovels. Each sub-folder with chapters/ or project.json appears on the home screen; folder name is the novel title.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("AI provider") {
            Picker("Provider", selection: $ws.ai.providerID) {
                ForEach(ProviderProfile.catalog) { p in
                    Text(p.label).tag(p.id)
                }
            }
            .onChange(of: ws.ai.providerID) { _, v in
                key = APIKeyVault.load(provider: v) ?? ""
                let p = ProviderProfile.find(v)
                if !p.models.contains(ws.ai.model) {
                    ws.ai.model = p.models[0]
                }
                status = ""
                ws.ai.save()
            }

            HStack {
                TextField("Model ID", text: $ws.ai.model)
                Menu("Presets") {
                    ForEach(profile.models, id: \.self) { m in
                        Button(m) { ws.ai.model = m }
                    }
                }
                .fixedSize()
            }

            if ws.ai.providerID == "ollama" {
                Text("Ollama runs locally without an API key.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                SecureField("API key (stored in macOS Keychain)", text: $key)
                Link("Get \(profile.label) API key", destination: profile.help)
            }

            TextField("Custom API base URL (optional)", text: Binding(
                get: { ws.ai.customBaseURL ?? "" },
                set: { ws.ai.customBaseURL = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            ))

            HStack {
                Button("Save") {
                    saveSettings()
                    status = ws.ai.providerID == "ollama" ? "Saved settings." : "Saved key to Keychain."
                }
                .buttonStyle(.borderedProminent)

                Button("Test Connection") {
                    Task { await test() }
                }
                .disabled(testing)

                if testing {
                    ProgressView().controlSize(.small)
                }
            }

            if !status.isEmpty {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(status.hasPrefix("Error") ? .red : .secondary)
                    .textSelection(.enabled)
            }
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            key = APIKeyVault.load(provider: ws.ai.providerID) ?? ""
        }
        .onDisappear { ws.ai.save() }
    }

    private func chooseLibrary() {
        let panel = NSOpenPanel()
        panel.prompt = "Use as Library"
        panel.message = "Choose the folder that contains your novel folders."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = ws.libraryRoot
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ws.libraryRoot = url
    }

    private func saveSettings() {
        if ws.ai.providerID != "ollama" && !key.isEmpty {
            try? APIKeyVault.save(key, provider: ws.ai.providerID)
        }
        ws.ai.save()
    }

    private func test() async {
        saveSettings()
        testing = true
        defer { testing = false }
        do {
            let reply = try await CompletionClient().complete(
                messages: [ChatMessage(role: .user, content: "Reply OK")],
                settings: ws.ai
            )
            status = "Connected: \(reply.prefix(80))"
        } catch {
            status = "Error: \(error.localizedDescription)"
        }
    }
}
