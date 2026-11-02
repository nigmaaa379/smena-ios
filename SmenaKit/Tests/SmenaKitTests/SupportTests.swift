import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SmenaKit

@Suite("Поддержка и пуши: ответы сервера")
struct SupportClientTests {
    let transport = FakeTransport()
    let tokens = MemoryTokenStore()
    let base = URL(string: "https://api.example.ru/")!

    func client() async -> SmenaClient {
        await tokens.save(SessionToken(accessToken: "tok-123", expiresAt: msk(2030, 1, 1), telegramId: 100))
        return SmenaClient(baseURL: base, transport: transport, tokens: tokens, now: { Make.now }, onUnauthorized: {})
    }

    static let ticket = """
    {"id":7,"topic":"payment","topic_title":"Оплата и выплаты","subject":"Не пришла оплата","status":"answered",
     "status_title":"Есть ответ","unread":true,"booking_id":12,"created_at":"2025-07-12T18:00:00+03:00",
     "updated_at":"2025-07-12T19:00:00+03:00",
     "last_message":{"id":31,"author":"support","body":"Выплата ушла по СБП.","created_at":"2025-07-12T19:00:00+03:00"}}
    """

    static let full = """
    {"id":7,"topic":"payment","topic_title":"Оплата и выплаты","subject":"Не пришла оплата","status":"open",
     "status_title":"Ждёт ответа","unread":false,"booking_id":null,"created_at":"2025-07-12T18:00:00+03:00",
     "updated_at":"2025-07-12T19:05:00+03:00",
     "last_message":{"id":32,"author":"user","body":"Спасибо, жду","created_at":"2025-07-12T19:05:00+03:00"},
     "messages":[{"id":30,"author":"user","body":"Не пришла оплата за субботу","created_at":"2025-07-12T18:00:00+03:00"},
                 {"id":31,"author":"support","body":"Выплата ушла по СБП.","created_at":"2025-07-12T19:00:00+03:00"},
                 {"id":32,"author":"user","body":"Спасибо, жду","created_at":"2025-07-12T19:05:00+03:00"}]}
    """

