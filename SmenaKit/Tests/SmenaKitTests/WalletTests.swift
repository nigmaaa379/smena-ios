import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SmenaKit

@Suite("Кошелёк: ответы сервера")
struct WalletDecodingTests {
    let transport = FakeTransport()
    let tokens = MemoryTokenStore()
    let base = URL(string: "https://api.example.ru/")!

    func client() async -> SmenaClient {
        await tokens.save(SessionToken(accessToken: "tok-123", expiresAt: msk(2030, 1, 1), telegramId: 100))
        return SmenaClient(baseURL: base, transport: transport, tokens: tokens, now: { Make.now }, onUnauthorized: {})
    }

    static let worker = """
    {"data":{"role":"worker","summary":{"guaranteed":4800,"pending":2400,"paid":2600,"month":5000,"completed":2,"failed":2400},
     "payout_methods":[{"id":7,"purpose":"payout","type":"sbp","status":"active","title":"СБП · Т-Банк · +7 978 ***-**-67",
       "card_last4":null,"card_type":null,"bank":"Т-Банк","phone_masked":"+7 978 ***-**-67","is_default":true,
       "confirmation_url":null,"created_at":"2025-07-01T10:00:00+03:00"},
       {"id":8,"purpose":"payout","type":"card","status":"broken","title":"Карта","is_default":false}],
     "can_add_card":true,
     "transactions":[{"id":"payout-3","kind":"payout","title":"Смена «Сборщик»","amount":2400,"status":"failed",
       "status_title":"Не прошла","at":"2025-07-10T18:00:00+03:00","shift_id":12,"method_title":null,"error":"Банк отклонил перевод"},
       {"id":"x-1","kind":"bonus","title":"Новое","amount":100,"status":"done","status_title":"Готово","at":"2025-07-09T18:00:00+03:00"}]}}
    """

    static let employer = """
    {"data":{"role":"employer","balance":{"available":30000,"reserved":4800,"awaiting":10000},
     "payment_methods":[{"id":3,"purpose":"payment","type":"card","status":"pending","title":"Visa •• 1111","card_last4":"1111",
       "card_type":"Visa","bank":null,"phone_masked":null,"is_default":false,
       "confirmation_url":"https://yoomoney.ru/checkout/payments/v2/contract?orderId=abc","created_at":"2025-07-01T10:00:00+03:00"}],
     "can_add_card":true,"can_topup":true,"topup_min":5000,
     "topups":[{"id":5,"number":"НС-000005","amount":10000,"status":"awaiting","created_at":"2025-07-12T09:00:00+03:00",
       "paid_at":null,"invoice":{"recipient":{"name":"ООО «НаСмену»","inn":"9102012345","kpp":"","account":"40702810900000012345",
       "bik":"044525974","bank":"АО «ТБанк»","corr":"30101810145250000974"},"purpose":"Пополнение баланса по счёту НС-000005",
       "payer":{"name":"ООО «Ромашка»","inn":"7701234567","kpp":null}}}],
     "transactions":[]}}
    """

    @Test func decodesWorkerWallet() async throws {
        try transport.stub("GET", "/wallet", body: Self.worker)
        let wallet = try await client().wallet()
        #expect(wallet.isWorker && wallet.summary?.failed == 2400 && wallet.summary?.guaranteed == 4800)
        #expect(wallet.methods.map(\.id) == [7, 8])
        #expect(wallet.payoutMethods[0].isDefault && wallet.payoutMethods[0].type == .sbp && wallet.payoutMethods[0].isActive)
        #expect(!wallet.payoutMethods[1].isActive)
        #expect(wallet.transactions.map(\.kind) == [.payout, .other])
        #expect(wallet.transactions[0].error == "Банк отклонил перевод" && wallet.transactions[0].status.tone == .negative)
        #expect(wallet.canTopup == false && wallet.paymentMethods.isEmpty)
        // Выплаты не прошли, но способ есть — подсказка про проверку реквизитов.
        #expect(WalletText.payoutHint(wallet)?.contains("не прошли") == true)
    }

