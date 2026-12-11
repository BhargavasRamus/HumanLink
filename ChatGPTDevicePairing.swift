import Foundation
import CryptoKit

struct ChatGPTDevicePairingRequest: Codable, Equatable, Identifiable {
    let version: Int
    let kind: String
    let id: UUID
    let deviceName: String
    let hostID: String
    let publicKey: Data
    let nonce: String
    let createdAt: Date
    let expiresAt: Date
    let expectedClientID: String?
    let expectedSubject: String?

    var digest: Data { get throws { Data(SHA256.hash(data: try encoded())) } }
    var verificationCode: String {
        guard let digest = try? digest else { return "Unavailable" }
        let hex = digest.prefix(8).map { String(format: "%02X", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return String(hex[start..<hex.index(start, offsetBy: 4)])
        }.joined(separator: " ")
    }
    func encoded() throws -> Data { try ChatGPTDevicePairing.encode(self) }
    static func decode(_ data: Data, now: Date = Date()) throws -> Self {
        guard data.count <= 8192 else { throw ChatGPTDevicePairing.failure("The pairing request is too large.") }
        let request = try ChatGPTDevicePairing.decoder.decode(Self.self, from: data)
        try request.validate(now: now)
        return request
    }
    func validate(now: Date = Date()) throws {
        guard version == 1, kind == "humantrail.chatgpt.device-request",
              !deviceName.isEmpty, deviceName.count <= 80, !deviceName.contains(where: \.isNewline),
              hostID.hasPrefix("urn:uuid:"), UUID(uuidString: String(hostID.dropFirst(9))) != nil,
              publicKey.count == 32, nonce.utf8.count == 43,
              nonce.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }),
              createdAt <= now.addingTimeInterval(120), expiresAt > now,
              expiresAt > createdAt, expiresAt.timeIntervalSince(createdAt) <= 1800,
              (expectedClientID == nil) == (expectedSubject == nil),
              (expectedClientID?.utf8.count ?? 0) <= 512, (expectedSubject?.utf8.count ?? 0) <= 1024,
              expectedClientID != "", expectedSubject != "" else {
            throw ChatGPTDevicePairing.failure("The pairing request is invalid or expired. Create a new request on your iPhone or iPad.")
        }
        _ = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
    }
}

// Stored only inside the installation's device-only credential item.
struct ChatGPTPendingDevicePairing: Codable {
    let request: ChatGPTDevicePairingRequest
    let privateKey: Data
}
struct ChatGPTDeviceAccountReview {
    let label: String
    let clientID: String
    let expiresAt: Date
}
struct ChatGPTDeviceSession: Codable {
    let requestID: UUID
    let targetHostID: String
    let requestDigest: Data
    let registration: ChatGPTRegistration
    let model: String?
}
struct ChatGPTDeviceAuthorization: Codable {
    struct Header: Codable {
        let version: Int
        let kind: String
        let requestID: UUID
        let targetHostID: String
        let requestDigest: Data
        let createdAt: Date
        let expiresAt: Date
    }
    let header: Header
    let encapsulatedKey: Data
    let ciphertext: Data
}

