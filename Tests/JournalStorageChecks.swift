import Foundation
import CryptoKit
import CloudKit

// Compile separately from JournalExportChecks, with -D EXPORT_CHECK and all app sources.
final class TestJournalKeys: JournalKeyStore {
    var values: [String: SymmetricKey] = [:]
    var unavailable = false
    func remove(id: String, synchronizable: Bool) throws { values.removeValue(forKey: "\(synchronizable):\(id)") }
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        let name = "\(synchronizable):\(id)"
        if unavailable { throw JournalStorageError.problem("Keychain is locked") }
        if let key = values[name] { return key }
        guard create else { throw JournalStorageError.problem("Key is missing") }
        let key = SymmetricKey(size: .bits256)
        values[name] = key
        return key
    }
}

@MainActor final class TestJournalCloud: JournalCloudTransport {
    var identity = "test-account"
    var blobs: [String: Data] = [:]
    var failChanges = false
    var zoneError: CKError.Code?
    var expiredToken = false
    var deletedRecords: [CKRecord.ID] = []
    var prepareCount = 0
    var failPrepare = false
    var beforeChanges: (() -> Void)?
    var beforeSave: (() -> Void)?
    var accountReads = 0
    var changeAccountOnRead: Int?
    let directory: URL
    init(directory: URL) { self.directory = directory }
    func account() async throws -> String {
        accountReads += 1
        if accountReads == changeAccountOnRead { identity = "other-account" }
        return identity
    }
    func prepare() async throws {
        prepareCount += 1
        if failPrepare { throw JournalStorageError.problem("Recovery is offline") }
        zoneError = nil
    }
    func changes(since: Data?) async throws -> JournalCloudPage {
        beforeChanges?()
        beforeChanges = nil
        if failChanges { throw JournalStorageError.problem("Offline") }
        if let zoneError { throw CKError(zoneError) }
        if expiredToken, since != nil { expiredToken = false; throw CKError(.changeTokenExpired) }
        return JournalCloudPage(records: try blobs.keys.sorted().map(record), token: Data([1]), moreComing: false,
                                deletions: deletedRecords)
    }
    func record(_ name: String) throws -> CKRecord {
        let url = directory.appendingPathComponent(UUID().uuidString)
        try JournalProtectedFiles.write(blobs[name]!, to: url)
        let record = CKRecord(recordType: "EncryptedItem", recordID: CKRecord.ID(recordName: name, zoneID: JournalCloudKit.zoneID))
        record["payload"] = CKAsset(fileURL: url)
        return record
    }
    func fetch(_ name: String) async throws -> CKRecord? { try blobs[name].map { _ in try record(name) } }
    func save(_ record: CKRecord, gatedBy policy: CKRecord) async throws -> CKRecord {
        _ = try await save(record)
        return try await save(policy)
    }
    func save(_ record: CKRecord) async throws -> CKRecord {
        beforeSave?()
        beforeSave = nil
        blobs[record.recordID.recordName] = try Data(contentsOf: (record["payload"] as! CKAsset).fileURL!)
        return try self.record(record.recordID.recordName)
    }
}

