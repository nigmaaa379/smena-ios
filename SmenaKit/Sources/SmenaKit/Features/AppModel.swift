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

    /// Вход через браузер (Яндекс ID, VK ID), который ждёт возврата `nasmenu://auth`.
    public struct PendingOAuth: Equatable, Sendable {
        public var method: AuthMethod
        public var start: OAuthStart
        public var linking: Bool
    }

    public private(set) var pendingOAuth: PendingOAuth?
    /// Идёт обмен кода после возврата из браузера или входа через Apple.
    public private(set) var isFinishingSignIn = false

    /// Токен APNs этого устройства (hex) — приходит от системы после разрешения уведомлений.
    public private(set) var pushToken: String?
    /// Сколько пушей пришло, пока приложение открыто: экраны по нему обновляют данные.
    public private(set) var pushCount = 0
    /// Токен, уже отправленный на текущий сервер для текущей сессии.
    private var registeredPush: String?
    private let pushEnvironment: PushEnvironment
    private let appVersion: String

    public let now: @Sendable () -> Date
    private var liveAPI: any SmenaAPI
    private let makeDemoAPI: @Sendable (Role?) -> any SmenaAPI
    private let appleSignInEnabled: Bool
    private let socialNeedsApple: Bool
    private let allowAnyOAuthHost: Bool

    /// - Parameters:
    ///   - appleSignIn: сборка подписана с Sign in with Apple (`SmenaAppleSignIn` в Info.plist).
    ///   - socialNeedsApple: сборка для App Store — Telegram, Яндекс ID и VK ID показываются только вместе
    ///     со входом через Apple (правило App Review 4.8), если есть свой вход по почте или телефону.
    ///   - allowAnyOAuthHost: отладочная сборка — страница входа провайдера может быть на тестовом сервере.
    ///   - pushEnvironment: отладочная сборка получает токены песочницы APNs.
    ///   - appVersion: версия приложения — сервер хранит её рядом с токеном.
    ///   - makeDemoAPI: демо-сервер; роль — сразу зарегистрированный пользователь (для UI-тестов).
    public init(api: any SmenaAPI, relay: SessionRelay? = nil, now: @escaping @Sendable () -> Date = Date.init,
                appleSignIn: Bool = false, socialNeedsApple: Bool = false, allowAnyOAuthHost: Bool = false,
                pushEnvironment: PushEnvironment = .production, appVersion: String = "",
                makeDemoAPI: @escaping @Sendable (Role?) -> any SmenaAPI) {
        self.pushEnvironment = pushEnvironment
        self.appVersion = appVersion
        liveAPI = api
        self.api = api
        self.now = now
        appleSignInEnabled = appleSignIn
        self.socialNeedsApple = socialNeedsApple
        self.allowAnyOAuthHost = allowAnyOAuthHost
        self.makeDemoAPI = makeDemoAPI
        relay?.onUnauthorized = { [weak self] in self?.sessionExpired() }
    }

    public var profile: Profile? { me?.profile }
    public var role: Role? { profile?.role }
    public var rules: Rules { meta?.rules ?? Rules() }

    /// Способы входа, которые включил сервер и умеет эта сборка: Apple — только с подписанной возможностью,
    /// Telegram — только если на сервере настроен бот.
    public var authMethods: [AuthMethod] {
        let methods = (meta?.authSettings.available ?? [.telegram]).filter { method in
            switch method {
            case .apple: appleSignInEnabled
            case .telegram: !(meta?.botUsername ?? "").isEmpty
            default: true
            }
        }
        return Self.storeCompliant(methods, appleSignIn: appleSignInEnabled, socialNeedsApple: socialNeedsApple)
    }

    /// Правило App Review 4.8: вход через сторонние сервисы (Telegram, Яндекс ID, VK ID) — только рядом со входом
    /// через Apple. Без Apple в сборке для App Store они скрываются, если остаётся свой вход по почте или телефону.
    public nonisolated static func storeCompliant(_ methods: [AuthMethod], appleSignIn: Bool, socialNeedsApple: Bool) -> [AuthMethod] {
        guard socialNeedsApple, !appleSignIn else { return methods }
        let own = methods.filter { $0.otpChannel != nil }
        return own.isEmpty ? methods : own
    }

    /// Отправить накопленные отчёты о падениях на настоящий сервер (демо-режим их не принимает).
    @discardableResult
    public func sendCrashReports(_ queue: CrashQueue) async -> Int {
        await queue.flush(using: liveAPI)
    }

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
            await registerPush()
        } catch is CancellationError {
            return
        } catch let error as APIError where error.isUnauthorized {
            me = nil
            phase = .signedOut
        } catch {
            phase = .failed(error.userMessage)
        }
    }

    /// Вход подтверждён (бот, код, Яндекс ID, VK ID, Apple).
    public func didSignIn() async {
        await loadMe()
    }

    /// Начать вход или привязку через Яндекс ID / VK ID. Возвращает страницу провайдера для браузера;
    /// `nil` — ошибка уже показана уведомлением.
    public func beginOAuth(_ method: AuthMethod, linking: Bool = false) async -> OAuthStart? {
        guard method.isOAuth else { return nil }
        let api = self.api
        guard let start = await attempt({ () async throws -> OAuthStart in
            if linking { return try await api.linkOAuth(method) }
            return try await api.startOAuth(method)
        }, onError: { notice = .error($0) }) else { return nil }
        guard SafeLinks.isOAuthURL(start.authorizeUrl, allowAnyHost: allowAnyOAuthHost) else {
            notice = Notice("Сервер вернул некорректную ссылку для входа. Проверьте адрес сервера.", style: .error)
            return nil
        }
        pendingOAuth = PendingOAuth(method: method, start: start, linking: linking)
        return start
    }

    /// Браузер закрыт без возврата в приложение.
    public func cancelOAuth() {
        pendingOAuth = nil
    }

    /// Возврат из браузера: `nasmenu://auth?login=…&code=…`. Чужие и устаревшие возвраты игнорируются.
    public func handleAuthRedirect(_ url: URL) async {
        guard let redirect = AuthRedirect.parse(url) else { return }
        guard let pending = pendingOAuth, pending.start.id == redirect.loginId else {
            notice = Notice("Вход устарел — начните заново.", style: .info)
            return
        }
        pendingOAuth = nil
        let title = pending.method.title
        guard let code = redirect.code else {
            switch redirect.error {
            case "cancelled": notice = Notice("Вход через \(title) отменён.", style: .info)
            case "expired": notice = Notice("Время на вход вышло — попробуйте ещё раз.", style: .info)
            default:
                notice = Notice("Не удалось войти через \(title). Попробуйте ещё раз или выберите другой способ.",
                                style: .error)
            }
            return
        }
        isFinishingSignIn = true
        defer { isFinishingSignIn = false }
        let api = self.api
        let result = await attempt({ try await api.pollLogin(id: pending.start.id, secret: pending.start.secret, code: code) },
                                   onError: { notice = .error($0) })
        guard let result else { return }
        switch result {
        case .approved: await didSignIn()
        case .linked(let identity): await didLink(identity)
        case .pending: notice = Notice("Вход не завершён — попробуйте ещё раз.", style: .info)
        }
    }

    /// Sign in with Apple: токен от системы → сессия (или привязка Apple к текущему аккаунту).
    public func completeAppleSignIn(identityToken: String, nonce: String, fullName: String?, linking: Bool) async {
        isFinishingSignIn = true
        defer { isFinishingSignIn = false }
        let api = self.api
        if linking {
            if let identity = await attempt({ try await api.linkApple(identityToken: identityToken, nonce: nonce,
                                                                     fullName: fullName) },
                                            onError: { notice = .error($0) }) {
                await didLink(identity)
            }
        } else if await attempt({ try await api.signInWithApple(identityToken: identityToken, nonce: nonce,
                                                                fullName: fullName) },
                                onError: { notice = .error($0) }) != nil {
            await didSignIn()
        }
    }

    /// Новый способ входа привязан: обновить профиль и сообщить.
    public func didLink(_ identity: Identity) async {
        if let current = try? await api.me() { me = current }
        notice = Notice("\(identity.displayTitle) привязан — теперь можно входить и так.")
    }

    /// Отвязать способ входа.
    @discardableResult
    public func unlink(_ identity: Identity) async -> Bool {
        let api = self.api
        let done: Void? = await attempt({ try await api.unlinkIdentity(id: identity.id) }, onError: { notice = .error($0) })
        guard done != nil else { return false }
        if let current = try? await api.me() { me = current }
        notice = Notice("\(identity.displayTitle) отвязан.", style: .info)
        return true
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

    /// Пользователь отложил оферту: лист не показывается сам до следующего запуска.
    public var offerPostponed = false

    /// Показать лист принятия оферты: сервер требует её, а пользователь ещё не принял и не отложил.
    public var offerPrompt: Bool { phase == .ready && me?.offer?.needsAcceptance == true && !offerPostponed }

    /// Принять текущую редакцию оферты. `true` — принята.
    @discardableResult
    public func acceptOffer() async -> Bool {
        guard let offer = me?.offer else { return false }
        let api = self.api
        let version = offer.version
        guard let result = await attempt({ try await api.acceptOffer(version: version) }, onError: { notice = .error($0) }) else {
            return false
        }
        me?.offer = result.offer
        notice = Notice("Оферта принята — документ в разделе «Документы».")
        return true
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

    /// Проверить статус самозанятого снова; `inn` — исправленный ИНН. Ошибку — уведомлением.
    @discardableResult
    public func checkTax(inn: String? = nil) async -> Bool {
        guard let updated = await attempt({ try await api.checkTaxStatus(inn: inn) }, onError: { notice = .error($0) }) else {
            return false
        }
        me = updated
        if let tax = updated.profile?.tax {
            if tax.canBook {
                notice = Notice("Статус подтверждён — можно брать смены.")
            } else if tax.isChecking {
                notice = Notice("ФНС пока не ответила — проверим ещё раз автоматически.", style: .info)
            } else {
                notice = Notice("По данным ФНС статус не найден.", style: .info)
            }
        }
        return true
    }

    // MARK: Пуш-уведомления

    /// Система выдала токен APNs: сохранить и отправить на сервер, если пользователь вошёл.
    public func receivedPushToken(_ token: String) async {
        pushToken = token
        await registerPush()
    }

    /// Отправить токен на сервер (один раз на сессию). Ошибку не показывать — повторим при следующем запуске.
    public func registerPush() async {
        guard phase == .ready, let token = pushToken, registeredPush != token else { return }
        let api = self.api, environment = pushEnvironment, version = appVersion
        if (try? await api.registerDevice(token: token, environment: environment, appVersion: version)) != nil {
            registeredPush = token
        }
    }

    /// Пришёл пуш, пока приложение открыто: обновить профиль (счётчики) и открытые экраны.
    public func pushReceived() async {
        pushCount += 1
        await refreshMe()
    }

    public func signOut() async {
        if let token = registeredPush {
            registeredPush = nil
            let api = self.api
            try? await api.unregisterDevice(token: token)   // пуши этому устройству больше не нужны
        }
        await api.logout()
        me = nil
        pendingOAuth = nil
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
        registeredPush = nil   // сервер удалил устройства вместе с аккаунтом
        await signOut()
        notice = Notice("Аккаунт и персональные данные удалены.", style: .info)
        return true
    }

    /// Демо-режим: приложение работает на данных в памяти, без Telegram и сервера.
    public func enterDemo(as role: Role? = nil) async {
        registeredPush = nil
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
        registeredPush = nil
        liveAPI = api
        self.api = api
        isDemo = false
        me = nil
        meta = nil
        pendingOAuth = nil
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
        registeredPush = nil
        me = nil
        phase = .signedOut
        notice = Notice("Сессия истекла — войдите снова.", style: .info)
    }
}
