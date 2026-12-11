import Foundation
import CryptoKit
import Security
import LocalAuthentication

enum JournalStorageError: LocalizedError {
    case problem(String)
    case invalidData(String)
    case keyUnavailable(String)
    var errorDescription: String? {
        switch self { case .problem(let message), .invalidData(let message), .keyUnavailable(let message): return message }
    }
}

protocol JournalKeyStore {
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey
    func authorize(_ context: LAContext)
    func endSession()
    func remove(id: String, synchronizable: Bool) throws
}
extension JournalKeyStore {
    func authorize(_ context: LAContext) {}
    func endSession() {}
    func remove(id: String, synchronizable: Bool) throws {}
}

final class JournalKeychain: JournalKeyStore {
    private var authentication: LAContext?
    func authorize(_ context: LAContext) { context.interactionNotAllowed = true; authentication = context }
    func endSession() { authentication = nil }
    func remove(id: String, synchronizable: Bool) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "private.humantrail.journal-keys.v1", kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: synchronizable, kSecUseDataProtectionKeychain as String: true]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw JournalStorageError.keyUnavailable("The retired encryption key could not be removed (\(status)).")
        }
    }
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        // UUID cloud key IDs allow simultaneous first launches without replacing another device's key.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "private.humantrail.journal-keys.v1",
            kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: synchronizable,
            kSecUseDataProtectionKeychain as String: true
        ]
        guard let authentication else { throw JournalStorageError.keyUnavailable("Authenticate to access journal encryption keys.") }
        var read = query
        read[kSecUseAuthenticationContext as String] = authentication
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        guard status == errSecItemNotFound, create else {
            if status == errSecItemNotFound {
                throw JournalStorageError.problem(synchronizable
                    ? "The encryption key has not arrived. Enable iCloud Passwords & Keychain on both devices, unlock them, then try again."
                    : "The local journal key is unavailable. The encrypted journal was left untouched.")
            }
            throw JournalStorageError.problem("Unlock this device to access the journal's Keychain (\(status)).")
        }
        let key = SymmetricKey(size: .bits256)
        var add = query
        add[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        if synchronizable { add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked }
        else {
            var error: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, &error) else {
                throw JournalStorageError.keyUnavailable("The journal key could not require owner authentication.")
            }
            add[kSecAttrAccessControl as String] = access
            add[kSecUseAuthenticationContext as String] = authentication
        }
        let result = SecItemAdd(add as CFDictionary, nil)
        if result == errSecDuplicateItem {
            return try self.key(id: id, synchronizable: synchronizable, create: false)
        }
        guard result == errSecSuccess else {
            throw JournalStorageError.problem("The journal encryption key could not be stored in Keychain (\(result)).")
        }
        return key
    }
}

struct JournalCipher {
    struct Envelope: Codable {
        var format = 1
        let keyID: String
        let ciphertext: Data
    }
    let keys: any JournalKeyStore

    func seal(_ data: Data, keyID: String, cloud: Bool, context: String) throws -> Data {
        let key = try keys.key(id: keyID, synchronizable: cloud, create: false)
        let box = try AES.GCM.seal(data, using: key, authenticating: Data(context.utf8))
        guard let combined = box.combined else { throw JournalStorageError.problem("Encryption failed.") }
        return try JSONEncoder().encode(Envelope(keyID: keyID, ciphertext: combined))
    }
    func open(_ data: Data, cloud: Bool, context: String) throws -> Data {
        if cloud, data.count > JournalSecurityLimits.maximumAssetBytes {
            throw JournalStorageError.invalidData("The encrypted cloud record exceeds the safe size limit.")
        }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard envelope.format == 1 else { throw JournalStorageError.problem("Update HumanTrail to read this journal.") }
        // Never create a replacement key while reading an existing encrypted file.
        let key: SymmetricKey
        do { key = try keys.key(id: envelope.keyID, synchronizable: cloud, create: false) }
        catch { throw JournalStorageError.keyUnavailable(error.localizedDescription) }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.ciphertext), using: key,
                                authenticating: Data(context.utf8))
    }
}

