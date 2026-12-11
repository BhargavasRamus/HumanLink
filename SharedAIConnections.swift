import Foundation
import Security

// Only the stable registration is shared. Rotating OAuth credentials and the
// installation's host ID never cross devices or enter a shared record.
struct SharedChatGPTIdentity: Codable, Equatable {
    var clientID: String
    var subject: String
    var email: String?
    var model: String?
}

enum SharedAIProfile: Codable, Equatable {
    case api(AIProviderCredential)
    case chatGPT(SharedChatGPTIdentity)

    var id: String {
        switch self {
        case .api(let credential): "api:\(credential.account.id.uuidString)"
        case .chatGPT(let identity): "chatgpt:\(identity.clientID)"
        }
    }
}

struct SharedAIRecord: Codable, Equatable {
    var id: String
    var modifiedAt: Date
    var revision: String
    // Retain tombstones to prevent an offline device resurrecting a removed key.
    var profile: SharedAIProfile?

    func isNewer(than other: Self) -> Bool {
        modifiedAt == other.modifiedAt ? revision > other.revision : modifiedAt > other.modifiedAt
    }

    func validate() throws {
        guard id.utf8.count <= 512, UUID(uuidString: revision) != nil,
              modifiedAt.timeIntervalSince1970.isFinite else { throw Self.invalid() }
        guard let profile else { return }
        guard id == profile.id else { throw Self.invalid() }
        switch profile {
        case .api(let value):
            let validated = try AIProviderCredential.validated(id: value.account.id, provider: value.account.provider,
                label: value.account.label, model: value.account.model, baseURL: value.account.baseURL, key: value.key)
            guard validated == value else { throw Self.invalid() }
        case .chatGPT(let identity):
            guard !identity.clientID.isEmpty, identity.clientID != "dynamic_agent_client",
                  !identity.subject.isEmpty, identity.subject.utf8.count <= 1024,
                  (identity.email?.utf8.count ?? 0) <= 1024,
                  identity.model == nil || AIProviderCredential.validModel(identity.model!) else { throw Self.invalid() }
        }
    }

    private static func invalid() -> CredentialStoreError {
        .problem("A shared connection could not be verified. No shared changes were applied.")
    }
}

protocol SharedAICredentialStore {
    func readAll() throws -> [SharedAIRecord]
    func write(_ record: SharedAIRecord) throws
    func prune(keeping records: [SharedAIRecord]) throws
}

extension SharedAICredentialStore {
    func prune(keeping records: [SharedAIRecord]) throws {}
}

enum SharedAIConnections {
    // Immutable revisions prevent a delayed writer replacing a newer Keychain
    // value. Always reduce revisions before reconciling a device snapshot.
    static func latest(_ records: [SharedAIRecord]) throws -> [SharedAIRecord] {
        var latest: [String: SharedAIRecord] = [:]
        for record in records {
            try record.validate()
            if let existing = latest[record.id] {
                if existing.revision == record.revision, existing != record {
                    throw CredentialStoreError.problem("A shared connection revision could not be verified.")
                }
                if !record.isNewer(than: existing) { continue }
            }
            latest[record.id] = record
        }
        return latest.values.sorted { $0.id < $1.id }
    }

    static func recordLocalChanges(_ local: ChatGPTStore, now: Date = Date()) throws -> ChatGPTStore {
        var result = local
        let cached = local.sharedProfiles ?? []
        for record in cached { try record.validate() }
        guard Set(cached.map(\.id)).count == cached.count else {
            throw CredentialStoreError.problem("Duplicate shared connections were found. No changes were applied.")
        }
        let previous = Dictionary(uniqueKeysWithValues: cached.map { ($0.id, $0) })
        var profiles = (local.apiCredentials ?? []).map(SharedAIProfile.api)
        profiles += local.registrations.compactMap { registration in
            guard let subject = registration.subject else { return nil }
            let model = local.chatGPTModels?[registration.clientID]
            return .chatGPT(SharedChatGPTIdentity(clientID: registration.clientID, subject: subject,
                email: registration.email, model: model?.isEmpty == false ? model : nil))
        }
        guard Set(profiles.map(\.id)).count == profiles.count else {
            throw CredentialStoreError.problem("Duplicate local connections were found. No changes were applied.")
        }
        let current = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        var records = previous
        // Advance beyond observed revisions if the device clock has moved back.
        let observed = cached.map(\.modifiedAt).max() ?? .distantPast
        let nextObserved = Date(timeIntervalSinceReferenceDate: observed.timeIntervalSinceReferenceDate.nextUp)
        let editDate = max(now, nextObserved)
        for profile in profiles where previous[profile.id]?.profile != profile {
            records[profile.id] = SharedAIRecord(id: profile.id, modifiedAt: editDate,
                revision: UUID().uuidString, profile: profile)
        }
        for record in cached where record.profile != nil && current[record.id] == nil {
            records[record.id] = SharedAIRecord(id: record.id, modifiedAt: editDate,
                revision: UUID().uuidString, profile: nil)
        }
        result.sharedProfiles = records.values.sorted { $0.id < $1.id }
        return result
    }

