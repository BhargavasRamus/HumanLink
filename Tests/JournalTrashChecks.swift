import Foundation
import AppKit
import SwiftUI
import CryptoKit
import CloudKit

// Compile separately from JournalExportChecks, with -D EXPORT_CHECK and all app sources.
final class TrashKeys: JournalKeyStore {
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

@main struct JournalTrashChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        setbuf(stdout, nil)
        print("Checking Trash: local recovery…")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HumanTrail-trash-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = TrashKeys()
        let cipher = JournalCipher(keys: keys)
        var note = Entry()
        note.title = "Recover this field note"
        note.question = "Does every page survive?"
        note.bodyText = "PRIVATE TEXT TO RESTORE"
        note.bodyParagraphStyles = [.quote]
        note.archivedAt = Date().addingTimeInterval(-60)
        note.ink = Data("PRIVATE INK TO RESTORE".utf8)
        note.desktopInk = [InkStroke(points: [InkPoint(x: 60, y: 74), InkPoint(x: 200, y: 74)])]
        let image = JournalImage(data: Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1kAAAAASUVORK5CYII=")!)
        note.images = [image]
        let secondID = note.addPage()!
        var second = note.page(id: secondID)!
        second.bodyText = "Second-page observations"
        second.images = [image]
        note.updatePage(second)
        var peer = Entry(); peer.title = "A connected note"
        let link = JournalThread(sourceID: note.id, targetID: peer.id, explanation: "These observations belong together.", status: .aiApproved)
        let name = "entry.\(note.id.uuidString)"

        let directory = root.appendingPathComponent("local")
        let journal = Journal(directory: directory, keys: keys)
        journal.entries = [note, peer]; journal.threads = [link]; journal.save()
        // Include the edit still waiting for the debounce in the recoverable copy.
        journal.entries[0].question = "The latest unsaved question"
        journal.scheduleSave()
        journal.deleteEntry(note.id)
        precondition(journal.entries.map(\.id) == [peer.id] && journal.trash.count == 1 && journal.threads.isEmpty)
        let vault = JournalVault(directory: directory, cipher: cipher)
        var disk = try vault.load()
        precondition(disk.trashedEntries[note.id] != nil && disk.unloadedEntries.contains(note.id))
        let savedBody = try vault.entry(note.id, state: disk)
        precondition(savedBody.question == "The latest unsaved question")
        let bytes = try Data(contentsOf: directory.appendingPathComponent("journal.vault"))
        precondition(!String(decoding: bytes, as: UTF8.self).contains(note.title), "Trash metadata must remain encrypted")
        let reopened = Journal(directory: directory, keys: keys)
        precondition(reopened.trash.count == 1)
        let restoredID = reopened.restoreTrashedEntry(note.id)!
        await reopened.openEntry(restoredID)
        let restored = reopened.entries.first { $0.id == restoredID }!
        precondition(restored.id != note.id && restored.pageIDs.count == 2 && restored.allImages.count == 2)
        precondition(restored.bodyText == note.bodyText && restored.ink == note.ink && restored.bodyParagraphStyles == note.bodyParagraphStyles)
        precondition(restored.archivedAt == note.archivedAt, "Trash restoration must preserve the note's archive status")
        precondition(restored.continuationPages[0].bodyText == second.bodyText && restored.question == "The latest unsaved question")
        precondition(reopened.trash.isEmpty && reopened.threads.count == 1 && reopened.threads[0].connects(restoredID, peer.id))
        disk = try vault.load()
        precondition(disk.payload(name: name)?.deletedEntryID == note.id, "Restoration must consume the old Trash record with a permanent marker")

        print("Checking Trash: failure rollback…")
        // Failures are atomic: keep a visible note on a failed move, and retain
        // recoverable content if restoration or permanent deletion cannot save.
        let failing = Journal(directory: root.appendingPathComponent("failures"), keys: keys)
        failing.entries = [note]; failing.save()
        keys.unavailable = true
        failing.deleteEntry(note.id)
        precondition(failing.entries.count == 1 && failing.trash.isEmpty && failing.issue != nil)
        keys.unavailable = false
        failing.deleteEntry(note.id)
        precondition(failing.trash.count == 1)
        keys.unavailable = true
        precondition(failing.restoreTrashedEntry(note.id) == nil && failing.trash.count == 1)
        failing.permanentlyDeleteTrashedEntry(note.id)
        precondition(failing.trash.count == 1)
        keys.unavailable = false
        failing.permanentlyDeleteTrashedEntry(note.id)
        precondition(failing.trash.isEmpty)
        let removed = try JournalVault(directory: root.appendingPathComponent("failures"), cipher: cipher).load()
        precondition(removed.diskEntries[note.id] == nil && removed.payload(name: name)?.deletedEntryID == note.id)

        print("Checking Trash: retention and live expiry…")
        // Retention is measured from deletion, survives restart, and replays never
        // extend it. Test the exact boundary without waiting thirty real days.
        let now = Date()
        var state = JournalVaultState(archive: JournalArchive(entries: [note], groups: []))
        try state.reconcile(now: now)
        try state.moveToTrash(note.id, now: now)
        let originalTrash = state.payload(name: name)!
        try originalTrash.validate(name: name)
        try state.reconcile(now: now.addingTimeInterval(JournalTrashedEntry.retention - 0.001))
        precondition(state.trashedEntries[note.id] != nil)
        try state.reconcile(now: now.addingTimeInterval(JournalTrashedEntry.retention))
        precondition(state.trashedEntries.isEmpty && state.payload(name: name)?.deletedEntryID == note.id)
        try state.merge(originalTrash)
        precondition(state.trashedEntries.isEmpty, "A stale Trash record must not resurrect an expired note")
        let expiryDirectory = root.appendingPathComponent("expiry")
        let expiryVault = JournalVault(directory: expiryDirectory, cipher: cipher)
        _ = try expiryVault.load()
        var expiring = JournalVaultState(archive: JournalArchive(entries: [note], groups: []))
        try expiring.reconcile()
        try expiring.moveToTrash(note.id, now: Date().addingTimeInterval(-JournalTrashedEntry.retention + 0.4))
        try expiryVault.save(expiring)
        let timed = Journal(directory: expiryDirectory, keys: keys)
        try await Task.sleep(for: .milliseconds(900))
        let expiredDisk = try expiryVault.load()
        precondition(timed.trash.isEmpty && expiredDisk.diskEntries[note.id] == nil, "An open app must expire Trash without requiring a restart")
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(JournalVaultState())) as! [String: Any]
        legacy.removeValue(forKey: "trashedEntries")
        let migrated = try JSONDecoder().decode(JournalVaultState.self, from: JSONSerialization.data(withJSONObject: legacy))
        precondition(migrated.trashedEntries.isEmpty)

