import AppKit
import SwiftUI

struct SettingsPane: View {
    @EnvironmentObject var ws: WorkspaceStore
    @State private var tokenDraft = ""
    @State private var isTokenDirty = false
    @State private var status = ""
    @State private var testing = false
    @State private var refreshingModels = false
    @State private var modelFilterText = ""
    @State private var showAdvancedConnection = false

    private var profile: ProviderProfile { ProviderProfile.find(ws.ai.providerID) }

    private var activeWindowSpec: ModelWindowSpec {
        _ = ws.remoteCatalogVersion
        return ModelCatalog.windowSpec(for: ws.ai.model)
    }

    private var hasStoredToken: Bool {
        ws.hasToken(for: ws.ai.providerID)
    }

    var body: some View {
        let _ = ws.remoteCatalogVersion
        let availableModels = ModelCatalog.presetModels(for: ws.ai.providerID)

        Form {
            Section {
                LabeledContent("Library Folder") {
                    HStack(spacing: 8) {
                        Text((ws.libraryRoot.path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .help(ws.libraryRoot.path)
                        Button("Choose…") { chooseLibrary() }
                        Button("Reset") { ws.libraryRoot = NovelLibrary.defaultRoot }
                            .disabled(ws.libraryRoot.standardizedFileURL == NovelLibrary.defaultRoot.standardizedFileURL)
                    }
                }
            } header: {
                Text("Novel Library")
            } footer: {
                Text("Default is ~/Documents/SlywriterNovels. Each sub-folder with chapters/ or project.json appears on the home screen; the folder name is the novel title.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                Picker("Provider", selection: $ws.ai.providerID) {
                    ForEach(
                        ProviderProfile.visibleCatalog(
                            currentProviderID: ws.ai.providerID,
                            privateProvidersEnabled: ws.privateProvidersEnabled
                        )
                    ) { p in
                        Text(p.label).tag(p.id)
                    }
                }
                .onChange(of: ws.ai.providerID) { _, newProvider in
                    tokenDraft = ""
                    isTokenDirty = false
                    modelFilterText = ""
                    let models = ModelCatalog.presetModels(for: newProvider)
                    if !models.contains(ws.ai.model), let first = models.first {
                        ws.ai.useModelForAllFunctions(first)
                    } else {
                        ws.ai.taskModels.removeAll()
                    }
                    status = ""
                    ws.ai.save()
                }

                if ws.ai.providerID == APIConfig.dzmmProviderID {
                    Picker("DZMM API mode", selection: $ws.ai.dzmmMode) {
                        ForEach(DZMMAPIMode.allCases) { m in
                            Text(m.label).tag(m)
                        }
                    }
                    .onChange(of: ws.ai.dzmmMode) { _, _ in ws.ai.save() }
                }

                if ws.ai.providerID == APIConfig.ollamaProviderID {
                    LabeledContent("Authentication") {
                        Text("Ollama runs locally without an API key.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    LabeledContent("API Token") {
                        LiveSecureTextField(
                            text: $tokenDraft,
                            placeholder: hasStoredToken && !isTokenDirty
                                ? "•••••••• (saved locally)"
                                : "Paste API token",
                            onEdit: {
                                isTokenDirty = true
                            },
                            onSubmit: {
                                saveKeyAction()
                            }
                        )
                        .frame(height: 22)
                    }

                    LabeledContent("Token Status") {
                        HStack(spacing: 10) {
                            if isTokenDirty {
                                Text("Unsaved token edit")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else if hasStoredToken {
                                Label("Saved locally", systemImage: "checkmark.shield.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                Button("Clear") {
                                    tokenDraft = ""
                                    isTokenDirty = false
                                    _ = ws.updateAPIToken("", for: ws.ai.providerID)
                                    status = ws.secretsStorageError.map { "Error: \($0)" } ?? "Cleared saved token."
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            } else {
                                Text("No token saved")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            if ws.ai.providerID != APIConfig.dzmmProviderID {
                                Link("Get API Key", destination: profile.help)
                                    .font(.caption)
                            }
                        }
                    }
                }

                if let storageErr = ws.secretsStorageError, !storageErr.isEmpty {
                    Text(storageErr)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                DisclosureGroup("Advanced", isExpanded: $showAdvancedConnection) {
                    TextField(
                        "Custom API base URL",
                        text: Binding(
                            get: { ws.ai.customBaseURL ?? "" },
                            set: {
                                ws.ai.customBaseURL = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0
                                ws.ai.save()
                            }
                        ),
                        prompt: Text("Optional override URL")
                    )

                    if profile.isThirdPartyProxy || ws.ai.customBaseURL != nil {
                        Text("Privacy & key hygiene: prompts, active excerpts, worldbook, and story memory are sent to the configured API endpoint. Tokens live locally in ~/Library/Application Support/SlyWriter/secrets.json (mode 0600) — rotate any token exposed in chats, issues, or screenshots.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    if ws.ai.providerID != APIConfig.ollamaProviderID {
                        Button("Update Key") {
                            saveKeyAction()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!isTokenDirty && tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Button("Test Connection") {
                        Task { await test() }
                    }
                    .disabled(testing)

                    if testing || refreshingModels {
                        ProgressView().controlSize(.small)
                    }

                    Spacer()

                    if !status.isEmpty {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(status.hasPrefix("Error") ? .red : .secondary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                    }
                }
            } header: {
                Text("AI Connection")
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            TextField("Search or enter custom model ID…", text: $modelFilterText)
                                .textFieldStyle(.plain)
                                .font(.callout)
                                .onSubmit { applyCustomModelFilterIfNeeded() }
                            if !modelFilterText.isEmpty {
                                Button {
                                    modelFilterText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color(nsColor: .textBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                        )

                        if ws.ai.providerID == APIConfig.dzmmProviderID {
                            Button("Refresh Models") {
                                Task { await refreshDZMMCatalog() }
                            }
                            .controlSize(.small)
                            .disabled(refreshingModels)
                        }
                    }

                    ModelListPickerSection(
                        providerIDs: [ws.ai.providerID],
                        selectedProviderID: ws.ai.providerID,
                        selectedModelID: ws.ai.model,
                        filterText: modelFilterText,
                        listHeight: 180,
                        onSelectModel: { chosen, _ in
                            ws.ai.model = chosen
                            ws.ai.save()
                            ws.modelFavorites.recordRecent(providerID: ws.ai.providerID, modelID: chosen)
                        },
                        onUseForAll: { chosen, _ in
                            ws.useModelForAllFunctions(chosen)
                        },
                        onUseCustomModel: { customID, _ in
                            ws.ai.model = customID
                            ws.ai.save()
                            modelFilterText = ""
                        }
                    )

                    HStack {
                        Text("Default: \(ws.ai.model)")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text("\(availableModels.count) models available")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    Text(
                        activeWindowSpec.isAssumed
                        ? "Context window: ~16K assumed (custom model ID; you can still send larger prompts)."
                        : "Context window: \(ModelWindowSpec.formatTokenCount(activeWindowSpec.contextWindow)) (\(activeWindowSpec.contextWindow.formatted()) tokens)"
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                LabeledContent("Max Output Tokens") {
                    HStack(spacing: 8) {
                        TextField(
                            "Max output tokens",
                            value: Binding(
                                get: { ws.ai.maxTokens },
                                set: { ws.setMaxTokens($0) }
                            ),
                            format: .number
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospacedDigit())
                        .frame(width: 90)

                        Menu("Presets") {
                            Button("0 (omit max_tokens)") { ws.setMaxTokens(0) }
                            Button("800 (DZMM standard)") { ws.setMaxTokens(800) }
                            Button("1,200 (default)") { ws.setMaxTokens(1_200) }
                            Button("2,048") { ws.setMaxTokens(2_048) }
                            Button("4,096") { ws.setMaxTokens(4_096) }
                            Button("8,192") { ws.setMaxTokens(8_192) }
                        }
                        .fixedSize()
                    }
                }
            } header: {
                Text("Default Model & Output Budget")
            } footer: {
                Text("Caps completion length per reply (800–1200 recommended for DZMM). Set 0 to omit max_tokens. Right-click any model row to apply it to all functions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .frame(minHeight: 560, idealHeight: 650)
        .onAppear {
            tokenDraft = ""
            isTokenDirty = false
            showAdvancedConnection = ws.ai.customBaseURL != nil
        }
        .onDisappear {
            _ = commitTokenIfDirty()
            ws.ai.save()
        }
    }

    private func applyCustomModelFilterIfNeeded() {
        let trimmed = modelFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let presets = ModelCatalog.presetModels(for: ws.ai.providerID)
        if let exact = presets.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            ws.ai.model = exact
            ws.modelFavorites.recordRecent(providerID: ws.ai.providerID, modelID: exact)
        } else {
            ws.ai.model = trimmed
        }
        ws.ai.save()
        modelFilterText = ""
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

    private func saveKeyAction() {
        let wroteKey = commitTokenIfDirty()
        ws.ai.save()
        if let storageErr = ws.secretsStorageError {
            status = "Error: \(storageErr)"
        } else if wroteKey && ws.ai.providerID == APIConfig.dzmmProviderID && ws.hasToken(for: APIConfig.dzmmProviderID) {
            Task { await refreshDZMMCatalog(prefixMessage: "Saved token locally.") }
        } else {
            status = wroteKey ? "Saved token locally." : "Cleared saved token."
        }
    }

    /// Writes to `secrets.json` ONLY when the user explicitly edited the API-key field (§1.3).
    @discardableResult
    private func commitTokenIfDirty() -> Bool {
        let trimmed = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isTokenDirty || !trimmed.isEmpty else { return false }
        isTokenDirty = false
        tokenDraft = ""
        if ws.ai.providerID != APIConfig.ollamaProviderID {
            ws.updateAPIToken(trimmed, for: ws.ai.providerID)
            return !trimmed.isEmpty
        }
        return false
    }

    private func refreshDZMMCatalog(prefixMessage: String? = nil) async {
        _ = commitTokenIfDirty()
        ws.ai.save()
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
        _ = commitTokenIfDirty()
        ws.ai.save()
        testing = true
        defer { testing = false }
        if ws.ai.providerID == APIConfig.dzmmProviderID {
            _ = await ws.refreshRemoteModelCatalogNow()
        }
        var testSettings = ws.ai
        if testSettings.maxTokens > 256 || testSettings.maxTokens == 0 {
            testSettings.maxTokens = 128
        }
        do {
            let reply = try await ws.client.complete(
                messages: [
                    ChatMessage(role: .system, content: "You are a helpful assistant."),
                    ChatMessage(role: .user, content: "Reply OK")
                ],
                settings: testSettings,
                apiToken: ws.apiToken,
                conversationID: "slywriter_connection_test"
            )
            status = "Connected: \(reply.prefix(80))"
        } catch {
            status = "Error: \(error.localizedDescription)"
        }
    }
}

/// AppKit-backed `NSSecureTextField` so SwiftUI `Form` receives live `controlTextDidChange` updates on every keystroke/paste and Return key submits immediately.
private struct LiveSecureTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onEdit: () -> Void
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSSecureTextField {
        let field = NSSecureTextField()
        field.delegate = context.coordinator
        field.placeholderString = placeholder
        field.bezelStyle = .roundedBezel
        field.isBordered = true
        field.isBezeled = true
        field.focusRingType = .default
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.lineBreakMode = .byTruncatingHead
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        return field
    }

    func updateNSView(_ nsView: NSSecureTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.placeholderString != placeholder {
            nsView.placeholderString = placeholder
        }
        if text.isEmpty && !nsView.stringValue.isEmpty {
            nsView.stringValue = ""
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: LiveSecureTextField

        init(_ parent: LiveSecureTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSecureTextField else { return }
            parent.text = field.stringValue
            parent.onEdit()
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSSecureTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
                parent.onEdit()
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if let field = control as? NSSecureTextField {
                    parent.text = field.stringValue
                    parent.onEdit()
                }
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}
