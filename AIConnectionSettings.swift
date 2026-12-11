import SwiftUI

private struct AIAccountEditorRoute: Identifiable {
    let provider: AIProvider
    var account: AIProviderAccount?
    var id: String { account?.id.uuidString ?? "new-\(provider.rawValue)" }
}

struct AIConnectionSettings: View {
    @ObservedObject var connection: ChatGPTConnection
    @Binding var automatic: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var editing: AIAccountEditorRoute?
    @State private var removing: AIProviderAccount?
    @State private var pairing = false
    private var accounts: [AIProviderAccount] { connection.apiAccounts.filter { $0.provider == connection.provider } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Provider", selection: Binding(get: { connection.provider }, set: {
                        automatic = false
                        connection.selectProvider($0)
                    })) {
                        ForEach(AIProvider.allCases) { Text($0.name).tag($0) }
                    }.disabled(connection.busy)
                } header: {
                    Text("Your AI account")
                } footer: {
                    Text("Suggestions, AI grouping and thread recommendations use this provider and connection. Switching accounts or providers pauses automatic grouping until you enable it again.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                }
                if connection.provider == .chatGPT { chatGPTAccount } else { apiAccount }
                Section {
                    Text(connection.sharingStatus)
                        .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                    Button("Check Shared Connections") { connection.refreshSharedConnections() }.disabled(connection.busy)
                } header: {
                    Text("Across your devices")
                } footer: {
                    Text("API keys, connection names and models use iCloud Keychain in signed builds. Choose an imported API connection before its first use. ChatGPT shares its account registration; authorization sessions remain on each device. Journal sync is separate.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                }
                if connection.ready {
                    Section("Active connection") {
                        Text(connection.connectionSummary).font(TrailTypography.subheadline).textSelection(.enabled)
                        if !connection.models.isEmpty {
                            Picker("Model", selection: Binding(get: { connection.currentModel }, set: connection.setCurrentModel)) {
                                if !connection.models.contains(where: { $0.id == connection.currentModel }) {
                                    Text(connection.currentModel.isEmpty ? "Choose a model" : connection.currentModel).tag(connection.currentModel)
                                }
                                ForEach(connection.models) { Text($0.name).tag($0.id) }
                            }.disabled(connection.busy)
                        }
                        Button("Refresh Models") { Task { await connection.refreshModels() } }.disabled(connection.busy)
                    }
                }
                Section {
                    Toggle("Automatically group ungrouped notes", isOn: $automatic).disabled(!connection.ready || connection.busy)
                } header: {
                    Text("AI features")
                } footer: {
                    VStack(alignment: .leading, spacing: TrailLayout.toolbarSpacing) {
                        Text("Grouping sends the current note's title, question, typed text and group names to \(connection.dataRecipient). Find AI Connections also sends candidate notes' text. Suggestions sends only the excerpts you select, the optional focus and group names. Photos and handwriting are excluded.")
                            .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                        Text("Sign-in and API keys do not import chat history. You review journal drafts and thread recommendations before accepting them. Starter prompts work without an AI connection.")
                            .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                    }.foregroundStyle(TrailTheme.mutedInk)
                }
                if connection.busy { Section { ProgressView("Connecting…") } }
                if let issue = connection.issue {
                    Section("Connection status") {
                        Text(issue).foregroundStyle(TrailPalette.error)
                        Button("Retry Secure Connection") { connection.reloadCredentials() }.disabled(connection.busy)
                    }
                }
            }
            .trailGroupedForm()
            .navigationTitle("AI Connections")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) } }
            .sheet(item: $editing) { route in
                AIAccountEditor(connection: connection, provider: route.provider, account: route.account) { automatic = false }
            }
            .sheet(isPresented: $pairing) {
                ChatGPTPairingScreen(connection: connection) { automatic = false }
            }
            .alert("Remove this AI connection?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
                Button("Remove Connection", role: .destructive) {
                    if let removing { automatic = false; connection.removeAPIAccount(removing.id) }
                    removing = nil
                }
                Button("Cancel", role: .cancel) { removing = nil }
            } message: { Text("The saved API key for \(removing?.label ?? "this connection") will be removed from this device and from shared connections when Keychain sharing is available. You can revoke the key in your provider account.") }
            .task { if connection.provider == .chatGPT { await connection.refreshModels() } }
        }.trailDialog()
    }

    private var chatGPTAccount: some View {
        Section("ChatGPT account sign-in") {
            Text("Sign in and authorize eligible ChatGPT plan usage. HumanTrail receives an authorization token; it does not receive your password.")
                .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            if !connection.accounts.isEmpty {
                Picker("Signed-in account", selection: Binding(get: { connection.activeID ?? "" }, set: {
                    automatic = false; connection.selectAccount($0)
                })) {
                    ForEach(connection.accounts) { Text($0.label).tag($0.id) }
                }.disabled(connection.busy)
            }
            Text(connection.ready ? "ChatGPT plan usage authorized" : "Not connected for plan usage")
                .foregroundStyle(connection.ready ? TrailPalette.success : TrailPalette.secondaryText)
            #if os(macOS)
            Button("Continue with ChatGPT") { connection.connect() }
                .buttonStyle(TrailButtonStyle(theme: .fieldJournal, prominent: true)).disabled(connection.busy)
            if !connection.accounts.isEmpty {
                Button("Add ChatGPT Account") { connection.connect(newAccount: true) }.disabled(connection.busy)
                Button("Connect an iPhone or iPad") { pairing = true }.disabled(connection.busy)
                Button("Sign Out of ChatGPT") { automatic = false; Task { await connection.disconnect() } }.disabled(connection.busy)
            }
            if connection.signingIn { Button("Cancel Sign-in") { connection.cancelSignIn() } }
            #else
            Text("Connect your existing ChatGPT subscription with a one-time pairing from HumanTrail on your Mac. This device then keeps its own renewable connection and can work independently.")
                .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            Button("Connect ChatGPT from My Mac") { pairing = true }
                .buttonStyle(TrailButtonStyle(theme: .fieldJournal, prominent: true)).disabled(connection.busy)
            if connection.ready {
                Button("Sign Out of ChatGPT on This Device") { automatic = false; Task { await connection.disconnect() } }
                    .disabled(connection.busy)
            }
            #endif
            Link("Manage ChatGPT usage and access", destination: AIProvider.chatGPT.keyURL!)
        }
    }

    private var apiAccount: some View {
        Section {
            if !accounts.isEmpty {
                Picker("Account / project connection", selection: Binding(get: { connection.selectedAPIAccount?.id }, set: { id in
                    guard let id else { return }; automatic = false; connection.selectAPIAccount(id)
                })) {
                    Text("Choose a connection").tag(Optional<UUID>.none).disabled(true)
                    ForEach(accounts) { Text($0.label).tag(Optional($0.id)) }
                }.disabled(connection.busy)
            }
            if let account = connection.selectedAPIAccount {
                LabeledContent("Connection name", value: account.label)
                LabeledContent("Model", value: account.model)
                if account.provider == .compatible { LabeledContent("API base URL", value: account.baseURL) }
                Text("API key saved securely in Keychain").font(TrailTypography.footnote).foregroundStyle(TrailPalette.success)
                Button("Edit Connection") { editing = AIAccountEditorRoute(provider: account.provider, account: account) }.disabled(connection.busy)
                Button("Remove Connection", role: .destructive) { removing = account }
                    .foregroundStyle(TrailPalette.error).tint(TrailPalette.error).disabled(connection.busy)
            }
            Button("Add \(connection.provider.name) Connection") { editing = AIAccountEditorRoute(provider: connection.provider) }
                .buttonStyle(TrailButtonStyle(theme: .fieldJournal, prominent: true)).disabled(connection.busy)
            if let link = connection.provider.keyURL { Link("Open \(connection.provider.name) API Keys", destination: link) }
        } header: {
            Text("\(connection.provider.name) connections")
        } footer: {
            Text("Use an API key from your own provider account or project. API billing and limits belong to that key's owner. A Gemini or Claude chat subscription alone does not connect API access.")
                .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
        }
    }
}

