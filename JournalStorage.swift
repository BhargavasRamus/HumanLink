import SwiftUI
import CloudKit

@MainActor final class Journal: ObservableObject {
    @Published var entries: [Entry] = []
    @Published var groups: [JournalGroup] = []
    @Published var threads: [JournalThread] = []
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
    private var privacyLocked = false

    init(directory: URL? = nil, keys: any JournalKeyStore = JournalKeychain(), cloud: (any JournalCloudTransport)? = nil,
         deferOpening: Bool = false) {
        let directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HumanTrail", isDirectory: true)
        vault = JournalVault(directory: directory, cipher: JournalCipher(keys: keys))
        self.cloud = cloud
        privacyLocked = deferOpening
        if !deferOpening { retryOpening() }
    }

    func retryOpening() {
        guard !isReady, !privacyLocked else { return }
        do {
            state = try vault.load()
            isReady = true
            issue = nil
            publish()
            syncMessage = syncEnabled ? "Changes save locally first. Waiting to sync." : syncMessage
        } catch {
            issue = "The journal could not be opened. Existing files were left untouched. \(error.localizedDescription)"
        }
    }

    func unlockForPrivacy() {
        privacyLocked = false
        if hasPendingSave {
            isReady = true
            publish()
            save()
        } else { retryOpening() }
    }

    func lockForPrivacy() {
        flushPendingChanges()
        generation = UUID()
        scheduledSync?.cancel()
        pendingSave?.cancel()
        privacyLocked = true
        isReady = false
        // Keep unsaved changes in memory if a locked Keychain prevented the final save.
        // The authentication gate remains closed until the owner unlocks the app again.
        if !hasPendingSave { state = JournalVaultState() }
        entries = []; groups = []; threads = []
        syncEnabled = false
        openID = nil
    }

