import Foundation
import Security

/// Where API keys live. A protocol so tests never touch the real Keychain.
public protocol SecretStore {
    func read(_ account: String) -> String?
    @discardableResult func save(_ value: String, for account: String) -> Bool
    @discardableResult func delete(_ account: String) -> Bool
}

/// Keys are kept in the user's login Keychain, never in config.json or anywhere else on disk.
public struct KeychainStore: SecretStore {
    public static let openRouterAccount = "openrouter-api-key"

    private let service: String

    public init(service: String = "com.bamcio.studiobridge") {
        self.service = service
    }

    private func query(_ account: String) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func read(_ account: String) -> String? {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public func save(_ value: String, for account: String) -> Bool {
        let data = Data(value.utf8)
        let update = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var item = query(account)
        item[kSecValueData as String] = data
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    public func delete(_ account: String) -> Bool {
        let status = SecItemDelete(query(account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// Keeps secrets in memory only. Used by tests.
public final class MemorySecretStore: SecretStore {
    private var values: [String: String] = [:]
    public init() {}
    public func read(_ account: String) -> String? { return values[account] }
    @discardableResult public func save(_ value: String, for account: String) -> Bool { values[account] = value; return true }
    @discardableResult public func delete(_ account: String) -> Bool { values[account] = nil; return true }
}
