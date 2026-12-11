import Foundation
import CryptoKit
import Security

private final class PairingCredentials: ConnectionCredentialStore {
    var data: Data?
    var failWrites = false
    var failNextReadAfterWrite = false
    var readFailures = 0
    var writesBeforeFailure: Int?
    func read() throws -> Data? {
        if readFailures > 0 { readFailures -= 1; throw CredentialStoreError.problem("Fixture readback failure") }
        return data
    }
    func write(_ value: Data) throws {
        if failWrites { throw CredentialStoreError.problem("Fixture Keychain failure") }
        if let remaining = writesBeforeFailure {
            guard remaining > 0 else { throw CredentialStoreError.problem("Fixture rollback failure") }
            writesBeforeFailure = remaining - 1
        }
        data = value
        if failNextReadAfterWrite { failNextReadAfterWrite = false; readFailures = 1 }
    }
}
private final class PairingFixture {
    let key = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!
    var lastBearer: String?
    var revoked: [String] = []
    var delay = false
    var nonce = ""
    var refreshCount = 0
    var failJWKS = false
    func b64(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    func jwk() -> [String: String] {
        let encoded = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data
        func der(_ data: Data, _ cursor: inout Int) -> Data {
            cursor += 1; var length = Int(data[cursor]); cursor += 1
            if length & 128 != 0 {
                let count = length & 127; length = 0
                for _ in 0..<count { length = (length << 8) | Int(data[cursor]); cursor += 1 }
            }
            let result = data.subdata(in: cursor..<(cursor + length)); cursor += length; return result
        }
        var cursor = 0; let sequence = der(encoded, &cursor); cursor = 0
        var modulus = der(sequence, &cursor)
        while modulus.count > 1 && modulus.first == 0 { modulus.removeFirst() }
        return ["kid": "pairing-fixture", "kty": "RSA", "n": b64(modulus), "e": b64(der(sequence, &cursor))]
    }
    func identity(client: String = "oaiapp_pairing", subject: String = "fixture-owner", nonce: String) throws -> String {
        let header = b64(try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "pairing-fixture"]))
        let payload = b64(try JSONSerialization.data(withJSONObject: ["iss": "https://auth.openai.com", "aud": client,
            "sub": subject, "email": "fixture@example.invalid", "nonce": nonce,
            "exp": Date().addingTimeInterval(3600).timeIntervalSince1970]))
        let message = header + "." + payload
        let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(message.utf8) as CFData, nil)! as Data
        return message + "." + b64(signature)
    }
    func registration(nonce: String, suffix: String = "phone", client: String = "oaiapp_pairing", subject: String = "fixture-owner") throws -> ChatGPTRegistration {
        ChatGPTRegistration(clientID: client, subject: subject, email: "fixture@example.invalid",
            tokens: ChatGPTTokens(accessToken: "fixture-access-" + suffix, refreshToken: "fixture-refresh-" + suffix,
                idToken: try identity(client: client, subject: subject, nonce: nonce), expiresAt: Date().addingTimeInterval(3500), scopes: ["chatgpt.tokens.use.direct"]))
    }
    func respond(_ request: URLRequest) throws -> Data {
        if delay { Thread.sleep(forTimeInterval: 0.1) }
        let object: [String: Any]
        switch request.url!.path {
        case "/.well-known/openid-configuration":
            object = ["issuer": "https://auth.openai.com", "jwks_uri": "https://auth.openai.com/pairing-jwks", "revocation_endpoint": "https://auth.openai.com/pairing-revoke"]
        case "/pairing-jwks": object = ["keys": failJWKS ? [] : [jwk()]]
        case "/v1/models":
            lastBearer = request.value(forHTTPHeaderField: "Authorization")
            object = ["models": [["slug": "fixture-model", "display_name": "Fixture model", "visibility": "list",
                "capability_metadata": String(repeating: "Fixture model catalog metadata.", count: 20000)]]]
        case "/api/accounts/oauth/token":
            refreshCount += 1
            object = ["access_token": "fixture-refreshed-phone", "refresh_token": "fixture-rotated-phone", "id_token": try identity(nonce: nonce),
                "token_type": "Bearer", "expires_in": 3600, "scope": "chatgpt.tokens.use.direct"]
        case "/pairing-revoke":
            revoked.append("called")
            object = [:]
        default: object = [:]
        }
        return try JSONSerialization.data(withJSONObject: object)
    }
}
private final class PairingProtocol: URLProtocol {
    static var fixture: PairingFixture!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let data = try Self.fixture.respond(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

@main struct JournalDevicePairingChecks {
    @MainActor static func main() async throws {
        let fixture = PairingFixture(); PairingProtocol.fixture = fixture
        func session() -> URLSession {
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [PairingProtocol.self]
            return URLSession(configuration: config)
        }
        func phone(_ credentials: PairingCredentials = PairingCredentials()) -> ChatGPTConnection {
            ChatGPTConnection(credentials: credentials, legacyURL: nil, sharedCredentials: nil, chatGPTSession: session())
        }
        let local = PairingCredentials(), device = phone(local)
        try device.beginDevicePairing(deviceName: "Fixture iPhone")
        let request = device.devicePairingRequest!
        let pending = try JSONDecoder().decode(ChatGPTStore.self, from: local.data!).pendingDevicePairing!
        let hostID = pending.request.hostID
        let encodedRequest = try request.encoded()
        let decodedRequest = try ChatGPTDevicePairingRequest.decode(encodedRequest)
        precondition(decodedRequest == request)
        precondition(request.verificationCode.split(separator: " ").count == 4)
        let grant = try fixture.registration(nonce: request.nonce)
        fixture.nonce = request.nonce
        let sealed = try ChatGPTDevicePairing.seal(registration: grant, model: "fixture-model", request: request)
        let exported = String(decoding: sealed, as: UTF8.self)
        for secret in [grant.tokens!.accessToken, grant.tokens!.refreshToken!, grant.tokens!.idToken!, pending.privateKey.base64EncodedString()] {
            precondition(!exported.contains(secret), "Export must contain ciphertext only")
            precondition(!String(decoding: encodedRequest, as: UTF8.self).contains(secret))
        }
        let reopened = phone(local)
        precondition(reopened.devicePairingRequest == request, "Pairing private state survives a protected relaunch")
        try await reopened.reviewDeviceAuthorization(sealed)
        precondition(!reopened.ready && reopened.deviceAccountReview?.label == "fixture@example.invalid")
        local.failWrites = true
        try rejects { try reopened.acceptDeviceAuthorization() }
        precondition(!reopened.ready && reopened.devicePairingRequest == request && reopened.deviceAccountReview != nil)
        local.failWrites = false
        try reopened.acceptDeviceAuthorization()
        precondition(reopened.ready && reopened.devicePairingRequest == nil && reopened.deviceAccountReview == nil)
        var state = try JSONDecoder().decode(ChatGPTStore.self, from: local.data!)
        precondition(state.hostID == hostID && state.pendingDevicePairing == nil && state.consumedDevicePairings == [request.id])
        precondition(state.registrations[0].tokens?.refreshToken == "fixture-refresh-phone")
        await reopened.refreshModels()
        precondition(fixture.lastBearer == "Bearer fixture-access-phone")
        // Refresh happens on the recipient and is saved with its own stable host ID.
        state.registrations[0].tokens?.expiresAt = .distantPast
        local.data = try JSONEncoder().encode(state)
        reopened.reloadCredentials(); await reopened.refreshModels()
        precondition(fixture.refreshCount == 1 && fixture.lastBearer == "Bearer fixture-refreshed-phone")
        state = try JSONDecoder().decode(ChatGPTStore.self, from: local.data!)
        precondition(state.hostID == hostID && state.registrations[0].tokens?.refreshToken == "fixture-rotated-phone")
        await rejectsAsync { try await reopened.reviewDeviceAuthorization(sealed) }
        await reopened.disconnect()
        await rejectsAsync { try await reopened.reviewDeviceAuthorization(sealed) }
        // Wrong recipient, request substitution, expired metadata and tampering fail.
        let stranger = try ChatGPTDevicePairing.create(hostID: "urn:uuid:\(UUID())", deviceName: "Other device", clientID: nil, subject: nil)
        try rejects { try ChatGPTDevicePairing.open(sealed, pending: stranger, hostID: stranger.request.hostID) }
        var altered = try JSONSerialization.jsonObject(with: sealed) as! [String: Any]
        altered["ciphertext"] = Data(repeating: 0, count: 256).base64EncodedString()
        try rejects { try ChatGPTDevicePairing.open(JSONSerialization.data(withJSONObject: altered), pending: pending, hostID: hostID) }
        try rejects { try ChatGPTDevicePairing.open(sealed, pending: pending, hostID: hostID, now: request.expiresAt.addingTimeInterval(1)) }
        try rejects { try ChatGPTDevicePairingRequest.decode(Data(repeating: 1, count: 8193)) }
        let bound = try ChatGPTDevicePairing.create(hostID: hostID, deviceName: "Bound device", clientID: "oaiapp_expected", subject: "fixture-owner")
        try rejects { try ChatGPTDevicePairing.seal(registration: grant, model: nil, request: bound.request) }
        // Nonce and identity signatures are verified again on recipient before review.
        for bad in [try fixture.registration(nonce: "wrong-nonce"), try fixture.registration(nonce: request.nonce, subject: "different-subject")] {
            let badLocal = PairingCredentials(), badPhone = phone(badLocal)
            var badState = ChatGPTStore(); badState.hostID = hostID; badState.pendingDevicePairing = pending
            badState.registrations = [ChatGPTRegistration(clientID: "oaiapp_pairing", subject: "fixture-owner")]
            badLocal.data = try JSONEncoder().encode(badState); badPhone.reloadCredentials()
            let envelope = try ChatGPTDevicePairing.seal(registration: bad, model: nil, request: request)
            await rejectsAsync { try await badPhone.reviewDeviceAuthorization(envelope) }
            precondition(!badPhone.ready && badPhone.deviceAccountReview == nil)
        }
        // Locking during verification cannot publish a review or connection.
        let delayedLocal = PairingCredentials(), delayedPhone = phone(delayedLocal)
        var delayedState = ChatGPTStore(); delayedState.hostID = hostID; delayedState.pendingDevicePairing = pending
        delayedLocal.data = try JSONEncoder().encode(delayedState); delayedPhone.reloadCredentials()
        fixture.delay = true
        let verification = Task { try await delayedPhone.reviewDeviceAuthorization(sealed) }
        await Task.yield(); delayedPhone.lockForPrivacy()
        do { try await verification.value; preconditionFailure("Late verification must fail after lock") } catch {}
        precondition(!delayedPhone.ready && delayedPhone.deviceAccountReview == nil && delayedPhone.devicePairingRequest == nil)
        fixture.delay = false
        // Source broker exports a newly issued session without replacing its own.
        let macLocal = PairingCredentials(); var macState = ChatGPTStore()
        let macRegistration = try fixture.registration(nonce: "mac-nonce", suffix: "mac")
        macState.registrations = [macRegistration]; macState.selectedID = macRegistration.clientID
        macState.chatGPTModels = [macRegistration.clientID: "fixture-model"]
        macLocal.data = try JSONEncoder().encode(macState)
        let mac = ChatGPTConnection(credentials: macLocal, legacyURL: nil, sharedCredentials: nil, chatGPTSession: session(), providerSessionFactory: session,
            authorizationForTesting: { previous, targetHost, nonce in
                precondition(previous?.clientID == macRegistration.clientID && targetHost == hostID && nonce == request.nonce)
                return grant
            })
        mac.authorizeDevice(request, verificationCode: "wrong-code")
        precondition(!mac.busy && mac.deviceAuthorization == nil)
        mac.authorizeDevice(request, verificationCode: request.verificationCode)
        while mac.busy { await Task.yield() }
        precondition(mac.deviceAuthorization != nil && mac.ready)
        let after = try JSONDecoder().decode(ChatGPTStore.self, from: macLocal.data!)
        precondition(after.registrations[0].tokens?.refreshToken == macRegistration.tokens?.refreshToken && after.hostID == macState.hostID)
        let sourceOpen = try ChatGPTDevicePairing.open(mac.deviceAuthorization!, pending: pending, hostID: hostID)
        precondition(sourceOpen.0.registration.tokens?.refreshToken == grant.tokens?.refreshToken)
        await mac.refreshModels()
        precondition(fixture.lastBearer == "Bearer fixture-access-mac")
        mac.lockForPrivacy(); precondition(mac.deviceAuthorization == nil)
        mac.unlockForPrivacy(); precondition(mac.deviceAuthorization != nil)
        // Verification failure after token issuance cleans only the new grant.
        func broker(_ storage: PairingCredentials) -> ChatGPTConnection {
            ChatGPTConnection(credentials: storage, legacyURL: nil, sharedCredentials: nil, chatGPTSession: session(), providerSessionFactory: session,
                authorizationForTesting: { _, _, _ in grant })
        }
        let failingLocal = PairingCredentials(); failingLocal.data = try JSONEncoder().encode(macState)
        let failingMac = broker(failingLocal)
        let revocationsBefore = fixture.revoked.count
        fixture.failJWKS = true
        failingMac.authorizeDevice(request, verificationCode: request.verificationCode)
        while failingMac.busy { await Task.yield() }
        fixture.failJWKS = false
        precondition(fixture.revoked.count == revocationsBefore + 1 && failingMac.deviceAuthorization == nil && failingMac.ready)
        // A successful write followed by a failed verification read rolls back
        // before cleanup; no revoked ciphertext can reappear on unlock.
        let rollbackLocal = PairingCredentials(); rollbackLocal.data = try JSONEncoder().encode(macState)
        let rollbackMac = broker(rollbackLocal)
        rollbackLocal.failNextReadAfterWrite = true
        rollbackMac.authorizeDevice(request, verificationCode: request.verificationCode)
        while rollbackMac.busy { await Task.yield() }
        precondition(rollbackMac.deviceAuthorization == nil)
        let rolledBack = try JSONDecoder().decode(ChatGPTStore.self, from: rollbackLocal.data!)
        precondition(rolledBack.outgoingDeviceAuthorization == nil)
        // If rollback cannot be confirmed, preserve the potentially durable
        // grant instead of leaving a revoked export for a later unlock.
        let uncertainLocal = PairingCredentials(); uncertainLocal.data = try JSONEncoder().encode(macState)
        let uncertainMac = broker(uncertainLocal)
        uncertainLocal.failNextReadAfterWrite = true; uncertainLocal.writesBeforeFailure = 1
        let beforeUncertain = fixture.revoked.count
        uncertainMac.authorizeDevice(request, verificationCode: request.verificationCode)
        while uncertainMac.busy { await Task.yield() }
        precondition(fixture.revoked.count == beforeUncertain && !uncertainMac.ready)
        uncertainLocal.writesBeforeFailure = nil
        uncertainMac.reloadCredentials()
        precondition(uncertainMac.ready && uncertainMac.deviceAuthorization != nil)
        // Cancellation after receiving the fresh grant must revoke that grant
        // in an uncancelled transport, while preserving the Mac session.
        let cancelledLocal = PairingCredentials(); cancelledLocal.data = try JSONEncoder().encode(macState)
        var grantReturned = false
        let cancelledMac = ChatGPTConnection(credentials: cancelledLocal, legacyURL: nil, sharedCredentials: nil,
            chatGPTSession: session(), providerSessionFactory: session,
            authorizationForTesting: { _, _, _ in grantReturned = true; return grant })
        let beforeCancelled = fixture.revoked.count
        fixture.delay = true
        cancelledMac.authorizeDevice(request, verificationCode: request.verificationCode)
        while !grantReturned { await Task.yield() }
        cancelledMac.cancelSignIn()
        while cancelledMac.busy { await Task.yield() }
        fixture.delay = false
        precondition(fixture.revoked.count == beforeCancelled + 1 && cancelledMac.ready && cancelledMac.deviceAuthorization == nil)
        print("Passed: encrypted device handoff, request binding, signature/nonce/account verification, replay/expiry/tampering rejection, atomic save retry, recipient refresh, privacy cancellation and unchanged Mac session.")
    }
    static func rejects<T>(_ operation: () throws -> T) throws {
        do { _ = try operation(); preconditionFailure("Invalid pairing operation must fail") } catch {}
    }
    static func rejectsAsync<T>(_ operation: () async throws -> T) async {
        do { _ = try await operation(); preconditionFailure("Invalid pairing operation must fail") } catch {}
    }
}
