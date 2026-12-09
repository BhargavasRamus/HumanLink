import SwiftUI
import CloudKit

@MainActor final class Journal: ObservableObject {
    @Published var entries: [Entry] = []
    @Published var groups: [JournalGroup] = []
    @Published var threads: [JournalThread] = []
    @Published var boardPlacements: [UUID: BoardPlacement] = [:]
    @Published var boardAnnotations: [BoardAnnotation] = []
    @Published var issue: String?
    @Published private(set) var isReady = false
    @Published private(set) var hasPendingSave = false
    @Published private(set) var syncEnabled = false
    @Published private(set) var syncing = false
    @Published private(set) var syncMessage = "iCloud sync is off. Notes stay on this device."
    @Published private(set) var downloading = false
    @Published private(set) var downloadMessage: String?
    @Published private(set) var lastSync: Date?
    private var state = JournalVaultState()
    private let vault: JournalVault
    private var cloud: (any JournalCloudTransport)?
    private var pendingSave: Task<Void, Never>?
    private var generation = UUID()
    private var scheduledSync: Task<Void, Never>?
    private var openID: UUID?

    init(directory: URL? = nil, keys: any JournalKeyStore = JournalKeychain(), cloud: (any JournalCloudTransport)? = nil) {
        let directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HumanTrail", isDirectory: true)
        vault = JournalVault(directory: directory, cipher: JournalCipher(keys: keys))
        self.cloud = cloud
        retryOpening()
    }

    func retryOpening() {
        guard !isReady else { return }
        do {
            state = try vault.load()
            isReady = true
            issue = nil
            publish()
            syncMessage = cloudRecoveryNeeded ? Self.cloudRecoveryMessage :
                (syncEnabled ? "Changes save locally first. Waiting to sync." : syncMessage)
        } catch {
            issue = "The journal could not be opened. Existing files were left untouched. \(error.localizedDescription)"
        }
    }

