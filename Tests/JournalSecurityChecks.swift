import AppKit
import CloudKit
import CryptoKit

private final class SecurityKeys: JournalKeyStore {
    var values: [String: SymmetricKey] = [:]
    var locked = false
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        if locked { throw JournalStorageError.keyUnavailable("Fixture Keychain locked") }
        let name = "\(synchronizable):\(id)"
        if let key = values[name] { return key }
        guard create else { throw JournalStorageError.keyUnavailable("Fixture key missing") }
        let key = SymmetricKey(size: .bits256); values[name] = key; return key
    }
}
private final class SecurityCredentials: ConnectionCredentialStore {
    var data: Data?
    func read() throws -> Data? { data }
    func write(_ data: Data) throws { self.data = data }
}
@MainActor private final class HandoffConnection: JournalPrivateConnection {
    var signingIn = true
    var preserved = false
    func unlockForPrivacy() {}
    func lockForPrivacy(preservingSignIn: Bool) { preserved = preservingSignIn }
}
@MainActor private final class SecurityCloud: JournalCloudTransport {
    let directory: URL
    var blobs: [String: Data] = [:]
    var pendingChanges: (() async throws -> Void)?
    var failGatedSave = false
    init(_ directory: URL) { self.directory = directory }
    func account() async throws -> String { "security-fixture" }
    func prepare() async throws {}
    func record(_ name: String) throws -> CKRecord {
        let file = directory.appendingPathComponent(UUID().uuidString)
        try JournalProtectedFiles.write(blobs[name]!, to: file)
        let record = CKRecord(recordType: "EncryptedItem", recordID: CKRecord.ID(recordName: name, zoneID: JournalCloudKit.zoneID))
        record["payload"] = CKAsset(fileURL: file)
        return record
    }
    func changes(since: Data?) async throws -> JournalCloudPage {
        if let pendingChanges { self.pendingChanges = nil; try await pendingChanges() }
        return JournalCloudPage(records: try blobs.keys.sorted().map(record), token: Data([1]), moreComing: false)
    }
    func fetch(_ name: String) async throws -> CKRecord? { try blobs[name].map { _ in try record(name) } }
    func save(_ record: CKRecord, gatedBy policy: CKRecord) async throws -> CKRecord {
        if failGatedSave { throw JournalStorageError.problem("Fixture interrupted rotation") }
        _ = try await save(record)
        return try await save(policy)
    }
    func save(_ record: CKRecord) async throws -> CKRecord {
        blobs[record.recordID.recordName] = try Data(contentsOf: (record["payload"] as! CKAsset).fileURL!)
        return try self.record(record.recordID.recordName)
    }
}