    @Test func decodesEmployerWallet() async throws {
        try transport.stub("GET", "/wallet", body: Self.employer)
        let wallet = try await client().wallet()
        #expect(!wallet.isWorker && wallet.balance == EmployerBalance(available: 30000, reserved: 4800, awaiting: 10000))
        #expect(wallet.methods.first?.status == .pending && wallet.activeCards.isEmpty)
        #expect(wallet.topupMin == 5000 && wallet.canTopup)
        let topup = try #require(wallet.topups.first)
        #expect(topup.status == .awaiting && topup.invoice.recipient?.bik == "044525974" && topup.invoice.payer?.kpp == nil)
        let text = WalletText.invoiceText(topup)
        #expect(text.contains("БИК: 044525974") && text.contains("Сумма: 10000 ₽") && !text.contains("КПП"))
    }

    @Test func fundingSendsSourceAndMethod() async throws {
        try transport.stub("POST", "/shifts/12/funding", status: 409,
                           body: #"{"error":{"code":"conflict","message":"На балансе недостаточно денег"}}"#)
        let api = await client()
        await #expect(throws: APIError.self) { _ = try await api.startFunding(shiftId: 12, source: .card, methodId: 3) }
        let body = try transport.lastBody()
        #expect(body["source"] as? String == "card" && body["method_id"] as? Int == 3)

        // Оплата на странице партнёра — без тела, как у старых версий приложения.
        await #expect(throws: APIError.self) { _ = try await api.startFunding(shiftId: 12) }
        #expect(transport.lastRequest?.httpBody == nil)
    }

    @Test func walletRequests() async throws {
        try transport.stub("DELETE", "/wallet/methods/7", status: 204)
        try transport.stub("POST", "/wallet/topups", status: 422,
                           body: #"{"error":{"code":"validation_failed","message":"Проверьте","details":[{"field":"amount","message":"Мало"}]}}"#)
        let api = await client()
        try await api.removeMethod(id: 7)
        #expect(transport.lastRequest?.httpMethod == "DELETE")
        do {
            _ = try await api.createTopup(amount: 10)
            Issue.record("ожидали ошибку")
        } catch let error as APIError {
            #expect(error.status == 422 && error.fieldErrors["amount"] == "Мало")
        }
        #expect(try transport.lastBody()["amount"] as? Int == 10)
    }
}

@Suite("Кошелёк: правила")
struct WalletRulesTests {
    @Test func amounts() {
        #expect(WalletText.parseAmount("50 000 ₽") == 50000)
        #expect(WalletText.parseAmount("") == nil && WalletText.parseAmount("abc") == nil)
        #expect(WalletText.parseAmount("99999999999") == nil)
        #expect(WalletText.topupIssue(nil, min: 1000) != nil)
        #expect(WalletText.topupIssue(999, min: 1000)?.contains("Минимальная") == true)
        #expect(WalletText.topupIssue(1000, min: 1000) == nil)
        #expect(WalletText.topupIssue(WalletText.topupMax + 1, min: 1000) != nil)
        #expect(WalletText.signedMoney(2400).hasPrefix("+") && !WalletText.signedMoney(-2400).hasPrefix("+"))
    }

    @Test func sbpDraft() {
        #expect(Set(SbpDraft().issues().keys) == ["phone", "bank"])
        let draft = SbpDraft(phone: "8 978 123 45 67", bank: "Т-Банк")
        #expect(draft.issues().isEmpty && draft.normalizedPhone == "+79781234567")
    }

    @Test func fundingOptions() {
        let funding = Funding(status: .unfunded, amount: 4800, fee: 0, total: 4800)
        #expect(FundingOption.options(funding, wallet: nil).map(\.source) == [.checkout])

        let card = PaymentMethod(id: 3, purpose: .payment, type: .card, title: "Мир •• 4242", isDefault: true)
        let pending = PaymentMethod(id: 4, purpose: .payment, type: .card, status: .pending, title: "Visa •• 1111")
        var wallet = Wallet(role: .employer, balance: EmployerBalance(available: 3000), paymentMethods: [pending, card],
                            canTopup: true)
        var options = FundingOption.options(funding, wallet: wallet)
        #expect(options.map(\.source) == [.checkout, .card, .balance])
        #expect(options.last?.enabled == false && options.last?.subtitle.contains("не хватает") == true)
        #expect(FundingOption.preferred(options, wallet: wallet)?.id == "card:3")

        wallet.paymentMethods = []
        wallet.balance = EmployerBalance(available: 10000)
        options = FundingOption.options(funding, wallet: wallet)
        #expect(FundingOption.preferred(options, wallet: wallet)?.source == .balance)

        wallet.balance = EmployerBalance(available: 0)
        wallet.canTopup = false
        #expect(FundingOption.options(funding, wallet: wallet).count == 1)
        // У исполнителя кошелёк не влияет на оплату.
        #expect(FundingOption.options(funding, wallet: Wallet(role: .worker)).count == 1)
    }

    @Test func cardFormLinks() {
        let api = URL(string: "https://api.nasmenu.ru/")!
        let nonce = String(repeating: "a1", count: 12)
        #expect(SafeLinks.isCardFormURL(URL(string: "https://api.nasmenu.ru/api/v1/wallet/card-form/\(nonce)"), apiBase: api))
        #expect(SafeLinks.isCardFormURL(URL(string: "https://API.nasmenu.ru./api/v1/wallet/card-form/\(nonce)"), apiBase: api))
        #expect(!SafeLinks.isCardFormURL(URL(string: "https://evil.ru/api/v1/wallet/card-form/\(nonce)"), apiBase: api))
        #expect(!SafeLinks.isCardFormURL(URL(string: "https://api.nasmenu.ru/api/v1/wallet/card-form/short"), apiBase: api))
        #expect(!SafeLinks.isCardFormURL(URL(string: "https://api.nasmenu.ru/api/v1/wallet/card-form/\(nonce)?x=1"), apiBase: api))
        #expect(!SafeLinks.isCardFormURL(URL(string: "http://api.nasmenu.ru/api/v1/wallet/card-form/\(nonce)"), apiBase: api,
                                         allowHTTP: true))
        let local = URL(string: "http://192.168.1.5:8080")!
        #expect(SafeLinks.isCardFormURL(URL(string: "http://192.168.1.5:8080/api/v1/wallet/card-form/\(nonce)"), apiBase: local,
                                        allowHTTP: true))
        #expect(!SafeLinks.isCardFormURL(URL(string: "http://192.168.1.5:8080/api/v1/wallet/card-form/\(nonce)"), apiBase: local))
        #expect(!SafeLinks.isCardFormURL(nil, apiBase: api))
    }
}

