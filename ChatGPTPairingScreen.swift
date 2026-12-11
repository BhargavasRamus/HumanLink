import SwiftUI
import UniformTypeIdentifiers
import CoreTransferable
#if os(iOS)
import UIKit
#endif

// The export contains either a public pairing request or an encrypted response.
// Plaintext credentials and pairing private keys remain inside the connection.
private struct ChatGPTPairingDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              !data.isEmpty, data.count <= ChatGPTPairingFile.maximumBytes else {
            throw ChatGPTPairingFile.invalid
        }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct ChatGPTPairingTransfer: Transferable {
    let data: Data
    let filename: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { item in item.data }
            .suggestedFileName { $0.filename }
    }
}

private enum ChatGPTPairingFile {
    static let maximumBytes = 131_072
    static var invalid: CocoaError { CocoaError(.fileReadCorruptFile) }

    static func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= maximumBytes else { throw invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: maximumBytes + 1),
              !data.isEmpty, data.count <= maximumBytes else { throw invalid }
        return data
    }
}

struct ChatGPTPairingScreen: View {
    @ObservedObject var connection: ChatGPTConnection
    let connected: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var importedRequest: ChatGPTDevicePairingRequest?
    @State private var codeConfirmed = false
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDocument: ChatGPTPairingDocument?
    @State private var exportFilename = "HumanTrail-ChatGPT-pairing"
    @State private var discarding = false
    @State private var issue: String?
    @State private var status: String?
    @State private var reviewing = false
    @State private var reviewTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Form {
                    #if os(macOS)
                    macSections(now: timeline.date)
                    #else
                    deviceSections(now: timeline.date)
                    #endif
                    if connection.busy || reviewing {
                        Section { ProgressView(connection.signingIn ? "Authorizing device…" : "Checking connection…") }
                    }
                    if let issue = issue ?? connection.issue {
                        Section("Pairing status") { Text(issue).foregroundStyle(TrailPalette.error) }
                    }
                    if let status {
                        Section { Text(status).font(TrailTypography.footnote).foregroundStyle(TrailPalette.success) }
                    }
                    Section {
                        Text("Pair once using your existing ChatGPT subscription. The phone or iPad keeps its own renewable connection and can work independently afterward. Your Mac keeps its existing connection. Pairing does not import chat history.")
                            .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                        Link("Manage ChatGPT usage and access", destination: AIProvider.chatGPT.keyURL!)
                    }
                }
                .trailGroupedForm()
            }
            .navigationTitle("Connect ChatGPT on Your Device")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: false, onCompletion: importFile)
            .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .json,
                          defaultFilename: exportFilename) { result in
                switch result {
                case .success:
                    issue = nil
                    #if os(macOS)
                    status = "Encrypted connection saved. Send that file to the device that created the pairing request."
                    #else
                    status = "Pairing request saved. Send that file to your Mac with AirDrop or Files."
                    #endif
                case .failure(let error):
                    issue = error.localizedDescription
                }
                exportDocument = nil
            }
            .alert("Discard this encrypted connection?", isPresented: $discarding) {
                Button("Discard Encrypted File", role: .destructive) {
                    perform {
                        try connection.discardDeviceAuthorization()
                        importedRequest = nil; codeConfirmed = false; status = nil
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes the saved encrypted copy from this Mac. It does not sign out a device that has already received it. You can manage app access in ChatGPT.")
            }
            .onChange(of: phase) { _, phase in
                if phase != .active { clearTransientState() }
            }
            .onDisappear { clearTransientState() }
            #if os(iOS)
            .task(id: phase) {
                if phase == .active { await watchDeviceInbox() }
            }
            #endif
        }.trailDialog()
    }

    #if os(macOS)
    @ViewBuilder private func macSections(now: Date) -> some View {
        Section {
            Text("On the iPhone or iPad, open AI Connections, choose Connect ChatGPT from My Mac, and create a pairing request. Save it and send it to this Mac with AirDrop or Files.")
                .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            LabeledContent("ChatGPT account", value: connection.accountLabel)
            Button("Import Device Pairing Request") { importing = true }
                .disabled(connection.busy || connection.deviceAuthorization != nil)
        } header: {
            Text("1. Get the request from your device")
        }
        if let request = importedRequest {
            Section {
                LabeledContent("Device", value: request.deviceName)
                verificationCode(request)
                expiry(request.expiresAt, now: now)
                Toggle("The verification code matches the one on my iPhone or iPad", isOn: $codeConfirmed)
                    .disabled(connection.busy || request.expiresAt <= now)
                Button("Authorize This Device with ChatGPT") {
                    guard codeConfirmed else { return }
                    issue = nil; status = nil
                    connection.authorizeDevice(request, verificationCode: request.verificationCode)
                }
                .buttonStyle(TrailButtonStyle(theme: .fieldJournal, prominent: true))
                .disabled(!codeConfirmed || connection.busy || request.expiresAt <= now || connection.deviceAuthorization != nil)
            } header: {
                Text("2. Compare the code and authorize")
            } footer: {
                Text("Compare the complete code with the one displayed on the device. Authorize only when they match. This creates the device's connection using the selected ChatGPT account.")
                    .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            }
        }
        if let data = connection.deviceAuthorization {
            Section {
                Text("The encrypted connection is ready for the device that created the request.")
                    .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                ShareLink(item: ChatGPTPairingTransfer(data: data, filename: "HumanTrail-ChatGPT-authorization.json"),
                          preview: SharePreview("Encrypted ChatGPT connection")) {
                    Label("Share Encrypted Connection", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(TrailButtonStyle(theme: .fieldJournal, prominent: true)).disabled(connection.busy)
                Button("Save Encrypted Device Connection") {
                    export(data, filename: "HumanTrail-ChatGPT-authorization")
                }.disabled(connection.busy)
                Button("Discard Encrypted File", role: .destructive) { discarding = true }
                    .foregroundStyle(TrailPalette.error).tint(TrailPalette.error).disabled(connection.busy)
            } header: {
                Text("3. Send the encrypted connection")
            } footer: {
                Text("Save this file and send it to the same iPhone or iPad. On that device, import the file and review the account before connecting. Save or discard this copy before pairing another device.")
                    .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            }
        }
        if connection.signingIn {
            Section { Button("Cancel Device Authorization") { connection.cancelSignIn() } }
        }
    }
    #else
    @ViewBuilder private func deviceSections(now: Date) -> some View {
        Section {
            Text("Create a request on this device, then send it to HumanTrail on your Mac. Your Mac will authorize a separate connection using your existing ChatGPT account.")
                .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            Button(connection.devicePairingRequest == nil ? "Create Pairing Request" : "Create New Pairing Request") {
                perform {
                    connection.dismissDeviceAccountReview()
                    try connection.beginDevicePairing(deviceName: UIDevice.current.name)
                    status = nil
                }
            }
            .buttonStyle(TrailButtonStyle(theme: .fieldJournal, prominent: connection.devicePairingRequest == nil))
            .disabled(connection.busy || reviewing)
        } header: {
            Text("1. Create a request for this device")
        }
        if let request = connection.devicePairingRequest {
            Section {
                LabeledContent("Device", value: request.deviceName)
                verificationCode(request)
                expiry(request.expiresAt, now: now)
                if let data = try? request.encoded() {
                    ShareLink(item: ChatGPTPairingTransfer(data: data, filename: "HumanTrail-ChatGPT-request-\(request.id.uuidString.prefix(8)).json"),
                              preview: SharePreview("HumanTrail pairing request")) {
                        Label("Share Pairing Request", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(TrailButtonStyle(theme: .fieldJournal, prominent: true))
                    .disabled(connection.busy || reviewing || request.expiresAt <= now)
                }
                Button("Save Pairing Request for My Mac") {
                    perform { export(try request.encoded(), filename: "HumanTrail-ChatGPT-request-\(request.id.uuidString.prefix(8))") }
                }.disabled(connection.busy || reviewing || request.expiresAt <= now)
                Button("Cancel Pairing Request", role: .destructive) {
                    perform { try connection.cancelDevicePairing(); status = nil }
                }
                .foregroundStyle(TrailPalette.error).tint(TrailPalette.error).disabled(connection.busy || reviewing)
            } header: {
                Text("2. Compare this code on your Mac")
            } footer: {
                Text("Save the request and send it to your Mac with AirDrop or Files. Open AI Connections on the Mac and choose Connect an iPhone or iPad. Check that the complete code matches before authorizing. A new request replaces the previous one.")
                    .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            }
            Section {
                Button("Import Encrypted Connection from My Mac") { importing = true }
                    .buttonStyle(TrailButtonStyle(theme: .fieldJournal, prominent: true))
                    .disabled(connection.busy || reviewing || request.expiresAt <= now)
            } header: {
                Text("3. Receive your encrypted connection")
            } footer: {
                Text("After authorizing on the Mac, save its encrypted connection file and send it back to this device. Import that file here before this request expires.")
                    .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            }
        }
        if let review = connection.deviceAccountReview {
            Section {
                LabeledContent("Verified account", value: review.label)
                LabeledContent("Connection", value: String(review.clientID.suffix(6)))
                expiry(review.expiresAt, now: now)
                if connection.ready {
                    Text("Connecting will replace this device's saved session for the verified ChatGPT connection. Other saved account connections are kept.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
                }
                Button("Connect This Device") {
                    perform {
                        try connection.acceptDeviceAuthorization()
                        connected(); status = "ChatGPT connected on this device."
                        Task { await connection.refreshModels() }
                    }
                }
                .buttonStyle(TrailButtonStyle(theme: .fieldJournal, prominent: true))
                .disabled(connection.busy || reviewing || review.expiresAt <= now)
                Button("Cancel Account Review") { connection.dismissDeviceAccountReview() }
                    .disabled(connection.busy || reviewing)
            } header: {
                Text("4. Review and connect")
            }
        }
    }
    #endif

    private func verificationCode(_ request: ChatGPTDevicePairingRequest) -> some View {
        VStack(alignment: .leading, spacing: TrailLayout.toolbarSpacing) {
            Text("Verification code").font(TrailTypography.footnote).foregroundStyle(TrailTheme.mutedInk)
            Text(request.verificationCode).font(TrailTypography.headline).monospacedDigit()
                .textSelection(.enabled).accessibilityLabel("Verification code \(request.verificationCode)")
        }
    }

    private func expiry(_ date: Date, now: Date) -> some View {
        Group {
            if date <= now {
                Text("Expired. Create a new request on your iPhone or iPad.").foregroundStyle(TrailPalette.error)
            } else {
                Text("Expires \(date.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(TrailTheme.mutedInk)
            }
        }.font(TrailTypography.footnote)
    }

    private func perform(_ action: () throws -> Void) {
        issue = nil
        do { try action() } catch { issue = error.localizedDescription }
    }

    private func export(_ data: Data, filename: String) {
        issue = nil; status = nil
        exportDocument = ChatGPTPairingDocument(data: data)
        exportFilename = filename
        exporting = true
    }

    private func importFile(_ result: Result<[URL], Error>) {
        issue = nil; status = nil
        do {
            guard let url = try result.get().first else { return }
            let data = try ChatGPTPairingFile.read(url)
            #if os(macOS)
            importedRequest = try ChatGPTDevicePairingRequest.decode(data)
            codeConfirmed = false
            #else
            connection.dismissDeviceAccountReview()
            reviewing = true
            reviewTask?.cancel()
            reviewTask = Task { @MainActor in
                defer { reviewing = false; reviewTask = nil }
                do {
                    try await connection.reviewDeviceAuthorization(data)
                    try Task.checkCancellation()
                } catch {
                    if !Task.isCancelled { issue = error.localizedDescription }
                }
            }
            #endif
        } catch { issue = error.localizedDescription }
    }

    #if os(iOS)
    private func watchDeviceInbox() async {
        while !Task.isCancelled && phase == .active {
            if !connection.busy && !reviewing && !importing &&
                connection.devicePairingRequest != nil && connection.deviceAccountReview == nil {
                reviewing = true
                do {
                    let received = try await connection.reviewDeviceAuthorizationInbox()
                    guard !Task.isCancelled, phase == .active else { reviewing = false; return }
                    if received { issue = nil; status = nil }
                } catch is CancellationError {
                } catch {
                    if !Task.isCancelled && phase == .active { issue = error.localizedDescription }
                }
                reviewing = false
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }
    #endif

    private func clearTransientState() {
        reviewTask?.cancel(); reviewTask = nil; reviewing = false
        connection.dismissDeviceAccountReview()
        importedRequest = nil; codeConfirmed = false
        importing = false; exporting = false; exportDocument = nil; discarding = false
        issue = nil; status = nil
    }
}