        print("Checking Trash: connections…")
        // Hide and restore both endpoints in either order without losing their
        // connection, while keeping permanently deleted endpoints gone.
        var graph = JournalVaultState(archive: JournalArchive(entries: [note, peer], groups: [], threads: [link]))
        try graph.reconcile(); try graph.moveToTrash(note.id); try graph.moveToTrash(peer.id)
        let a = try graph.restoreFromTrash(note.id)!
        let b = try graph.restoreFromTrash(peer.id)!
        precondition(graph.archive.threads.count == 1 && graph.archive.threads[0].connects(a, b))
        try checkMergeEdges(note: note, peer: peer, link: link)

        let snapshot = Journal(directory: root.appendingPathComponent("empty-confirmation"), keys: keys)
        snapshot.entries = [note, peer]; snapshot.save()
        snapshot.deleteEntry(note.id)
        let confirmedIDs = Set(snapshot.trash.map(\.id))
        snapshot.deleteEntry(peer.id)
        snapshot.emptyTrash(ids: confirmedIDs)
        precondition(snapshot.trash.map(\.id) == [peer.id], "Empty Trash must keep notes added after its confirmation was opened")

        print("Checking Trash: two-device synchronization…")
        // Full encrypted Trash content syncs to a second device. Restore there,
        // then replay the original Trash record and an old active note.
        let cloud = TrashCloud(directory: root.appendingPathComponent("cloud"))
        let first = Journal(directory: root.appendingPathComponent("device-a"), keys: keys, cloud: cloud)
        first.entries = [note, peer]; first.threads = [link]; first.save()
        print("Checking Trash: sync initial device…")
        await first.enableSync()
        print("Checking Trash: cloud-only download and failure…")
        let indexDirectory = root.appendingPathComponent("cloud-only")
        let indexVault = JournalVault(directory: indexDirectory, cipher: cipher)
        _ = try indexVault.load()
        var indexState = try JournalVault(directory: root.appendingPathComponent("device-a"), cipher: cipher).load()
        indexState.archive.entries = [note.storageSummary]
        indexState.cloudOnly = [note.id]; indexState.diskEntries = [:]; indexState.unloadedEntries = []
        try indexVault.save(indexState)
        let indexed = Journal(directory: indexDirectory, keys: keys, cloud: cloud)
        cloud.failFetch = true
        await indexed.moveEntryToTrash(note.id)
        precondition(indexed.isCloudOnly(note.id) && indexed.entries.count == 1 && indexed.trash.isEmpty && indexed.issue != nil)
        cloud.failFetch = false
        await indexed.moveEntryToTrash(note.id)
        precondition(indexed.entries.isEmpty && indexed.trash.count == 1 && indexed.issue == nil)
        let downloadedState = try indexVault.load()
        let downloadedBody = try indexVault.entry(note.id, state: downloadedState)
        precondition(downloadedBody.bodyText == note.bodyText && downloadedBody.allImages.count == 2)
        indexed.pauseSync()
        let secondDevice = Journal(directory: root.appendingPathComponent("device-b"), keys: keys, cloud: cloud)
        print("Checking Trash: sync second device…")
        await secondDevice.enableSync()
        secondDevice.entries.firstIndex { $0.id == note.id }.map { secondDevice.entries[$0].question = "Offline work stays recoverable" }
        secondDevice.save()
        first.deleteEntry(note.id)
        await first.sync()
        let synced = try JSONDecoder().decode(JournalSyncPayload.self, from: cipher.open(cloud.blobs[name]!, cloud: true, context: name))
        precondition(synced.trashedEntry?.entry.allImages.count == 2 && synced.entry == nil)
        print("Checking Trash: receive Trash…")
        await secondDevice.sync()
        precondition(!secondDevice.entries.contains { $0.id == note.id } && secondDevice.trash.contains { $0.id == note.id })
        precondition(secondDevice.trash.count == 2, "Concurrent offline content must be preserved as a separate recoverable Trash copy")
        print("Checking Trash: restore on second device…")
        let recoveredID = secondDevice.restoreTrashedEntry(note.id)!
        await secondDevice.sync(); await first.sync()
        precondition(first.entries.contains { $0.id == recoveredID } && !first.trash.contains { $0.id == note.id })
        let firstVault = JournalVault(directory: root.appendingPathComponent("device-a"), cipher: cipher)
        var replay = try firstVault.load()
        try replay.merge(synced)
        try replay.merge(JournalSyncPayload(entry: note))
        precondition(replay.trashedEntries[note.id] == nil && !replay.archive.entries.contains { $0.id == note.id })
        print("Checking Trash: empty synced Trash…")
        first.emptyTrash(); await first.sync(); await secondDevice.sync()
        precondition(first.trash.isEmpty && secondDevice.trash.isEmpty)
        first.pauseSync(); secondDevice.pauseSync()
        print("Passed: 30-day Trash retention, encrypted bodies, complete restoration, failure rollback, live expiry, legacy migration, connection recovery, synced Trash, offline conflict preservation and stale replay protection.")
    }

    static func checkMergeEdges(note: Entry, peer: Entry, link: JournalThread) throws {
        let name = "entry.\(note.id.uuidString)"
        var base = JournalVaultState(archive: JournalArchive(entries: [note, peer], groups: [], threads: [link]))
        try base.reconcile()
        for name in Array(base.stamps.keys) { if let payload = base.payload(name: name) { base.acknowledge(payload) } }
        var deletedOffline = base
        try deletedOffline.moveToTrash(note.id)
        let deletion = deletedOffline.payload(name: name)!
        var editedOnline = base
        editedOnline.archive.entries[0].bodyText = "A newer edit already acknowledged by iCloud"
        try editedOnline.reconcile()
        let edit = editedOnline.payload(name: name)!
        editedOnline.acknowledge(edit)
        try deletedOffline.merge(edit)
        precondition(deletedOffline.trashedEntries.values.contains { $0.entry.bodyText == edit.entry!.bodyText },
                     "Deleting an offline copy must retain a newer fully synced edit in Trash")
        try editedOnline.merge(deletion)
        precondition(editedOnline.archive.entries.allSatisfy { $0.id != note.id } &&
                     editedOnline.trashedEntries.values.contains { $0.entry.bodyText == edit.entry!.bodyText },
                     "A clock-skewed deletion still hides the note while preserving its acknowledged content")

        var replay = base
        try replay.moveToTrash(note.id)
        let olderTrash = replay.payload(name: name)!
        replay.acknowledge(olderTrash)
        replay.trashedEntries[note.id]!.entry.bodyText = "The latest recoverable contents"
        try replay.reconcile()
        replay.acknowledge(replay.payload(name: name)!)
        try replay.merge(olderTrash)
        precondition(replay.trashedEntries[note.id]?.entry.bodyText == "The latest recoverable contents" && replay.trashedEntries.count == 1,
                     "Known older Trash revisions must not overwrite the trusted body or create replay copies")

        var early = base
        let earlyDate = Date().addingTimeInterval(-5 * 24 * 3600)
        try early.moveToTrash(note.id, now: earlyDate)
        var late = base
        late.archive.entries[0].bodyText = "Different offline contents"
        try late.reconcile()
        try late.moveToTrash(note.id, now: earlyDate.addingTimeInterval(24 * 3600))
        let earlyPayload = early.payload(name: name)!
        let latePayload = late.payload(name: name)!
        try early.merge(latePayload)
        precondition(early.trashedEntries.count == 2 && early.trashedEntries.values.allSatisfy { $0.deletedAt == earlyDate },
                     "Conflicting Trash bodies must share the earliest deletion deadline")
        late.acknowledge(latePayload)
        try late.merge(earlyPayload)
        precondition(late.trashedEntries.count == 2 && late.trashedEntries.values.allSatisfy { $0.deletedAt == earlyDate },
                     "An acknowledged newer Trash body must adopt an older incoming deletion deadline")

        var bothDeleted = base
        try bothDeleted.moveToTrash(note.id); try bothDeleted.moveToTrash(peer.id)
        for name in Array(bothDeleted.stamps.keys) { if let payload = bothDeleted.payload(name: name) { bothDeleted.acknowledge(payload) } }
        var deviceA = bothDeleted, deviceB = bothDeleted
        let restoredA = try deviceA.restoreFromTrash(note.id)!
        let restoredB = try deviceB.restoreFromTrash(peer.id)!
        func payloads(_ state: JournalVaultState) -> [JournalSyncPayload] {
            state.stamps.keys.sorted().compactMap { state.payload(name: $0) }.sorted { $0.links != nil && $1.links == nil }
        }
        let fromA = payloads(deviceA), fromB = payloads(deviceB)
        for payload in fromB { try deviceA.merge(payload) }
        for payload in fromA { try deviceB.merge(payload) }
        for payload in payloads(deviceA) { try deviceB.merge(payload) }
        for payload in payloads(deviceB) { try deviceA.merge(payload) }
        for state in [deviceA, deviceB] {
            precondition(state.archive.threads.count == 1 && state.archive.threads[0].connects(restoredA, restoredB) &&
                         state.archive.threads[0].status == .aiApproved,
                         "Independent offline restores of connected notes must retain their connection and approval")
        }
    }
}

@MainActor final class TrashCloud: JournalCloudTransport {
    var identity = "test-account"
    var blobs: [String: Data] = [:]
    var failChanges = false
    var failFetch = false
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
    func fetch(_ name: String) async throws -> CKRecord? {
        if failFetch { throw JournalStorageError.problem("Offline") }
        return try blobs[name].map { _ in try record(name) }
    }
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