enum JournalProtectedFiles {
    static func directory(_ url: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        var excluded = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        #if os(iOS)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
    }
    static func write(_ data: Data, to url: URL) throws {
        try directory(url.deletingLastPathComponent())
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

struct JournalSyncPayload: Codable {
    var revision = UUID()
    var modifiedAt = Date()
    var entry: Entry?
    var group: JournalGroup?
    var links: [JournalLinkRevision]?
    var deletedEntryID: UUID?
    var trashedEntry: JournalTrashedEntry?
    var restoredEntryID: UUID?
    var name: String {
        if let deletedEntryID { return "entry.\(deletedEntryID.uuidString)" }
        if let trashedEntry { return "entry.\(trashedEntry.id.uuidString)" }
        if let entry { return "entry.\(entry.id.uuidString)" }
        if links != nil { return "links" }
        return "group.\(group!.id.uuidString)"
    }
    func validate(name: String) throws {
        guard modifiedAt.timeIntervalSinceReferenceDate.isFinite,
              modifiedAt <= Date().addingTimeInterval(24 * 60 * 60) else {
            throw JournalStorageError.invalidData("A cloud revision has an invalid device timestamp. Correct that device's clock and retry sync.")
        }
        guard [entry != nil, group != nil, links != nil, deletedEntryID != nil, trashedEntry != nil].filter({ $0 }).count == 1, self.name == name else {
            throw JournalStorageError.problem("An iCloud record could not be verified. Local notes were kept.")
        }
        if let entry { try JournalSecurityLimits.validate(entry) }
        if let trashedEntry { try trashedEntry.validate() }
        if let restoredEntryID, deletedEntryID == nil || restoredEntryID == deletedEntryID {
            throw JournalStorageError.invalidData("A restored note has an invalid original identity.")
        }
        if let group, group.name.count > 80 { throw JournalStorageError.invalidData("The synced group name is too long.") }
        if let links {
            guard links.count <= 100_000, Set(links.map(\.id)).count == links.count,
                  links.allSatisfy({ $0.thread == nil || ($0.thread!.id == $0.id && $0.thread!.sourceID != $0.thread!.targetID &&
                    !$0.thread!.explanation.isEmpty && $0.thread!.explanation.count <= JournalThread.maximumExplanationLength) }),
                  links.allSatisfy({ $0.modifiedAt.timeIntervalSinceReferenceDate.isFinite && $0.modifiedAt <= Date().addingTimeInterval(24 * 60 * 60) }) else {
                throw JournalStorageError.problem("The synced connections could not be verified.")
            }
        }
    }
}

// Connection edits and removals use per-link revisions, so offline changes to different links merge.
// Concurrent edits to the same explanation use modification time, then the random revision as a tie breaker.
struct JournalLinkRevision: Codable, Identifiable {
    var id: UUID
    var revision = UUID()
    var modifiedAt = Date()
    var thread: JournalThread? // nil is a persistent removal marker
}

struct JournalSyncStamp: Codable {
    var revision: UUID
    var baseRevision: UUID?
    var digest: Data
    var modifiedAt: Date
    var pending = true
    var seenRevisions: Set<UUID> = []

    private enum CodingKeys: String, CodingKey { case revision, baseRevision, digest, modifiedAt, pending, seenRevisions }
    init(revision: UUID, baseRevision: UUID?, digest: Data, modifiedAt: Date, pending: Bool = true,
         seenRevisions: Set<UUID> = []) {
        self.revision = revision; self.baseRevision = baseRevision; self.digest = digest
        self.modifiedAt = modifiedAt; self.pending = pending; self.seenRevisions = seenRevisions
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        revision = try values.decode(UUID.self, forKey: .revision)
        baseRevision = try values.decodeIfPresent(UUID.self, forKey: .baseRevision)
        digest = try values.decode(Data.self, forKey: .digest)
        modifiedAt = try values.decode(Date.self, forKey: .modifiedAt)
        pending = try values.decodeIfPresent(Bool.self, forKey: .pending) ?? true
        seenRevisions = try values.decodeIfPresent(Set<UUID>.self, forKey: .seenRevisions) ?? []
    }
}

struct JournalVaultState: Codable {
    var archive = JournalArchive(entries: [], groups: [])
    var stamps: [String: JournalSyncStamp] = [:]
    var cloudOnly: Set<UUID> = []
    var lastOpened: [UUID: Date] = [:]
    var account: String?
    var syncEnabled = false
    var cloudKeyID: String?
    var changeToken: Data?
    var lastSync: Date?
    var legacyCleanupPending = false
    var linkRevisions: [UUID: JournalLinkRevision] = [:]
    var deletedEntries: Set<UUID> = []
    var trashedEntries: [UUID: JournalTrashedEntry] = [:]
    var restoredEntries: [UUID: UUID] = [:]
    var cloudRecoveryNeeded = false
    var boardPlacements: [UUID: BoardPlacement] = [:]
    var quarantinedRecords: Set<String> = []
    var diskEntries: [UUID: UUID] = [:]
    var unloadedEntries: Set<UUID> = []
    var lastBackup: Date?
    var cloudPolicyEpoch: Int = 0

    var boardAnnotations: [BoardAnnotation] = []

    static func digest<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Data(SHA256.hash(data: try encoder.encode(value)))
    }

    mutating func reconcile(now: Date = Date()) throws {
        remapRestoredLinks(now: now)
        for id in Array(trashedEntries.keys) where trashedEntries[id]!.expiresAt <= now { trashedEntries.removeValue(forKey: id) }
        for id in deletedEntries {
            removeEntryContent(id, now: now)
            if let item = trashedEntries[id] {
                if !unloadedEntries.contains(id) {
                    try item.validate()
                    try track(name: "entry.\(id.uuidString)", digest: Self.digest(item), now: now)
                }
            } else {
                try track(name: "entry.\(id.uuidString)", digest: Self.digest(deletionMarker(id)), now: now)
            }
        }
        try reconcileLinks(now: now)
        for entry in archive.entries where !cloudOnly.contains(entry.id) && !unloadedEntries.contains(entry.id) {
            try JournalSecurityLimits.validate(entry)
            try track(name: "entry.\(entry.id.uuidString)", digest: Self.digest(entry), now: now)
        }
        for group in archive.groups {
            try track(name: "group.\(group.id.uuidString)", digest: Self.digest(group), now: now)
        }
    }
    private mutating func track(name: String, digest: Data, now: Date) throws {
        guard stamps[name]?.digest != digest else { return }
        let old = stamps[name]
        var seen = old?.seenRevisions ?? []
        if let revision = old?.revision { seen.insert(revision) }
        stamps[name] = JournalSyncStamp(revision: UUID(), baseRevision: old?.baseRevision,
                                       digest: digest, modifiedAt: max(now, old?.modifiedAt.addingTimeInterval(0.001) ?? now), seenRevisions: seen)
    }
    func payload(name: String) -> JournalSyncPayload? {
        guard let stamp = stamps[name] else { return nil }
        if let id = deletedEntries.first(where: { "entry.\($0.uuidString)" == name }) {
            if let item = trashedEntries[id] {
                guard !unloadedEntries.contains(id) else { return nil }
                return JournalSyncPayload(revision: stamp.revision, modifiedAt: stamp.modifiedAt, trashedEntry: item)
            }
            return JournalSyncPayload(revision: stamp.revision, modifiedAt: stamp.modifiedAt, deletedEntryID: id, restoredEntryID: restoredEntries[id])
        }
        if name == "links" {
            return JournalSyncPayload(revision: stamp.revision, modifiedAt: stamp.modifiedAt, links: orderedLinks)
        }
        if let entry = archive.entries.first(where: { "entry.\($0.id.uuidString)" == name }), !cloudOnly.contains(entry.id), !unloadedEntries.contains(entry.id) {
            return JournalSyncPayload(revision: stamp.revision, modifiedAt: stamp.modifiedAt, entry: entry)
        }
        if let group = archive.groups.first(where: { "group.\($0.id.uuidString)" == name }) {
            return JournalSyncPayload(revision: stamp.revision, modifiedAt: stamp.modifiedAt, group: group)
        }
        return nil
    }

    // All merges execute on the main actor between awaits. Concurrent editor changes are reconciled first.
    @discardableResult mutating func merge(_ remote: JournalSyncPayload, forceDownload: Bool = false) throws -> Bool {
        if let links = remote.links { try mergeLinks(links, remote: remote); return false }
        let name = remote.name
        // Deletion wins over stale offline edits. The same encrypted cloud record
        // is replaced with a content-free marker, so attachments aren't retained.
        if let id = remote.deletedEntryID {
            if let replacement = remote.restoredEntryID {
                restoredEntries[id] = [restoredEntries[id], replacement].compactMap { $0 }.min { $0.uuidString < $1.uuidString }
            }
            remapRestoredLinks(now: remote.modifiedAt)
            trashedEntries.removeValue(forKey: id)
            deletedEntries.insert(id)
            removeEntryContent(id, now: remote.modifiedAt)
            stamps[name] = JournalSyncStamp(revision: remote.revision, baseRevision: remote.revision,
                digest: try Self.digest(remote.restoredEntryID.map { ["deletedEntryID": id.uuidString, "restoredEntryID": $0.uuidString] } ?? ["deletedEntryID": id.uuidString]), modifiedAt: remote.modifiedAt, pending: false)
            materializeLinks()
            try reconcile()
            return false
        }
        if var item = remote.trashedEntry {
            let id = item.id
            // Permanent markers also consume a restored Trash record. Restoration
            // creates a fresh note ID, so no stale device can undo that decision.
            if deletedEntries.contains(id), trashedEntries[id] == nil {
                stamps[name]?.baseRevision = remote.revision
                stamps[name]?.pending = true
                return false
            }
            let local = stamps[name]
            if let previous = trashedEntries[id] { item.deletedAt = min(item.deletedAt, previous.deletedAt) }
            if local?.revision == remote.revision, !forceDownload {
                stamps[name]?.baseRevision = remote.revision
                stamps[name]?.pending = false
                return false
            }
            if trashedEntries[id] != nil, let local, local.revision != remote.revision, local.seenRevisions.contains(remote.revision) {
                stamps[name]?.baseRevision = remote.revision
                stamps[name]?.pending = true
                return false
            }
            if trashedEntries[id] != nil, let local, !local.pending, remote.modifiedAt < local.modifiedAt {
                trashedEntries[id]?.deletedAt = item.deletedAt
                preserveTrashCopy(item.entry, revision: remote.revision, deletedAt: item.deletedAt)
                stamps[name]?.seenRevisions.insert(remote.revision)
                stamps[name]?.baseRevision = remote.revision
                stamps[name]?.pending = true
                try reconcile()
                return false
            }
            if let local, local.revision != remote.revision, local.baseRevision != remote.revision,
               let body = payload(name: name)?.entry ?? trashedEntries[id]?.entry,
               try Self.digest(body) != Self.digest(item.entry) {
                preserveTrashCopy(body, revision: local.revision, deletedAt: item.deletedAt)
            }
            trashedEntries[id] = item
            deletedEntries.insert(id)
            unloadedEntries.remove(id)
            removeEntryContent(id, now: remote.modifiedAt)
            stamps[name] = JournalSyncStamp(revision: remote.revision, baseRevision: remote.revision,
                digest: try Self.digest(remote.trashedEntry!), modifiedAt: remote.modifiedAt, pending: false,
                seenRevisions: (local?.seenRevisions ?? []).union(local.map { [$0.revision] } ?? []))
            try reconcile()
            return false
        }
        if let id = remote.entry?.id, deletedEntries.contains(id) {
            if let item = trashedEntries[id], let entry = remote.entry, let local = stamps[name],
               local.revision != remote.revision, local.baseRevision != remote.revision,
               !local.seenRevisions.contains(remote.revision), try Self.digest(item.entry) != Self.digest(entry) {
                preserveTrashCopy(entry, revision: remote.revision, deletedAt: item.deletedAt)
            }
            stamps[name]?.seenRevisions.insert(remote.revision)
            stamps[name]?.baseRevision = remote.revision
            stamps[name]?.pending = true
            try reconcile()
            return false
        }
        let local = stamps[name]
        if let local, local.revision != remote.revision, local.seenRevisions.contains(remote.revision) {
            // A known older head must never replace the last trusted local version.
            stamps[name]?.baseRevision = remote.revision
            stamps[name]?.pending = true
            return false
        }
        if let local, !local.pending, local.revision != remote.revision, remote.modifiedAt < local.modifiedAt {
            // An unfamiliar older head may be a clock-skewed edit. Keep it as a
            // separate note while preserving the trusted current head.
            if var entry = remote.entry {
                entry.id = remote.revision
                entry.title = String((entry.title + " (older revision)").prefix(4_000))
                if !archive.entries.contains(where: { $0.id == entry.id }) { archive.entries.append(entry) }
            } else if var group = remote.group {
                group.id = remote.revision
                group.name = String((group.name + " (older revision)").prefix(80))
                if !archive.groups.contains(where: { $0.id == group.id }) { archive.groups.append(group) }
            }
            stamps[name]?.seenRevisions.insert(remote.revision)
            stamps[name]?.baseRevision = remote.revision
            stamps[name]?.pending = true
            try reconcile()
            return true
        }
        if local?.revision == remote.revision {
            stamps[name]?.baseRevision = remote.revision
            stamps[name]?.pending = false
            if !forceDownload { return false }
        } else if let local, local.pending {
            if local.baseRevision == remote.revision { return false }
            // Keep both versions. The losing local revision supplies a stable ID for its conflict copy.
            if var entry = payload(name: name)?.entry {
                entry.id = local.revision
                entry.title = String((entry.title.isEmpty ? "Recovered note" : entry.title + " (conflict copy)").prefix(4_000))
                if !archive.entries.contains(where: { $0.id == entry.id }) { archive.entries.append(entry) }
            } else if var group = payload(name: name)?.group {
                group.id = local.revision
                group.name = String((group.name + " (conflict copy)").prefix(80))
                if !archive.groups.contains(where: { $0.id == group.id }) { archive.groups.append(group) }
            }
        }
        if let entry = remote.entry {
            if let index = archive.entries.firstIndex(where: { $0.id == entry.id }) { archive.entries[index] = entry }
            else { archive.entries.append(entry) }
            cloudOnly.remove(entry.id)
            unloadedEntries.remove(entry.id)
            stamps[name] = JournalSyncStamp(revision: remote.revision, baseRevision: remote.revision,
                                           digest: try Self.digest(entry), modifiedAt: remote.modifiedAt, pending: false)
        } else if let group = remote.group {
            if let index = archive.groups.firstIndex(where: { $0.id == group.id }) { archive.groups[index] = group }
            else { archive.groups.append(group) }
            stamps[name] = JournalSyncStamp(revision: remote.revision, baseRevision: remote.revision,
                                           digest: try Self.digest(group), modifiedAt: remote.modifiedAt, pending: false)
        }
        materializeLinks()
        if let local, local.revision != remote.revision {
            stamps[name]?.seenRevisions.formUnion(local.seenRevisions.union([local.revision]))
        }
        try reconcile()
        return local?.pending == true && local?.revision != remote.revision
    }

    mutating func acknowledge(_ sent: JournalSyncPayload) {
        guard stamps[sent.name] != nil else { return }
        stamps[sent.name]?.baseRevision = sent.revision
        stamps[sent.name]?.seenRevisions.insert(sent.revision)
        if stamps[sent.name]?.revision == sent.revision { stamps[sent.name]?.pending = false }
    }

    private mutating func removeEntryContent(_ id: UUID, now: Date) {
        archive.entries.removeAll { $0.id == id }
        archive.threads.removeAll { $0.sourceID == id || $0.targetID == id }
        cloudOnly.remove(id)
        guard trashedEntries[id] == nil else { return }
        unloadedEntries.remove(id)
        diskEntries.removeValue(forKey: id)
        lastOpened.removeValue(forKey: id)
        boardPlacements.removeValue(forKey: id)
        guard restoredEntries[id] == nil else { return }
        for link in Array(linkRevisions.values) where link.thread?.sourceID == id || link.thread?.targetID == id {
            linkRevisions[link.id] = JournalLinkRevision(id: link.id, modifiedAt: max(now, link.modifiedAt.addingTimeInterval(0.001)), thread: nil)
        }
    }

    mutating func moveToTrash(_ id: UUID, now: Date = Date()) throws {
        guard !deletedEntries.contains(id), !cloudOnly.contains(id), !unloadedEntries.contains(id),
              let entry = archive.entries.first(where: { $0.id == id }) else {
            throw JournalStorageError.problem("Download this note before moving it to Trash so its full contents can be restored.")
        }
        trashedEntries[id] = JournalTrashedEntry(entry: entry, deletedAt: now)
        deletedEntries.insert(id)
        try reconcile(now: now)
    }

    mutating func restoreFromTrash(_ id: UUID, now: Date = Date()) throws -> UUID? {
        guard let item = trashedEntries[id], item.expiresAt > now else { try reconcile(now: now); return nil }
        guard !unloadedEntries.contains(id) else { throw JournalStorageError.problem("The trashed note could not be read. Please try restoring it again.") }
        var entry = item.entry
        entry.id = UUID()
        archive.entries.append(entry)
        restoredEntries[id] = entry.id
        remapRestoredLinks(now: now)
        if let placement = boardPlacements[id] { boardPlacements[entry.id] = placement }
        trashedEntries.removeValue(forKey: id)
        removeEntryContent(id, now: now)
        materializeLinks()
        try reconcile(now: now)
        return entry.id
    }

    private func deletionMarker(_ id: UUID) -> [String: String] {
        var marker = ["deletedEntryID": id.uuidString]
        if let replacement = restoredEntries[id] { marker["restoredEntryID"] = replacement.uuidString }
        return marker
    }

    private mutating func preserveTrashCopy(_ body: Entry, revision: UUID, deletedAt: Date) {
        guard revision != body.id, !deletedEntries.contains(revision), !archive.entries.contains(where: { $0.id == revision }) else { return }
        var copy = body
        copy.id = revision
        copy.title = String((copy.threadTitle + " (conflict copy)").prefix(4_000))
        trashedEntries[copy.id] = JournalTrashedEntry(entry: copy, deletedAt: deletedAt)
        deletedEntries.insert(copy.id)
        remapTrashLinks(from: body.id, to: copy.id, now: Date())
    }

    private func restoredID(_ original: UUID) -> UUID {
        var id = original
        var visited: Set<UUID> = []
        while let next = restoredEntries[id], visited.insert(id).inserted { id = next }
        return id
    }

    private func remappedThread(_ thread: JournalThread) -> JournalThread {
        var copy = JournalThread(sourceID: restoredID(thread.sourceID), targetID: restoredID(thread.targetID),
                                 explanation: thread.explanation, status: thread.status)
        copy.id = thread.id
        return copy
    }

    private mutating func remapRestoredLinks(now: Date) {
        guard !restoredEntries.isEmpty else { return }
        archive.threads = archive.threads.map(remappedThread)
        for link in Array(linkRevisions.values) {
            guard let thread = link.thread else { continue }
            let mapped = remappedThread(thread)
            guard mapped.sourceID != thread.sourceID || mapped.targetID != thread.targetID else { continue }
            linkRevisions[link.id] = JournalLinkRevision(id: link.id, modifiedAt: max(now, link.modifiedAt.addingTimeInterval(0.001)), thread: mapped)
        }
    }

    private mutating func remapTrashLinks(from old: UUID, to restored: UUID, now: Date) {
        for link in Array(linkRevisions.values) {
            guard let thread = link.thread, thread.sourceID == old || thread.targetID == old else { continue }
            let copy = JournalThread(sourceID: thread.sourceID == old ? restored : thread.sourceID,
                                     targetID: thread.targetID == old ? restored : thread.targetID,
                                     explanation: thread.explanation, status: thread.status)
            linkRevisions[copy.id] = JournalLinkRevision(id: copy.id, modifiedAt: now, thread: copy)
        }
    }

    private var orderedLinks: [JournalLinkRevision] {
        linkRevisions.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }
    private func visibleLinks() -> [JournalThread] {
        let active = linkRevisions.values.filter { $0.thread != nil }.sorted {
            if $0.modifiedAt != $1.modifiedAt { return $0.modifiedAt > $1.modifiedAt }
            return $0.revision.uuidString > $1.revision.uuidString
        }.compactMap(\.thread)
        return JournalThread.validThreads(active, entries: archive.entries)
    }
    private mutating func materializeLinks() {
        archive.threads = visibleLinks()
    }
    private mutating func reconcileLinks(now: Date) throws {
        let currentIDs = Set(archive.threads.map(\.id))
        // A link with an endpoint not downloaded yet is retained, rather than mistaken for a deletion.
        for thread in visibleLinks() where !currentIDs.contains(thread.id) {
            let matches = linkRevisions.values.filter {
                $0.thread?.connects(thread.sourceID, thread.targetID) == true
            }.map(\.id)
            for id in matches {
                let date = max(now, linkRevisions[id]?.modifiedAt.addingTimeInterval(0.001) ?? now)
                linkRevisions[id] = JournalLinkRevision(id: id, modifiedAt: date, thread: nil)
            }
        }
        for thread in archive.threads {
            if let previous = linkRevisions[thread.id]?.thread,
               try Self.digest(previous) == Self.digest(thread) { continue }
            let date = max(now, linkRevisions[thread.id]?.modifiedAt.addingTimeInterval(0.001) ?? now)
            linkRevisions[thread.id] = JournalLinkRevision(id: thread.id, modifiedAt: date, thread: thread)
        }
        if !linkRevisions.isEmpty {
            try track(name: "links", digest: Self.digest(orderedLinks), now: now)
        }
    }
    private mutating func mergeLinks(_ links: [JournalLinkRevision], remote: JournalSyncPayload) throws {
        for incoming in links {
            if let local = linkRevisions[incoming.id] {
                if local.modifiedAt > incoming.modifiedAt ||
                    (local.modifiedAt == incoming.modifiedAt && local.revision.uuidString >= incoming.revision.uuidString) { continue }
            }
            linkRevisions[incoming.id] = incoming
        }
        remapRestoredLinks(now: remote.modifiedAt)
        let mergedDigest = try Self.digest(orderedLinks)
        let remoteDigest = try Self.digest(links.sorted { $0.id.uuidString < $1.id.uuidString })
        let pending = mergedDigest != remoteDigest
        let revision = pending ? (stamps["links"]?.revision ?? UUID()) : remote.revision
        stamps["links"] = JournalSyncStamp(revision: revision, baseRevision: remote.revision,
            digest: mergedDigest, modifiedAt: max(stamps["links"]?.modifiedAt ?? .distantPast, remote.modifiedAt), pending: pending)
        materializeLinks()
        for id in deletedEntries { removeEntryContent(id, now: remote.modifiedAt) }
        try reconcileLinks(now: remote.modifiedAt)
    }

    mutating func prepareCloudRestore() {
        changeToken = nil
        cloudRecoveryNeeded = false
        syncEnabled = true
        let indexOnlyNames = Set(cloudOnly.map { "entry.\($0.uuidString)" })
        for name in stamps.keys {
            stamps[name]?.baseRevision = nil
            stamps[name]?.pending = !indexOnlyNames.contains(name)
        }
    }
}

extension JournalVaultState {
    private enum CodingKeys: String, CodingKey {
        case boardAnnotations
        case archive, stamps, cloudOnly, lastOpened, account, syncEnabled, cloudKeyID, changeToken, lastSync
        case cloudRecoveryNeeded, diskEntries, lastBackup, cloudPolicyEpoch, trashedEntries, restoredEntries
        case legacyCleanupPending, linkRevisions, boardPlacements, deletedEntries, quarantinedRecords
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        archive = try values.decode(JournalArchive.self, forKey: .archive)
        stamps = try values.decodeIfPresent([String: JournalSyncStamp].self, forKey: .stamps) ?? [:]
        cloudOnly = try values.decodeIfPresent(Set<UUID>.self, forKey: .cloudOnly) ?? []
        lastOpened = try values.decodeIfPresent([UUID: Date].self, forKey: .lastOpened) ?? [:]
        account = try values.decodeIfPresent(String.self, forKey: .account)
        syncEnabled = try values.decodeIfPresent(Bool.self, forKey: .syncEnabled) ?? false
        diskEntries = try values.decodeIfPresent([UUID: UUID].self, forKey: .diskEntries) ?? [:]
        lastBackup = try values.decodeIfPresent(Date.self, forKey: .lastBackup)
        cloudPolicyEpoch = try values.decodeIfPresent(Int.self, forKey: .cloudPolicyEpoch) ?? 0
        cloudRecoveryNeeded = try values.decodeIfPresent(Bool.self, forKey: .cloudRecoveryNeeded) ?? false
        cloudKeyID = try values.decodeIfPresent(String.self, forKey: .cloudKeyID)
        changeToken = try values.decodeIfPresent(Data.self, forKey: .changeToken)
        lastSync = try values.decodeIfPresent(Date.self, forKey: .lastSync)
        legacyCleanupPending = try values.decodeIfPresent(Bool.self, forKey: .legacyCleanupPending) ?? false
        linkRevisions = try values.decodeIfPresent([UUID: JournalLinkRevision].self, forKey: .linkRevisions) ?? [:]
        boardAnnotations = (try values.decodeIfPresent([BoardAnnotation].self, forKey: .boardAnnotations) ?? []).filter(\.isValid)
        deletedEntries = try values.decodeIfPresent(Set<UUID>.self, forKey: .deletedEntries) ?? []
        trashedEntries = try values.decodeIfPresent([UUID: JournalTrashedEntry].self, forKey: .trashedEntries) ?? [:]
        restoredEntries = try values.decodeIfPresent([UUID: UUID].self, forKey: .restoredEntries) ?? [:]
        quarantinedRecords = try values.decodeIfPresent(Set<String>.self, forKey: .quarantinedRecords) ?? []
        boardPlacements = (try values.decodeIfPresent([UUID: BoardPlacement].self, forKey: .boardPlacements) ?? [:]).filter { $0.value.isValid }
    }
}

extension Entry {
    var storageSummary: Entry {
        var result = Entry()
        result.id = id; result.title = title; result.question = String(question.prefix(200))
        result.groupID = groupID; result.bodyText = String(allBodyText.prefix(300))
        result.archivedAt = archivedAt
        return result
    }
}

struct JournalVault {
    let directory: URL
    let cipher: JournalCipher
    private var location: URL { directory.appendingPathComponent("journal.vault") }
    private var legacy: URL { directory.appendingPathComponent("journal.json") }
    private var bodies: URL { directory.appendingPathComponent("Entries", isDirectory: true) }
    static let localKeyID = "local-journal-v2"
    static let residentBudget = 64 * 1024 * 1024
    private func bodyURL(_ id: UUID, _ revision: UUID) -> URL {
        bodies.appendingPathComponent("\(id.uuidString)-\(revision.uuidString).vault")
    }
    func entry(_ id: UUID, state: JournalVaultState) throws -> Entry {
        guard let revision = state.diskEntries[id] else { throw JournalStorageError.problem("This note is not available offline.") }
        let bytes = try JournalSecurityLimits.read(bodyURL(id, revision), maximum: JournalSecurityLimits.maximumAssetBytes)
        let entry = try JSONDecoder().decode(Entry.self, from: cipher.open(bytes, cloud: false,
            context: "humantrail.entry.v1.\(id).\(revision)"))
        guard entry.id == id else { throw JournalStorageError.invalidData("The local note has the wrong identity.") }
        try JournalSecurityLimits.validate(entry)
        return entry
    }
    func load() throws -> JournalVaultState {
        var state: JournalVaultState
        if FileManager.default.fileExists(atPath: location.path) {
            // Bounded legacy migration. A failed read never replaces the original archive.
            let data = try JournalSecurityLimits.read(location, maximum: 256 * 1024 * 1024)
            state = try JSONDecoder().decode(JournalVaultState.self,
                from: cipher.open(data, cloud: false, context: "humantrail.local.v1"))
            if state.diskEntries.isEmpty {
                state = try save(state)
            } else {
                state.unloadedEntries = Set(state.diskEntries.keys)
                var available = Self.residentBudget
                for index in state.archive.entries.indices {
                    let id = state.archive.entries[index].id
                    guard state.diskEntries[id] != nil else { continue }
                    guard let entry = try? entry(id, state: state) else { continue }
                    let size = try JSONEncoder().encode(entry).count
                    if size <= available {
                        state.archive.entries[index] = entry
                        state.unloadedEntries.remove(id); available -= size
                    }
                }
            }
        } else {
            state = JournalVaultState()
            if FileManager.default.fileExists(atPath: legacy.path) {
                state.archive = try JournalArchive.load(JournalSecurityLimits.read(legacy, maximum: 256 * 1024 * 1024))
                state.legacyCleanupPending = true
            } else { state.archive.entries = [Entry()] }
            if state.archive.entries.isEmpty { state.archive.entries = [Entry()] }
            try state.reconcile()
            state = try save(state)
        }
        if state.legacyCleanupPending {
            if FileManager.default.fileExists(atPath: legacy.path) { try FileManager.default.removeItem(at: legacy) }
            state.legacyCleanupPending = false
            state = try save(state)
        }
        return try evictMemory(state, keeping: nil)
    }
    @discardableResult func save(_ input: JournalVaultState) throws -> JournalVaultState {
        guard input.archive.entries.count + input.trashedEntries.count <= 20_000 else { throw JournalStorageError.problem("This journal has reached its safe index limit.") }
        _ = try cipher.keys.key(id: Self.localKeyID, synchronizable: false, create: true)
        var state = input
        var manifest = input
        for index in state.archive.entries.indices {
            let entry = state.archive.entries[index]
            if state.cloudOnly.contains(entry.id) { state.diskEntries.removeValue(forKey: entry.id) }
            else if !state.unloadedEntries.contains(entry.id) {
                let revision = state.stamps["entry.\(entry.id.uuidString)"]?.revision ?? UUID()
                let url = bodyURL(entry.id, revision)
                if state.diskEntries[entry.id] != revision || !FileManager.default.fileExists(atPath: url.path) {
                    try JournalSecurityLimits.validate(entry)
                    let bytes = try cipher.seal(JSONEncoder().encode(entry), keyID: Self.localKeyID, cloud: false,
                        context: "humantrail.entry.v1.\(entry.id).\(revision)")
                    try JournalProtectedFiles.write(bytes, to: url)
                }
                state.diskEntries[entry.id] = revision
            }
            manifest.archive.entries[index] = entry.storageSummary
        }
        for id in state.trashedEntries.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            let item = state.trashedEntries[id]!
            if !state.unloadedEntries.contains(id) {
                let revision = state.stamps["entry.\(id.uuidString)"]?.revision ?? UUID()
                let url = bodyURL(id, revision)
                if state.diskEntries[id] != revision || !FileManager.default.fileExists(atPath: url.path) {
                    try item.validate()
                    let bytes = try cipher.seal(JSONEncoder().encode(item.entry), keyID: Self.localKeyID, cloud: false,
                                                context: "humantrail.entry.v1.\(id).\(revision)")
                    try JournalProtectedFiles.write(bytes, to: url)
                }
                state.diskEntries[id] = revision
            }
            manifest.trashedEntries[id] = item.summary
        }
        let ids = Set(state.archive.entries.map(\.id)).union(state.trashedEntries.keys)
        state.diskEntries = state.diskEntries.filter { ids.contains($0.key) && !state.cloudOnly.contains($0.key) }
        manifest.diskEntries = state.diskEntries
        let encoded = try JSONEncoder().encode(manifest)
        guard encoded.count <= 32 * 1024 * 1024 else { throw JournalStorageError.problem("The journal index exceeds its safe size limit.") }
        let encrypted = try cipher.seal(encoded, keyID: Self.localKeyID, cloud: false, context: "humantrail.local.v1")
        // Immutable note bodies are committed before the manifest. Interrupted saves leave the previous manifest readable.
        try JournalProtectedFiles.write(encrypted, to: location)
        _ = try cipher.open(JournalSecurityLimits.read(location, maximum: 48 * 1024 * 1024), cloud: false, context: "humantrail.local.v1")
        let retained = Set(state.diskEntries.map { bodyURL($0.key, $0.value).lastPathComponent })
        for url in (try? FileManager.default.contentsOfDirectory(at: bodies, includingPropertiesForKeys: nil)) ?? []
            where url.pathExtension == "vault" && !retained.contains(url.lastPathComponent) { try? FileManager.default.removeItem(at: url) }
        // Only retire the weaker legacy key after the authenticated replacement is readable.
        try? cipher.keys.remove(id: "local-journal-v1", synchronizable: false)
        return state
    }
    func evictMemory(_ input: JournalVaultState, keeping: UUID?) throws -> JournalVaultState {
        var state = input
        var used = 0
        let ordered = state.archive.entries.indices.sorted {
            let a = state.archive.entries[$0].id, b = state.archive.entries[$1].id
            if a == keeping { return true }; if b == keeping { return false }
            return (state.lastOpened[a] ?? .distantPast) > (state.lastOpened[b] ?? .distantPast)
        }
        for index in ordered {
            let entry = state.archive.entries[index]
            guard state.diskEntries[entry.id] != nil, !state.unloadedEntries.contains(entry.id) else { continue }
            let size = try JSONEncoder().encode(entry).count
            if used + size <= Self.residentBudget || entry.id == keeping { used += size }
            else { state.archive.entries[index] = entry.storageSummary; state.unloadedEntries.insert(entry.id) }
        }
        for id in state.trashedEntries.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let item = state.trashedEntries[id], state.diskEntries[id] != nil, !state.unloadedEntries.contains(id) else { continue }
            let size = try JSONEncoder().encode(item.entry).count
            if used + size <= Self.residentBudget { used += size }
            else { state.trashedEntries[id] = item.summary; state.unloadedEntries.insert(id) }
        }
        return state
    }
}
