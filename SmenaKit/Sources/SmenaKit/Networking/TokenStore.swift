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
import os
import Security

/// Токен в Keychain: доступен после первой разблокировки, не попадает в резервные копии
/// и не переносится на другое устройство.
public actor KeychainTokenStore: TokenStore {
    private let service: String
    private let account = "session"
    /// Последний сохранённый токен — если запись в Keychain не удалась, вход всё равно работает до перезапуска.
    private var memory: SessionToken?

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
              let data = item as? Data else { return memory }
        return (try? SmenaJSON.decoder().decode(SessionToken.self, from: data)) ?? memory
    }

    /// Обновляет запись на месте (без «удалить и добавить»: при сбое добавления токен не теряется)
    /// и проверяет статус Keychain.
    public func save(_ token: SessionToken) {
        memory = token
        guard let data = try? SmenaJSON.encoder().encode(token) else { return }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item.merge(attributes) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess {
            Self.log.error("Keychain: не удалось сохранить токен, статус \(status, privacy: .public)")
        }
    }

    public func clear() {
        memory = nil
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            Self.log.error("Keychain: не удалось удалить токен, статус \(status, privacy: .public)")
        }
    }

    private static let log = Logger(subsystem: "ru.nasmenu.app", category: "keychain")
}
#endif
