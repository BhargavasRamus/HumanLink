import Foundation
import CloudKit
import Security

struct JournalCloudPage {
    var records: [CKRecord]
    var token: Data
    var moreComing: Bool
    var deletions: [CKRecord.ID] = []
}

@MainActor protocol JournalCloudTransport {
    func account() async throws -> String
    func prepare() async throws
    func changes(since: Data?) async throws -> JournalCloudPage
    func fetch(_ name: String) async throws -> CKRecord?
    func save(_ record: CKRecord) async throws -> CKRecord
    func save(_ record: CKRecord, gatedBy policy: CKRecord) async throws -> CKRecord
}

extension JournalCloudTransport {
    func save(_ record: CKRecord, gatedBy policy: CKRecord) async throws -> CKRecord {
        throw JournalStorageError.problem("This cloud transport cannot enforce the security policy.")
    }
}

@MainActor final class JournalCloudKit: JournalCloudTransport {
    static let containerID = "iCloud.private.humantrail.prototype"
    static let zoneID = CKRecordZone.ID(zoneName: "EncryptedJournal-v1", ownerName: CKCurrentUserDefaultName)
    private let container: CKContainer
    private var database: CKDatabase { container.privateCloudDatabase }

    init() throws {
        // CKContainer can raise an Objective-C exception in an unsigned build. Check before constructing it.
        guard (Bundle.main.object(forInfoDictionaryKey: "HumanTrailICloudEnabled") as? String) == "YES" ||
              (Bundle.main.object(forInfoDictionaryKey: "HumanTrailICloudEnabled") as? Bool) == true else {
            throw JournalStorageError.problem("iCloud sync needs a signed HumanTrail build with the iCloud capability. Local storage is available.")
        }
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let containers = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil) as? [String],
              containers.contains(Self.containerID) else {
            throw JournalStorageError.problem("This build has no iCloud entitlement. Set up signing and iCloud in Xcode first.")
        }
        #endif
        container = CKContainer(identifier: Self.containerID)
    }
    func account() async throws -> String {
        guard try await container.accountStatus() == .available else {
            throw JournalStorageError.problem("Sign in to iCloud on this device to sync. Your local notes are safe.")
        }
        return try await container.userRecordID().recordName
    }
    func prepare() async throws { _ = try await database.save(CKRecordZone(zoneID: Self.zoneID)) }
    func changes(since tokenData: Data?) async throws -> JournalCloudPage {
        let token = try tokenData.flatMap {
            try NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
        }
        let result = try await database.recordZoneChanges(inZoneWith: Self.zoneID, since: token, resultsLimit: 1)
        let records = try result.modificationResultsByID.values.map { try $0.get().record }
        return JournalCloudPage(records: records,
            token: try NSKeyedArchiver.archivedData(withRootObject: result.changeToken, requiringSecureCoding: true),
            moreComing: result.moreComing, deletions: result.deletions.map(\.recordID))
    }
    func fetch(_ name: String) async throws -> CKRecord? {
        do { return try await database.record(for: CKRecord.ID(recordName: name, zoneID: Self.zoneID)) }
        catch let error as CKError where error.code == .unknownItem { return nil }
    }
    func save(_ record: CKRecord, gatedBy policy: CKRecord) async throws -> CKRecord {
        let result = try await database.modifyRecords(saving: [policy, record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true)
        _ = try result.saveResults[record.recordID]!.get()
        return try result.saveResults[policy.recordID]!.get()
    }
    func save(_ record: CKRecord) async throws -> CKRecord {
        // CKDatabase.save uses ifServerRecordUnchanged. Never silently overwrite another device's edit.
        try await database.save(record)
    }
}