    @Test func decodesTicketsAndUnread() async throws {
        try transport.stub("GET", "/support/tickets", body: #"{"data":[\#(Self.ticket)],"meta":{"offset":0,"limit":50,"has_more":false,"unread":1}}"#)
        let api = await client()
        let page = try await api.supportTickets(offset: 0, limit: 50)
        #expect(page.unread == 1 && !page.hasMore && page.items.count == 1)
        let first = page.items.first
        let ticket = try #require(first)
        #expect(ticket.isUnread && ticket.status == .answered && ticket.bookingId == 12 && ticket.messages == nil)
        #expect(ticket.lastMessage?.author == .support && ticket.status.tone == .accent)
        #expect(SupportText.status(ticket) == "Есть ответ")
        #expect(SupportText.preview(ticket) == "Поддержка: Выплата ушла по СБП.")
        #expect(SupportText.topic(ticket, meta: SupportMeta()) == "Оплата и выплаты")
        let query = transport.lastRequest?.url?.query ?? ""
        #expect(query.contains("offset=0") && query.contains("limit=50"))
    }

    @Test func createsRepliesAndCloses() async throws {
        let api = await client()
        try transport.stub("POST", "/support/tickets", status: 201, body: #"{"data":\#(Self.full)}"#)
        let created = try await api.createSupportTicket(topic: "payment", message: "Не пришла оплата за субботу", subject: "", bookingId: 12)
        #expect(created.thread.count == 3 && created.status == .open)
        let body = try transport.lastBody()
        #expect(body["topic"] as? String == "payment" && body["message"] as? String == "Не пришла оплата за субботу")
        #expect(body["booking_id"] as? Int == 12)

        try transport.stub("POST", "/support/tickets/7/messages", body: #"{"data":\#(Self.full)}"#)
        _ = try await api.replySupport(id: 7, message: "Спасибо, жду")
        let reply = try transport.lastBody()
        #expect(reply["message"] as? String == "Спасибо, жду")

        let closedJSON = Self.full.replacingOccurrences(of: #""status":"open""#, with: #""status":"closed""#)
        try transport.stub("POST", "/support/tickets/7/close", body: #"{"data":\#(closedJSON)}"#)
        let closed = try await api.closeSupportTicket(id: 7)
        #expect(closed.isClosed && transport.lastRequest?.httpMethod == "POST")
    }

    @Test func adminListWithUser() async throws {
        let admin = Self.ticket.replacingOccurrences(of: #""id":7,"#,
                                                     with: #""id":7,"user":{"id":555,"name":"Анна","role":"worker","phone":"+79780000000"},"#)
        try transport.stub("GET", "/admin/support", body: #"{"data":[\#(admin)],"meta":{"open":4}}"#)
        let api = await client()
        let list = try await api.adminSupport(status: .open)
        #expect(list.open == 4 && list.items.count == 1)
        #expect(list.items.first?.user.name == "Анна" && list.items.first?.user.role == .worker && list.items.first?.ticket.id == 7)
        #expect((transport.lastRequest?.url?.query ?? "").contains("status=open"))

        try transport.stub("POST", "/admin/support/7/reply", body: #"{"data":\#(admin)}"#)
        let replied = try await api.adminReplySupport(id: 7, message: "Проверили — деньги ушли")
        let replyBody = try transport.lastBody()
        #expect(replied.user.id == 555 && replyBody["message"] as? String == "Проверили — деньги ушли")
    }

    @Test func registersAndRemovesDevice() async throws {
        let api = await client()
        try transport.stub("POST", "/devices", body: #"{"data":{"platform":"ios","environment":"sandbox","push_enabled":true}}"#)
        let device = try await api.registerDevice(token: "ab01", environment: .sandbox, appVersion: "1.0.0 (1)")
        #expect(device.platform == "ios" && device.pushEnabled == true)
        let body = try transport.lastBody()
        #expect(body["platform"] as? String == "ios" && body["token"] as? String == "ab01")
        #expect(body["environment"] as? String == "sandbox" && body["app_version"] as? String == "1.0.0 (1)")

        try transport.stub("DELETE", "/devices/ab01", status: 204, body: "")
        try await api.unregisterDevice(token: "ab01")
        #expect(transport.lastRequest?.httpMethod == "DELETE" && transport.lastRequest?.url?.path.hasSuffix("/devices/ab01") == true)
    }

    @Test func metaAndRules() throws {
        let json = #"{"support":{"topics":[{"code":"payment","title":"Оплата"}],"message_min":10,"message_max":2000,"contact":"@nasmenu_help"},"push":{"ios":true,"android":false}}"#
        let meta = try SmenaJSON.decoder().decode(SupportMetaProbe.self, from: Data(json.utf8))
        #expect(meta.support.topicList.count == 1 && meta.support.maxLength == 2000 && meta.push.ios == true)
        #expect(SupportMeta().topicList.count == SupportMeta.defaultTopics.count)

        #expect(SupportText.contactURL("@nasmenu_help")?.absoluteString == "https://t.me/nasmenu_help")
        #expect(SupportText.contactURL("help@nasmenu.ru")?.absoluteString == "mailto:help@nasmenu.ru")
        #expect(SupportText.contactURL("https://nasmenu.ru/help")?.host == "nasmenu.ru")
        #expect(SupportText.contactURL("javascript:alert(1)") == nil && SupportText.contactURL("@bad name") == nil)
        #expect(SupportText.contactURL(nil) == nil)

        let rules = SupportMeta()
        #expect(SupportText.messageError("", meta: rules) == nil && !SupportText.canSend("", meta: rules))
        #expect(SupportText.messageError("коротко", meta: rules) != nil)
        #expect(SupportText.canSend("Не пришла оплата", meta: rules))
        #expect(SupportText.canSend("ок", meta: rules, minimum: 2))
        #expect(!SupportText.canSend(String(repeating: "а", count: 2001), meta: rules))
        #expect(SupportText.shortSubject(String(repeating: "слово ", count: 20)).hasSuffix("…"))
        #expect(PushToken.hex(Data([0x00, 0xab, 0x10])) == "00ab10")
        #expect(SupportText.adminAuthor(.user, userName: " ") == "Пользователь")
    }
}

/// Только поддержка и пуши из `meta` — без остальных справочников.
private struct SupportMetaProbe: Decodable {
    let support: SupportMeta
    let push: PushMeta
}

@MainActor
@Suite("Поддержка: демо и экраны")
struct SupportFeatureTests {
    let clock = TestClock()

    @Test func workerReadsAnswerAndWrites() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .worker)
        #expect(try await api.me().supportUnread == 1)
        let refreshed = Counter()
        let model = SupportModel(api: api) { await refreshed.increment() }
        await model.load()
        #expect(model.loaded && model.tickets.count == 2 && model.counter == 1)
        let answered = model.tickets.first { $0.isUnread }
        let unread = try #require(answered)

        await model.open(id: unread.id)
        #expect(model.opened?.id == unread.id && (model.opened?.thread.count ?? 0) >= 2)
        #expect(model.counter == 0 && model.tickets.allSatisfy { !$0.isUnread })
        #expect(await refreshed.value == 1)
        #expect(try await api.me().supportUnread == 0)

        model.draft = "Спасибо, пришло!"
        #expect(model.canSend)
        #expect(await model.send())
        #expect(model.draft.isEmpty && model.opened?.status == .open && model.opened?.thread.last?.author == .user)
        #expect(model.tickets.first?.id == unread.id && model.tickets.first?.messages == nil)

        #expect(await model.close())
        #expect(model.opened?.isClosed == true && model.notice != nil)

        let created = await model.create(topic: "documents", message: "Не открывается акт в PDF, что делать?")
        let ticket = try #require(created)
        #expect(ticket.subject == "Не открывается акт в PDF, что делать?" && model.tickets.first?.id == ticket.id)
        #expect(model.opened?.id == ticket.id && model.notice?.style == .success)

        let tooShort = await model.create(topic: "other", message: "коротко")
        #expect(tooShort == nil && model.notice?.style == .error)
    }

    @Test func limitOfOpenTickets() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .worker)
        let model = SupportModel(api: api)
        await model.load()
        for index in 0..<4 {
            let made = await model.create(topic: "other", message: "Вопрос номер \(index) про смену")
            #expect(made != nil)
        }
        // Обращение с ответом поддержки тоже не закрыто: с ним открытых уже 5 — следующее сверх лимита.
        let extra = await model.create(topic: "other", message: "Ещё один вопрос про смену")
        #expect(extra == nil && model.notice?.style == .error)
    }

    @Test func adminAnswers() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .worker)
        let user = SupportModel(api: api)
        await user.load()
        let made = await user.create(topic: "payment", message: "Не пришла оплата за вчерашнюю смену")
        let ticket = try #require(made)

        let admin = SupportModel(api: api, admin: true)
        #expect(admin.filter == .open)
        await admin.load()
        #expect(admin.tickets.contains { $0.id == ticket.id } && admin.counter >= 1)
        #expect(admin.user(for: ticket.id) != nil)
        let waiting = admin.counter

        await admin.open(id: ticket.id)
        admin.draft = "Проверили — деньги ушли, придут сегодня."
        #expect(await admin.send())
        #expect(admin.opened?.status == .answered && !admin.tickets.contains { $0.id == ticket.id })
        #expect(admin.counter == waiting - 1)

        await admin.select(nil)
        #expect(admin.filter == nil && admin.tickets.contains { $0.id == ticket.id })

        await user.load()
        // Непрочитанные: ответ из демо и только что отправленный администратором.
        #expect(user.counter == 2 && user.tickets.first { $0.id == ticket.id }?.isUnread == true)

        let panel = AdminModel(api: api)
        await panel.load()
        #expect(panel.supportOpen == admin.counter)
    }

    @Test func appModelRegistersPushToken() async throws {
        let demo = DemoAPI(now: clock.closure, registeredAs: .worker)
        let app = AppModel(api: DemoAPI(), pushEnvironment: .sandbox, appVersion: "1.0 (1)", makeDemoAPI: { _ in demo })
        await app.receivedPushToken("abc123")   // ещё не вошли — только запомнить
        #expect(app.pushToken == "abc123")
        #expect(await demo.registeredDevices.isEmpty)

        await app.enterDemo(as: .worker)
        #expect(app.phase == .ready && app.me?.supportUnread == 1)
        #expect(await demo.registeredDevices == ["abc123"])

        await app.pushReceived()
        #expect(app.pushCount == 1)

        await app.signOut()
        #expect(await demo.registeredDevices.isEmpty)
    }
}
