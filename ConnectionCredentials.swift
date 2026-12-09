import Foundation
import Security

protocol ConnectionCredentialStore {
    func read() throws -> Data?
    func write(_ data: Data) throws
}

struct ConnectionKeychain: ConnectionCredentialStore {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "private.humantrail.chatgpt.v1",
         kSecAttrAccount as String: "connection",
         kSecAttrSynchronizable as String: false,
         kSecUseDataProtectionKeychain as String: true]
    }
    func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw unavailable() }
        return data
    }
    func write(_ data: Data) throws {
        let values = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem { status = SecItemUpdate(query as CFDictionary, values as CFDictionary) }
        }
        guard status == errSecSuccess else { throw unavailable() }
    }
    private func unavailable() -> CredentialStoreError {
        .problem("The secure ChatGPT connection is unavailable. Unlock this device and try again.")
    }
}

enum CredentialStoreError: LocalizedError {
    case problem(String)
    var errorDescription: String? { if case .problem(let message) = self { return message }; return nil }
}