    static func reconcile(local: ChatGPTStore, remote: [SharedAIRecord], now: Date = Date()) throws -> ChatGPTStore {
        var result = try recordLocalChanges(local, now: now)
        for record in remote { try record.validate() }
        guard Set(remote.map(\.id)).count == remote.count else {
            throw CredentialStoreError.problem("Duplicate shared connections were found. No changes were applied.")
        }
        var records = Dictionary(uniqueKeysWithValues: (result.sharedProfiles ?? []).map { ($0.id, $0) })
        for record in remote {
            if let existing = records[record.id], !record.isNewer(than: existing) { continue }
            records[record.id] = record
        }
        let merged = records.values.sorted { $0.id < $1.id }
        for record in merged { try record.validate() }
        // A remote registration must never acquire another subject's local tokens.
        for record in merged {
            guard case .chatGPT(let identity) = record.profile,
                  let existing = local.registrations.first(where: { $0.clientID == identity.clientID }) else { continue }
            guard existing.subject == identity.subject || (existing.subject == nil && existing.tokens == nil) else {
                throw CredentialStoreError.problem("A shared ChatGPT identity does not match this device's connection. No shared changes were applied.")
            }
        }
        result.apiCredentials = merged.compactMap { if case .api(let credential) = $0.profile { return credential }; return nil }
        for record in merged {
            guard case .chatGPT(let identity) = record.profile else { continue }
            if let index = result.registrations.firstIndex(where: { $0.clientID == identity.clientID }) {
                result.registrations[index].subject = identity.subject
                result.registrations[index].email = identity.email
            } else {
                result.registrations.append(ChatGPTRegistration(clientID: identity.clientID, subject: identity.subject, email: identity.email))
            }
            if result.chatGPTModels == nil { result.chatGPTModels = [:] }
            result.chatGPTModels?[identity.clientID] = identity.model
        }
        // Provider/account selection is local and never silently switches billing.
        // A user explicitly chooses an imported API connection before its first use.
        if result.selectedID == nil, result.registrations.count == 1 { result.selectedID = result.registrations[0].clientID }
        result.sharedProfiles = merged
        return result
    }
}

struct SharedAIKeychain: SharedAICredentialStore {
    let accessGroup: String

    static func configured(bundle: Bundle = .main) -> Self? {
        guard let value = bundle.object(forInfoDictionaryKey: "HumanTrailAIKeychainGroup") as? String,
              !value.isEmpty, !value.contains("$("), value.contains(".private.humantrail.ai-connections") else { return nil }
        // Ad-hoc and unsigned builds must not advertise working sharing.
        guard (bundle.object(forInfoDictionaryKey: "HumanTrailAISharingEnabled") as? String) == "YES" ||
              (bundle.object(forInfoDictionaryKey: "HumanTrailAISharingEnabled") as? Bool) == true else { return nil }
        return Self(accessGroup: value)
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "private.humantrail.ai-connections.shared.v1",
         kSecAttrAccessGroup as String: accessGroup,
         kSecAttrSynchronizable as String: true,
         kSecUseDataProtectionKeychain as String: true]
    }

    private func readRevisions() throws -> [SharedAIRecord] {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]], items.count <= 10000 else { throw unavailable() }
        return try items.map { item in
            guard let data = item[kSecValueData as String] as? Data, data.count <= 32768,
                  let account = item[kSecAttrAccount as String] as? String else { throw unavailable() }
            let record = try JSONDecoder().decode(SharedAIRecord.self, from: data)
            try record.validate()
            guard Self.itemAccount(record) == account else { throw unavailable() }
            return record
        }
    }

    static func itemAccount(_ record: SharedAIRecord) -> String { "\(record.id)#\(record.revision)" }

    func readAll() throws -> [SharedAIRecord] {
        try SharedAIConnections.latest(readRevisions())
    }

    func write(_ record: SharedAIRecord) throws {
        try record.validate()
        let data = try JSONEncoder().encode(record)
        guard data.count <= 32768 else { throw unavailable() }
        var itemQuery = query
        itemQuery[kSecAttrAccount as String] = Self.itemAccount(record)
        var item = itemQuery
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw unavailable() }
        // A revision is immutable. Verify an existing item instead of updating it.
        itemQuery[kSecReturnData as String] = true
        itemQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        var stored: CFTypeRef?
        guard SecItemCopyMatching(itemQuery as CFDictionary, &stored) == errSecSuccess,
              let stored = stored as? Data,
              try JSONDecoder().decode(SharedAIRecord.self, from: stored) == record else { throw unavailable() }
    }

    func prune(keeping records: [SharedAIRecord]) throws {
        let observed = try readRevisions()
        let verified = Set(observed.map(Self.itemAccount))
        let keep = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        for old in observed {
            guard let newer = keep[old.id], newer.isNewer(than: old),
                  verified.contains(Self.itemAccount(newer)) else { continue }
            // Delete only this observed immutable item, after confirming the
            // replacement exists. Unseen in-flight revisions remain untouched.
            var oldQuery = query
            oldQuery[kSecAttrAccount as String] = Self.itemAccount(old)
            let status = SecItemDelete(oldQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw unavailable() }
        }
    }

    private func unavailable() -> CredentialStoreError {
        .problem("Unlock this device and check that both builds use the same signed Keychain Sharing group.")
    }
}
