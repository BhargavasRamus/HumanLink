import Foundation
import CryptoKit
import Security

enum AppRuntime {
    static var isLocalTesting: Bool {
        #if LOCAL_DEVELOPMENT && os(macOS)
        true
        #else
        false
        #endif
    }

    @MainActor static func makeJournal() -> Journal {
        #if LOCAL_DEVELOPMENT && os(macOS)
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HumanTrailLocal", isDirectory: true)
        return Journal(directory: directory, keys: LocalJournalKeys(), deferOpening: true)
        #else
        return Journal(deferOpening: true)
        #endif
    }

    @MainActor static func makeChatGPT() -> ChatGPTConnection {
        #if LOCAL_DEVELOPMENT && os(macOS)
        return ChatGPTConnection(credentials: LocalConnectionCredentials(), legacyURL: nil, deferOpening: true)
        #else
        return ChatGPTConnection(deferOpening: true)
        #endif
    }

    @MainActor static func unlockJournal(_ journal: Journal) {
        journal.unlockForPrivacy()
        #if LOCAL_DEVELOPMENT && os(macOS)
        seedExamples(in: journal)
        #endif
    }

    #if LOCAL_DEVELOPMENT && os(macOS)
    @MainActor private static func seedExamples(in journal: Journal) {
        guard journal.isReady, journal.entries.count == 1, journal.entries[0].isBlank,
              journal.groups.isEmpty, journal.threads.isEmpty else { return }
        let group = JournalGroup(name: "Local examples")
        var river = Entry()
        river.title = "Sample · Riverbank observations"
        river.question = "What changes along the river after the rains?"
        river.bodyText = "A sample note for local testing.\nThe waterline rises after heavy rain. People gather along the river as the season changes.\nTry editing this page, adding an image, or drawing with the pen."
        river.groupID = group.id
        var rain = Entry()
        rain.title = "Sample · Rainfall records"
        rain.question = "When does the waterline rise?"
        rain.bodyText = "A sample note for local testing. The heaviest rainfall comes before the river reaches its seasonal high point."
        rain.groupID = group.id
        var festival = Entry()
        festival.title = "Sample · River festival"
        festival.question = "Why do people gather after the rains?"
        festival.bodyText = "A sample note for local testing. The annual gathering follows the rainy season and celebrates the river."
        festival.groupID = group.id
        journal.groups = [group]
        journal.entries = [river, rain, festival]
        journal.threads = [
            JournalThread(sourceID: river.id, targetID: festival.id, explanation: "Both describe seasonal traditions along the river.", status: .manual),
            JournalThread(sourceID: river.id, targetID: rain.id, explanation: "Sample suggestion: rainfall explains the changing waterline.", status: .aiRecommended)
        ]
        journal.save()
    }
    #endif
}

#if LOCAL_DEVELOPMENT && os(macOS)
// Only the explicitly selected local build uses the Mac login Keychain. It has
// separate services, bundle ID and journal directory, and never requests cloud keys.
// The shipping builds retain their original protected Keychain implementation.
private struct LocalLoginKeychain {
    let service: String
    let account: String
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecUseDataProtectionKeychain as String: false]
    }

    func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw failure(status) }
        return data
    }

    func insert(_ data: Data) throws -> Data {
        var item = query
        item[kSecValueData as String] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw failure(status) }
        guard let stored = try read() else { throw failure(errSecItemNotFound) }
        return stored
    }

    func write(_ data: Data) throws {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            let stored = try insert(data)
            if stored != data { try write(data) }
        } else if status != errSecSuccess { throw failure(status) }
    }

    private func failure(_ status: OSStatus) -> JournalStorageError {
        .problem("The local test build could not access the Mac login Keychain (\(status)). Unlock the login Keychain and try again.")
    }
}

private struct LocalJournalKeys: JournalKeyStore {
    func key(id: String, synchronizable: Bool, create: Bool) throws -> SymmetricKey {
        guard !synchronizable else { throw JournalStorageError.problem("iCloud is off in the local test build.") }
        let item = LocalLoginKeychain(service: "private.humantrail.local.journal-keys.v1", account: id)
        if let data = try item.read() {
            guard data.count == 32 else { throw JournalStorageError.problem("The local test journal key could not be read. The saved journal was kept.") }
            return SymmetricKey(data: data)
        }
        guard create else { throw JournalStorageError.problem("The local test journal key is missing. The saved journal was kept.") }
        let data = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let stored = try item.insert(data)
        guard stored.count == 32 else { throw JournalStorageError.problem("The local test journal key could not be verified.") }
        return SymmetricKey(data: stored)
    }
}

private struct LocalConnectionCredentials: ConnectionCredentialStore {
    private var item: LocalLoginKeychain { LocalLoginKeychain(service: "private.humantrail.local.chatgpt.v1", account: "connection") }
    func read() throws -> Data? { try item.read() }
    func write(_ data: Data) throws { try item.write(data) }
}
#endif