    private func publish() {
        entries = state.archive.entries
        groups = state.archive.groups
        threads = state.archive.threads
        boardPlacements = state.boardPlacements
        boardAnnotations = state.boardAnnotations
        syncEnabled = state.syncEnabled && !state.cloudRecoveryNeeded
        lastSync = state.lastSync
    }
    private func captureEdits() throws {
        state.archive = JournalArchive(entries: entries, groups: groups, threads: threads)
        state.boardPlacements = boardPlacements
        state.boardAnnotations = boardAnnotations
        try state.reconcile()
    }
    private func persist() throws {
        try vault.save(state)
        hasPendingSave = false
        issue = nil
    }
    private func commit(_ update: (inout JournalVaultState) throws -> Void) throws {
        let previous = state
        do {
            try update(&state)
            try persist()
            publish()
        } catch {
            state = previous
            throw error
        }
    }
    func scheduleSave() {
        guard isReady else { return }
        hasPendingSave = true
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard let self else { return }
            if self.hasPendingSave { self.save() } else { self.pendingSave = nil }
        }
    }
    func flushPendingChanges() { if hasPendingSave { save() } }

    func save() {
        guard isReady else { return }
        pendingSave?.cancel()
        pendingSave = nil
        hasPendingSave = true
        do {
            try captureEdits()
            try persist()
            scheduledSync?.cancel()
            guard state.syncEnabled else { return }
            scheduledSync = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                await self?.sync()
            }
        } catch {
            hasPendingSave = true
            issue = "Changes could not be saved. \(error.localizedDescription)"
        }
    }

    func binding(for id: UUID) -> Binding<Entry>? {
        guard let snapshot = entries.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { self.entries.first { $0.id == id } ?? snapshot }, set: { updated in
            guard updated.id == id, let index = self.entries.firstIndex(where: { $0.id == id }) else { return }
            self.entries[index] = updated
        })
    }
    func isCloudOnly(_ id: UUID) -> Bool { state.cloudOnly.contains(id) }
    var offlineCount: Int { entries.count - state.cloudOnly.count }
    var cloudRecoveryNeeded: Bool { isReady && state.cloudRecoveryNeeded }
    var canRestoreCloud: Bool { isReady && state.account != nil && state.cloudKeyID != nil }
    private static let cloudRecoveryMessage = "Data was removed directly from iCloud. Sync is paused; downloaded notes remain encrypted on this device. Use Restore iCloud from This Device in Storage & Privacy to upload them again."

    private func requireCloudRecovery() {
        generation = UUID()
        scheduledSync?.cancel()
        state.syncEnabled = false
        state.cloudRecoveryNeeded = true
        do { try captureEdits(); try persist() }
        catch {
            hasPendingSave = true
            issue = "The recovery status could not be saved. \(error.localizedDescription)"
        }
        publish()
        syncMessage = Self.cloudRecoveryMessage
    }

    func restoreCloudFromDevice() async {
        guard canRestoreCloud, !syncing else { return }
        syncing = true
        let expected = generation
        do {
            try captureEdits()
            try persist()
            let service = try transport()
            try await verify(service, generation: expected)
            try await service.prepare()
            try await verify(service, generation: expected)
            // Reupload every locally available record, including groups, connections
            // and deletion markers. Index stubs never become replacement note bodies.
            try captureEdits()
            try commit { $0.prepareCloudRestore() }
        } catch {
            if expected == generation {
                syncMessage = "iCloud could not be restored. \(error.localizedDescription) Downloaded notes remain on this device."
            }
            syncing = false
            return
        }
        syncing = false
        await sync()
    }

    func deleteEntry(_ id: UUID) {
        guard isReady, entries.contains(where: { $0.id == id }) else { return }
        state.deletedEntries.insert(id)
        state.cloudOnly.remove(id)
        state.lastOpened.removeValue(forKey: id)
        entries.removeAll { $0.id == id }
        threads.removeAll { $0.sourceID == id || $0.targetID == id }
        if openID == id { openID = nil }
        save()
    }

    private func transport() throws -> any JournalCloudTransport {
        if let cloud { return cloud }
        let service = try JournalCloudKit()
        cloud = service
        return service
    }
    private func verify(_ service: any JournalCloudTransport, generation expected: UUID) async throws {
        let account = try await service.account()
        guard expected == generation else { throw CancellationError() }
        guard state.account == account else {
            state.syncEnabled = false
            syncEnabled = false
            generation = UUID()
            try captureEdits()
            try persist()
            throw JournalStorageError.problem("The iCloud account changed. Sync is paused to keep your journals separate. Sign back in to the original account.")
        }
        try Task.checkCancellation()
    }

    func enableSync() async {
        guard isReady, !syncing else { return }
        guard !cloudRecoveryNeeded else { syncMessage = Self.cloudRecoveryMessage; return }
        syncing = true
        let expected = generation
        do {
            let service = try transport()
            let account = try await service.account()
            guard expected == generation else { throw CancellationError() }
            if let previous = state.account, previous != account {
                throw JournalStorageError.problem("These notes belong to a different iCloud account. Sign back in to that account to resume sync.")
            }
            try await service.prepare()
            guard expected == generation else { throw CancellationError() }
            state.account = account
            if let keyID = state.cloudKeyID {
                _ = try vault.cipher.keys.key(id: keyID, synchronizable: true, create: false)
            } else {
                let keyID = UUID().uuidString
                _ = try vault.cipher.keys.key(id: keyID, synchronizable: true, create: true)
                state.cloudKeyID = keyID
            }
            state.syncEnabled = true
            try captureEdits()
            try persist()
            publish()
        } catch {
            state.syncEnabled = false
            syncEnabled = false
            syncMessage = error.localizedDescription
        }
        syncing = false
        if state.syncEnabled { await sync() }
    }
    func pauseSync() {
        generation = UUID()
        scheduledSync?.cancel()
        state.syncEnabled = false
        syncEnabled = false
        syncMessage = cloudRecoveryNeeded ? Self.cloudRecoveryMessage : "Sync is paused. Existing iCloud copies and downloaded local notes remain."
        save()
    }
    func accountChanged() {
        pauseSync()
        syncMessage = "The iCloud account changed. Sync is paused. Sign in to the original account, then enable sync again."
    }

    func sync() async {
        guard isReady, state.syncEnabled, !state.cloudRecoveryNeeded, !syncing else { return }
        syncing = true
        defer { syncing = false }
        let expected = generation
        do {
            try captureEdits()
            try persist()
            let service = try transport()
            try await verify(service, generation: expected)
            syncMessage = "Syncing encrypted notes…"
            var fullReload = state.changeToken == nil
            var observedNames: Set<String> = []
            var more = true
            while more {
                let page: JournalCloudPage
                do { page = try await service.changes(since: state.changeToken) }
                catch let error as CKError where error.code == .changeTokenExpired {
                    guard state.changeToken != nil else { throw error }
                    try captureEdits()
                    try commit { $0.changeToken = nil }
                    fullReload = true
                    observedNames = []
                    continue
                }
                try await verify(service, generation: expected)
                observedNames.formUnion(page.records.map { $0.recordID.recordName })
                // Decode the entire page first. A missing key must not advance the change token.
                let payloads = try page.records.map(decode)
                try captureEdits()
                try commit { state in
                    for payload in payloads { try state.merge(payload) }
                    // Only encrypted in-app deletion markers remove local content.
                    // A raw CloudKit deletion requires an explicit recovery decision.
                    for deleted in page.deletions {
                        if state.stamps[deleted.recordName] != nil {
                            state.cloudRecoveryNeeded = true
                            state.syncEnabled = false
                        }
                    }
                    state.changeToken = page.token
                }
                if state.cloudRecoveryNeeded { requireCloudRecovery(); return }
                more = page.moreComing
            }

            // A reset change token produces a full listing without older deletion
            // events. Detect previously synced records missing from that listing.
            if fullReload, state.stamps.contains(where: { $0.value.baseRevision != nil && !observedNames.contains($0.key) }) {
                requireCloudRecovery()
                return
            }

            // Include conflict copies created during merging. Edits made during network waits stay pending.
            let pending = state.stamps.filter { $0.value.pending }.map(\.key).sorted()
            var conflicted = false
            for name in pending {
                try await verify(service, generation: expected)
                let existing = try await service.fetch(name)
                try await verify(service, generation: expected)
                try captureEdits()
                if existing == nil, state.stamps[name]?.baseRevision != nil {
                    requireCloudRecovery()
                    return
                }
                if let existing {
                    let remote = try decode(existing)
                    try commit { try $0.merge(remote) }
                }
                guard state.stamps[name]?.pending == true, let payload = state.payload(name: name) else {
                    try persist(); publish(); continue
                }
                let record = existing ?? CKRecord(recordType: "EncryptedItem", recordID:
                    CKRecord.ID(recordName: name, zoneID: JournalCloudKit.zoneID))
                let keyID = state.cloudKeyID!
                let encrypted = try vault.cipher.seal(JSONEncoder().encode(payload), keyID: keyID,
                                                       cloud: true, context: name)
                let temporary = vault.directory.appendingPathComponent("SyncStaging", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString)
                try JournalProtectedFiles.write(encrypted, to: temporary)
                defer { try? FileManager.default.removeItem(at: temporary) }
                record["payload"] = CKAsset(fileURL: temporary)
                // Verify after all preparation and immediately before writing to the account's database.
                try await verify(service, generation: expected)
                do {
                    _ = try await service.save(record)
                    try await verify(service, generation: expected)
                    try captureEdits()
                    try commit { $0.acknowledge(payload) }
                } catch let error as CKError where error.code == .serverRecordChanged {
                    try await verify(service, generation: expected)
                    if let server = error.serverRecord {
                        try captureEdits()
                        let remote = try decode(server)
                        try commit { try $0.merge(remote) }
                    }
                    conflicted = true
                }
            }
            try captureEdits()
            // Migrate older journals that retained only an index after 30 days.
            // Full downloaded notes are now retained indefinitely for recovery.
            for id in state.cloudOnly.sorted(by: { $0.uuidString < $1.uuidString }) {
                let name = "entry.\(id.uuidString)"
                try await verify(service, generation: expected)
                let record = try await service.fetch(name)
                try await verify(service, generation: expected)
                try captureEdits()
                if let record {
                    let remote = try decode(record)
                    try commit { try $0.merge(remote, forceDownload: true) }
                }
            }
            try commit {
                $0.lastSync = Date()
            }
            let waiting = state.stamps.values.contains(where: \.pending)
            if conflicted { syncMessage = "Both edits are safe. Remaining changes will sync on the next pass." }
            else if waiting { syncMessage = "Changes are saved locally. Remaining changes will sync on the next pass." }
            else if !state.cloudOnly.isEmpty {
                syncMessage = "Downloaded notes are protected on this device. \(state.cloudOnly.count) older notes could not be downloaded; their index entries were kept. Try syncing a device that still has those notes."
            }
            else { syncMessage = "Up to date. All notes have an encrypted copy on this device for offline use and iCloud recovery." }
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            guard expected == generation else { return }
            requireCloudRecovery()
        } catch is CancellationError {
            syncMessage = "Sync paused. Changes remain on this device."
        } catch {
            // Preserve editor changes still waiting for the short local-save debounce.
            if hasPendingSave {
                do { try captureEdits(); try persist() }
                catch { issue = "Changes could not be saved. \(error.localizedDescription)" }
            }
            publish()
            syncMessage = "\(error.localizedDescription) Changes remain on this device."
        }
    }

    private func decode(_ record: CKRecord) throws -> JournalSyncPayload {
        guard record.recordType == "EncryptedItem", let asset = record["payload"] as? CKAsset,
              let url = asset.fileURL else { throw JournalStorageError.problem("An iCloud record is incomplete. Try syncing again.") }
        let data = try vault.cipher.open(Data(contentsOf: url), cloud: true, context: record.recordID.recordName)
        let payload = try JSONDecoder().decode(JournalSyncPayload.self, from: data)
        try payload.validate(name: record.recordID.recordName)
        return payload
    }

    func openEntry(_ id: UUID) async {
        guard isReady else { return }
        openID = id
        if !isCloudOnly(id) {
            state.lastOpened[id] = Date()
            save()
            return
        }
        guard !downloading else { return }
        downloading = true
        downloadMessage = nil
        defer { downloading = false }
        let expected = generation
        do {
            let service = try transport()
            try await verify(service, generation: expected)
            guard let record = try await service.fetch("entry.\(id.uuidString)") else {
                throw JournalStorageError.problem("This note is unavailable in iCloud. The local index has been kept.")
            }
            try await verify(service, generation: expected)
            try captureEdits()
            let remote = try decode(record)
            try commit {
                $0.lastOpened[id] = Date()
                try $0.merge(remote, forceDownload: true)
            }
        } catch { downloadMessage = error.localizedDescription }
    }
}