struct AIAccountEditor: View {
    @ObservedObject var connection: ChatGPTConnection
    let provider: AIProvider
    let account: AIProviderAccount?
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var label: String
    @State private var model: String
    @State private var baseURL: String
    @State private var key = ""
    @State private var models: [ChatGPTModel] = []
    @State private var fetching = false
    @State private var issue: String?
    @State private var fetchTask: Task<Void, Never>?

    init(connection: ChatGPTConnection, provider: AIProvider, account: AIProviderAccount? = nil, saved: @escaping () -> Void) {
        self.connection = connection; self.provider = provider; self.account = account; self.saved = saved
        _label = State(initialValue: account?.label ?? "")
        _model = State(initialValue: account?.model ?? "")
        _baseURL = State(initialValue: account?.baseURL ?? provider.baseURL)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Your \(provider.name) connection") {
                    TextField("Account / project name", text: $label)
                        .accessibilityHint("A name you choose to identify this API connection")
                    SecureField(account == nil ? "API key" : "New API key", text: $key)
                        .autocorrectionDisabled()
                        .accessibilityHint(account == nil ? "API key for this provider connection" : "Leave blank to keep the saved API key")
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    if account != nil {
                        Text("Leave New API key blank to keep your saved key.")
                            .font(TrailTypography.caption).foregroundStyle(TrailTheme.mutedInk)
                    }
                    if provider == .compatible {
                        TextField("HTTPS API base URL", text: $baseURL)
                            .autocorrectionDisabled().textContentType(.URL)
                        Text("Use an OpenAI-compatible Chat Completions endpoint. The key and your selected text will be sent to this host.")
                            .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                    }
                    Text("The connection name is a label you choose. The API key determines the provider account/project used for billing; HumanTrail cannot verify the owner's email from a key.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                }
                Section("Model for this connection") {
                    TextField("Exact model ID", text: $model).autocorrectionDisabled()
                    Button("Fetch Available Models") { fetchModels() }.disabled(fetching || connection.busy || label.isEmpty || (account == nil && key.isEmpty))
                    if fetching { ProgressView("Checking provider access…") }
                    if !models.isEmpty {
                        Picker("Available models", selection: $model) {
                            Text("Choose a model").tag("").disabled(true)
                            if !model.isEmpty && !models.contains(where: { $0.id == model }) { Text(model).tag(model) }
                            ForEach(models) { Text($0.name).tag($0.id) }
                        }
                    }
                    Text("Fetching models sends the API key to this provider, without journal text. You can also enter a model ID manually and save while offline.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                }
                Section {
                    Text("The key, model and connection name stay together in Keychain. Signed builds also share them through iCloud Passwords & Keychain, separately from journal sync. Requests use only the selected connection; there is no automatic fallback to another account or provider.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                    if let url = provider.keyURL { Link("Manage \(provider.name) API keys and access", destination: url) }
                }
                if let issue { Section("Connection status") { Text(issue).foregroundStyle(TrailPalette.error) } }
            }
            .trailGroupedForm()
            .navigationTitle(account == nil ? "Add AI Connection" : "Edit AI Connection")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Connection") {
                        do {
                            try connection.saveAPIAccount(id: account?.id, provider: provider, label: label, model: model, baseURL: baseURL, key: key)
                            key = ""; saved(); dismiss()
                        } catch { issue = error.localizedDescription }
                    }.disabled(fetching || connection.busy || label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isEmpty || (account == nil && key.isEmpty))
                }
            }
            .onDisappear { fetchTask?.cancel(); key = "" }
            .onChange(of: phase) { _, phase in if phase != .active { fetchTask?.cancel(); fetching = false; key = "" } }
        }.trailDialog()
    }

    private func fetchModels() {
        fetching = true; issue = nil
        fetchTask = Task {
            defer { fetching = false; fetchTask = nil }
            do {
                let catalog = try await connection.fetchAPIModels(id: account?.id, provider: provider, label: label, model: model, baseURL: baseURL, key: key)
                try Task.checkCancellation()
                models = catalog
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}
