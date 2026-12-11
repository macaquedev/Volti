import Foundation
import Security

enum DropboxCredentialStore {
    private static let service = "com.macaque.Volti.dropbox"
    private static let accountsKey = "dropbox.accounts"

    static func refreshToken(for accountID: String) -> String? {
        var query = baseQuery(accountID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func saveRefreshToken(_ token: String, for accountID: String) throws {
        SecItemDelete(baseQuery(accountID) as CFDictionary)
        var attributes = baseQuery(accountID)
        attributes[kSecValueData as String] = Data(token.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw DropboxError.keychain(status) }
    }

    static func deleteRefreshToken(for accountID: String) {
        SecItemDelete(baseQuery(accountID) as CFDictionary)
    }

    static func loadAccounts() -> [DropboxAccount] {
        guard let data = UserDefaults.standard.data(forKey: accountsKey) else { return [] }
        return (try? JSONDecoder().decode([DropboxAccount].self, from: data)) ?? []
    }

    static func saveAccounts(_ accounts: [DropboxAccount]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: accountsKey)
    }

    private static func baseQuery(_ accountID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: accountID]
    }
}
