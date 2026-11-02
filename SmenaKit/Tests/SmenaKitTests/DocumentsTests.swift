import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SmenaKit

@Suite("Документы: ответы сервера и ссылки")
struct DocumentsDecodingTests {
    let transport = FakeTransport()
    let tokens = MemoryTokenStore()
    let base = URL(string: "https://api.example.ru/")!

    func client() async -> SmenaClient {
        await tokens.save(SessionToken(accessToken: "tok-123", expiresAt: msk(2030, 1, 1), telegramId: 100))
        return SmenaClient(baseURL: base, transport: transport, tokens: tokens, now: { Make.now }, onUnauthorized: {})
    }

    static let act = """
    {"id":200012,"kind":"act","kind_title":"Акт","number":"А-000012","title":"Акт об оказании услуг: Сборщик",
     "status":"awaiting","status_title":"Ждёт подписи","amount":2400,"created_at":"2025-07-12T18:00:00+03:00",
     "shift_id":5,"booking_id":12,"topup_id":null,"counterparty":"ООО «Склад»","can_sign":true,
     "content_hash":"ab12cd34ef56ab12cd34ef56ab12cd34ef56ab12cd34ef56ab12cd34ef56ab12",
     "signatures":[{"party":"employer","signer":"ООО «Склад»","signed_at":"2025-07-12T18:05:00+03:00",
       "how":"подтверждение смены в аккаунте заказчика"}]}
    """

