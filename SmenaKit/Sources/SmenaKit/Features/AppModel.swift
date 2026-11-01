import Foundation
import Observation

/// Корневое состояние: какой экран показывать, текущий пользователь, справочники, демо-режим.
@Observable @MainActor
public final class AppModel {
    public enum Phase: Equatable {
        case launching
        case signedOut
        case registration
        case ready
        case failed(String)
    }

    public private(set) var phase: Phase = .launching
    public private(set) var api: any SmenaAPI
    public private(set) var meta: Meta?
    public private(set) var me: Me?
    public private(set) var isDemo = false
    public var notice: Notice?

    public let now: @Sendable () -> Date
    private var liveAPI: any SmenaAPI
    private let makeDemoAPI: @Sendable (Role?) -> any SmenaAPI

    /// - Parameter makeDemoAPI: демо-сервер; роль — сразу зарегистрированный пользователь (для UI-тестов).
    public init(api: any SmenaAPI, relay: SessionRelay? = nil, now: @escaping @Sendable () -> Date = Date.init,
                makeDemoAPI: @escaping @Sendable (Role?) -> any SmenaAPI) {
        liveAPI = api
        self.api = api
        self.now = now
        self.makeDemoAPI = makeDemoAPI
        relay?.onUnauthorized = { [weak self] in self?.sessionExpired() }
    }

    public var profile: Profile? { me?.profile }
    public var role: Role? { profile?.role }
    public var rules: Rules { meta?.rules ?? Rules() }

    /// Запуск: справочники, затем проверка сохранённой сессии.
    public func start() async {
        phase = .launching
        guard await loadMeta() else { return }
        if await api.hasSession() {
            await loadMe()
        } else {
            phase = .signedOut
        }
    }

    private func loadMeta() async -> Bool {
        if meta != nil { return true }
        let loaded = await attempt({ try await api.meta() }) { phase = .failed($0.userMessage) }
        meta = loaded
        return loaded != nil
    }

    public func loadMe() async {
        do {
            let current = try await api.me()
            me = current
            phase = current.registered ? .ready : .registration
        } catch is CancellationError {
            return
        } catch let error as APIError where error.isUnauthorized {
            me = nil
            phase = .signedOut
        } catch {
            phase = .failed(error.userMessage)
        }
    }

    /// Вход подтверждён в боте.
    public func didSignIn() async {
        await loadMe()
    }

    public func didRegister(_ me: Me) {
        self.me = me
        phase = me.registered ? .ready : .registration
        notice = Notice(me.profile?.isEmployer == true && me.profile?.verified == false
                        ? "Заявка отправлена. После проверки компании можно публиковать смены."
                        : "Готово! Добро пожаловать.")
    }

    public func update(_ me: Me) {
        self.me = me
    }

    /// Тихо обновить профиль (штрафы, рейтинг, блокировка) — без смены экрана при ошибке сети.
    public func refreshMe() async {
        guard phase == .ready, let current = try? await api.me() else { return }
        me = current
    }

    /// Обновить настройки профиля; ошибку показать уведомлением.
    @discardableResult
    public func updateProfile(_ update: ProfileUpdate) async -> Bool {
        let updated = await attempt({ try await api.updateProfile(update) }) { notice = .error($0) }
        if let updated { me = updated }
        return updated != nil
    }

    public func signOut() async {
        await api.logout()
        me = nil
        if isDemo {
            api = liveAPI
            isDemo = false
            meta = nil
            await start()
        } else {
            phase = .signedOut
        }
    }

    public func deleteAccount() async -> Bool {
        let done: Void? = await attempt({ try await api.deleteAccount() }) { notice = .error($0) }
        guard done != nil else { return false }
        await signOut()
        notice = Notice("Аккаунт и персональные данные удалены.", style: .info)
        return true
    }

    /// Демо-режим: приложение работает на данных в памяти, без Telegram и сервера.
    public func enterDemo(as role: Role? = nil) async {
        api = makeDemoAPI(role)
        isDemo = true
        meta = nil
        phase = .launching
        _ = try? await api.pollLogin(id: "demo", secret: "demo")
        guard await loadMeta() else { return }
        await loadMe()
    }

    /// Подключение к другому серверу API (настройка для своего сервера бота).
    public func switchServer(to api: any SmenaAPI) async {
        await self.api.logout()
        liveAPI = api
        self.api = api
        isDemo = false
        me = nil
        meta = nil
        await start()
    }

    public func retry() async {
        if meta == nil {
            await start()
        } else {
            await loadMe()
        }
    }

    func sessionExpired() {
        guard !isDemo, phase == .ready || phase == .registration else { return }
        me = nil
        phase = .signedOut
        notice = Notice("Сессия истекла — войдите снова.", style: .info)
    }
}
