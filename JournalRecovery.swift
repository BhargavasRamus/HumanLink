import Foundation
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType { static let humanTrailBackup = UTType(exportedAs: "private.humantrail.backup", conformingTo: .data) }
struct JournalBackupFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .humanTrailBackup) { SentTransferredFile($0.url) }
    }
}

// Each frame authenticates its position and the random file header. A mandatory encrypted
// footer detects truncation, reordered frames and a file assembled from several backups.
enum JournalRecoveryCodec {
    struct Metadata: Codable {
        let format: Int
        let groups: [JournalGroup]
        let threads: [JournalThread]
        let count: Int
        let created: Date
        var boardPlacements: [UUID: BoardPlacement]? = nil
        var boardAnnotations: [BoardAnnotation]? = nil
    }
    struct Footer: Codable { let count: Int; let complete: Bool }
    static let magic = Data("HTBACK01".utf8)
    static func newKey() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() } }
    static func key(_ text: String) throws -> SymmetricKey {
        guard let bytes = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), bytes.count == 32 else {
            throw JournalStorageError.problem("Enter the complete 44-character recovery key that belongs to this backup.")
        }
        return SymmetricKey(data: bytes)
    }
    final class Writer {
        private let file: FileHandle
        private let key: SymmetricKey
        private let header: Data
        private var index: UInt64 = 0
        init(url: URL, key: SymmetricKey) throws {
            self.key = key
            header = magic + SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
            try JournalProtectedFiles.write(header, to: url)
            file = try FileHandle(forWritingTo: url); try file.seekToEnd()
        }
        deinit { try? file.close() }
        func append<T: Encodable>(_ value: T) throws {
            let data = try JSONEncoder().encode(value)
            guard data.count <= JournalSecurityLimits.maximumNoteBytes else { throw JournalStorageError.invalidData("A backup item exceeds the safe size limit.") }
            var position = index.bigEndian
            let context = header + withUnsafeBytes(of: &position) { Data($0) }
            guard let bytes = try AES.GCM.seal(data, using: key, authenticating: context).combined else { throw JournalStorageError.problem("Backup encryption failed.") }
            var length = UInt32(bytes.count).bigEndian
            try file.write(contentsOf: withUnsafeBytes(of: &length) { Data($0) })
            try file.write(contentsOf: bytes)
            index += 1
        }
        func finish() throws { try file.synchronize(); try file.close() }
    }
    final class Reader {
        private let file: FileHandle
        private let key: SymmetricKey
        private let header: Data
        private var index: UInt64 = 0
        init(url: URL, key: SymmetricKey) throws {
            self.key = key; file = try FileHandle(forReadingFrom: url)
            header = try Self.read(file, count: 24)
            guard header.prefix(8) == magic else { throw JournalStorageError.invalidData("This is not a HumanTrail encrypted backup.") }
        }
        deinit { try? file.close() }
        private static func read(_ file: FileHandle, count: Int) throws -> Data {
            var result = Data()
            while result.count < count {
                guard let data = try file.read(upToCount: count - result.count), !data.isEmpty else { throw JournalStorageError.invalidData("The backup is incomplete.") }
                result.append(data)
            }
            return result
        }
        func next<T: Decodable>(_ type: T.Type) throws -> T {
            let length = try Self.read(file, count: 4).reduce(0) { ($0 << 8) | Int($1) }
            guard length >= 28, length <= JournalSecurityLimits.maximumNoteBytes + 28 else { throw JournalStorageError.invalidData("An encrypted backup frame exceeds the safe size limit.") }
            let bytes = try Self.read(file, count: length)
            var position = index.bigEndian
            let context = header + withUnsafeBytes(of: &position) { Data($0) }
            let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: key, authenticating: context)
            index += 1
            return try JSONDecoder().decode(type, from: clear)
        }
        func finish() throws {
            guard (try file.read(upToCount: 1) ?? Data()).isEmpty else { throw JournalStorageError.invalidData("The backup contains unexpected trailing data.") }
        }
    }
}

struct JournalCloudPolicy: Codable {
    static let name = "security-policy-v1"
    var format = 1
    var epoch: Int
    var activeKeyID: String
    var rotating: Bool
    var retiredKeyIDs: Set<String>
    func validate() throws {
        guard format == 1, epoch > 0, !activeKeyID.isEmpty && activeKeyID.utf8.count <= 128,
              retiredKeyIDs.count <= 100 else { throw JournalStorageError.invalidData("Update HumanTrail to read this cloud security policy.") }
    }
}