    private func publish() {
        entries = state.archive.entries
        groups = state.archive.groups
        threads = state.archive.threads
        syncEnabled = state.syncEnabled
        lastSync = state.lastSync
    }
    private func captureEdits() throws {
        state.archive = JournalArchive(entries: entries, groups: groups, threads: threads)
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
            if expected == generation {
                state.syncEnabled = false
                syncEnabled = false
                syncMessage = error.localizedDescription
            }
        }
        syncing = false
        if expected == generation, state.syncEnabled { await sync() }
    }
    func pauseSync() {
        generation = UUID()
        scheduledSync?.cancel()
        state.syncEnabled = false
        syncEnabled = false
        syncMessage = "Sync is paused. Existing iCloud copies remain; recent notes stay available offline."
        save()
    }
    func accountChanged() {
        pauseSync()
        syncMessage = "The iCloud account changed. Sync is paused. Sign in to the original account, then enable sync again."
    }

    func sync() async {
        guard isReady, state.syncEnabled, !syncing else { return }
        syncing = true
        defer { syncing = false }
        let expected = generation
        do {
            try captureEdits()
            try persist()
            let service = try transport()
            try await verify(service, generation: expected)
            syncMessage = "Syncing encrypted notes…"
            for name in state.quarantinedRecords.sorted().prefix(32) {
                let record = try await service.fetch(name)
                try await verify(service, generation: expected)
                try captureEdits()
                guard let record else {
                    try commit { $0.quarantinedRecords.remove(name) }
                    continue
                }
                guard let payload = try? decode(record) else { continue }
                try commit {
                    try $0.merge(payload)
                    $0.quarantinedRecords.remove(name)
                }
            }
            var more = true
            while more {
                let page: JournalCloudPage
                do { page = try await service.changes(since: state.changeToken) }
                catch let error as CKError where error.code == .changeTokenExpired {
                    guard expected == generation else { throw CancellationError() }
                    guard state.changeToken != nil else { throw error }
                    try captureEdits()
                    try commit { $0.changeToken = nil }
                    continue
                }
                try await verify(service, generation: expected)
                // Persist a retry list before advancing the token. One unreadable record
                // must not block unrelated notes or an explicitly requested deletion.
                var payloads: [JournalSyncPayload] = []
                var unreadable: Set<String> = []
                for record in page.records {
                    do { payloads.append(try decode(record)) }
                    catch { unreadable.insert(record.recordID.recordName) }
                }
                try captureEdits()
                try commit { state in
                    state.quarantinedRecords.formUnion(unreadable)
                    for payload in payloads {
                        try state.merge(payload)
                        state.quarantinedRecords.remove(payload.name)
                    }
                    // HumanTrail uses encrypted deletion markers. Preserve cached
                    // content if a CloudKit record is removed outside the app.
                    for deleted in page.deletions {
                        if let payload = state.payload(name: deleted.recordName) {
                            state.stamps[payload.name]?.pending = true
                            state.stamps[payload.name]?.baseRevision = nil
                        } else if state.stamps[deleted.recordName] != nil {
                            throw JournalStorageError.problem("A cloud-only note was removed from iCloud outside HumanTrail. The local index was kept; restore the cloud data before syncing.")
                        }
                    }
                    state.changeToken = page.token
                }
                more = page.moreComing
            }

            // Include conflict copies created during merging. Edits made during network waits stay pending.
            let pending = state.stamps.filter { $0.value.pending }.map(\.key).sorted()
            var conflicted = false
            for name in pending {
                try await verify(service, generation: expected)
                let existing = try await service.fetch(name)
                try await verify(service, generation: expected)
                try captureEdits()
                if let existing {
                    var remote: JournalSyncPayload?
                    do { remote = try decode(existing) }
                    catch {
                        try commit { $0.quarantinedRecords.insert(name) }
                        guard state.payload(name: name)?.deletedEntryID != nil else { continue }
                    }
                    if let remote {
                        try commit {
                            try $0.merge(remote)
                            $0.quarantinedRecords.remove(name)
                        }
                    }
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
                    try commit {
                        $0.acknowledge(payload)
                        $0.quarantinedRecords.remove(name)
                    }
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
            var verifiedIDs: Set<UUID> = []
            // A change-token reset may hide an older external deletion. Recheck the server copy
            // immediately before eviction so an old acknowledgement alone can never remove the last copy.
            for id in state.cacheCandidates(keeping: openID) {
                let name = "entry.\(id.uuidString)"
                guard !state.quarantinedRecords.contains(name) else { continue }
                try await verify(service, generation: expected)
                let record = try await service.fetch(name)
                try await verify(service, generation: expected)
                try captureEdits()
                if let record {
                    let remote = try decode(record)
                    try commit { try $0.merge(remote) }
                    verifiedIDs.insert(id)
                } else {
                    try commit {
                        $0.stamps[name]?.pending = true
                        $0.stamps[name]?.baseRevision = nil
                    }
                }
            }
            try commit {
                $0.lastSync = Date()
                $0.trimCache(keeping: openID, verifiedIDs: verifiedIDs)
            }
            let waiting = state.stamps.values.contains(where: \.pending)
            if !state.quarantinedRecords.isEmpty {
                syncMessage = "Other changes synced. \(state.quarantinedRecords.count) cloud records need a key or repair. Their cloud copies were left untouched; Sync Now retries them."
            }
            else if conflicted { syncMessage = "Both edits are safe. Remaining changes will sync on the next pass." }
            else if waiting { syncMessage = "Changes are saved locally. Remaining changes will sync on the next pass." }
            else { syncMessage = "Up to date. The last 30 days and notes you opened recently are available offline." }
        } catch is CancellationError {
            syncMessage = "Sync paused. Changes remain on this device."
        } catch {
            guard expected == generation, !privacyLocked else { return }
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
        let bytes = try JournalSecurityLimits.read(url, maximum: JournalSecurityLimits.maximumAssetBytes)
        let data = try vault.cipher.open(bytes, cloud: true, context: record.recordID.recordName)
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
                    Text("The last 30 days, recently opened notes, and unsynced changes stay available offline.")
                    Text("\(journal.offlineCount) of \(journal.entries.count) notes available offline")
                    Text("Older notes remain in your index and download when opened. Notes are only removed from the offline cache after a successful encrypted sync.")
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
                    } else {
                        Button("Enable Encrypted iCloud Sync") { Task { await journal.enableSync() } }
                            .disabled(journal.syncing || AppRuntime.isLocalTesting)
                    }
                    Text("Use the same Apple Account and enable iCloud Passwords & Keychain on each device. Enabling sync uploads your journal, including images and handwriting, to your private iCloud database.")
                        .font(TrailTypography.footnote)
                }
                Section("Privacy") {
                    Text("Journal content is encrypted on your device before local storage or iCloud upload. Sync keys travel through iCloud Keychain. HumanTrail has no journal server, analytics or public sharing.")
                    Text("Apple can still see service metadata such as record sizes and sync times. Keep a device passcode and a recovery method for your Apple Account; HumanTrail cannot recover lost keys.")
                        .font(TrailTypography.footnote)
                    Text("ChatGPT features are optional. Grouping sends the selected note's title, question, typed text and group names to OpenAI. Connection suggestions also send candidate notes' text. PDF exports are readable by anyone who can access the exported file.")
                        .font(TrailTypography.footnote)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Storage & Privacy")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) } }
        }.trailDialog()
    }
}
