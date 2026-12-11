import SwiftUI
import CloudKit
import LocalAuthentication
import UniformTypeIdentifiers

@MainActor final class Journal: ObservableObject {
    @Published var entries: [Entry] = []
    @Published var groups: [JournalGroup] = []
    @Published var threads: [JournalThread] = []
    @Published var boardPlacements: [UUID: BoardPlacement] = [:]
    @Published var boardAnnotations: [BoardAnnotation] = []
    @Published private(set) var trash: [JournalTrashedEntry] = []
    @Published var issue: String?
    @Published private(set) var isReady = false
    @Published private(set) var hasPendingSave = false
    @Published private(set) var syncEnabled = false
    @Published private(set) var syncing = false
    @Published private(set) var syncMessage = "iCloud sync is off. Notes stay on this device."
    @Published private(set) var downloading = false
    @Published private(set) var downloadMessage: String?
    @Published private(set) var maintaining = false
    @Published private(set) var maintenanceMessage: String?
    @Published private(set) var lastSync: Date?
    private var state = JournalVaultState()
    private let vault: JournalVault
    private var cloud: (any JournalCloudTransport)?
    private var pendingSave: Task<Void, Never>?
    private var generation = UUID()
    private var scheduledSync: Task<Void, Never>?
    private var openID: UUID?
    private var privacyLocked = false
    private var trashExpiry: Task<Void, Never>?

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
            if state.trashedEntries.values.contains(where: { $0.expiresAt <= Date() }) {
                try state.reconcile()
                try persist()
            }
            isReady = true
            issue = nil
            publish()
            syncMessage = cloudRecoveryNeeded ? Self.cloudRecoveryMessage :
                (syncEnabled ? "Changes save locally first. Waiting to sync." : syncMessage)
        } catch {
            issue = "The journal could not be opened. Existing files were left untouched. \(error.localizedDescription)"
        }
    }

    func authorizeKeyAccess(_ context: LAContext) { vault.cipher.keys.authorize(context) }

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
        trashExpiry?.cancel()
        privacyLocked = true
        isReady = false
        // Keep unsaved changes in memory if a locked Keychain prevented the final save.
        // The authentication gate remains closed until the owner unlocks the app again.
        if !hasPendingSave { state = JournalVaultState() }
        entries = []; groups = []; threads = []; boardPlacements = [:]; boardAnnotations = []; trash = []
        syncEnabled = false
        openID = nil
        BoardThumbnailCache.shared.clear()
        vault.cipher.keys.endSession()
    }

    private func publish() {
        entries = state.archive.entries
        groups = state.archive.groups
        threads = state.archive.threads
        boardPlacements = state.boardPlacements
        boardAnnotations = state.boardAnnotations
        trash = state.trashedEntries.values.map(\.summary).sorted {
            $0.deletedAt != $1.deletedAt ? $0.deletedAt > $1.deletedAt : $0.id.uuidString < $1.id.uuidString
        }
        syncEnabled = state.syncEnabled && !state.cloudRecoveryNeeded
        lastSync = state.lastSync
        trashExpiry?.cancel()
        if isReady, let deadline = trash.map(\.expiresAt).min() {
            trashExpiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(max(0.05, deadline.timeIntervalSinceNow))) } catch { return }
                self?.purgeExpiredTrash()
            }
        }
    }
    private func captureEdits() throws {
        state.archive = JournalArchive(entries: entries, groups: groups, threads: threads)
        state.boardPlacements = boardPlacements
        state.boardAnnotations = boardAnnotations
        try state.reconcile()
    }
    private func persist() throws {
        state = try vault.save(state)
        state = try vault.evictMemory(state, keeping: openID)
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
            publish()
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
    func isContentLoaded(_ id: UUID) -> Bool { !state.cloudOnly.contains(id) && !state.unloadedEntries.contains(id) }
    private func hydrate(_ state: inout JournalVaultState, name: String) throws {
        if let id = state.trashedEntries.keys.first(where: { "entry.\($0.uuidString)" == name }) {
            if state.unloadedEntries.contains(id) {
                let full = try vault.entry(id, state: state)
                state.trashedEntries[id]?.entry = full
                state.unloadedEntries.remove(id)
            }
            return
        }
        guard let index = state.archive.entries.firstIndex(where: { "entry.\($0.id.uuidString)" == name }) else { return }
        let id = state.archive.entries[index].id
        if state.unloadedEntries.contains(id) {
            state.archive.entries[index] = try vault.entry(id, state: state)
            state.unloadedEntries.remove(id)
        }
    }
    func isCloudOnly(_ id: UUID) -> Bool { state.cloudOnly.contains(id) }
    func setArchived(_ id: UUID, archived: Bool) {
        guard isReady, !isCloudOnly(id), entries.contains(where: { $0.id == id && $0.isArchived != archived }) else { return }
        // Load a complete local note before changing metadata; a disk summary is never a replacement body.
        if state.unloadedEntries.contains(id) {
            do {
                try captureEdits()
                try hydrate(&state, name: "entry.\(id.uuidString)")
                publish()
            } catch {
                issue = "The note could not be opened to change its archive status. \(error.localizedDescription)"
                return
            }
        }
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].setArchived(archived)
        save()
    }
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
        guard canRestoreCloud, !syncing, !maintaining else { return }
        syncing = true
        let expected = generation
        do {
            try captureEdits()
            try persist()
            let service = try transport()
            try await verify(service, generation: expected)
            try await service.prepare()
            try await verify(service, generation: expected)
            if state.cloudPolicyEpoch > 0, try await service.fetch(JournalCloudPolicy.name) == nil {
                state.cloudPolicyEpoch = 0
            }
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
        guard isReady, !maintaining, entries.contains(where: { $0.id == id }) else { return }
        do {
            try captureEdits()
            try commit {
                try hydrate(&$0, name: "entry.\(id.uuidString)")
                try $0.moveToTrash(id)
            }
            if openID == id { openID = nil }
            save()
        } catch { issue = "The note could not be moved to Trash. Its contents were kept. \(error.localizedDescription)" }
    }

    func moveEntryToTrash(_ id: UUID) async {
        guard isReady, !maintaining else { return }
        guard isCloudOnly(id) else { deleteEntry(id); return }
        guard !downloading else { issue = "Wait for the current download, then move this note to Trash."; return }
        downloading = true
        let expected = generation
        defer { downloading = false }
        do {
            let service = try transport()
            try await verify(service, generation: expected)
            guard let record = try await service.fetch("entry.\(id.uuidString)") else {
                throw JournalStorageError.problem("This note is unavailable in iCloud. Its index was kept.")
            }
            try await verify(service, generation: expected)
            let remote = try decode(record)
            try captureEdits()
            try commit {
                try $0.merge(remote, forceDownload: true)
                if $0.archive.entries.contains(where: { $0.id == id }) { try $0.moveToTrash(id) }
            }
            if openID == id { openID = nil }
            save()
        } catch {
            if expected == generation { issue = "The note could not be moved to Trash. Its contents were kept. \(error.localizedDescription)" }
        }
    }

    @discardableResult func restoreTrashedEntry(_ id: UUID) -> UUID? {
        guard isReady, !maintaining, !syncing else { return nil }
        do {
            try captureEdits()
            var restored: UUID?
            try commit {
                try hydrate(&$0, name: "entry.\(id.uuidString)")
                restored = try $0.restoreFromTrash(id)
            }
            save()
            return restored
        } catch {
            issue = "The note could not be restored. It remains in Trash. \(error.localizedDescription)"
            return nil
        }
    }

    func permanentlyDeleteTrashedEntry(_ id: UUID) {
        guard isReady, !maintaining, state.trashedEntries[id] != nil else { return }
        removeTrash(ids: [id])
    }

    func emptyTrash(ids: Set<UUID>? = nil) {
        guard isReady, !maintaining else { return }
        removeTrash(ids: ids ?? Set(state.trashedEntries.keys))
    }

    private func removeTrash(ids: Set<UUID>) {
        do {
            try captureEdits()
            try commit {
                for id in ids { $0.trashedEntries.removeValue(forKey: id) }
                try $0.reconcile()
            }
            save()
        } catch { issue = "Trash could not be updated. Your notes were kept. \(error.localizedDescription)" }
    }

    private func purgeExpiredTrash() {
        guard isReady else { return }
        guard !maintaining else {
            trashExpiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.purgeExpiredTrash()
            }
            return
        }
        let expired = Set(state.trashedEntries.values.filter { $0.expiresAt <= Date() }.map(\.id))
        if !expired.isEmpty { removeTrash(ids: expired) }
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
        guard isReady, !syncing, !maintaining else { return }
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
        syncMessage = cloudRecoveryNeeded ? Self.cloudRecoveryMessage : "Sync is paused. Existing iCloud copies and downloaded local notes remain."
        save()
    }
    func accountChanged() {
        pauseSync()
        syncMessage = "The iCloud account changed. Sync is paused. Sign in to the original account, then enable sync again."
    }

    func sync() async {
        guard isReady, state.syncEnabled, !state.cloudRecoveryNeeded, !syncing, !maintaining else { return }
        syncing = true
        defer { syncing = false }
        let expected = generation
        do {
            try captureEdits()
            try persist()
            let service = try transport()
            try await verify(service, generation: expected)
            var policyRecord = try await securityPolicy(service, expected: expected)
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
                    try hydrate(&$0, name: payload.name)
                    try $0.merge(payload)
                    $0.quarantinedRecords.remove(name)
                }
            }
            var fullReload = state.changeToken == nil
            var observedNames: Set<String> = []
            var more = true
            while more {
                let page: JournalCloudPage
                do { page = try await service.changes(since: state.changeToken) }
                catch let error as CKError where error.code == .changeTokenExpired {
                    guard expected == generation else { throw CancellationError() }
                    guard state.changeToken != nil else { throw error }
                    try captureEdits()
                    try commit { $0.changeToken = nil }
                    fullReload = true
                    observedNames = []
                    continue
                }
                try await verify(service, generation: expected)
                observedNames.formUnion(page.records.map { $0.recordID.recordName })
                // Persist a retry list before advancing the token. One unreadable record
                // must not block unrelated notes or an explicitly requested deletion.
                var payloads: [JournalSyncPayload] = []
                var unreadable: Set<String> = []
                for record in page.records where record.recordID.recordName != JournalCloudPolicy.name {
                    do { payloads.append(try decode(record)) }
                    catch { unreadable.insert(record.recordID.recordName) }
                }
                try captureEdits()
                try commit { state in
                    state.quarantinedRecords.formUnion(unreadable)
                    for payload in payloads {
                        try hydrate(&state, name: payload.name)
                        try state.merge(payload)
                        state.quarantinedRecords.remove(payload.name)
                    }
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
                    var remote: JournalSyncPayload?
                    do { remote = try decode(existing) }
                    catch {
                        try commit { $0.quarantinedRecords.insert(name) }
                        guard state.payload(name: name)?.deletedEntryID != nil else { continue }
                    }
                    if let remote {
                        try commit {
                            try hydrate(&$0, name: remote.name)
                            try $0.merge(remote)
                            $0.quarantinedRecords.remove(name)
                        }
                    }
                }
                try hydrate(&state, name: name)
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
                    policyRecord = try await service.save(record, gatedBy: policyRecord)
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
                        try commit { try hydrate(&$0, name: remote.name)
                            try $0.merge(remote) }
                    }
                    conflicted = true
                }
            }
            try captureEdits()
            // Evict only verified cloud revisions; unsynced changes and recovery copies stay local.
            let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
            for entry in state.archive.entries where entry.id != openID && !state.cloudOnly.contains(entry.id) {
                let name = "entry.\(entry.id.uuidString)"
                guard let stamp = state.stamps[name], !stamp.pending, stamp.baseRevision == stamp.revision,
                      max(stamp.modifiedAt, state.lastOpened[entry.id] ?? .distantPast) < cutoff,
                      !state.quarantinedRecords.contains(name), let record = try await service.fetch(name) else { continue }
                try await verify(service, generation: expected)
                let remote = try decode(record)
                try captureEdits()
                guard remote.revision == state.stamps[name]?.revision, state.stamps[name]?.pending == false,
                      let full = remote.entry, try JournalVaultState.digest(full) == state.stamps[name]?.digest,
                      entry.id != openID, max(state.stamps[name]!.modifiedAt, state.lastOpened[entry.id] ?? .distantPast) < cutoff,
                      let index = state.archive.entries.firstIndex(where: { $0.id == entry.id }) else { continue }
                state.archive.entries[index] = state.archive.entries[index].storageSummary
                state.cloudOnly.insert(entry.id); state.unloadedEntries.remove(entry.id)
                state.diskEntries.removeValue(forKey: entry.id)
            }
            try commit {
                $0.lastSync = Date()
            }
            let waiting = state.stamps.values.contains(where: \.pending)
            if !state.quarantinedRecords.isEmpty {
                syncMessage = "Other changes synced. \(state.quarantinedRecords.count) cloud records need a key or repair. Their cloud copies were left untouched; Sync Now retries them."
            }
            else if conflicted { syncMessage = "Both edits are safe. Remaining changes will sync on the next pass." }
            else if waiting { syncMessage = "Changes are saved locally. Remaining changes will sync on the next pass." }
            else { syncMessage = "Up to date. Notes edited or opened in the last 30 days are available offline." }

        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            guard expected == generation else { return }
            requireCloudRecovery()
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
            do {
                try captureEdits()
                try hydrate(&state, name: "entry.\(id.uuidString)")
                publish()
            } catch { downloadMessage = error.localizedDescription; return }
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
    @State private var confirmingRotation = false
    @State private var backupFile: JournalBackupFile?
    @State private var recoveryKey = ""
    @State private var revealingKey = false
    @State private var exportingBackup = false
    @State private var importingBackup = false
    @State private var recoveryIssue: String?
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
                    Text("Notes edited or opened in the last 30 days stay encrypted on this device, including text, images and ink.")
                    Text("\(journal.offlineCount) of \(journal.entries.count) notes available offline")
                    Text("Older notes download when opened. Pending changes and notes needed for cloud recovery stay offline until safely synced.")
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
                        }.disabled(journal.syncing || journal.maintaining)
                        Text("Notes that were never downloaded cannot be recovered from this device. Keep this app and its local data until recovery is complete.")
                            .font(TrailTypography.footnote).foregroundStyle(TrailPalette.secondaryText)
                    }
                }
                Section("Encrypted recovery backup") {
                    Text("A recovery backup includes every library note, including older cloud-only notes. Trash is excluded. It is encrypted with a separate random key and can be restored without iCloud Keychain.")
                        .font(TrailTypography.footnote)
                    Group {
                        if revealingKey && backupFile != nil {
                            Text(recoveryKey).textSelection(.enabled)
                        } else if revealingKey {
                            TextField("Recovery key", text: $recoveryKey).textFieldStyle(.roundedBorder)
                                .disabled(journal.maintaining)
                        } else {
                            SecureField("Recovery key", text: $recoveryKey).textFieldStyle(.roundedBorder)
                                .disabled(journal.maintaining || backupFile != nil)
                        }
                    }.privacySensitive().autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    Toggle("Show recovery key", isOn: $revealingKey)
                    Button("Prepare New Encrypted Backup") {
                        journal.discardRecoveryBackup(backupFile); backupFile = nil
                        recoveryKey = JournalRecoveryCodec.newKey(); revealingKey = true; recoveryIssue = nil
                        Task {
                            do { backupFile = try await journal.createRecoveryBackup(key: recoveryKey) }
                            catch { recoveryIssue = error.localizedDescription }
                        }
                    }.disabled(journal.syncing || journal.maintaining)
                    if backupFile != nil {
                        Button("Save Encrypted Backup…") { exportingBackup = true }
                        Button("Discard Prepared Backup") {
                            journal.discardRecoveryBackup(backupFile); backupFile = nil; recoveryKey = ""
                        }.disabled(journal.maintaining)
                        Text("Save the recovery key separately in a password manager before closing this screen. HumanTrail does not keep it. Losing the key makes this backup unreadable.")
                            .font(TrailTypography.footnote)
                    }
                    Button("Import Encrypted Backup…") { importingBackup = true }
                        .disabled(recoveryKey.isEmpty || journal.syncing || journal.maintaining)
                    Text("To import, enter that backup's recovery key first. Verified notes are added as separate copies and sync pauses for review.")
                        .font(TrailTypography.footnote)
                    if let date = journal.lastBackup { LabeledContent("Last backup exported", value: date.formatted()) }
                    if journal.maintaining { ProgressView() }
                    if let message = journal.maintenanceMessage { Text(message).font(TrailTypography.footnote) }
                    if let recoveryIssue { Text(recoveryIssue).font(TrailTypography.footnote).foregroundStyle(TrailPalette.error) }
                }
                if journal.canRestoreCloud {
                    Section("Cloud encryption keys") {
                        Text("If a device is lost or compromised, remove it from your Apple Account and secure the account first. Update HumanTrail on every remaining device, then export a recovery backup and rotate cloud keys here.")
                            .font(TrailTypography.footnote)
                        Button("Rotate or Resume Cloud Key Rotation") { confirmingRotation = true }
                            .disabled(journal.syncing || journal.maintaining)
                        Text("Rotation re-encrypts cloud records and blocks uploads from updated apps during the change. It cannot erase previously copied data or exclude a device that still has access to your Apple Account. Keep this device open until verification finishes.")
                            .font(TrailTypography.footnote)
                    }
                }
                Section("Privacy") {
                    Text("The journal locks when you leave the app and after five minutes without interaction. Local encryption keys require owner authentication in Keychain.")
                    Text("Journal content is encrypted on your device before local storage or iCloud upload. Sync keys travel through iCloud Keychain. HumanTrail has no journal server, analytics or public sharing.")
                    Text("Apple can still see service metadata such as record sizes and sync times. Keep a device passcode and a recovery method for your Apple Account; HumanTrail cannot recover lost keys.")
                        .font(TrailTypography.footnote)
                    Text("AI features are optional. Grouping sends the selected note's title, question, typed text and group names to your selected AI provider. Connection suggestions also send candidate notes' text. Journal Suggestions sends only the source excerpts you select, your focus and group names; sign-in does not import chat history. PDF exports are readable by anyone who can access the exported file.")
                        .font(TrailTypography.footnote)
                }
            }
            .trailGroupedForm()
            .navigationTitle("Storage & Privacy")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) } }
        }
        .fileExporter(isPresented: $exportingBackup, item: backupFile, contentTypes: [.humanTrailBackup], defaultFilename: "HumanTrail-Recovery.humantrailbackup") { result in
            if let file = backupFile {
                if case .success = result { journal.recoveryBackupSaved(file); backupFile = nil }
                else if case .failure(let error) = result { recoveryIssue = error.localizedDescription }
            }
        } onCancellation: {}
        .fileImporter(isPresented: $importingBackup, allowedContentTypes: [.humanTrailBackup, .data]) { result in
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                Task {
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do { try await journal.importRecoveryBackup(url, key: recoveryKey); recoveryIssue = nil }
                    catch { recoveryIssue = error.localizedDescription }
                }
            case .failure(let error): recoveryIssue = error.localizedDescription
            }
        }
        .onDisappear { journal.discardRecoveryBackup(backupFile); recoveryKey = "" }
        .alert("Rotate cloud encryption keys?", isPresented: $confirmingRotation) {
            Button("Rotate or Resume") {
                Task {
                    do { try await journal.rotateCloudKey(); recoveryIssue = nil }
                    catch { recoveryIssue = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("First remove compromised devices from your Apple Account and update all remaining devices. A complete recovery backup exported in the last day is required. Interrupted rotation can be resumed here.")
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

extension Journal {
    var lastBackup: Date? { state.lastBackup }
    private func writePolicy(_ policy: JournalCloudPolicy, to record: CKRecord) throws -> URL {
        let encrypted = try vault.cipher.seal(JSONEncoder().encode(policy), keyID: policy.activeKeyID,
            cloud: true, context: JournalCloudPolicy.name)
        let url = vault.directory.appendingPathComponent("SyncStaging/\(UUID().uuidString)")
        try JournalProtectedFiles.write(encrypted, to: url)
        record["payload"] = CKAsset(fileURL: url)
        return url
    }
    private func readPolicy(_ record: CKRecord) throws -> JournalCloudPolicy {
        guard record.recordType == "EncryptedItem", let url = (record["payload"] as? CKAsset)?.fileURL else {
            throw JournalStorageError.invalidData("The cloud security policy is incomplete.")
        }
        let bytes = try JournalSecurityLimits.read(url, maximum: 64 * 1024)
        let policy = try JSONDecoder().decode(JournalCloudPolicy.self,
            from: vault.cipher.open(bytes, cloud: true, context: JournalCloudPolicy.name))
        try policy.validate()
        let envelope = try JSONDecoder().decode(JournalCipher.Envelope.self, from: bytes)
        guard envelope.keyID == policy.activeKeyID, policy.epoch >= state.cloudPolicyEpoch else {
            throw JournalStorageError.invalidData("The cloud security policy is older than this device's trusted policy. Sync is paused.")
        }
        return policy
    }
    private func securityPolicy(_ service: any JournalCloudTransport, expected: UUID, allowRotation: Bool = false) async throws -> CKRecord {
        let record: CKRecord
        if let existing = try await service.fetch(JournalCloudPolicy.name) { record = existing }
        else {
            try await verify(service, generation: expected)
            guard state.cloudPolicyEpoch == 0, let keyID = state.cloudKeyID else {
                requireCloudRecovery()
                throw JournalStorageError.problem("The cloud security policy is missing. Restore iCloud from this device to recover it.")
            }
            // Before introducing a policy to an older journal, distinguish a new
            // database from deleted cloud data. Do not write even a policy during recovery.
            for (name, stamp) in state.stamps where stamp.baseRevision != nil {
                let existing = try await service.fetch(name)
                try await verify(service, generation: expected)
                if existing == nil {
                    requireCloudRecovery()
                    throw JournalStorageError.problem(Self.cloudRecoveryMessage)
                }
            }
            let candidate = CKRecord(recordType: "EncryptedItem", recordID: CKRecord.ID(recordName: JournalCloudPolicy.name, zoneID: JournalCloudKit.zoneID))
            let url = try writePolicy(JournalCloudPolicy(epoch: 1, activeKeyID: keyID, rotating: false, retiredKeyIDs: []), to: candidate)
            defer { try? FileManager.default.removeItem(at: url) }
            do { record = try await service.save(candidate) }
            catch let error as CKError where error.code == .serverRecordChanged {
                guard let winner = try await service.fetch(JournalCloudPolicy.name) else { throw error }
                record = winner
            }
        }
        try await verify(service, generation: expected)
        let policy = try readPolicy(record)
        guard allowRotation || !policy.rotating else { throw JournalStorageError.problem("A cloud key rotation is in progress. Resume it on the device that started it before syncing.") }
        state.cloudPolicyEpoch = policy.epoch; state.cloudKeyID = policy.activeKeyID
        try persist(); publish()
        return record
    }

    func createRecoveryBackup(key text: String) async throws -> JournalBackupFile {
        guard isReady, !syncing, !maintaining else { throw JournalStorageError.problem("Wait for the current storage operation to finish.") }
        let key = try JournalRecoveryCodec.key(text)
        maintaining = true; maintenanceMessage = "Preparing encrypted recovery backup…"
        defer { maintaining = false }
        let expected = generation
        try captureEdits(); try persist(); publish()
        let snapshot = state
        let url = vault.directory.appendingPathComponent("RecoveryStaging/\(UUID().uuidString).humantrailbackup")
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: url) } }
        let writer = try JournalRecoveryCodec.Writer(url: url, key: key)
        try writer.append(JournalRecoveryCodec.Metadata(format: 1, groups: snapshot.archive.groups,
            threads: snapshot.archive.threads, count: snapshot.archive.entries.count, created: Date(),
            boardPlacements: snapshot.boardPlacements, boardAnnotations: snapshot.boardAnnotations))
        for summary in snapshot.archive.entries {
            guard expected == generation, isReady else { throw CancellationError() }
            let entry: Entry
            if snapshot.cloudOnly.contains(summary.id) {
                let service = try transport()
                try await verify(service, generation: expected)
                guard let record = try await service.fetch("entry.\(summary.id.uuidString)") else {
                    throw JournalStorageError.problem("A cloud-only note is unavailable. Sync a device that has it before making a complete backup.")
                }
                try await verify(service, generation: expected)
                let payload = try decode(record)
                guard payload.revision == snapshot.stamps[payload.name]?.revision, let full = payload.entry else {
                    throw JournalStorageError.problem("A note changed on another device. Sync and create the backup again.")
                }
                entry = full
            } else if snapshot.unloadedEntries.contains(summary.id) { entry = try vault.entry(summary.id, state: snapshot) }
            else { entry = summary }
            try writer.append(entry)
            await Task.yield()
        }
        guard expected == generation, isReady else { throw CancellationError() }
        try writer.append(JournalRecoveryCodec.Footer(count: snapshot.archive.entries.count, complete: true))
        try writer.finish()
        completed = true
        maintenanceMessage = "Save the encrypted backup, and keep its recovery key separately. Both are required to restore it."
        return JournalBackupFile(url: url)
    }
    func recoveryBackupSaved(_ file: JournalBackupFile) {
        defer { try? FileManager.default.removeItem(at: file.url) }
        guard isReady else { return }
        do { try captureEdits(); try commit { $0.lastBackup = Date() } }
        catch { maintenanceMessage = "The backup was exported, but its completion could not be recorded. \(error.localizedDescription)" }
    }
    func discardRecoveryBackup(_ file: JournalBackupFile?) { if let file { try? FileManager.default.removeItem(at: file.url) } }

    func importRecoveryBackup(_ url: URL, key text: String) async throws {
        guard isReady, !syncing, !maintaining else { throw JournalStorageError.problem("Wait for the current storage operation to finish.") }
        let key = try JournalRecoveryCodec.key(text)
        maintaining = true; maintenanceMessage = "Verifying the complete encrypted backup…"
        defer { maintaining = false }
        let expected = generation
        let directory = vault.directory.appendingPathComponent("RestoreStaging/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let stagedVault = JournalVault(directory: directory, cipher: vault.cipher)
        let reader = try JournalRecoveryCodec.Reader(url: url, key: key)
        let metadata = try reader.next(JournalRecoveryCodec.Metadata.self)
        guard metadata.format == 1, metadata.count >= 0, metadata.count <= 20_000, metadata.count + entries.count <= 20_000,
              metadata.groups.count <= 10_000, metadata.threads.count <= 100_000,
              metadata.boardPlacements?.values.allSatisfy(\.isValid) != false,
              metadata.boardAnnotations?.allSatisfy(\.isValid) != false,
              metadata.groups.allSatisfy({ !$0.name.isEmpty && $0.name.count <= 80 }),
              metadata.threads.allSatisfy({ $0.explanation.count <= 140 && $0.sourceID != $0.targetID }) else {
            throw JournalStorageError.invalidData("The backup index exceeds the safe limits.")
        }
        var staged = JournalVaultState(archive: JournalArchive(entries: [], groups: metadata.groups))
        var seen: Set<UUID> = []
        for _ in 0..<metadata.count {
            guard expected == generation, isReady else { throw CancellationError() }
            let entry = try reader.next(Entry.self)
            try JournalSecurityLimits.validate(entry)
            guard seen.insert(entry.id).inserted else { throw JournalStorageError.invalidData("The backup contains a duplicate note.") }
            staged.archive.entries.append(entry)
            try staged.reconcile()
            staged = try stagedVault.save(staged)
            staged = try stagedVault.evictMemory(staged, keeping: nil)
            await Task.yield()
        }
        let footer = try reader.next(JournalRecoveryCodec.Footer.self)
        guard footer.complete, footer.count == metadata.count else { throw JournalStorageError.invalidData("The backup is incomplete.") }
        try reader.finish()
        guard expected == generation, isReady else { throw CancellationError() }
        // Restore is additive and pauses sync. No live note is changed before the footer verifies.
        pauseSync()
        let restoreGeneration = generation
        var groupIDs: [UUID: UUID] = [:], entryIDs: [UUID: UUID] = [:]
        for group in metadata.groups {
            var recovered = group; recovered.id = UUID()
            recovered.name = String((group.name + " (recovered)").prefix(80))
            groupIDs[group.id] = recovered.id; groups.append(recovered)
        }
        for summary in staged.archive.entries {
            guard restoreGeneration == generation, isReady else { throw CancellationError() }
            var entry = try stagedVault.entry(summary.id, state: staged)
            entry.id = UUID(); entry.groupID = entry.groupID.flatMap { groupIDs[$0] }
            entryIDs[summary.id] = entry.id
            entries.append(entry); save()
            guard !hasPendingSave else { throw JournalStorageError.problem(issue ?? "Recovered notes could not be saved.") }
            await Task.yield()
        }
        for link in metadata.threads {
            if let source = entryIDs[link.sourceID], let target = entryIDs[link.targetID] {
                let recovered = JournalThread(sourceID: source, targetID: target, explanation: link.explanation, status: link.status)
                threads.append(recovered)
            }
        }
        for (id, placement) in metadata.boardPlacements ?? [:] {
            if let recoveredID = entryIDs[id] { boardPlacements[recoveredID] = placement }
        }
        for annotation in metadata.boardAnnotations ?? [] {
            var recovered = annotation; recovered.id = UUID()
            recovered.collectionID = annotation.collectionID.flatMap { groupIDs[$0] }
            boardAnnotations.append(recovered)
        }
        save()
        guard !hasPendingSave else { throw JournalStorageError.problem(issue ?? "Recovered connections could not be saved.") }
        maintenanceMessage = "Recovered \(metadata.count) notes as separate copies. Sync is paused; review them before enabling it."
    }

    func rotateCloudKey() async throws {
        guard isReady, !syncing, !maintaining, state.account != nil, !state.cloudRecoveryNeeded,
              let backup = state.lastBackup, Date().timeIntervalSince(backup) < 86400 else {
            throw JournalStorageError.problem("Export a complete encrypted recovery backup within the last day before rotating cloud keys.")
        }
        maintaining = true; maintenanceMessage = "Rotating cloud encryption. Keep this device open until verification finishes."
        defer { maintaining = false }
        scheduledSync?.cancel()
        let expected = generation
        try captureEdits(); try persist(); publish()
        let service = try transport()
        var control = try await securityPolicy(service, expected: expected, allowRotation: true)
        var policy = try readPolicy(control)
        if !policy.rotating {
            guard policy.epoch < Int.max - 1, policy.retiredKeyIDs.count < 100 else { throw JournalStorageError.problem("The key rotation history has reached its safe limit.") }
            let keyID = UUID().uuidString
            _ = try vault.cipher.keys.key(id: keyID, synchronizable: true, create: true)
            policy.retiredKeyIDs.insert(policy.activeKeyID)
            policy.activeKeyID = keyID; policy.epoch += 1; policy.rotating = true
            let url = try writePolicy(policy, to: control)
            defer { try? FileManager.default.removeItem(at: url) }
            try await verify(service, generation: expected)
            control = try await service.save(control)
            try await verify(service, generation: expected)
            state.cloudKeyID = keyID; state.cloudPolicyEpoch = policy.epoch
            try persist(); publish()
        }
        // A rotation marker stops upgraded peers; atomic policy+record saves reject stale in-flight uploads.
        // Start from a fresh listing so an interrupted rotation can be resumed safely.
        var token: Data?
        var more = true
        while more {
            let page = try await service.changes(since: token)
            try await verify(service, generation: expected)
            for listed in page.records where listed.recordID.recordName != JournalCloudPolicy.name {
                guard let record = try await service.fetch(listed.recordID.recordName) else { continue }
                try await verify(service, generation: expected)
                let payload = try decode(record)
                let data = try vault.cipher.seal(JSONEncoder().encode(payload), keyID: policy.activeKeyID,
                    cloud: true, context: payload.name)
                let url = vault.directory.appendingPathComponent("SyncStaging/\(UUID().uuidString)")
                try JournalProtectedFiles.write(data, to: url)
                defer { try? FileManager.default.removeItem(at: url) }
                record["payload"] = CKAsset(fileURL: url)
                control = try await service.save(record, gatedBy: control)
                try await verify(service, generation: expected)
            }
            token = page.token; more = page.moreComing
        }
        token = nil; more = true
        while more {
            let page = try await service.changes(since: token)
            try await verify(service, generation: expected)
            for record in page.records where record.recordID.recordName != JournalCloudPolicy.name {
                _ = try decode(record)
                guard let url = (record["payload"] as? CKAsset)?.fileURL,
                      try JSONDecoder().decode(JournalCipher.Envelope.self,
                        from: JournalSecurityLimits.read(url, maximum: JournalSecurityLimits.maximumAssetBytes)).keyID == policy.activeKeyID else {
                    throw JournalStorageError.problem("A cloud record still uses an older key. Rotation remains paused; resume after updating every device.")
                }
            }
            token = page.token; more = page.moreComing
        }
        policy.rotating = false
        let url = try writePolicy(policy, to: control)
        defer { try? FileManager.default.removeItem(at: url) }
        try await verify(service, generation: expected)
        _ = try await service.save(control)
        try await verify(service, generation: expected)
        // Keep retired keys for delayed conflict copies and offline peers. Their deletion is not
        // device revocation; Apple Account removal must happen before rotation.
        try persist(); publish()
        maintenanceMessage = "Cloud records were re-encrypted and verified. Existing readable data and recovery backups remain accessible."
    }

    func localSearch(_ query: String) async -> Set<UUID> {
        let expected = generation
        var matches: Set<UUID> = []
        for summary in state.archive.entries {
            guard expected == generation, isReady, !Task.isCancelled else { return [] }
            let entry: Entry
            if state.unloadedEntries.contains(summary.id) { entry = (try? vault.entry(summary.id, state: state)) ?? summary }
            else { entry = summary }
            if JournalSearch.matches(entry, query: query, groups: groups) { matches.insert(summary.id) }
            await Task.yield()
        }
        return matches
    }
}
