import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SmenaKit

private let sessionJSON = #"""
{"data":{"access_token":"new-access","token_type":"Bearer","expires_at":"2025-07-14T11:00:00+03:00",
"refresh_token":"new-refresh","refresh_expires_at":"2025-08-13T10:00:00+03:00","user_id":7,"method":"email"}}
"""#

private let meAccountsJSON = #"""
{"data":{"user_id":7,"telegram_id":null,"is_admin":false,"registered":false,"profile":null,
"identities":[{"id":3,"provider":"email","title":"Почта","display":"anna@yandex.ru","created_at":"2025-07-14T09:00:00+03:00","removable":true},
{"id":4,"provider":"yandex","title":"Яндекс ID","display":"anna","created_at":"2025-07-14T09:10:00+03:00","removable":true}],
"prefill":{"full_name":"Смирнова Анна","email":"anna@yandex.ru","phone":"89781234567","birth_date":"2000-04-12"}}}
"""#

private let otpJSON = #"""
{"data":{"id":"otp_abc","channel":"email","masked_destination":"a***@yandex.ru","expires_at":"2025-07-14T10:10:00+03:00",
"resend_after_s":60,"code_length":6}}
"""#

private let oauthJSON = #"""
{"data":{"id":"st_1","secret":"sec","expires_at":"2025-07-14T10:10:00+03:00",
"authorize_url":"https://oauth.yandex.ru/authorize?client_id=x&state=st_1","callback_scheme":"nasmenu"}}
"""#

private let linkedJSON = #"""
{"data":{"status":"linked","identity":{"id":9,"provider":"vk","title":"VK ID","display":"Анна","created_at":"2025-07-14T10:00:00+03:00","removable":true}}}
"""#

@Suite("Вход: модели и ссылки")
struct AuthModelTests {
    @Test func decodesNewSessionMeAndMeta() throws {
        let token = try SmenaJSON.decoder().decode(DataEnvelope<SessionToken>.self, from: Data(sessionJSON.utf8)).data
        #expect(token.refreshToken == "new-refresh" && token.userId == 7 && token.method == "email" && token.telegramId == nil)
        #expect(token.isValid(at: Make.now) && token.canRefresh(at: Make.now.addingTimeInterval(86_400)))

        let me = try SmenaJSON.decoder().decode(DataEnvelope<Me>.self, from: Data(meAccountsJSON.utf8)).data
        #expect(me.accountId == 7 && me.telegramId == nil && me.loginMethods.count == 2)
        #expect(me.hasIdentity(.yandex) && !me.hasIdentity(.telegram))
        #expect(me.prefill?.fullName == "Смирнова Анна")

        // Старый сервер: без auth — только Telegram; новый: bot_username может быть null.
        let old = try Fixture.payload(Meta.self, "meta")
        #expect(old.authSettings.available == [.telegram])
        var raw = try #require(try JSONSerialization.jsonObject(with: Fixture.data("meta")) as? [String: Any])
        var data = try #require(raw["data"] as? [String: Any])
        data["bot_username"] = NSNull()
        data["auth"] = ["methods": ["email", "phone", "yandex", "vk", "apple", "future", "email"], "otp_length": 6,
                        "otp_resend_s": 45] as [String: Any]
        raw["data"] = data
        let meta = try SmenaJSON.decoder().decode(DataEnvelope<Meta>.self,
                                                  from: JSONSerialization.data(withJSONObject: raw)).data
        #expect(meta.botUsername.isEmpty)
        #expect(meta.authSettings.available == [.email, .phone, .yandex, .vk, .apple])
        #expect(meta.authSettings.otpResendS == 45)
    }

    @Test func oldStoredTokenStillDecodes() throws {
        let old = #"{"access_token":"a","token_type":"Bearer","expires_at":"2027-07-01T09:00:00+03:00","telegram_id":100}"#
        let token = try SmenaJSON.decoder().decode(SessionToken.self, from: Data(old.utf8))
        #expect(token.telegramId == 100 && token.refreshToken == nil && !token.canRefresh(at: Make.now))
    }

    @Test func authRedirectParsing() {
        let ok = AuthRedirect.parse(URL(string: "nasmenu://auth?login=st_1&code=AbC-9_x"))
        #expect(ok == AuthRedirect(loginId: "st_1", code: "AbC-9_x", error: nil))
        #expect(AuthRedirect.parse(URL(string: "NASMENU://AUTH?login=st_1&error=cancelled"))?.isCancelled == true)
        #expect(AuthRedirect.parse(URL(string: "nasmenu://auth?login=st_1")) == nil)
        #expect(AuthRedirect.parse(URL(string: "nasmenu://other?login=st_1&code=x")) == nil)
        #expect(AuthRedirect.parse(URL(string: "https://auth?login=st_1&code=x")) == nil)
        #expect(AuthRedirect.parse(URL(string: "nasmenu://auth?login=a%20b&code=x")) == nil)
        #expect(AuthRedirect.parse(URL(string: "nasmenu://auth?login=st&code=%3Cscript%3E")) == nil)
        #expect(AuthRedirect.parse(nil) == nil)
    }

    @Test func oauthLinksOnlyToProviders() {
        #expect(SafeLinks.isOAuthURL(URL(string: "https://oauth.yandex.ru/authorize?x=1")))
        #expect(SafeLinks.isOAuthURL(URL(string: "https://id.vk.com/authorize")))
        #expect(SafeLinks.isOAuthURL(URL(string: "https://ID.VK.COM./authorize")))
        #expect(!SafeLinks.isOAuthURL(URL(string: "http://oauth.yandex.ru/authorize")))
        #expect(!SafeLinks.isOAuthURL(URL(string: "https://oauth.yandex.ru:8443/authorize")))
        #expect(!SafeLinks.isOAuthURL(URL(string: "https://oauth.yandex.ru.evil.ru/authorize")))
        #expect(!SafeLinks.isOAuthURL(URL(string: "https://user@oauth.yandex.ru/authorize")))
        #expect(!SafeLinks.isOAuthURL(URL(string: "javascript:alert(1)")))
        #expect(SafeLinks.isOAuthURL(URL(string: "http://192.168.1.5:8080/api/v1/auth/oauth/fake"), allowAnyHost: true))
        #expect(!SafeLinks.isOAuthURL(URL(string: "tg://resolve?domain=x"), allowAnyHost: true))
    }

    @Test func emailValidation() throws {
        #expect(try Validation.email("  Anna.Smirnova@Yandex.RU ").get() == "anna.smirnova@yandex.ru")
        #expect(try Validation.email("a@mail.co").get() == "a@mail.co")
        for bad in ["", "anna", "anna@", "@yandex.ru", "anna@yandex", "an na@yandex.ru", "a@b@c.ru", "a@yandex.r", "a@.ru"] {
            #expect((try? Validation.email(bad).get()) == nil, "\(bad)")
        }
    }
}

@Suite("Вход: HTTP-клиент")
struct AuthClientTests {
    let transport = FakeTransport()
    let tokens = MemoryTokenStore()
    let base = URL(string: "https://api.example.ru")!

    func client(onUnauthorized: @escaping @Sendable () async -> Void = {}) -> SmenaClient {
        SmenaClient(baseURL: base, transport: transport, tokens: tokens, now: { Make.now }, onUnauthorized: onUnauthorized)
    }

    /// Access-токен истёк минуту назад, refresh действует.
    func saveExpired(refreshUntil: Date = Make.now.addingTimeInterval(86_400)) async {
        await tokens.save(SessionToken(accessToken: "old-access", expiresAt: Make.now.addingTimeInterval(-60),
                                       refreshToken: "old-refresh", refreshExpiresAt: refreshUntil, userId: 7, method: "email"))
    }

    func requests(_ path: String) -> [URLRequest] {
        transport.requests.filter { $0.url?.path == "/api/v1" + path }
    }

    @Test func expiredAccessIsRefreshedOnceForParallelRequests() async throws {
        await saveExpired()
        try transport.stub("POST", "/auth/refresh", body: sessionJSON)
        try transport.stub("GET", "/me", body: meAccountsJSON)
        let api = client()
        #expect(await api.hasSession())
        async let first = api.me()
        async let second = api.me()
        let (a, b) = try await (first, second)
        #expect(a.accountId == 7 && b.accountId == 7)
        #expect(requests("/auth/refresh").count == 1)
        let body = try #require(requests("/auth/refresh").first?.httpBody)
        #expect(String(decoding: body, as: UTF8.self).contains("old-refresh"))
        #expect(requests("/me").allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer new-access" })
        #expect(await tokens.load()?.refreshToken == "new-refresh")
    }

    @Test func unauthorizedResponseRefreshesAndRetries() async throws {
        await tokens.save(SessionToken(accessToken: "revoked", expiresAt: .distantFuture, refreshToken: "old-refresh",
                                       refreshExpiresAt: .distantFuture))
        try transport.stub("GET", "/me", status: 401, body: #"{"error":{"code":"unauthorized","message":"Войдите заново."}}"#)
        try transport.stub("GET", "/me", body: meAccountsJSON)
        try transport.stub("POST", "/auth/refresh", body: sessionJSON)
        let me = try await client().me()
        #expect(me.accountId == 7)
        #expect(requests("/me").count == 2 && requests("/auth/refresh").count == 1)
        #expect(requests("/me").last?.value(forHTTPHeaderField: "Authorization") == "Bearer new-access")
    }

    @Test func rejectedRefreshSignsOut() async throws {
        await saveExpired()
        try transport.stub("POST", "/auth/refresh", status: 401,
                           body: #"{"error":{"code":"unauthorized","message":"Сессия истекла. Войдите заново."}}"#)
        let fired = Counter()
        let api = client { await fired.increment() }
        await #expect(throws: APIError.self) { try await api.me() }
        #expect(await tokens.load() == nil)
        #expect(await fired.value == 1)
        #expect(requests("/me").isEmpty)
    }

    @Test func offlineRefreshKeepsSession() async throws {
        await saveExpired()
        transport.failure = URLError(.notConnectedToInternet)
        let api = client()
        do {
            _ = try await api.me()
            Issue.record("без сети запрос должен упасть")
        } catch let error as APIError {
            if case .transport = error {} else { Issue.record("ожидалась сетевая ошибка: \(error)") }
        }
        #expect(await tokens.load()?.refreshToken == "old-refresh")
        #expect(await api.hasSession())
    }

    @Test func fullyExpiredSessionIsGone() async {
        await saveExpired(refreshUntil: Make.now.addingTimeInterval(-1))
        let api = client()
        #expect(!(await api.hasSession()))
        #expect(await tokens.load() == nil)
    }

    @Test func otpFlowStoresSession() async throws {
        try transport.stub("POST", "/auth/otp", status: 201, body: otpJSON)
        try transport.stub("POST", "/auth/otp/otp_abc/session", status: 201, body: sessionJSON)
        let api = client()
        let challenge = try await api.startOtp(channel: .email, destination: "anna@yandex.ru")
        #expect(challenge.maskedDestination == "a***@yandex.ru" && challenge.codeLength == 6)
        let sent = try transport.lastBody()
        #expect(sent["channel"] as? String == "email" && sent["destination"] as? String == "anna@yandex.ru")
        #expect(transport.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
        let token = try await api.verifyOtp(id: challenge.id, code: "123456")
        #expect(try transport.lastBody()["code"] as? String == "123456")
        #expect(await tokens.load() == token)
    }

    @Test func oauthExchangeAndLinking() async throws {
        try transport.stub("POST", "/auth/oauth/yandex", status: 201, body: oauthJSON)
        try transport.stub("POST", "/auth/logins/st_1/session", body: linkedJSON)
        let api = client()
        let start = try await api.startOAuth(.yandex)
        #expect(start.authorizeUrl.host == "oauth.yandex.ru" && start.secret == "sec")
        let result = try await api.pollLogin(id: start.id, secret: start.secret, code: "c0de")
        let body = try transport.lastBody()
        #expect(body["secret"] as? String == "sec" && body["code"] as? String == "c0de")
        guard case .linked(let identity) = result else {
            Issue.record("ожидалась привязка")
            return
        }
        #expect(identity.provider == "vk" && identity.displayTitle == "VK ID")
        #expect(await tokens.load() == nil)
    }

    @Test func appleSignInSendsTokenAndNonce() async throws {
        try transport.stub("POST", "/auth/apple", status: 201, body: sessionJSON)
        let api = client()
        _ = try await api.signInWithApple(identityToken: "jwt", nonce: "raw-nonce", fullName: "Смирнова Анна")
        let body = try transport.lastBody()
        #expect(body["identity_token"] as? String == "jwt" && body["nonce"] as? String == "raw-nonce")
        #expect(body["full_name"] as? String == "Смирнова Анна")
        #expect(await tokens.load()?.method == "email")
    }

    @Test func identityManagement() async throws {
        await tokens.save(SessionToken(accessToken: "t", expiresAt: .distantFuture))
        try transport.stub("POST", "/me/identities/otp", status: 201, body: otpJSON)
        try transport.stub("POST", "/me/identities/otp/otp_abc", body: linkedJSON)
        try transport.stub("DELETE", "/me/identities/9", status: 204)
        let api = client()
        _ = try await api.linkOtp(channel: .phone, destination: "+79781234567")
        #expect(transport.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        let identity = try await api.confirmLinkOtp(id: "otp_abc", code: "111111")
        #expect(identity.id == 9)
        try await api.unlinkIdentity(id: identity.id)
        #expect(transport.lastRequest?.httpMethod == "DELETE")
    }
}

@MainActor
@Suite("Вход: экраны")
struct AuthFlowTests {
    func meta(methods: [String], bot: String?) throws -> Meta {
        var meta = try Fixture.payload(Meta.self, "meta")
        meta.auth = AuthSettings(methods: methods)
        meta.botUsername = bot ?? ""
        return meta
    }

    @Test func methodsFollowServerAndBuild() async throws {
        let transport = FakeTransport()
        let encoded = try SmenaJSON.encoder().encode(try meta(methods: ["telegram", "email", "apple", "vk"], bot: ""))
        try transport.stub("GET", "/meta", body: "{\"data\":" + String(decoding: encoded, as: UTF8.self) + "}")
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport, tokens: MemoryTokenStore())
        let plain = AppModel(api: client) { _ in DemoAPI() }
        await plain.start()
        #expect(plain.phase == .signedOut)
        #expect(plain.authMethods == [.email, .vk])
        let apple = AppModel(api: client, appleSignIn: true) { _ in DemoAPI() }
        await apple.start()
        #expect(apple.authMethods == [.email, .apple, .vk])
    }

    @Test func oauthRedirectCompletesSignIn() async throws {
        let transport = FakeTransport()
        let tokens = MemoryTokenStore()
        try transport.stub("GET", "/meta", fixture: "meta")
        try transport.stub("POST", "/auth/oauth/vk", status: 201,
                           body: oauthJSON.replacingOccurrences(of: "https://oauth.yandex.ru/authorize", with: "https://id.vk.com/authorize"))
        try transport.stub("POST", "/auth/logins/st_1/session", status: 201, body: sessionJSON)
        try transport.stub("GET", "/me", body: meAccountsJSON)
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport, tokens: tokens,
                                 now: { Make.now })
        let app = AppModel(api: client) { _ in DemoAPI() }
        await app.start()

        // Возврат без начатого входа — не трогаем сессию.
        await app.handleAuthRedirect(URL(string: "nasmenu://auth?login=st_1&code=x")!)
        #expect(app.notice?.style == .info && app.phase == .signedOut)

        let start = try #require(await app.beginOAuth(.vk))
        #expect(app.pendingOAuth?.start == start)
        await app.handleAuthRedirect(URL(string: "nasmenu://auth?login=other&code=x")!)
        #expect(app.phase == .signedOut)
        let started = try #require(await app.beginOAuth(.vk))
        await app.handleAuthRedirect(URL(string: "nasmenu://auth?login=\(started.id)&code=abc")!)
        #expect(app.phase == .registration && app.me?.prefill?.fullName == "Смирнова Анна")
        #expect(app.pendingOAuth == nil && !app.isFinishingSignIn)
        #expect(await tokens.load()?.accessToken == "new-access")
    }

    @Test func cancelledOAuthShowsNotice() async throws {
        let transport = FakeTransport()
        try transport.stub("GET", "/meta", fixture: "meta")
        try transport.stub("POST", "/auth/oauth/yandex", status: 201, body: oauthJSON)
        let app = AppModel(api: SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport,
                                            tokens: MemoryTokenStore())) { _ in DemoAPI() }
        await app.start()
        let start = try #require(await app.beginOAuth(.yandex))
        await app.handleAuthRedirect(URL(string: "nasmenu://auth?login=\(start.id)&error=cancelled")!)
        #expect(app.notice?.text.contains("отменён") == true && app.pendingOAuth == nil)
    }

    @Test func rejectsForeignAuthorizePage() async throws {
        let transport = FakeTransport()
        try transport.stub("GET", "/meta", fixture: "meta")
        try transport.stub("POST", "/auth/oauth/yandex", status: 201,
                           body: oauthJSON.replacingOccurrences(of: "oauth.yandex.ru", with: "oauth.yandex.ru.evil.ru"))
        let app = AppModel(api: SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport,
                                            tokens: MemoryTokenStore())) { _ in DemoAPI() }
        await app.start()
        #expect(await app.beginOAuth(.yandex) == nil)
        #expect(app.notice?.style == .error && app.pendingOAuth == nil)
    }

    @Test func otpSignInAndLinkingInDemo() async throws {
        let clock = TestClock()
        let api = DemoAPI(now: clock.closure)
        let login = OtpModel(api: api, channel: .email, now: clock.closure)
        login.destination = "anna@"
        #expect(!(await login.send()) && login.error != nil)
        login.destination = " Anna@Yandex.ru "
        #expect(await login.send())
        #expect(login.challenge?.maskedDestination == "anna@yandex.ru" && login.secondsUntilResend() == 30)
        #expect(!(await login.resend()))
        login.updateCode("12a3")
        #expect(login.code == "123")
        #expect(await login.verify() == nil && login.error != nil)
        login.updateCode("123456")
        #expect(await login.verify() == .signedIn)
        #expect(await api.hasSession())

        let link = OtpModel(api: api, channel: .phone, linking: true, now: clock.closure)
        link.destination = "8 978 765 43 21"
        #expect(await link.send())
        link.updateCode("654321")
        guard case .linked(let identity) = await link.verify() else {
            Issue.record("телефон должен привязаться")
            return
        }
        #expect(identity.provider == "phone" && identity.display == "+7 978 765-43-21")
        let me = try await api.me()
        #expect(me.loginMethods.count == 2)

        // Отвязать можно, пока остаётся хотя бы один способ.
        try await api.unlinkIdentity(id: identity.id)
        let only = try #require(try await api.me().loginMethods.first)
        await #expect(throws: APIError.self) { try await api.unlinkIdentity(id: only.id) }
    }

    @Test func linkingTelegramReportsIdentity() async throws {
        let transport = FakeTransport()
        try transport.stub("POST", "/me/identities/telegram", status: 201, fixture: "login_start")
        let start = try Fixture.payload(LoginStart.self, "login_start")
        try transport.stub("POST", "/auth/logins/\(start.id)/session", body: linkedJSON)
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport,
                                 tokens: MemoryTokenStore(token: SessionToken(accessToken: "t", expiresAt: .distantFuture)),
                                 now: { start.expiresAt.addingTimeInterval(-60) })
        let login = LoginModel(api: client, purpose: .link, pollInterval: .milliseconds(1),
                               now: { start.expiresAt.addingTimeInterval(-60) }) {
            Issue.record("привязка не должна менять сессию")
        }
        let linked = LinkedBox()
        login.onLinked = { linked.identity = $0 }
        #expect(await login.start() != nil)
        await login.waitUntilFinished()
        #expect(linked.identity?.provider == "vk" && login.state == .idle)
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer t")
    }

    @Test func registrationPrefill() throws {
        let meta = try Fixture.payload(Meta.self, "meta")
        let form = RegistrationModel(api: DemoAPI(signedIn: true), meta: meta,
                                     prefill: Prefill(fullName: " Смирнова Анна ", phone: "89781234567", birthDate: "2000-04-12"),
                                     now: { Make.now })
        #expect(form.fullName == "Смирнова Анна" && form.contactName == "Смирнова Анна")
        #expect(form.phone == "+7 978 123-45-67")
        let parts = MoscowTime.calendar.dateComponents([.year, .month, .day], from: form.birthDate)
        #expect(parts.year == 2000 && parts.month == 4 && parts.day == 12)

        // Младше 18 или кривая дата — не подставляем.
        let plain = RegistrationModel(api: DemoAPI(signedIn: true), meta: meta, now: { Make.now })
        for bad in ["2015-01-01", "2000-02-30", "12.04.2000", "1900-01-01"] {
            let other = RegistrationModel(api: DemoAPI(signedIn: true), meta: meta, prefill: Prefill(birthDate: bad),
                                          now: { Make.now })
            #expect(other.birthDate == plain.birthDate, "\(bad)")
        }
    }
}

@MainActor
final class LinkedBox {
    var identity: Identity?
}

@Suite("Вход в сборке для App Store")
struct StoreLoginTests {
    /// Правило App Review 4.8: без входа через Apple — только свой вход по почте или телефону.
    @Test func storeBuildHidesSocialLoginWithoutApple() {
        let all: [AuthMethod] = [.telegram, .email, .phone, .yandex, .vk]
        #expect(AppModel.storeCompliant(all, appleSignIn: false, socialNeedsApple: true) == [.email, .phone])
        #expect(AppModel.storeCompliant(all + [.apple], appleSignIn: true, socialNeedsApple: true) == all + [.apple])
        // Своего входа нет — ничего не прячем, иначе войти будет нельзя.
        #expect(AppModel.storeCompliant([.telegram, .vk], appleSignIn: false, socialNeedsApple: true) == [.telegram, .vk])
        #expect(AppModel.storeCompliant(all, appleSignIn: false, socialNeedsApple: false) == all)
    }
}
