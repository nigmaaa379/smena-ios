import Foundation

/// Проверка ссылок, которые приходят с сервера и открываются во внешних приложениях.
/// Подменённый или скомпрометированный сервер не должен открыть произвольную схему (`file:`, `sms:`,
/// universal link чужого приложения) или фишинговую страницу «оплаты».
public enum SafeLinks {
    /// Хосты платёжного партнёра (ЮKassa): страница оплаты открывается только на них и их поддоменах.
    public static let paymentHosts: Set<String> = ["yoomoney.ru", "yookassa.ru"]

    /// Страницы входа Яндекс ID и VK ID.
    public static let oauthHosts: Set<String> = ["oauth.yandex.ru", "id.vk.com"]

    private static let telegramHosts: Set<String> = ["t.me", "telegram.me"]

    /// Отладочная сборка принимает любой HTTPS-адрес оплаты (тестовый платёжный провайдер бота).
    public static var allowsTestPaymentHosts: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// Ссылка на бота для входа: `tg://resolve?domain=…` или `https://t.me/<бот>…`.
    public static func isTelegramLink(_ url: URL?) -> Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), parts.user == nil, parts.password == nil else { return false }
        switch scheme {
        case "tg":
            guard parts.host?.lowercased() == "resolve", parts.path.isEmpty || parts.path == "/" else { return false }
            return parts.queryItems?.first(where: { $0.name == "domain" })?.value.map(isBotName) ?? false
        case "https":
            guard let host = parts.host?.lowercased(), telegramHosts.contains(host), parts.port == nil else { return false }
            let first = parts.path.split(separator: "/").first.map(String.init) ?? ""
            return isBotName(first)
        default:
            return false
        }
    }

    /// Страница оплаты: только HTTPS на хостах `paymentHosts`.
    /// `allowAnyHTTPSHost` — для отладочных сборок с тестовым платёжным провайдером.
    public static func isPaymentURL(_ url: URL?, allowAnyHTTPSHost: Bool = false) -> Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              var host = parts.host?.lowercased(), !host.isEmpty else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        if allowAnyHTTPSHost { return !host.isEmpty }
        return paymentHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Страница входа провайдера: только HTTPS на `oauthHosts` без нестандартного порта.
    /// `allowAnyHost` — для отладочных сборок, где тестовый сервер сам изображает провайдера
    /// (в том числе по HTTP в локальной сети).
    public static func isOAuthURL(_ url: URL?, allowAnyHost: Bool = false) -> Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), parts.user == nil, parts.password == nil,
              var host = parts.host?.lowercased(), !host.isEmpty else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        if allowAnyHost { return (scheme == "https" || scheme == "http") && !host.isEmpty }
        return scheme == "https" && parts.port == nil && oauthHosts.contains(host)
    }

    /// Путь страницы ввода карты для выплат на сервере API.
    public static let cardFormPath = "/api/v1/wallet/card-form/"

    /// Страница ввода карты для выплат: тот же хост и порт, что у API (`apiBase`), путь `cardFormPath`.
    /// HTTP допускается, только если сам API по HTTP (`allowHTTP` — отладочные сборки с сервером в локальной сети).
    public static func isCardFormURL(_ url: URL?, apiBase: URL, allowHTTP: Bool = false) -> Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let api = URLComponents(url: apiBase, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), parts.user == nil, parts.password == nil,
              parts.percentEncodedQuery == nil, parts.percentEncodedFragment == nil else { return false }
        guard scheme == "https" || (allowHTTP && scheme == "http" && api.scheme?.lowercased() == "http") else { return false }
        func normalized(_ host: String?) -> String? {
            guard var host = host?.lowercased(), !host.isEmpty else { return nil }
            if host.hasSuffix(".") { host.removeLast() }
            return host
        }
        guard let host = normalized(parts.host), host == normalized(api.host), parts.port == api.port else { return false }
        let path = parts.percentEncodedPath
        guard path.hasPrefix(cardFormPath) else { return false }
        let nonce = path.dropFirst(cardFormPath.count)
        return (16...128).contains(nonce.count)
            && nonce.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    private static func isBotName(_ name: String) -> Bool {
        (3...64).contains(name.count) && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }
}