@main struct JournalStorageChecks {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("humantrail-storage-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = TestJournalKeys()
        let cipher = JournalCipher(keys: keys)
        try expectFailure { _ = try JournalCloudKit() } // No entitlement or iCloud request in a command-line test.
        let directory = root.appendingPathComponent("migration")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var note = Entry()
        note.title = "PRIVATE TITLE MARKER"
        note.bodyText = "PRIVATE BODY MARKER"
        note.images = [JournalImage(data: Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1kAAAAASUVORK5CYII=")!)]
        note.ink = Data("PRIVATE INK MARKER".utf8)
        let archive = JournalArchive(entries: [note], groups: [JournalGroup(name: "Private group")])
        let legacyURL = directory.appendingPathComponent("journal.json")
        try JSONEncoder().encode(archive).write(to: legacyURL)
        let vault = JournalVault(directory: directory, cipher: cipher)
        let restored = try vault.load()
        try check(restored.archive.entries[0].bodyText == note.bodyText)
        try check(!FileManager.default.fileExists(atPath: legacyURL.path), "Plaintext migration must remove the old file")
        let encryptedURL = directory.appendingPathComponent("journal.vault")
        let encrypted = try Data(contentsOf: encryptedURL)
        try check(!String(decoding: encrypted, as: UTF8.self).contains("PRIVATE"))
        let permissions = try FileManager.default.attributesOfItem(atPath: encryptedURL.path)[.posixPermissions] as! NSNumber
        try check(permissions.intValue == 0o600)
        // macOS reports false for isExcludedFromBackup inside an already excluded temporary tree.
        #if os(macOS)
        let exclusionSize = directory.path.withCString {
            getxattr($0, "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, 0)
        }
        try check(exclusionSize > 0, "The cache directory must carry the backup-exclusion attribute")
        #else
        let resourceValues = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        try check(resourceValues.isExcludedFromBackup == true)
        #endif

        // The protected replacement key is committed before retiring legacy local encryption.
        let v1Directory = root.appendingPathComponent("key-acl-migration")
        _ = try keys.key(id: "local-journal-v1", synchronizable: false, create: true)
        var v1 = JournalVaultState(archive: archive); try v1.reconcile()
        try JournalProtectedFiles.write(cipher.seal(JSONEncoder().encode(v1), keyID: "local-journal-v1", cloud: false, context: "humantrail.local.v1"),
                                        to: v1Directory.appendingPathComponent("journal.vault"))
        let v2 = try JournalVault(directory: v1Directory, cipher: cipher).load()
        try check(v2.archive.entries[0].bodyText == note.bodyText && !v2.diskEntries.isEmpty)
        try check(keys.values["false:local-journal-v1"] == nil)

        // The body working set is bounded, while unloaded notes stay complete and searchable offline.
        let largeDirectory = root.appendingPathComponent("bounded-resident-storage")
        let largeVault = JournalVault(directory: largeDirectory, cipher: cipher)
        var image = note.images[0].data; image.append(Data(repeating: 0, count: 6 * 1024 * 1024 - image.count))
        var large = JournalVaultState()
        for index in 0..<9 {
            var entry = Entry(); entry.title = "Fixture \(index)"; entry.bodyText = String(repeating: "intro ", count: 100) + "find-hidden-offline-body"
            entry.images = [JournalImage(data: image)]; large.archive.entries.append(entry)
        }
        try large.reconcile(); large = try largeVault.save(large)
        let bounded = try largeVault.evictMemory(large, keeping: nil)
        try check(!bounded.unloadedEntries.isEmpty && bounded.diskEntries.count == 9)
        let unloaded = bounded.unloadedEntries.first!
        try check(try largeVault.entry(unloaded, state: bounded).images[0].data == image)
        let reloaded = try largeVault.load()
        try check(!reloaded.unloadedEntries.isEmpty && reloaded.diskEntries.count == 9)
        let boundedJournal = Journal(directory: largeDirectory, keys: keys)
        let found = await boundedJournal.localSearch("find-hidden-offline-body")
        try check(found.count == 9)
        // Archiving an unloaded note must hydrate its body and preserve archive metadata in the index.
        let archiveID = boundedJournal.entries.first { !boundedJournal.isContentLoaded($0.id) }!.id
        boundedJournal.setArchived(archiveID, archived: true)
        try check(boundedJournal.issue == nil && boundedJournal.entries.first { $0.id == archiveID }!.isArchived)
        let archivedState = try largeVault.load()
        let archivedBody = try largeVault.entry(archiveID, state: archivedState)
        try check(archivedBody.isArchived && archivedBody.images[0].data == image)
        try check(archivedState.archive.entries.first { $0.id == archiveID }!.isArchived,
                  "Archive status must survive an unloaded summary and reopening")
        boundedJournal.setArchived(archiveID, archived: false)
        let restoredState = try largeVault.load()
        let restoredBody = try largeVault.entry(archiveID, state: restoredState)
        try check(!restoredBody.isArchived && restoredBody.images[0].data == image && restoredBody.bodyText.contains("find-hidden-offline-body"))
        await boundedJournal.openEntry(unloaded)
        try check(boundedJournal.isContentLoaded(unloaded) && boundedJournal.entries.first { $0.id == unloaded }!.images.count == 1)

        let absentKeys = TestJournalKeys()
        try expectFailure { _ = try JournalVault(directory: directory, cipher: JournalCipher(keys: absentKeys)).load() }
        try check(absentKeys.values.isEmpty, "Loading must not invent a key for existing ciphertext")
        try check(try Data(contentsOf: encryptedURL) == encrypted)
        var tampered = try JSONDecoder().decode(JournalCipher.Envelope.self, from: encrypted)
        var corrupt = tampered.ciphertext
        corrupt[corrupt.count - 1] ^= 1
        tampered = JournalCipher.Envelope(keyID: tampered.keyID, ciphertext: corrupt)
        try expectFailure { _ = try cipher.open(JSONEncoder().encode(tampered), cloud: false, context: "humantrail.local.v1") }
        try expectFailure { _ = try cipher.open(encrypted, cloud: false, context: "different-record") }

        // Migration failure keeps plaintext intact and does not create a partial encrypted archive.
        let failedDir = root.appendingPathComponent("failed-migration")
        try FileManager.default.createDirectory(at: failedDir, withIntermediateDirectories: true)
        let badLegacy = failedDir.appendingPathComponent("journal.json")
        let badData = Data("{ corrupt original".utf8)
        try badData.write(to: badLegacy)
        try expectFailure { _ = try JournalVault(directory: failedDir, cipher: cipher).load() }
        try check(try Data(contentsOf: badLegacy) == badData)
        try check(!FileManager.default.fileExists(atPath: failedDir.appendingPathComponent("journal.vault").path))

        // Concurrent changes to a single note preserve both complete copies, including attachments.
        let oldDate = Date().addingTimeInterval(-45 * 24 * 60 * 60)
        var state = restored
        let name = "entry.\(note.id.uuidString)"
        let initial = state.payload(name: name)!
        state.acknowledge(initial)
        state.archive.entries[0].bodyText = "LOCAL OFFLINE EDIT"
        try state.reconcile()
        let remote = JournalSyncPayload(modifiedAt: oldDate, entry: note)
        try check(try state.merge(remote))
        try check(state.archive.entries.count == 2)
        let copy = state.archive.entries.first { $0.id != note.id }!
        try check(copy.bodyText == "LOCAL OFFLINE EDIT" && copy.images.count == 1 && copy.ink == note.ink)
        _ = try state.merge(remote)
        try check(state.archive.entries.count == 2, "Replaying a remote revision must not duplicate a conflict copy")

        // An edit made while a save is in flight remains pending against the acknowledged revision.
        var inFlight = restored
        let sent = inFlight.payload(name: name)!
        inFlight.archive.entries[0].bodyText = "NEWER EDIT"
        try inFlight.reconcile()
        inFlight.acknowledge(sent)
        try check(inFlight.stamps[name]!.pending && inFlight.stamps[name]!.baseRevision == sent.revision)

        // Older releases kept only an index for older notes. Migration must never
        // mistake that summary for a full note or upload it over the original.
        var cache = JournalVaultState(archive: archive)
        try cache.reconcile(now: oldDate)
        cache.syncEnabled = true
        cache.acknowledge(cache.payload(name: name)!)
        var summary = Entry(); summary.id = note.id; summary.title = note.title; summary.groupID = note.groupID
        cache.archive.entries = [summary]
        cache.cloudOnly.insert(note.id)
        try check(cache.archive.entries[0].bodyText.isEmpty && cache.archive.entries[0].images.isEmpty && cache.archive.entries[0].ink.isEmpty)
        try check(cache.archive.entries[0].title == note.title, "An encrypted index remains for discovery")
        let digestBefore = cache.stamps[name]!.digest
        try cache.reconcile()
        try check(cache.stamps[name]!.digest == digestBefore && !cache.stamps[name]!.pending,
                     "Index stubs must never overwrite full cloud notes")

        // Connection metadata syncs independently of note bodies, including removal markers.
        var other = Entry(); other.title = "Second note"
        let thread = JournalThread(sourceID: note.id, targetID: other.id, explanation: "Shared field observation", status: .manual)
        var graph = JournalVaultState(archive: JournalArchive(entries: [note, other], groups: [], threads: [thread]))
        try graph.reconcile(now: oldDate)
        let graphPayload = graph.payload(name: "links")!
        try graphPayload.validate(name: "links")
        var target = JournalVaultState()
        _ = try target.merge(graphPayload)
        try check(target.archive.threads.isEmpty && target.linkRevisions.count == 1,
                  "Links must survive before their endpoint notes arrive")
        _ = try target.merge(JournalSyncPayload(entry: note))
        _ = try target.merge(JournalSyncPayload(entry: other))
        try check(target.archive.threads.count == 1 && target.archive.threads[0].explanation == thread.explanation)
        graph.archive.threads = []
        try graph.reconcile()
        _ = try target.merge(graph.payload(name: "links")!)
        try check(target.archive.threads.isEmpty && target.linkRevisions[thread.id]?.thread == nil)
        _ = try target.merge(graphPayload)
        try check(target.archive.threads.isEmpty, "An older device must not resurrect a removed connection")

        // Deletion removes the full body and graph, survives restart, and wins over
        // a stale offline device without producing an attachment-filled conflict copy.
        let deletionCloud = TestJournalCloud(directory: root.appendingPathComponent("deletion-cloud"))
        let deletingDir = root.appendingPathComponent("deleting-device")
        let deleting = Journal(directory: deletingDir, keys: keys, cloud: deletionCloud)
        deleting.entries = [note, other]
        deleting.threads = [thread]
        deleting.save()
        await deleting.enableSync()
        let staleDir = root.appendingPathComponent("stale-device")
        let stale = Journal(directory: staleDir, keys: keys, cloud: deletionCloud)
        await stale.enableSync()
        try check(stale.entries.contains { $0.id == note.id })
        stale.entries[stale.entries.firstIndex { $0.id == note.id }!].bodyText = "STALE OFFLINE EDIT"
        stale.save()
        deleting.deleteEntry(note.id)
        deleting.permanentlyDeleteTrashedEntry(note.id)
        try check(!deleting.entries.contains { $0.id == note.id } && deleting.threads.isEmpty)
        let deletionVault = JournalVault(directory: deletingDir, cipher: cipher)
        let deletedState = try deletionVault.load()
        try check(deletedState.deletedEntries.contains(note.id) && deletedState.payload(name: name)?.entry == nil)
        try check(deletedState.payload(name: name)?.deletedEntryID == note.id)
        try deletedState.payload(name: name)!.validate(name: name)
        try check(!String(decoding: JSONEncoder().encode(deletedState), as: UTF8.self).contains("PRIVATE"),
                  "Deletion markers must not retain text, images or ink")
        await deleting.sync()
        await stale.sync()
        try check(!stale.entries.contains { $0.id == note.id } && stale.threads.isEmpty)
        try check(!stale.entries.contains { $0.bodyText == "STALE OFFLINE EDIT" }, "A deleted note must not return as a conflict copy")
        let cloudMarker = try JSONDecoder().decode(JournalSyncPayload.self,
            from: cipher.open(deletionCloud.blobs[name]!, cloud: true, context: name))
        try check(cloudMarker.deletedEntryID == note.id && cloudMarker.entry == nil)
        var replay = try deletionVault.load()
        _ = try replay.merge(initial)
        try check(!replay.archive.entries.contains { $0.id == note.id } && replay.stamps[name]!.pending)
        let reloadedDeletion = Journal(directory: deletingDir, keys: keys, cloud: deletionCloud)
        try check(!reloadedDeletion.entries.contains { $0.id == note.id })
        // Cloud-only deletion requires no download, and deleting the last note stays empty.
        var cloudOnlyDeletion = cache
        cloudOnlyDeletion.deletedEntries.insert(note.id)
        try cloudOnlyDeletion.reconcile()
        try check(cloudOnlyDeletion.cloudOnly.isEmpty && cloudOnlyDeletion.archive.entries.isEmpty)
        for entry in deleting.entries { deleting.deleteEntry(entry.id) }
        try check(Journal(directory: deletingDir, keys: keys).entries.isEmpty)
        deleting.pauseSync(); stale.pauseSync()

        // A full zone reload can omit a note deleted outside the app. Keep the
        // entire local copy and pause until the owner chooses to restore iCloud.
        let missingCloud = TestJournalCloud(directory: root.appendingPathComponent("missing-cloud"))
        let missingDir = root.appendingPathComponent("missing-server-copy")
        let missingVault = JournalVault(directory: missingDir, cipher: cipher)
        _ = try missingVault.load()
        var missingSeed = JournalVaultState(archive: archive)
        missingSeed.syncEnabled = true
        missingSeed.account = missingCloud.identity
        missingSeed.cloudKeyID = UUID().uuidString
        _ = try keys.key(id: missingSeed.cloudKeyID!, synchronizable: true, create: true)
        try missingSeed.reconcile(now: oldDate)
        missingSeed.acknowledge(missingSeed.payload(name: name)!)
        for group in archive.groups {
            missingSeed.acknowledge(missingSeed.payload(name: "group.\(group.id.uuidString)")!)
        }
        try missingVault.save(missingSeed)
        let missingJournal = Journal(directory: missingDir, keys: keys, cloud: missingCloud)
        await missingJournal.sync()
        try check(!missingJournal.isCloudOnly(note.id) && missingJournal.entries[0].bodyText == note.bodyText)
        try check(missingJournal.cloudRecoveryNeeded && !missingJournal.syncEnabled && missingCloud.blobs.isEmpty)
        let recoveryRestart = Journal(directory: missingDir, keys: keys, cloud: missingCloud)
        try check(recoveryRestart.cloudRecoveryNeeded && !recoveryRestart.syncEnabled)
        await recoveryRestart.enableSync()
        try check(!recoveryRestart.syncEnabled && missingCloud.blobs.isEmpty, "Enable Sync must not bypass recovery confirmation")
        missingCloud.failPrepare = true
        await missingJournal.restoreCloudFromDevice()
        try check(missingJournal.cloudRecoveryNeeded && !missingJournal.syncEnabled && missingCloud.blobs.isEmpty)
        try check(missingJournal.entries[0].bodyText == note.bodyText)
        missingCloud.failPrepare = false
        await missingJournal.restoreCloudFromDevice()
        try check(missingJournal.syncEnabled && !missingJournal.cloudRecoveryNeeded && missingCloud.blobs[name] != nil)
        let recovered = try JSONDecoder().decode(JournalSyncPayload.self,
            from: cipher.open(missingCloud.blobs[name]!, cloud: true, context: name))
        try check(recovered.entry?.bodyText == note.bodyText && recovered.entry?.images.count == note.images.count && recovered.entry?.ink == note.ink)
        missingJournal.pauseSync()

        // Verified notes older than 30 days become cloud-only; opening restores their full body.
        let cloud = TestJournalCloud(directory: root.appendingPathComponent("fake-cloud"))
        let controllerDir = root.appendingPathComponent("controller")
        let controllerVault = JournalVault(directory: controllerDir, cipher: cipher)
        _ = try controllerVault.load()
        var seed = JournalVaultState(archive: archive)
        seed.account = cloud.identity
        seed.cloudKeyID = UUID().uuidString
        _ = try keys.key(id: seed.cloudKeyID!, synchronizable: true, create: true)
        seed.syncEnabled = true
        try seed.reconcile(now: oldDate)
        try controllerVault.save(seed)
        let journal = Journal(directory: controllerDir, keys: keys, cloud: cloud)
        await journal.sync()
        try check(journal.isCloudOnly(note.id) && journal.entries[0].images.isEmpty && journal.entries[0].ink.isEmpty, journal.syncMessage)
        try check(cloud.blobs[name] != nil)
        try check(!String(decoding: cloud.blobs[name]!, as: UTF8.self).contains("PRIVATE"))
        var legacyCache = try controllerVault.load()
        legacyCache.archive.entries = [summary]
        legacyCache.cloudOnly.insert(note.id)
        try controllerVault.save(legacyCache)
        let migrating = Journal(directory: controllerDir, keys: keys, cloud: cloud)
        await migrating.sync()
        try check(migrating.isCloudOnly(note.id))
        await migrating.openEntry(note.id)
        try check(!migrating.isCloudOnly(note.id) && migrating.entries[0].bodyText == note.bodyText)
        try check(migrating.entries[0].images.count == note.images.count && migrating.entries[0].ink == note.ink)
        migrating.pauseSync()
        await journal.openEntry(note.id)
        try check(!journal.isCloudOnly(note.id) && journal.entries[0].bodyText == note.bodyText)
        journal.entries[0].bodyText = "UNSENT LOCAL EDIT"
        journal.save()
        cloud.failChanges = true
        cloud.beforeChanges = { journal.entries[0].bodyText = "EDIT WHILE NETWORK FAILS"; journal.scheduleSave() }
        await journal.sync()
        try check(journal.entries[0].bodyText == "EDIT WHILE NETWORK FAILS" && !journal.isCloudOnly(note.id))
        try check((try controllerVault.load()).archive.entries[0].bodyText == "EDIT WHILE NETWORK FAILS")
        cloud.failChanges = false
        cloud.beforeSave = { journal.entries[0].bodyText = "EDIT DURING UPLOAD"; journal.scheduleSave() }
        await journal.sync()
        let afterUpload = try controllerVault.load()
        try check(afterUpload.stamps[name]!.pending && journal.entries[0].bodyText == "EDIT DURING UPLOAD")
        await journal.sync()
        try check(!(try controllerVault.load()).stamps[name]!.pending)

        // Raw record deletions preserve notes, groups and graph on disk. Explicit
        // restoration recreates the encrypted records without replacing newer edits.
        journal.entries.append(other)
        journal.threads = [thread]
        journal.save()
        await journal.sync()
        let beforeCloudDeletion = try controllerVault.load()
        cloud.blobs.removeAll()
        cloud.deletedRecords = beforeCloudDeletion.stamps.keys.map {
            CKRecord.ID(recordName: $0, zoneID: JournalCloudKit.zoneID)
        }
        await journal.sync()
        try check(journal.cloudRecoveryNeeded && !journal.syncEnabled && cloud.blobs.isEmpty)
        try check(journal.entries.contains { $0.bodyText == "EDIT DURING UPLOAD" } && journal.threads.count == 1)
        let preservedDeletion = try controllerVault.load()
        try check(preservedDeletion.archive.entries.count == 2 && preservedDeletion.archive.threads.count == 1)
        cloud.deletedRecords = []
        await journal.restoreCloudFromDevice()
        try check(journal.syncEnabled && !journal.cloudRecoveryNeeded && journal.threads.count == 1)
        try check(beforeCloudDeletion.stamps.keys.allSatisfy { cloud.blobs[$0] != nil })

        // Settings can delete the whole zone. Both CloudKit error variants pause
        // durably and require explicit recreation before uploading local copies.
        for code in [CKError.Code.userDeletedZone, .zoneNotFound] {
            cloud.blobs.removeAll()
            cloud.zoneError = code
            let prepareBefore = cloud.prepareCount
            await journal.sync()
            try check(journal.cloudRecoveryNeeded && !journal.syncEnabled && cloud.prepareCount == prepareBefore)
            try check(journal.entries.count == 2 && journal.threads.count == 1)
            await journal.restoreCloudFromDevice()
            try check(journal.syncEnabled && !journal.cloudRecoveryNeeded && cloud.prepareCount == prepareBefore + 1)
            try check(cloud.blobs[name] != nil && cloud.blobs["links"] != nil)
        }

        // An expired change token can hide older record deletions from the feed.
        cloud.blobs.removeValue(forKey: name)
        cloud.expiredToken = true
        await journal.sync()
        try check(journal.cloudRecoveryNeeded && !journal.syncEnabled && journal.entries.count == 2)
        await journal.restoreCloudFromDevice()
        try check(journal.syncEnabled && cloud.blobs[name] != nil)

        // Account switching must not upload cached private content to the new account.
        journal.entries[0].bodyText = "DO NOT UPLOAD TO OTHER ACCOUNT"
        journal.save()
        let beforeSwitch = cloud.blobs
        cloud.identity = "other-account"
        await journal.sync()
        try check(cloud.blobs == beforeSwitch)
        try check(journal.entries[0].bodyText == "DO NOT UPLOAD TO OTHER ACCOUNT")
        journal.pauseSync()
        await journal.enableSync()
        try check(!journal.syncEnabled && cloud.blobs == beforeSwitch)
        await journal.restoreCloudFromDevice()
        try check(!journal.syncEnabled && cloud.blobs == beforeSwitch, "Recovery must not upload to a different Apple Account")

        // A readable edit that arrives before restoration keeps both full versions.
        let mergeCloud = TestJournalCloud(directory: root.appendingPathComponent("recovery-merge-cloud"))
        let mergeDir = root.appendingPathComponent("recovery-merge-device")
        let merging = Journal(directory: mergeDir, keys: keys, cloud: mergeCloud)
        merging.entries = [note]
        merging.save()
        await merging.enableSync()
        mergeCloud.blobs.removeAll()
        mergeCloud.zoneError = .userDeletedZone
        await merging.sync()
        var newer = note; newer.bodyText = "REMOTE EDIT DURING RECOVERY"
        let mergeVault = JournalVault(directory: mergeDir, cipher: cipher)
        let mergeKeyID = try mergeVault.load().cloudKeyID!
        mergeCloud.blobs[name] = try cipher.seal(JSONEncoder().encode(JournalSyncPayload(entry: newer)),
                                                keyID: mergeKeyID, cloud: true, context: name)
        await merging.restoreCloudFromDevice()
        try check(merging.entries.contains { $0.bodyText == newer.bodyText } && merging.entries.contains { $0.bodyText == note.bodyText })
        try check(merging.entries.allSatisfy { $0.images.count == note.images.count && $0.ink == note.ink })
        merging.pauseSync()

        // A legacy index whose cloud body is already gone stays an index. Recovery
        // must never upload an empty note or claim the missing content is protected.
        let indexCloud = TestJournalCloud(directory: root.appendingPathComponent("missing-index-cloud"))
        let indexDir = root.appendingPathComponent("missing-index-device")
        let indexVault = JournalVault(directory: indexDir, cipher: cipher)
        _ = try indexVault.load()
        var indexSeed = cache
        indexSeed.account = indexCloud.identity
        indexSeed.cloudKeyID = mergeKeyID
        indexSeed.cloudRecoveryNeeded = true
        indexSeed.syncEnabled = false
        try indexVault.save(indexSeed)
        let indexJournal = Journal(directory: indexDir, keys: keys, cloud: indexCloud)
        await indexJournal.restoreCloudFromDevice()
        try check(indexJournal.isCloudOnly(note.id) && indexCloud.blobs[name] == nil)
        try check(indexJournal.entries[0].title == note.title && indexJournal.syncMessage.contains("30 days"))
        indexJournal.pauseSync()

        // Missing sync keys do not advance the download cursor or replace local data.
        cloud.identity = "test-account"
        let waitingKeys = TestJournalKeys()
        let waitingDir = root.appendingPathComponent("waiting-for-key")
        let waiting = Journal(directory: waitingDir, keys: waitingKeys, cloud: cloud)
        await waiting.enableSync()
        let waitingState = try JournalVault(directory: waitingDir, cipher: JournalCipher(keys: waitingKeys)).load()
        try check(waitingState.changeToken == nil && waiting.entries.count == 1)
        try check(waitingState.cloudPolicyEpoch == 0, "A device missing the policy key must not upload with a separate key")
        waiting.pauseSync()

        // A locked Keychain keeps existing encrypted bytes unchanged and disables editing.
        keys.unavailable = true
        let lockedBytes = try Data(contentsOf: encryptedURL)
        let locked = Journal(directory: directory, keys: keys, cloud: cloud)
        try check(locked.entries.isEmpty && locked.issue != nil)
        locked.save()
        try check(try Data(contentsOf: encryptedURL) == lockedBytes)
        print("Storage checks passed: authenticated encryption, safe migration, file-backed memory bounds, offline search and 30-day retention, direct iCloud deletion/zone recovery, expired-token recovery, upload/download, in-flight edits, account isolation and missing/locked keys.")
    }

    static func check(_ condition: @autoclosure () throws -> Bool, _ message: String = "Storage check failed",
                      file: StaticString = #file, line: UInt = #line) throws {
        let result = try condition()
        precondition(result, message, file: file, line: line)
    }

    static func expectFailure(_ action: () throws -> Void) throws {
        var failed = false
        do { try action() } catch { failed = true }
        try check(failed, "Expected operation to fail safely")
    }
}
