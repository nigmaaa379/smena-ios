import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SmenaKit

@Suite("HTTP-клиент API")
struct ClientTests {
    let transport = FakeTransport()
    let tokens = MemoryTokenStore()
    let base = URL(string: "https://api.example.ru/")!

    func client(now: Date = Make.now, onUnauthorized: @escaping @Sendable () async -> Void = {}) -> SmenaClient {
        SmenaClient(baseURL: base, transport: transport, tokens: tokens, now: { now }, onUnauthorized: onUnauthorized)
    }

    func signIn(expiresAt: Date = msk(2030, 1, 1)) async {
        await tokens.save(SessionToken(accessToken: "tok-123", expiresAt: expiresAt, telegramId: 100))
    }

    @Test func loginFlowStoresTokenAndAuthorizesNextRequests() async throws {
        try transport.stub("POST", "/auth/logins", status: 201, fixture: "login_start")
        try transport.stub("POST", "/auth/logins/abc/session", status: 202, fixture: "login_pending")
        try transport.stub("POST", "/auth/logins/abc/session", status: 201, fixture: "login_session")
        try transport.stub("GET", "/me", fixture: "me_worker")
        let api = client()

        let start = try await api.startLogin()
        #expect(transport.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(start.deepLink.host == "t.me")
        #expect(try await api.pollLogin(id: "abc", secret: "s3cret") == .pending)
        #expect(try transport.lastBody()["secret"] as? String == "s3cret")
        guard case .approved(let token) = try await api.pollLogin(id: "abc", secret: "s3cret") else {
            Issue.record("вход должен подтвердиться")
            return
        }
        #expect(await tokens.load() == token)
        #expect(await api.hasSession())

        let me = try await api.me()
        #expect(me.profile?.isWorker == true)
        #expect(transport.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer \(token.accessToken)")
        #expect(transport.lastRequest?.url?.absoluteString == "https://api.example.ru/api/v1/me")
    }

    @Test func listQueryAndPaging() async throws {
        await signIn()
        try transport.stub("GET", "/shifts", fixture: "shifts_page")
        let page = try await client().shifts(city: "Симферополь", category: "warehouse", limit: 20, offset: 40)
        #expect(page.hasMore && !page.items.isEmpty)
        let query = try #require(transport.lastRequest?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        #expect(query.queryItems?.first { $0.name == "city" }?.value == "Симферополь")
        #expect(query.queryItems?.first { $0.name == "offset" }?.value == "40")
        #expect(query.percentEncodedQuery?.contains("%D0%A1") == true)
    }

    @Test func checkInBodies() async throws {
        await signIn()
        try transport.stub("POST", "/bookings/7/check-in", fixture: "check_in")
        let api = client()
        _ = try await api.checkIn(bookingId: 7, proof: .code("4821"))
        #expect(try transport.lastBody() as? [String: String] == ["code": "4821"])
        _ = try await api.checkIn(bookingId: 7, proof: .location(lat: 44.95, lon: 34.1))
        let body = try transport.lastBody()
        #expect(body["lat"] as? Double == 44.95 && body["lon"] as? Double == 34.1)
        #expect(transport.lastRequest?.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("application/json") == true)
    }

    @Test func validationErrorsMapToFields() async throws {
        await signIn()
        try transport.stub("POST", "/me/registration", status: 422, fixture: "error_validation")
        let registration = WorkerRegistration(consent: false, fullName: "Иван", birthDate: "2001-03-05",
                                              phone: "+79781234567", city: "Ялта", inn: "500100732259")
        do {
            _ = try await client().registerWorker(registration)
            Issue.record("ожидалась ошибка 422")
        } catch let error as APIError {
            #expect(error.status == 422 && error.code == "validation_failed")
            #expect(error.fieldErrors["consent"] != nil)
        }
        let sent = try transport.lastBody()
        #expect(sent["role"] as? String == "worker" && sent["full_name"] as? String == "Иван")
    }

    @Test func unauthorizedClearsSessionAndNotifies() async throws {
        await signIn()
        try transport.stub("GET", "/me", status: 401, body: #"{"error":{"code":"unauthorized","message":"Войдите заново."}}"#)
        let counter = Counter()
        let api = client { await counter.increment() }
        await #expect(throws: APIError.self) { try await api.me() }
        #expect(await tokens.load() == nil)
        #expect(await counter.value == 1)
    }

    @Test func expiredTokenIsNotSent() async throws {
        await signIn(expiresAt: Make.now.addingTimeInterval(-1))
        let counter = Counter()
        let api = client { await counter.increment() }
        #expect(await !api.hasSession())
        await #expect(throws: APIError.self) { try await api.earnings() }
        let calls = await counter.value
        #expect(transport.requests.isEmpty && calls == 1)
    }

    @Test func nonJSONServerErrorsGetReadableMessages() async throws {
        await signIn()
        try transport.stub("GET", "/me/earnings", status: 502, body: "<html>Bad gateway</html>")
        do {
            _ = try await client().earnings()
            Issue.record("ожидалась ошибка")
        } catch {
            #expect(error.userMessage == "Сервер временно недоступен. Попробуйте позже.")
        }
    }

    @Test func transportFailureIsFriendly() async throws {
        await signIn()
        transport.failure = URLError(.notConnectedToInternet)
        do {
            _ = try await client().meta()
            Issue.record("ожидалась ошибка")
        } catch let error as APIError {
            guard case .transport = error else {
                Issue.record("ожидалась транспортная ошибка, получено \(error)")
                return
            }
            #expect(error.userMessage.contains("интернет"))
        }
    }

    @Test func logoutRevokesAndAlwaysClearsLocally() async throws {
        await signIn()
        try transport.stub("DELETE", "/auth/session", status: 500, body: "")
        let counter = Counter()
        await client { await counter.increment() }.logout()
        #expect(await tokens.load() == nil)
        let calls = await counter.value
        #expect(transport.lastRequest?.httpMethod == "DELETE" && calls == 0)
    }

    @Test func adminPayoutsUseListMeta() async throws {
        await signIn()
        try transport.stub("GET", "/admin/payouts", fixture: "admin_payouts")
        let payouts = try await client().pendingPayouts()
        #expect(payouts.count == 1 && payouts.total == 3000)
        #expect(transport.lastRequest?.url?.query == "status=pending")
    }

    @Test func blockUsesProperVerb() async throws {
        await signIn()
        try transport.stub("POST", "/admin/users/5/unblock", body: #"{"data":{"id":5,"role":"worker","full_name":"Иван","company_name":null,"phone":"+79781234567","region":"Крым","city":"Ялта","inn":"500100732259","verified":false,"blocked":false,"strikes":0,"rating":null,"rating_count":0}}"#)
        let user = try await client().setBlocked(userId: 5, blocked: false)
        #expect(!user.blocked && transport.lastRequest?.url?.path == "/api/v1/admin/users/5/unblock")
    }
}
