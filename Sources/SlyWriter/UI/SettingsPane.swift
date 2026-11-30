import AppKit
import SwiftUI

struct SettingsPane: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var key = ""
    @State private var status = ""
    @State private var testing = false
    @State private var refreshingModels = false

    private var profile: ProviderProfile { ProviderProfile.find(ws.ai.providerID) }

    private var presetModelIDs: [String] {
        _ = ws.remoteCatalogVersion
        return ModelCatalog.presetModels(for: ws.ai.providerID)
    }

    private var activeWindowSpec: ModelWindowSpec {
        _ = ws.remoteCatalogVersion
        return ModelCatalog.windowSpec(for: ws.ai.model)
    }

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
                    let models = ModelCatalog.presetModels(for: v)
                    if !models.contains(ws.ai.model), let first = models.first {
                        ws.ai.model = first
                    }
                    status = ""
                    ws.ai.save()
                }

                if ws.ai.providerID == "dzmm" {
                    Picker("DZMM API mode", selection: $ws.ai.dzmmMode) {
                        ForEach(DZMMAPIMode.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .onChange(of: ws.ai.dzmmMode) { _, _ in ws.ai.save() }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField("Model ID", text: $ws.ai.model)
                            .onChange(of: ws.ai.model) { _, _ in ws.ai.save() }
                        Menu("Presets") {
                            ForEach(presetModelIDs, id: \.self) { m in
                                let win = ModelCatalog.windowSpec(for: m)
                                Button("\(m) (\(ModelWindowSpec.formatTokenCount(win.contextWindow)))") {
                                    ws.ai.model = m
                                    ws.ai.save()
                                }
                            }
                            if ws.ai.providerID == "dzmm" {
                                Divider()
                                Button("Refresh Live DZMM Models") {
                                    Task { await refreshDZMMCatalog() }
                                }
                            }
                        }
                        .fixedSize()
                    }
                    Text(
                        activeWindowSpec.isAssumed
                        ? "Context window: ~16K assumed (custom model ID; you can still send larger prompts)."
                        : "Context window: \(ModelWindowSpec.formatTokenCount(activeWindowSpec.contextWindow)) (\(activeWindowSpec.contextWindow.formatted()) tokens)"
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField(
                            "Max output tokens",
                            value: Binding(
                                get: { ws.ai.maxTokens },
                                set: {
                                    ws.ai.maxTokens = max(0, $0)
                                    ws.ai.save()
                                }
                            ),
                            format: .number
                        )
                        Menu("Presets") {
                            Button("0 (omit max_tokens)") { ws.ai.maxTokens = 0; ws.ai.save() }
                            Button("800 (DZMM standard)") { ws.ai.maxTokens = 800; ws.ai.save() }
                            Button("1,200 (default)") { ws.ai.maxTokens = 1_200; ws.ai.save() }
                            Button("2,048") { ws.ai.maxTokens = 2_048; ws.ai.save() }
                            Button("4,096") { ws.ai.maxTokens = 4_096; ws.ai.save() }
                            Button("8,192") { ws.ai.maxTokens = 8_192; ws.ai.save() }
                        }
                        .fixedSize()
                    }
                    Text("Caps completion length per reply (`800`–`1200` recommended for DZMM). Set `0` to omit `max_tokens`.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if ws.ai.providerID == "ollama" {
                    Text("Ollama runs locally without an API key.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    SecureField("API token (stored in macOS Keychain)", text: $key)
                    if ws.ai.providerID != "dzmm" {
                        Link("Get \(profile.label) API key", destination: profile.help)
                    }
                }

                TextField("Custom API base URL (optional)", text: Binding(
                    get: { ws.ai.customBaseURL ?? "" },
                    set: {
                        ws.ai.customBaseURL = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0
                        ws.ai.save()
                    }
                ))

                if profile.isThirdPartyProxy || ws.ai.customBaseURL != nil {
                    Text("Privacy & key hygiene: prompts, active excerpts, worldbook, and story memory are sent to the configured API endpoint. Tokens live only in macOS Keychain — rotate any token exposed in chats, issues, or screenshots.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("Save") {
                        saveSettings()
                        if ws.ai.providerID == "dzmm" && !key.isEmpty {
                            Task { await refreshDZMMCatalog(prefixMessage: "Saved token to Keychain.") }
                        } else {
                            status = ws.ai.providerID == "ollama" ? "Saved settings." : "Saved key to Keychain."
                        }
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Test Connection") {
                        Task { await test() }
                    }
                    .disabled(testing)

                    if testing || refreshingModels {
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
        .frame(width: 510)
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
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if ws.ai.providerID != "ollama" && !trimmedKey.isEmpty {
            try? APIKeyVault.save(trimmedKey, provider: ws.ai.providerID)
        }
        ws.ai.save()
    }

    private func refreshDZMMCatalog(prefixMessage: String? = nil) async {
        saveSettings()
        refreshingModels = true
        defer { refreshingModels = false }
        if let count = await ws.refreshRemoteModelCatalogNow() {
            let prefix = prefixMessage.map { "\($0) " } ?? ""
            status = "\(prefix)Loaded \(count) live models from DZMM."
        } else {
            status = prefixMessage ?? "Could not fetch live model list — using built-in DZMM presets."
        }
    }

    private func test() async {
        saveSettings()
        testing = true
        defer { testing = false }
        if ws.ai.providerID == "dzmm" {
            _ = await ws.refreshRemoteModelCatalogNow()
        }
        var testSettings = ws.ai
        if testSettings.maxTokens > 256 || testSettings.maxTokens == 0 {
            testSettings.maxTokens = 128
        }
        do {
            let reply = try await CompletionClient().complete(
                messages: [
                    ChatMessage(role: .system, content: "You are a helpful assistant."),
                    ChatMessage(role: .user, content: "Reply OK")
                ],
                settings: testSettings,
                conversationID: "slywriter_connection_test"
            )
            status = "Connected: \(reply.prefix(80))"
        } catch {
            status = "Error: \(error.localizedDescription)"
        }
    }
}