struct JournalStorageSettings: View {
    @ObservedObject var journal: Journal
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingCloudRestore = false
    var body: some View {
        NavigationStack {
            Form {
                if AppRuntime.isLocalTesting {
                    Section("Local testing") {
                        Text("This build saves a separate local journal and includes sample notes for trying the app. iCloud sync is off in this build.")
                            .font(TrailTypography.footnote)
                    }
                }
                Section("On this device") {
                    Text("Downloaded notes keep a full encrypted copy on this device, including text, images and ink.")
                    Text("\(journal.offlineCount) of \(journal.entries.count) notes available offline")
                    Text("Sync does not remove older local notes. Older cloud-only notes from previous versions download during sync when they are still available in iCloud.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailPalette.secondaryText)
                }
                Section("iCloud sync") {
                    Text("The encrypted cache is excluded from device backups. With sync off, this device holds the only copy.")
                        .font(TrailTypography.footnote).foregroundStyle(TrailPalette.secondaryText)
                    Text(journal.syncMessage)
                    if let date = journal.lastSync { LabeledContent("Last sync", value: date.formatted()) }
                    if journal.syncing { ProgressView() }
                    if journal.syncEnabled {
                        Button("Sync Now") { Task { await journal.sync() } }.disabled(journal.syncing)
                        Button("Pause Sync") { journal.pauseSync() }
                    } else if !journal.cloudRecoveryNeeded {
                        Button("Enable Encrypted iCloud Sync") { Task { await journal.enableSync() } }
                            .disabled(journal.syncing || AppRuntime.isLocalTesting)
                    }
                    Text("Use the same Apple Account and enable iCloud Passwords & Keychain on each device. Enabling sync uploads your journal, including images and handwriting, to your private iCloud database.")
                        .font(TrailTypography.footnote)
                }
                if journal.canRestoreCloud {
                    Section("iCloud recovery") {
                        Text("If notes are deleted directly from iCloud, your downloaded copies stay on this device. Restore uploads them, their groups and their connections to the same Apple Account.")
                            .font(TrailTypography.footnote)
                        Button("Restore iCloud from This Device", systemImage: "icloud.and.arrow.up") {
                            confirmingCloudRestore = true
                        }.disabled(journal.syncing)
                        Text("Notes that were never downloaded cannot be recovered from this device. Keep this app and its local data until recovery is complete.")
                            .font(TrailTypography.footnote).foregroundStyle(TrailPalette.secondaryText)
                    }
                }
                Section("Privacy") {
                    Text("Journal content is encrypted on your device before local storage or iCloud upload. Sync keys travel through iCloud Keychain. HumanTrail has no journal server, analytics or public sharing.")
                    Text("Apple can still see service metadata such as record sizes and sync times. Keep a device passcode and a recovery method for your Apple Account; HumanTrail cannot recover lost keys.")
                        .font(TrailTypography.footnote)
                    Text("ChatGPT features are optional. Grouping sends the selected note's title, question, typed text and group names to OpenAI. Connection suggestions also send candidate notes' text. Journal Suggestions sends only the source excerpts you select, your focus and group names; sign-in does not import chat history. PDF exports are readable by anyone who can access the exported file.")
                        .font(TrailTypography.footnote)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Storage & Privacy")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) } }
        }
        .alert("Restore iCloud from this device?", isPresented: $confirmingCloudRestore) {
            Button("Restore iCloud") { Task { await journal.restoreCloudFromDevice() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Upload \(journal.offlineCount) locally available notes, groups and connections to your iCloud journal and resume sync. Existing readable iCloud edits will be merged. Notes missing from this device cannot be restored here.")
        }
        .trailDialog()
    }
}