    @Test func decodesListAndSigns() async throws {
        try transport.stub("GET", "/documents", body: #"{"data":[\#(Self.act)],"meta":{"offset":0,"limit":50,"has_more":true,"awaiting":1}}"#)
        let api = await client()
        let list = try await api.documents(kind: .act, offset: 0, limit: 50)
        #expect(list.hasMore && list.awaiting == 1 && list.items.count == 1)
        let firstDoc = list.items.first
        let doc = try #require(firstDoc)
        #expect(doc.kind == .act && doc.status == .awaiting && doc.isSignable && doc.amount == 2400 && doc.bookingId == 12)
        #expect(doc.signature(.employer)?.how?.contains("подтверждение") == true && doc.signature(.worker) == nil)
        #expect(DocumentText.subtitle(doc).hasPrefix("№ А-000012 · \(Format.money(2400)) · "))
        #expect(doc.status.tone == .accent && DocumentText.status(doc) == "Ждёт подписи")
        let query = transport.lastRequest?.url?.query ?? ""
        #expect(query.contains("kind=act") && query.contains("offset=0") && query.contains("limit=50"))

        let signedJSON = Self.act.replacingOccurrences(of: #""can_sign":true"#, with: #""can_sign":false"#)
        try transport.stub("POST", "/documents/200012/sign", body: #"{"data":\#(signedJSON)}"#)
        let signed = try await api.signDocument(id: 200012)
        #expect(!signed.isSignable && transport.lastRequest?.httpMethod == "POST")
    }

    @Test func decodesOfferAndLink() async throws {
        try transport.stub("POST", "/legal/offer/accept", body: """
        {"data":{"offer":{"version":"2026-11-01","accepted":true,"url":"/api/v1/legal/offer","accepted_at":"2025-07-14T10:00:00+03:00","required":true},
         "document":{"id":1,"kind":"offer","number":"ОФ-1-20261101","title":"Принятие оферты","status":"signed","created_at":"2025-07-14T10:00:00+03:00",
         "signatures":[{"party":"worker","signer":"Анна","signed_at":"2025-07-14T10:00:00+03:00","how":null}]}}}
        """)
        try transport.stub("POST", "/documents/1/link", body: """
        {"data":{"url":"https://api.example.ru/api/v1/documents/1/pdf?exp=1752480000&sig=0123456789abcdef0123456789abcdef01234567",
         "expires_at":"2025-07-14T10:10:00+03:00","filename":"offer.pdf"}}
        """)
        let api = await client()
        let accepted = try await api.acceptOffer(version: "2026-11-01")
        #expect(accepted.offer.accepted && !accepted.offer.needsAcceptance && accepted.document.kind == .offer)
        #expect(accepted.document.kindTitle == nil && DocumentText.kind(accepted.document) == "Оферта")
        #expect(try transport.lastBody()["version"] as? String == "2026-11-01")
        let link = try await api.documentLink(id: 1)
        #expect(SafeLinks.documentURL(link.url, apiBase: base) != nil && link.filename == "offer.pdf")
    }

    @Test func meAndMetaCarryOffer() throws {
        let me = try SmenaJSON.decoder().decode(Me.self, from: Data("""
        {"telegram_id":1,"registered":true,"is_admin":false,"profile":null,
         "offer":{"version":"2026-11-01","accepted":false,"url":"/api/v1/legal/offer","accepted_at":null,"required":true},
         "documents_awaiting":2}
        """.utf8))
        #expect(me.offer?.needsAcceptance == true && me.documentsAwaiting == 2)
        // Старый сервер: оферты нет — ничего не требуем.
        let old = try SmenaJSON.decoder().decode(Me.self, from: Data(#"{"telegram_id":1,"registered":true,"is_admin":false,"profile":null}"#.utf8))
        #expect(old.offer == nil && old.documentsAwaiting == nil)
        #expect(OfferStatus(version: "v", accepted: false, required: false).needsAcceptance == false)
    }

    @Test func documentLinks() {
        let api = URL(string: "https://api.example.ru")!
        let sig = "0123456789abcdef0123456789abcdef01234567"
        #expect(SafeLinks.documentURL("https://api.example.ru/api/v1/documents/12/pdf?exp=1752480000&sig=\(sig)", apiBase: api) != nil)
        #expect(SafeLinks.documentURL("/api/v1/documents/12/pdf?exp=1752480000&sig=\(sig)", apiBase: api)?.absoluteString
                == "https://api.example.ru/api/v1/documents/12/pdf?exp=1752480000&sig=\(sig)")
        #expect(SafeLinks.documentURL("/api/v1/legal/offer", apiBase: api)?.absoluteString == "https://api.example.ru/api/v1/legal/offer")
        #expect(SafeLinks.documentURL("https://API.example.ru./api/v1/legal/offer", apiBase: api) != nil)
        // Чужой хост, порт, схема, логин в адресе, фрагмент, лишние параметры, другой путь — нельзя.
        #expect(SafeLinks.documentURL("https://evil.ru/api/v1/legal/offer", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("https://api.example.ru:8443/api/v1/legal/offer", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("http://api.example.ru/api/v1/legal/offer", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("https://u@api.example.ru/api/v1/legal/offer", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("https://api.example.ru/api/v1/legal/offer#x", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("https://api.example.ru/api/v1/legal/offer?x=1", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("https://api.example.ru/api/v1/documents/12/pdf", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("https://api.example.ru/api/v1/documents/12/pdf?exp=1&sig=XYZ", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("https://api.example.ru/api/v1/documents/x/pdf?exp=1&sig=\(sig)", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("https://api.example.ru/api/v1/wallet", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("//evil.ru/api/v1/legal/offer", apiBase: api) == nil)
        #expect(SafeLinks.documentURL("javascript:alert(1)", apiBase: api) == nil)
        #expect(SafeLinks.documentURL(nil, apiBase: api) == nil)
        // Отладка с сервером в локальной сети по HTTP.
        let local = URL(string: "http://192.168.1.5:8080")!
        #expect(SafeLinks.documentURL("/api/v1/legal/offer", apiBase: local, allowHTTP: true) != nil)
        #expect(SafeLinks.documentURL("/api/v1/legal/offer", apiBase: local) == nil)
    }
}

@MainActor
@Suite("Документы: демо и экраны")
struct DocumentsFeatureTests {
    let clock = TestClock()
    let apiBase = URL(string: "https://api.example.ru")!

    @Test func workerSignsAct() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .worker)
        let refreshed = Counter()
        let model = DocumentsModel(api: api, apiBase: apiBase, debugLinks: false) { await refreshed.increment() }
        await model.load()
        #expect(model.loaded && model.items.contains { $0.kind == .offer } && model.items.contains { $0.kind == .contract })
        #expect(model.awaiting == 1 && model.items.filter(\.isSignable).count == 1)
        let me = try await api.me()
        #expect(me.offer?.accepted == true && me.documentsAwaiting == 1)

        let signable = model.items.first { $0.isSignable }
        let act = try #require(signable)
        #expect(act.kind == .act && act.signature(.employer) != nil && act.signature(.worker) == nil)
        #expect(await model.sign(act))
        #expect(model.awaiting == 0 && model.opened?.signature(.worker) != nil && model.opened?.status == .signed)
        #expect(await refreshed.value == 1)
        #expect(try await api.me().documentsAwaiting == 0)
        #expect(await !model.sign(model.opened!))

        await model.select(.contract)
        #expect(model.filter == .contract && !model.items.isEmpty && model.items.allSatisfy { $0.kind == .contract })
        // Отменённая запись — договор расторгнут.
        #expect(model.items.contains { $0.status == .cancelled })

        // В демо PDF нет — понятная ошибка, ссылка не открывается.
        await model.openPDF(act)
        #expect(model.externalURL == nil && model.notice?.style == .error && model.linkingId == nil)
    }

    @Test func offerRequiredUntilAccepted() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .worker, offerAccepted: false)
        let me = try await api.me()
        #expect(me.offer?.needsAcceptance == true)
        let page = try await api.shifts(city: nil, category: nil, limit: 50, offset: 0)
        let firstShift = page.items.first
        let shift = try #require(firstShift)
        do {
            _ = try await api.book(shiftId: shift.id)
            Issue.record("запись без оферты")
        } catch let error as APIError {
            #expect(error.code == "offer_required")
        }
        await #expect(throws: APIError.self) { _ = try await api.acceptOffer(version: "1999-01-01") }
        let offerVersion = me.offer?.version
        let version = try #require(offerVersion)
        let accepted = try await api.acceptOffer(version: version)
        #expect(accepted.offer.accepted && accepted.document.kind == .offer && accepted.document.isSignable == false)
        let docs = try await api.documents(kind: .offer, offset: 0, limit: 10)
        #expect(docs.items.count == 1 && docs.items[0].signature(.worker)?.how?.contains("Принимаю") == true)
    }

