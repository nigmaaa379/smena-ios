import Foundation

/// Адрес своего сервера API бота. HTTPS обязателен; HTTP разрешён только в локальной сети
/// (разработка: Mac с запущенным ботом и телефон в одной Wi-Fi-сети).
public enum ServerAddress {
    public static func parse(_ raw: String) -> Result<URL, FieldIssue> {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard var components = URLComponents(string: text), let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), host.contains(".") || host == "localhost",
              components.query == nil,
              components.fragment == nil, components.user == nil, components.password == nil,
              let url = Self.trimmingSlashes(&components) else {
            return .failure(FieldIssue(field: "server", message: "Введите адрес сервера, например https://api.example.ru"))
        }
        switch scheme {
        case "https":
            return .success(url)
        case "http" where isLocal(host):
            return .success(url)
        case "http":
            return .failure(FieldIssue(field: "server", message: "Нужен HTTPS. HTTP разрешён только для локальной сети."))
        default:
            return .failure(FieldIssue(field: "server", message: "Адрес должен начинаться с https://"))
        }
    }

    private static func trimmingSlashes(_ components: inout URLComponents) -> URL? {
        while components.path.hasSuffix("/") { components.path.removeLast() }
        return components.url
    }

    /// localhost, *.local и частные сети IPv4 (10/8, 172.16/12, 192.168/16).
    public static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host == "127.0.0.1" { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (192, 168): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}
