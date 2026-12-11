import Foundation

private final class LocalConnections: ConnectionCredentialStore {
    var data: Data?
    var failWrites = false
    func read() throws -> Data? { data }
    func write(_ value: Data) throws {
        if failWrites { throw CredentialStoreError.problem("Fixture local failure") }
        data = value
    }
}
private final class SharedConnections: SharedAICredentialStore {
    var records: [String: SharedAIRecord] = [:]
    var failRead = false
    var failWrite = false
    func readAll() throws -> [SharedAIRecord] {
        if failRead { throw CredentialStoreError.problem("Fixture shared read failure") }
        return Array(records.values)
    }
    func write(_ record: SharedAIRecord) throws {
        if failWrite { throw CredentialStoreError.problem("Fixture shared write failure") }
        records[record.id] = record
    }
}

private final class SyncClock {
    private var time: TimeInterval = 1_700_000_000
    func now() -> Date { time += 1; return Date(timeIntervalSince1970: time) }
}

@main struct JournalConnectionSyncChecks {
    @MainActor static func main() throws {
        let clock = SyncClock()
        let shared = SharedConnections(), macLocal = LocalConnections(), phoneLocal = LocalConnections()
        var original = ChatGPTStore()
        original.hostID = "urn:uuid:fixture-mac"
        original.registrations = [ChatGPTRegistration(clientID: "oaiapp_fixture", subject: "fixture-subject", email: "fixture@example.invalid",
            tokens: ChatGPTTokens(accessToken: "fixture-access-local-only", refreshToken: "fixture-refresh-local-only", idToken: "fixture-id-local-only",
                expiresAt: .distantFuture, scopes: ["chatgpt.tokens.use.direct"]))]
        original.selectedID = "oaiapp_fixture"
        original.chatGPTModels = ["oaiapp_fixture": "fixture-chat-model"]
        macLocal.data = try JSONEncoder().encode(original)
        let mac = ChatGPTConnection(credentials: macLocal, legacyURL: nil, sharedCredentials: shared, syncNow: clock.now)
        precondition(mac.ready && shared.records.count == 1)
        let encodedShared = String(decoding: try JSONEncoder().encode(Array(shared.records.values)), as: UTF8.self)
        for secret in ["fixture-access-local-only", "fixture-refresh-local-only", "fixture-id-local-only", "urn:uuid:fixture-mac", "accessToken", "refreshToken", "idToken", "hostID"] {
            precondition(!encodedShared.contains(secret), "A shared registration must not contain OAuth credentials or a copied host ID")
        }
        let phone = ChatGPTConnection(credentials: phoneLocal, legacyURL: nil, sharedCredentials: shared, syncNow: clock.now)
        precondition(phone.accounts.count == 1 && phone.activeID == "oaiapp_fixture" && !phone.ready)
        var phoneState = try JSONDecoder().decode(ChatGPTStore.self, from: phoneLocal.data!)
        precondition(phoneState.hostID != original.hostID && phoneState.registrations[0].tokens == nil)
        precondition(phone.currentModel == "fixture-chat-model")
        let phoneHost = phoneState.hostID
        let apiID = try mac.saveAPIAccount(provider: .gemini, label: "Fixture project", model: "fixture-model", key: "fixture-api-key")
        phone.refreshSharedConnections()
        precondition(phone.apiAccounts.contains { $0.id == apiID })
        precondition(phone.provider == .chatGPT && !phone.ready, "Import must not silently change the billed provider")
        phone.selectProvider(.gemini)
        precondition(!phone.ready, "An imported key requires explicit account selection")
        phone.selectAPIAccount(apiID)
        precondition(phone.ready && phone.selectedAPIAccount?.label == "Fixture project")
        phoneState = try JSONDecoder().decode(ChatGPTStore.self, from: phoneLocal.data!)
        precondition(phoneState.apiCredentials?.first?.key == "fixture-api-key" && phoneState.hostID == phoneHost)
        try mac.saveAPIAccount(id: apiID, provider: .gemini, label: "Renamed project", model: "fixture-new-model", key: "fixture-rotated-key")
        phone.refreshSharedConnections()
        precondition(phone.selectedAPIAccount?.label == "Renamed project" && phone.currentModel == "fixture-new-model")
        phoneState = try JSONDecoder().decode(ChatGPTStore.self, from: phoneLocal.data!)
        precondition(phoneState.apiCredentials?.first?.key == "fixture-rotated-key")
        let macState = try JSONDecoder().decode(ChatGPTStore.self, from: macLocal.data!)
        precondition(macState.hostID == original.hostID && macState.registrations[0].tokens?.refreshToken == "fixture-refresh-local-only")
        // An offline device with unchanged cached data must honor a tombstone.
        let stalePhone = phoneState
        mac.removeAPIAccount(apiID)
        phone.refreshSharedConnections()
        precondition(!phone.ready && phone.apiAccounts.isEmpty)
        let restored = try SharedAIConnections.reconcile(local: stalePhone, remote: shared.readAll())
        precondition(restored.apiCredentials?.isEmpty == true)
        precondition(restored.sharedProfiles?.first(where: { $0.id == "api:\(apiID.uuidString)" })?.profile == nil)
        // Distinct, concurrent creations survive; a failed cloud read cannot erase local keys.
        shared.failRead = true
        let phoneAPI = try phone.saveAPIAccount(provider: .claude, label: "Phone project", model: "fixture-phone", key: "fixture-phone-key")
        let macAPI = try mac.saveAPIAccount(provider: .openAI, label: "Mac project", model: "fixture-mac", key: "fixture-mac-key")
        precondition(phone.ready && phone.sharingStatus.contains("waiting"))
        shared.failRead = false
        mac.refreshSharedConnections(); phone.refreshSharedConnections(); mac.refreshSharedConnections()
        precondition(Set(mac.apiAccounts.map(\.id)) == [phoneAPI, macAPI])
        precondition(Set(phone.apiAccounts.map(\.id)) == [phoneAPI, macAPI])
        // A failed cloud read must not restamp an old key after a newer remote
        // rotation. The pending local edit keeps its save-time revision.
        phone.selectProvider(.claude); phone.selectAPIAccount(phoneAPI)
        shared.failRead = true
        try phone.saveAPIAccount(id: phoneAPI, provider: .claude, label: "Offline rename", model: "fixture-phone", key: "")
        shared.failRead = false
        try mac.saveAPIAccount(id: phoneAPI, provider: .claude, label: "Rotated remotely", model: "fixture-phone", key: "fixture-newest-key")
        phone.refreshSharedConnections()
        let recovered = try JSONDecoder().decode(ChatGPTStore.self, from: phoneLocal.data!)
        precondition(recovered.apiCredentials?.first { $0.account.id == phoneAPI }?.key == "fixture-newest-key")
        precondition(phone.selectedAPIAccount?.label == "Rotated remotely")
        // A failed read during another pending rename must also honor a newer deletion.
        let extra = try phone.saveAPIAccount(provider: .gemini, label: "To remove", model: "fixture-remove", key: "fixture-delete-key")
        mac.refreshSharedConnections()
        shared.failRead = true
        try phone.saveAPIAccount(id: extra, provider: .gemini, label: "Pending rename", model: "fixture-remove", key: "")
        shared.failRead = false
        mac.removeAPIAccount(extra)
        phone.refreshSharedConnections()
        precondition(!phone.apiAccounts.contains { $0.id == extra })
        phone.selectProvider(.claude); phone.selectAPIAccount(phoneAPI)
        // A failed upload checkpoints local revisions and is retried on unlock.
        shared.failWrite = true
        try phone.saveAPIAccount(id: phoneAPI, provider: .claude, label: "Phone revised", model: "fixture-phone", key: "")
        precondition(phone.selectedAPIAccount?.label == "Phone revised" && phone.sharingStatus.contains("waiting"))
        shared.failWrite = false
        phone.lockForPrivacy()
        precondition(phone.apiAccounts.isEmpty && phone.accounts.isEmpty && !phone.ready)
        phone.unlockForPrivacy(); mac.refreshSharedConnections()
        precondition(mac.apiAccounts.first { $0.id == phoneAPI }?.label == "Phone revised")
        // Local failure cannot publish an uncommitted secret or remove a shared key.
        let before = shared.records
        phoneLocal.failWrites = true
        do {
            try phone.saveAPIAccount(id: phoneAPI, provider: .claude, label: "Uncommitted", model: "fixture-phone", key: "fixture-uncommitted-key")
            preconditionFailure("Local save should fail")
        } catch {}
        precondition(shared.records == before)
        phoneLocal.failWrites = false
        // A foreign subject must never inherit this device's renewable session.
        var foreign = try shared.readAll().first { $0.id == "chatgpt:oaiapp_fixture" }!
        foreign.profile = .chatGPT(SharedChatGPTIdentity(clientID: "oaiapp_fixture", subject: "different-subject", model: nil))
        foreign.modifiedAt = Date().addingTimeInterval(100)
        do {
            _ = try SharedAIConnections.reconcile(local: macState, remote: [foreign])
            preconditionFailure("Identity collision should be rejected")
        } catch {}
        // Immutable physical revisions survive a delayed, older writer. The
        // latest reducer selects the winner regardless of arrival order.
        var older = foreign
        older.modifiedAt = foreign.modifiedAt.addingTimeInterval(-1)
        older.revision = UUID().uuidString
        precondition(SharedAIKeychain.itemAccount(older) != SharedAIKeychain.itemAccount(foreign))
        let lateOlder = try SharedAIConnections.latest([foreign, older])
        precondition(lateOlder == [foreign])
        let earlyOlder = try SharedAIConnections.latest([older, foreign])
        precondition(earlyOlder == [foreign])
        var ambiguous = foreign
        ambiguous.profile = nil
        do {
            _ = try SharedAIConnections.latest([foreign, ambiguous])
            preconditionFailure("A reused revision with different data must fail")
        } catch {}
        // Device clock rollback cannot lose an intentional local key edit.
        var edited = macState
        edited.apiCredentials?[0].account.label = "Clock rollback edit"
        let clockResult = try SharedAIConnections.reconcile(local: edited, remote: macState.sharedProfiles ?? [], now: .distantPast)
        precondition(clockResult.apiCredentials?.first?.account.label == "Clock rollback edit")
        print("Shared connection checks passed: key rotation, two-device merge, tombstones, identity/session isolation, local failure and retry.")
    }
}
