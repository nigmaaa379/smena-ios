import Foundation
import Observation

/// Вход через Telegram-бота: создаём вход, открываем бота, опрашиваем сервер до подтверждения.
/// Та же схема привязывает Telegram к уже открытому аккаунту (`purpose: .link`, итог — `onLinked`).
@Observable @MainActor
public final class LoginModel {
    public enum Purpose: Sendable {
        case signIn
        case link
    }

    public enum State: Equatable {
        case idle
        case starting
        case waiting(LoginStart)
        case denied
        case expired
        case failed(String)
    }

    public private(set) var state: State = .idle
    private let api: any SmenaAPI
    private let pollInterval: Duration
    private let now: @Sendable () -> Date
    private let onApproved: @MainActor () async -> Void
    private var pollTask: Task<Void, Never>?
    public let purpose: Purpose
    /// Telegram привязан к аккаунту (для `purpose: .link`).
    public var onLinked: (@MainActor (Identity) async -> Void)?

    public init(api: any SmenaAPI, purpose: Purpose = .signIn, pollInterval: Duration = .seconds(2),
                now: @escaping @Sendable () -> Date = Date.init,
                onApproved: @escaping @MainActor () async -> Void) {
        self.api = api
        self.purpose = purpose
        self.pollInterval = pollInterval
        self.now = now
        self.onApproved = onApproved
    }

    public var isWaiting: Bool {
        if case .waiting = state { return true }
        return false
    }

    /// Создаёт вход и запускает опрос. Возвращает ссылки, которые нужно открыть (Telegram-приложение или t.me).
    /// Повторное нажатие, пока вход создаётся, игнорируется — иначе запустились бы два опроса.
    @discardableResult
    public func start() async -> LoginStart? {
        guard state != .starting else { return nil }
        cancel()
        state = .starting
        let api = self.api
        let purpose = self.purpose
        guard let login = await attempt({ () async throws -> LoginStart in
            switch purpose {
            case .signIn: return try await api.startLogin()
            case .link: return try await api.linkTelegram()
            }
        }, onError: { state = .failed($0.userMessage) }) else {
            if state == .starting { state = .idle } // запрос отменён (ушли с экрана)
            return nil
        }
        guard SafeLinks.isTelegramLink(login.appLink) || SafeLinks.isTelegramLink(login.deepLink) else {
            state = .failed("Сервер вернул некорректную ссылку для входа. Проверьте адрес сервера.")
            return nil
        }
        state = .waiting(login)
        pollTask?.cancel()
        pollTask = Task { [weak self] in await self?.poll(login) }
        return login
    }

    public func cancel() {
        pollTask?.cancel()
        pollTask = nil
        if case .waiting = state { state = .idle }
    }

    /// Для тестов: дождаться окончания опроса.
    public func waitUntilFinished() async {
        await pollTask?.value
    }

    private func poll(_ login: LoginStart) async {
        var transportFailures = 0
        while !Task.isCancelled {
            guard now() < login.expiresAt else {
                state = .expired
                return
            }
            do {
                switch try await api.pollLogin(id: login.id, secret: login.secret) {
                case .approved:
                    state = .idle
                    pollTask = nil
                    await onApproved()
                    return
                case .linked(let identity):
                    state = .idle
                    pollTask = nil
                    await onLinked?(identity)
                    return
                case .pending:
                    transportFailures = 0
                }
            } catch is CancellationError {
                return
            } catch let error as APIError {
                switch (error.code, error) {
                case ("login_denied", _):
                    state = .denied
                    return
                case ("login_expired", _), ("not_found", _):
                    state = .expired
                    return
                case (_, .transport):
                    // Временная потеря сети — продолжаем ждать, но не бесконечно.
                    transportFailures += 1
                    if transportFailures >= 5 {
                        state = .failed(error.userMessage)
                        return
                    }
                default:
                    state = .failed(error.userMessage)
                    return
                }
            } catch {
                state = .failed(error.userMessage)
                return
            }
            try? await Task.sleep(for: pollInterval)
        }
    }
}