@main struct JournalSecurityChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("humantrail-security-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = SecurityKeys()
        let cipher = JournalCipher(keys: keys)
        let credentials = SecurityCredentials()
        let connection = ChatGPTConnection(credentials: credentials, legacyURL: nil, deferOpening: true)
        let directory = root.appendingPathComponent("locked-journal")
        let journal = Journal(directory: directory, keys: keys, deferOpening: true)
        journal.retryOpening()
        precondition(!journal.isReady && !FileManager.default.fileExists(atPath: directory.path))
        let denied = JournalSecuritySession(authenticate: { throw CancellationError() })
        await denied.unlock(journal: journal, connection: connection)
        precondition(!denied.isUnlocked && !journal.isReady)
        let session = JournalSecuritySession(authenticate: {})
        await session.unlock(journal: journal, connection: connection)
        precondition(session.isUnlocked && journal.isReady)
        journal.entries[0].bodyText = "Private unsaved fixture"
        journal.scheduleSave()
        session.lock(journal: journal, connection: connection)
        precondition(!session.isUnlocked && !journal.isReady && journal.entries.isEmpty)
        await session.unlock(journal: journal, connection: connection)
        precondition(journal.entries[0].bodyText == "Private unsaved fixture")
        journal.entries[0].bodyText = "Preserve failed final save"
        journal.scheduleSave(); keys.locked = true
        session.lock(journal: journal, connection: connection)
        precondition(journal.entries.isEmpty && journal.hasPendingSave)
        keys.locked = false
        await session.unlock(journal: journal, connection: connection)
        precondition(journal.entries[0].bodyText == "Preserve failed final save")

        var authContinuation: CheckedContinuation<Void, Never>?
        let interrupted = JournalSecuritySession(authenticate: {
            await withCheckedContinuation { authContinuation = $0 }
        })
        session.lock(journal: journal, connection: connection)
        let unlock = Task { await interrupted.unlock(journal: journal, connection: connection) }
        while authContinuation == nil { await Task.yield() }
        interrupted.lock(journal: journal, connection: connection)
        authContinuation?.resume(); await unlock.value
        precondition(!interrupted.isUnlocked && !journal.isReady)
        let handoff = HandoffConnection()
        interrupted.lock(journal: journal, connection: handoff)
        precondition(handoff.preserved, "Hiding the journal during browser authorization must preserve the requested PKCE exchange")

        var note = Entry(); note.title = "Fixture"; note.bodyText = "Old content"
        let name = "entry.\(note.id.uuidString)"
        var state = JournalVaultState(archive: JournalArchive(entries: [note], groups: []))
        try state.reconcile(now: Date().addingTimeInterval(-3600))
        let old = state.payload(name: name)!
        state.acknowledge(old)
        state.archive.entries[0].bodyText = "Trusted latest content"
        try state.reconcile(); state.acknowledge(state.payload(name: name)!)
        _ = try state.merge(old)
        precondition(state.archive.entries[0].bodyText == "Trusted latest content" && state.stamps[name]!.pending)
        state.acknowledge(state.payload(name: name)!)
        var skewed = old; skewed.revision = UUID(); skewed.entry?.bodyText = "Unfamiliar clock-skewed content"
        _ = try state.merge(skewed)
        precondition(state.archive.entries[0].bodyText == "Trusted latest content")
        precondition(state.archive.entries.contains { $0.bodyText == "Unfamiliar clock-skewed content" })

        var other = Entry(); other.title = "Other fixture"
        let thread = JournalThread(sourceID: note.id, targetID: other.id, explanation: "Fixture connection", status: .aiRecommended)
        var graph = JournalVaultState(archive: JournalArchive(entries: [note, other], groups: [], threads: [thread]))
        try graph.reconcile()
        let future = JournalLinkRevision(id: thread.id, modifiedAt: Date().addingTimeInterval(3600), thread: thread)
        let incoming = JournalSyncPayload(links: [future])
        _ = try graph.merge(incoming)
        graph.archive.threads = []; try graph.reconcile()
        _ = try graph.merge(incoming)
        precondition(graph.archive.threads.isEmpty)
        let invalidDate = JournalSyncPayload(links: [JournalLinkRevision(id: thread.id,
            modifiedAt: Date().addingTimeInterval(365 * 86400), thread: thread)])
        try fails { try invalidDate.validate(name: "links") }
        var oversized = note; oversized.bodyText = String(repeating: "x", count: JournalSecurityLimits.maximumTextCharacters + 1)
        try fails { try JournalSecurityLimits.validate(oversized) }
        var combining = note; combining.title = "A" + String(repeating: "\u{0301}", count: 10_000)
        precondition(combining.title.count == 1)
        try fails { try JournalSecurityLimits.validate(combining) }
        var tooTall = note; tooTall.bodyText = String(repeating: "W", count: 100_000); tooTall.bodyParagraphStyles = [.title]
        try fails { try JournalSecurityLimits.validate(tooTall) }
        var geometry = JournalImage(data: Data()); geometry.y = 1e100; geometry.height = 1e100
        var unsafe = note; unsafe.images = [geometry]
        try fails { try JournalSyncPayload(entry: unsafe).validate(name: name) }
        precondition(JournalTypography.exclusionRects(for: [geometry]).count <= 2_001)

        let cloud = SecurityCloud(root.appendingPathComponent("fake-cloud"))
        let cloudDirectory = root.appendingPathComponent("sync-journal")
        let vault = JournalVault(directory: cloudDirectory, cipher: cipher)
        _ = try vault.load()
        var seed = JournalVaultState(archive: JournalArchive(entries: [note], groups: []))
        seed.account = "security-fixture"; seed.cloudKeyID = "fixture-cloud-key"; seed.syncEnabled = true
        _ = try keys.key(id: seed.cloudKeyID!, synchronizable: true, create: true)
        try seed.reconcile(); seed.acknowledge(seed.payload(name: name)!)
        cloud.blobs[name] = try cipher.seal(JSONEncoder().encode(seed.payload(name: name)!), keyID: seed.cloudKeyID!, cloud: true, context: name)
        let corruptName = "entry.\(other.id.uuidString)"
        cloud.blobs[corruptName] = Data("Corrupt fixture".utf8)
        try vault.save(seed)
        let syncing = Journal(directory: cloudDirectory, keys: keys, cloud: cloud)
        var networkContinuation: CheckedContinuation<Void, Never>?
        cloud.pendingChanges = {
            await withCheckedContinuation { networkContinuation = $0 }
            throw JournalStorageError.problem("Fixture network failure after locking")
        }
        let network = Task { await syncing.sync() }
        while networkContinuation == nil { await Task.yield() }
        syncing.entries[0].bodyText = "Keep unsaved content after a locked network failure"
        syncing.scheduleSave(); keys.locked = true
        syncing.lockForPrivacy()
        networkContinuation?.resume(); await network.value
        keys.locked = false
        syncing.unlockForPrivacy()
        precondition(syncing.entries[0].bodyText == "Keep unsaved content after a locked network failure")
        syncing.deleteEntry(note.id)
        syncing.permanentlyDeleteTrashedEntry(note.id)
        await syncing.sync()
        let deleted = try JSONDecoder().decode(JournalSyncPayload.self,
            from: cipher.open(cloud.blobs[name]!, cloud: true, context: name))
        precondition(deleted.deletedEntryID == note.id && deleted.entry == nil)
        let quarantined = try vault.load()
        precondition(quarantined.quarantinedRecords.contains(corruptName))
        let repaired = JournalSyncPayload(entry: other)
        cloud.blobs[corruptName] = try cipher.seal(JSONEncoder().encode(repaired), keyID: seed.cloudKeyID!, cloud: true, context: corruptName)
        await syncing.sync()
        precondition(syncing.entries.contains { $0.id == other.id })
        let recovered = try vault.load()
        precondition(recovered.quarantinedRecords.isEmpty)
        syncing.pauseSync()
        try await recoveryChecks(root: root, keys: keys)
        let idle = JournalSecuritySession(idleInterval: 10, authenticate: {})
        await idle.unlock(journal: journal, connection: connection)
        let activity = idle.lastActivity
        idle.checkInactivity(at: activity.addingTimeInterval(9))
        precondition(idle.isUnlocked)
        idle.activity(at: activity.addingTimeInterval(9))
        idle.checkInactivity(at: activity.addingTimeInterval(18))
        precondition(idle.isUnlocked)
        idle.checkInactivity(at: activity.addingTimeInterval(20))
        precondition(!idle.isUnlocked && !journal.isReady)
        try await callbackCancellation()
        print("Passed: authentication gate, locking and failed-save recovery, cancelled authentication, replay protection, skewed-clock deletion, bounded inputs, cloud quarantine/deletion/retry, independent backup integrity/recovery, interrupted key rotation, idle locking, and OAuth connection cancellation.")
    }

    @MainActor private static func recoveryChecks(root: URL, keys: SecurityKeys) async throws {
        let source = Journal(directory: root.appendingPathComponent("backup-source"), keys: keys)
        source.entries[0].title = "Private backup fixture"
        source.entries[0].bodyText = "Independent encrypted recovery body"
        var next = Entry(); next.bodyText = "Second backup note"
        source.entries.append(next)
        source.threads = [JournalThread(sourceID: source.entries[0].id, targetID: next.id, explanation: "Recovered connection", status: .manual)]
        source.save()
        let key = JournalRecoveryCodec.newKey()
        let backup = try await source.createRecoveryBackup(key: key)
        let bytes = try Data(contentsOf: backup.url)
        precondition(!String(decoding: bytes, as: UTF8.self).contains("Independent encrypted"))
        let restored = Journal(directory: root.appendingPathComponent("backup-target"), keys: SecurityKeys())
        let originalIDs = Set(restored.entries.map(\.id))
        do { try await restored.importRecoveryBackup(backup.url, key: JournalRecoveryCodec.newKey()); preconditionFailure("Wrong key accepted") } catch {}
        precondition(Set(restored.entries.map(\.id)) == originalIDs)
        let broken = root.appendingPathComponent("truncated.humantrailbackup")
        try bytes.dropLast(12).write(to: broken)
        do { try await restored.importRecoveryBackup(broken, key: key); preconditionFailure("Truncated backup accepted") } catch {}
        precondition(Set(restored.entries.map(\.id)) == originalIDs)
        var tampered = bytes; tampered[tampered.count / 2] ^= 1
        try tampered.write(to: broken)
        do { try await restored.importRecoveryBackup(broken, key: key); preconditionFailure("Tampered backup accepted") } catch {}
        precondition(Set(restored.entries.map(\.id)) == originalIDs)
        try await restored.importRecoveryBackup(backup.url, key: key)
        precondition(restored.entries.count == 3 && restored.threads.count == 1 && !restored.syncEnabled)
        precondition(restored.entries.contains { $0.bodyText == "Independent encrypted recovery body" })
        precondition(Set(restored.entries.map(\.id)).isDisjoint(with: Set(source.entries.map(\.id))))
        source.discardRecoveryBackup(backup)

        let cloud = SecurityCloud(root.appendingPathComponent("rotation-cloud"))
        let rotating = Journal(directory: root.appendingPathComponent("rotation-device"), keys: keys, cloud: cloud)
        rotating.entries[0].bodyText = "Preserve during key rotation"; rotating.save()
        await rotating.enableSync()
        let recovery = try await rotating.createRecoveryBackup(key: key)
        rotating.recoveryBackupSaved(recovery)
        let name = "entry.\(rotating.entries[0].id.uuidString)"
        let before = try JSONDecoder().decode(JournalCipher.Envelope.self, from: cloud.blobs[name]!).keyID
        cloud.failGatedSave = true
        do { try await rotating.rotateCloudKey(); preconditionFailure("Interrupted rotation must fail") } catch {}
        await rotating.sync()
        precondition(rotating.syncMessage.contains("rotation is in progress"))
        cloud.failGatedSave = false
        try await rotating.rotateCloudKey()
        let after = try JSONDecoder().decode(JournalCipher.Envelope.self, from: cloud.blobs[name]!).keyID
        precondition(before != after)
        let payload = try JSONDecoder().decode(JournalSyncPayload.self,
            from: JournalCipher(keys: keys).open(cloud.blobs[name]!, cloud: true, context: name))
        precondition(payload.entry?.bodyText == "Preserve during key rotation")
        await rotating.sync()
        precondition(rotating.syncMessage.contains("Up to date"))
        rotating.pauseSync()
    }

    static func fails(_ action: () throws -> Void) throws {
        var failed = false
        do { try action() } catch { failed = true }
        precondition(failed)
    }
    @MainActor static func callbackCancellation() async throws {
        let server = try ChatGPTCallbackServer(state: "fixture-state")
        let port = try await server.start()
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        precondition(fd >= 0)
        defer { Darwin.close(fd); server.cancel() }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET); address.sin_port = port.bigEndian
        _ = "127.0.0.1".withCString { inet_pton(AF_INET, $0, &address.sin_addr) }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        precondition(status == 0)
        try await Task.sleep(for: .milliseconds(200))
        server.cancel()
        try await Task.sleep(for: .milliseconds(200))
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = Darwin.recv(fd, &bytes, bytes.count, MSG_DONTWAIT)
        precondition(count == 0 || (count < 0 && (errno == ECONNRESET || errno == ENOTCONN)))
    }
}