@MainActor
@Suite("Кошелёк: экраны")
struct WalletFeatureTests {
    let clock = TestClock()
    let apiBase = URL(string: "https://api.example.ru")!

    @Test func workerAddsSbpAndStuckPayoutsGoOut() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .worker)
        let model = WalletModel(api: api, apiBase: apiBase, debugLinks: false)
        await model.load()
        let wallet = try #require(model.wallet)
        #expect(wallet.isWorker && wallet.payoutMethods.isEmpty)
        #expect((wallet.summary?.pending ?? 0) > 0 && WalletText.payoutHint(wallet) == WalletText.noPayoutMethod)

        await model.prepareSbp()
        #expect(model.banks.contains("Т-Банк"))
        #expect(await !model.addSbp())
        #expect(model.sbpIssues["phone"] != nil && model.sbpIssues["bank"] != nil)

        model.sbp = SbpDraft(phone: "8 978 123 45 67", bank: "Т-Банк")
        #expect(await model.addSbp())
        #expect(model.sbp == SbpDraft() && model.notice?.style != .error)
        let method = try #require(model.wallet?.payoutMethods.first)
        #expect(method.isDefault && method.type == .sbp && method.title.contains("Т-Банк"))
        #expect(model.wallet?.summary?.pending == 0)
        #expect(model.transactions.contains { $0.kind == .payout && $0.status == .done })

        // Тот же номер с тем же банком — конфликт, форма не закрывается.
        model.sbp = SbpDraft(phone: "+7 978 123-45-67", bank: "Т-Банк")
        #expect(await !model.addSbp())
        #expect(model.notice?.style == .error)

        await model.addPayoutCard()
        #expect(model.externalURL == nil && model.wallet?.payoutMethods.count == 2)
        let card = try #require(model.wallet?.payoutMethods.first { $0.type == .card })
        #expect(!card.isDefault)
        await model.makeDefault(card)
        #expect(model.wallet?.payoutMethods.first { $0.isDefault }?.id == card.id)
        await model.remove(card)
        #expect(model.wallet?.payoutMethods.count == 1 && model.wallet?.payoutMethods.first?.isDefault == true)
    }

    @Test func employerTopupAndBalanceFunding() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .employer)
        let model = WalletModel(api: api, apiBase: apiBase, debugLinks: false)
        await model.load()
        let wallet = try #require(model.wallet)
        #expect(!wallet.isWorker && wallet.canTopup && wallet.balance?.available == 30000)
        #expect(wallet.activeCards.count == 1 && wallet.topups.first?.status == .paid)

        model.topupText = "500"
        #expect(await !model.createTopup())
        #expect(model.topupIssue?.contains("Минимальная") == true)
        model.topupText = "20 000"
        #expect(await model.createTopup())
        let opened = try #require(model.openedTopup)
        #expect(opened.amount == 20000 && opened.status == .awaiting && opened.invoice.recipient != nil)
        #expect(model.wallet?.balance?.awaiting == 20000 && model.topupText.isEmpty)

        // Админ сверил выписку — деньги на балансе.
        let admin = AdminModel(api: api)
        await admin.load()
        let awaiting = try #require(admin.topups.first { $0.id == opened.id })
        #expect(await admin.confirmTopup(awaiting, bankRef: " п/п 15 "))
        #expect(admin.topups.isEmpty)
        await model.load()
        #expect(model.wallet?.balance?.available == 50000 && model.openedTopup?.status == .paid)

        // Второй счёт можно отменить.
        model.topupText = "1000"
        #expect(await model.createTopup())
        let second = try #require(model.openedTopup)
        await model.cancelTopup(second)
        #expect(model.openedTopup == nil && model.wallet?.balance?.awaiting == 0)
    }

    @Test func rosterPaysFromBalanceOrSavedCard() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .employer)
        let meta = try await api.meta()
        let start = msk(2025, 7, 16, 9)
        func newShift() async throws -> Shift {
            try await api.createShift(ShiftDraft(
                title: "Сборщик заказов", category: "warehouse", city: "Симферополь", address: "ул. Ленина, 1",
                lat: 44.95, lon: 34.1, startsAt: start, endsAt: start.addingTimeInterval(8 * 3600), pay: 2400, slots: 2,
                description: ""))
        }
        let roster = RosterModel(api: api, shift: try await newShift(), rules: meta.rules, escrow: meta.escrowRules,
                                 walletMeta: meta.walletMeta, now: clock.closure)
        await roster.load()
        #expect(roster.fundingOptions.map(\.source) == [.checkout, .card, .balance])
        #expect(roster.selectedOption?.source == .card)
        roster.selectedOptionId = "balance:0"
        #expect(roster.selectedOption?.source == .balance)
        await roster.startFunding()
        #expect(roster.funding?.status == .funded && roster.paymentURL == nil)
        let wallet = try await api.wallet()
        let total = try #require(roster.funding?.total)
        #expect(wallet.balance?.available == 30000 - total)
        #expect(wallet.transactions.contains { $0.shiftId == roster.shift.id && $0.amount == -total })

        // Недоступный вариант (не хватает денег) не выбирается — остаётся карта по умолчанию.
        let second = RosterModel(api: api, shift: try await newShift(), rules: meta.rules, escrow: meta.escrowRules,
                                 walletMeta: meta.walletMeta, now: clock.closure)
        await second.load()
        if let balance = second.fundingOptions.first(where: { $0.source == .balance }), !balance.enabled {
            second.selectedOptionId = balance.id
            #expect(second.selectedOption?.source == .card)
        }
        await second.startFunding()
        #expect(second.funding?.status == .funded)
    }
}
