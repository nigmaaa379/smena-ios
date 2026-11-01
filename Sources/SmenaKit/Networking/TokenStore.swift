import Foundation

/// Хранилище токена сессии. В приложении — Keychain, в тестах и демо — память.
public protocol TokenStore: Sendable {
    func load() async -> SessionToken?
    func save(_ token: SessionToken) async
    func clear() async
}

public actor MemoryTokenStore: TokenStore {
    private var token: SessionToken?

    public init(token: SessionToken? = nil) {
        self.token = token
    }

    public func load() -> SessionToken? { token }
    public func save(_ token: SessionToken) { self.token = token }
    public func clear() { token = nil }
}

#if canImport(Security)
import Security

/// Токен в Keychain: доступен после первой разблокировки, не попадает в резервные копии
/// и не переносится на другое устройство.
public actor KeychainTokenStore: TokenStore {
    private let service: String
    private let account = "session"

    public init(service: String) {
        self.service = service
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func load() -> SessionToken? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? SmenaJSON.decoder().decode(SessionToken.self, from: data)
    }

    public func save(_ token: SessionToken) {
        guard let data = try? SmenaJSON.encoder().encode(token) else { return }
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    public func clear() {
        SecItemDelete(query as CFDictionary)
    }
}
#endif