    @Test func appModelAcceptsOffer() async throws {
        let app = AppModel(api: DemoAPI(), makeDemoAPI: { role in DemoAPI(registeredAs: role, offerAccepted: false) })
        await app.enterDemo(as: .employer)
        #expect(app.phase == .ready && app.offerPrompt)
        app.offerPostponed = true
        #expect(!app.offerPrompt && app.me?.offer?.needsAcceptance == true)
        #expect(await app.acceptOffer())
        #expect(app.me?.offer?.accepted == true && app.me?.offer?.needsAcceptance == false && app.notice != nil)
    }

    @Test func employerInvoiceDocument() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .employer)
        let topup = try await api.createTopup(amount: 5000)
        let topupDoc = topup.documentId
        let id = try #require(topupDoc)
        let doc = try await api.document(id: id)
        #expect(doc.kind == .invoice && doc.status == .issued && doc.amount == 5000 && doc.topupId == topup.id)
        let wallet = WalletModel(api: api, apiBase: apiBase, debugLinks: false)
        await wallet.openInvoicePDF(topup)
        #expect(wallet.externalURL == nil && wallet.notice?.style == .error)
        let list = try await api.documents(kind: nil, offset: 0, limit: 2)
        #expect(list.items.count == 2 && list.hasMore)
    }
}
