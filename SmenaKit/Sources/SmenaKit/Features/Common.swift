import Foundation

/// Короткое сообщение-подтверждение или ошибка поверх экрана.
public struct Notice: Identifiable, Equatable, Sendable {
    public enum Style: Sendable {
        case success
        case info
        case error
    }

    public let id: UUID
    public var text: String
    public var style: Style

    public init(_ text: String, style: Style = .success) {
        id = UUID()
        self.text = text
        self.style = style
    }

    public static func error(_ error: Error) -> Notice { Notice(error.userMessage, style: .error) }
}

/// Выполняет запрос и превращает ошибку в текст. Отмену задачи (уход с экрана) молча игнорирует.
@MainActor
func attempt<T: Sendable>(_ operation: () async throws -> T, onError: (Error) -> Void) async -> T? {
    do {
        return try await operation()
    } catch is CancellationError {
        return nil
    } catch {
        onError(error)
        return nil
    }
}

/// Связывает HTTP-клиент с приложением: клиент сообщает об истёкшей сессии, приложение показывает вход.
@MainActor
public final class SessionRelay {
    public var onUnauthorized: (() -> Void)?

    public nonisolated init() {}

    public func fire() {
        onUnauthorized?()
    }
}
