import Foundation

/// Возврат из браузера после Яндекс ID или VK ID: `nasmenu://auth?login=<id>&code=<код>`
/// или `nasmenu://auth?login=<id>&error=cancelled|failed|expired`.
/// Код сам по себе бесполезен: обменять его можно только вместе с секретом, который хранит приложение.
public struct AuthRedirect: Sendable, Equatable {
    public static let scheme = "nasmenu"

    public var loginId: String
    public var code: String?
    public var error: String?

    public init(loginId: String, code: String?, error: String?) {
        self.loginId = loginId
        self.code = code
        self.error = error
    }

    public var isCancelled: Bool { error == "cancelled" }

    public static func parse(_ url: URL?, scheme: String = AuthRedirect.scheme) -> AuthRedirect? {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == scheme.lowercased(), parts.host?.lowercased() == "auth" else { return nil }
        var query: [String: String] = [:]
        for item in parts.queryItems ?? [] where query[item.name] == nil {
            if let value = item.value { query[item.name] = value }
        }
        guard let login = query["login"].flatMap(token) else { return nil }
        let code = query["code"].flatMap(token)
        let error = query["error"].flatMap(token)
        guard code != nil || error != nil else { return nil }
        return AuthRedirect(loginId: login, code: code, error: error)
    }

    private static func token(_ value: String) -> String? {
        guard (1...128).contains(value.count),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
        return value
    }
}