enum ChatGPTDevicePairing {
    private static let context = Data("HumanTrail.ChatGPT.DevicePairing.HPKE.v1".utf8)
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }
    static var decoder: JSONDecoder {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970; return decoder
    }
    static func encode<T: Encodable>(_ value: T) throws -> Data { try encoder.encode(value) }
    static func failure(_ message: String) -> CredentialStoreError { .problem(message) }

    static func create(hostID: String, deviceName: String, clientID: String?, subject: String?, now: Date = Date()) throws -> ChatGPTPendingDevicePairing {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let instant = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let name = String(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        let request = ChatGPTDevicePairingRequest(version: 1, kind: "humantrail.chatgpt.device-request", id: UUID(),
            deviceName: name.isEmpty ? "My iPhone or iPad" : name, hostID: hostID, publicKey: key.publicKey.rawRepresentation,
            nonce: nonce, createdAt: instant, expiresAt: instant.addingTimeInterval(1800),
            expectedClientID: subject == nil ? nil : clientID, expectedSubject: clientID == nil ? nil : subject)
        try request.validate(now: now)
        return ChatGPTPendingDevicePairing(request: request, privateKey: key.rawRepresentation)
    }

    static func seal(registration: ChatGPTRegistration, model: String?, request: ChatGPTDevicePairingRequest,
                     now: Date = Date()) throws -> Data {
        try request.validate(now: now)
        try validateSession(registration, request: request, now: now)
        let digest = try request.digest
        let instant = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        let header = ChatGPTDeviceAuthorization.Header(version: 1, kind: "humantrail.chatgpt.device-authorization",
            requestID: request.id, targetHostID: request.hostID, requestDigest: digest, createdAt: instant,
            expiresAt: min(request.expiresAt, instant.addingTimeInterval(600)))
        let message = ChatGPTDeviceSession(requestID: request.id, targetHostID: request.hostID, requestDigest: digest,
            registration: registration, model: model.flatMap { AIProviderCredential.validModel($0) ? $0 : nil })
        let recipient = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: request.publicKey)
        var sender = try HPKE.Sender(recipientKey: recipient, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: context + digest)
        let ciphertext = try sender.seal(encode(message), authenticating: encode(header))
        return try encode(ChatGPTDeviceAuthorization(header: header, encapsulatedKey: sender.encapsulatedKey, ciphertext: ciphertext))
    }

    static func open(_ data: Data, pending: ChatGPTPendingDevicePairing, hostID: String,
                     now: Date = Date()) throws -> (ChatGPTDeviceSession, Date) {
        guard data.count <= 131072 else { throw failure("The encrypted connection file is too large.") }
        try pending.request.validate(now: now)
        let envelope = try decoder.decode(ChatGPTDeviceAuthorization.self, from: data)
        let header = envelope.header
        let digest = try pending.request.digest
        guard header.version == 1, header.kind == "humantrail.chatgpt.device-authorization",
              header.requestID == pending.request.id, header.targetHostID == hostID, hostID == pending.request.hostID,
              header.requestDigest == digest, header.expiresAt > now, header.createdAt <= now.addingTimeInterval(120),
              header.expiresAt <= pending.request.expiresAt, header.expiresAt > header.createdAt,
              header.expiresAt.timeIntervalSince(header.createdAt) <= 600,
              envelope.encapsulatedKey.count == 32, envelope.ciphertext.count <= 65536 else {
            throw failure("This connection is expired or was created for another device or pairing request.")
        }
        let privateKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: pending.privateKey)
        guard privateKey.publicKey.rawRepresentation == pending.request.publicKey else { throw failure("The device pairing key could not be verified.") }
        var recipient = try HPKE.Recipient(privateKey: privateKey, ciphersuite: .Curve25519_SHA256_ChachaPoly,
            info: context + digest, encapsulatedKey: envelope.encapsulatedKey)
        let plaintext = try recipient.open(envelope.ciphertext, authenticating: encode(header))
        let session = try decoder.decode(ChatGPTDeviceSession.self, from: plaintext)
        guard session.requestID == pending.request.id, session.targetHostID == hostID, session.requestDigest == digest else {
            throw failure("The encrypted connection did not match this device's request.")
        }
        try validateSession(session.registration, request: pending.request, now: now)
        return (session, header.expiresAt)
    }

    static func validateSession(_ registration: ChatGPTRegistration, request: ChatGPTDevicePairingRequest, now: Date) throws {
        guard !registration.clientID.isEmpty, registration.clientID != "dynamic_agent_client", registration.clientID.utf8.count <= 512,
              let subject = registration.subject, !subject.isEmpty, subject.utf8.count <= 1024,
              let tokens = registration.tokens, !tokens.accessToken.isEmpty, tokens.accessToken.utf8.count <= 16384,
              let refresh = tokens.refreshToken, !refresh.isEmpty, refresh.utf8.count <= 16384,
              let identity = tokens.idToken, !identity.isEmpty, identity.utf8.count <= 32768,
              tokens.expiresAt > now.addingTimeInterval(60), tokens.scopes.contains("chatgpt.tokens.use.direct"),
              request.expectedClientID == nil || request.expectedClientID == registration.clientID,
              request.expectedSubject == nil || request.expectedSubject == subject else {
            throw failure("The connection did not authorize the expected ChatGPT account and plan. Your previous connection was kept.")
        }
    }
}

// These files contain only a public request or recipient-bound ciphertext.
// The pairing private key and plaintext session never leave Keychain memory.
enum ChatGPTPairingFiles {
    static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ChatGPT Pairing", isDirectory: true)
    }
    static var requestURL: URL { directory.appendingPathComponent("Request.json") }
    static var authorizationURL: URL { directory.appendingPathComponent("Authorization.json") }
    static func writeRequest(_ request: ChatGPTDevicePairingRequest) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        #if os(iOS)
        try request.encoded().write(to: requestURL, options: [.atomic, .completeFileProtection])
        #else
        try request.encoded().write(to: requestURL, options: .atomic)
        #endif
    }
    static func readAuthorization() throws -> Data? {
        let url = authorizationURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= 131072 else {
            throw ChatGPTDevicePairing.failure("The received encrypted connection file is invalid or too large.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: 131073), data.count <= 131072 else {
            throw ChatGPTDevicePairing.failure("The received encrypted connection file is too large.")
        }
        return data
    }
    static func clear() {
        try? FileManager.default.removeItem(at: requestURL)
        try? FileManager.default.removeItem(at: authorizationURL)
    }
}
