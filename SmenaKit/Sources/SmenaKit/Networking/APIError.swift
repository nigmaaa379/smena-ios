import Foundation

/// Ошибка конкретного поля формы — показывается рядом с полем.
public struct FieldError: Codable, Sendable, Equatable, Hashable {
    public var field: String
    public var message: String

    public init(field: String, message: String) {
        self.field = field
        self.message = message
    }
}

public enum APIError: Error, Sendable, Equatable {
    /// Ответ сервера с кодом ошибки из конверта `{"error": ...}`.
    case server(status: Int, code: String, message: String, details: [FieldError])
    /// Нет сети, таймаут, TLS и т. п.
    case transport(String)
    /// Ответ не соответствует ожидаемому формату.
    case decoding(String)

    public var status: Int? {
        if case let .server(status, _, _, _) = self { return status }
        return nil
    }

    public var code: String? {
        if case let .server(_, code, _, _) = self { return code }
        return nil
    }

    public var fieldErrors: [String: String] {
        guard case let .server(_, _, _, details) = self else { return [:] }
        return Dictionary(details.map { ($0.field, $0.message) }, uniquingKeysWith: { first, _ in first })
    }

    /// Сессия недействительна — нужно войти заново.
    public var isUnauthorized: Bool { status == 401 }

    public var needsRegistration: Bool { code == "registration_required" }
}

extension APIError: LocalizedError {
    public var errorDescription: String? { userMessage }

    /// Текст для пользователя. Серверные сообщения уже безопасны и на русском.
    public var userMessage: String {
        switch self {
        case let .server(_, _, message, _):
            return message
        case .transport:
            return "Нет связи с сервером. Проверьте интернет и попробуйте ещё раз."
        case .decoding:
            return "Сервер ответил непонятно. Обновите приложение или попробуйте позже."
        }
    }
}

public extension Error {
    /// Сообщение для показа пользователю из любой ошибки.
    var userMessage: String {
        (self as? APIError)?.userMessage ?? "Что-то пошло не так. Попробуйте ещё раз."
    }
}
