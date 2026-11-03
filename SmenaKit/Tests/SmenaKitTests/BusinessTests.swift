import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SmenaKit

private let start = Pricing.defaultTariffs[0]
private let business = Pricing.defaultTariffs[1]
private let network = Pricing.defaultTariffs[2]
private let info = PricingInfo(mode: "tariffs", vatPct: 22, tariffs: Pricing.defaultTariffs)

private func rates(_ code: String) -> Pricing.Rates {
    let t = info.tariff(code)!
    return Pricing.rates(info, subscription: Subscription(tariff: code, newPct: t.newPct, teamPct: t.teamPct,
                                                          guaranteePct: t.guaranteePct, guaranteeIncluded: t.guaranteeIncluded))
}

private func draft(_ starts: Date, pay: Int = 3000, slots: Int = 2, guarantee: Bool = false, urgent: Bool = false,
                   insurance: Bool = false, audience: String = "all") -> ShiftDraft {
    ShiftDraft(title: "Фасовщик", category: "warehouse", city: "Симферополь", address: "ул. Ленина, 1", lat: 44.95,
               lon: 34.1, startsAt: starts, endsAt: starts.addingTimeInterval(8 * 3600), pay: pay, slots: slots,
               guarantee: guarantee, urgent: urgent, insurance: insurance, audience: audience)
}

private func status(_ error: Error) -> Int? {
    if case let APIError.server(status, _, _, _) = error { return status }
    return nil
}

@Suite("Тарифы: формулы — те же, что services/pricing.py")
struct PricingTests {
    @Test func startQuoteWithAllOptionsMatchesServer() {
        let b = Pricing.quote(pay: 3000, slots: 2, guarantee: true, urgent: true, insurance: true, teamOnly: false,
                              rates: rates("start"))
        #expect(b.amount == 6000 && b.commission == 900 && b.guarantee == 300 && b.urgent == 199 && b.insurance == 58)
        #expect(b.vat == 321 && b.fee == 1778 && b.total == 7778)
    }

    @Test func teamOnlyShiftUsesTeamRate() {
        let b = Pricing.quote(pay: 3000, slots: 2, guarantee: false, urgent: false, insurance: false, teamOnly: true,
                              rates: rates("start"))
        #expect(b.commission == 360 && b.commissionPct == 6 && b.teamOnly)
        #expect(b.total == 6000 + 360 + Pricing.pct(360, 22))
    }

    @Test func networkIncludesGuaranteeForFree() {
        let r = rates("network")
        #expect(r.guaranteeIncluded)
        let b = Pricing.quote(pay: 2000, slots: 5, guarantee: true, urgent: false, insurance: false, teamOnly: false, rates: r)
        #expect(b.guarantee == 0 && b.commission == 1000)
    }

    @Test func flatModeHasNoVatAndOptions() {
        let b = Pricing.quote(pay: 2500, slots: 2, guarantee: true, urgent: true, insurance: true, teamOnly: false,
                              rates: Pricing.flat(feePct: 10))
        #expect(b.commission == 500 && b.vat == 0 && b.fee == 500)
    }

    @Test func switchChargeCreditsUnusedDays() {
        #expect(Pricing.switchCharge(current: business, currentPoints: 1, remainingDays: 15, new: network, newPoints: 1) == 14_900 - 2_450)
        #expect(Pricing.switchCharge(current: start, currentPoints: 1, remainingDays: 0, new: business, newPoints: 2) == 9_800)
        #expect(Pricing.switchCharge(current: network, currentPoints: 1, remainingDays: 30, new: business, newPoints: 1) == 0)
        #expect(Pricing.withVat(12_450, 22) == 15_189)
    }

    @Test func hireAndInstantFees() {
        #expect(Pricing.hireFee(start, hours: 120) == 15_000)
        #expect(Pricing.hireFee(start, hours: 300) == 0)
        #expect(Pricing.hireFee(network, hours: 10) == 0)
        #expect(Pricing.instantFee(2550, free: false) == 26)
        #expect(Pricing.instantFee(2550, free: true) == 0)
    }

    @Test func tariffTermsAndPrices() {
        #expect(BusinessText.price(business) == "4\u{00a0}900\u{00a0}₽ за точку")
        #expect(BusinessText.terms(network, freeHireHours: 300).contains("Гарантия выхода включена"))
        #expect(BusinessText.terms(start, freeHireHours: 300).contains { $0.hasPrefix("Перевод в штат 15") })
    }

    @Test func demoMetaCarriesPricing() {
        let pricing = DemoMeta.meta.pricingInfo
        #expect(pricing.enabled)
        #expect(pricing.tariffs.map(\.code) == ["start", "business", "network"])
        #expect(pricing.payoutDelayH == 24 && pricing.vatPct == 22)
    }

    @Test func oldServerWithoutPricingStaysFlat() throws {
        let json = #"{"id":1,"amount":2400,"status":"pending","created_at":"2025-07-12T18:00:00+03:00","paid_at":null,"#
            + #""shift":{"id":3,"title":"Сборщик","starts_at":"2025-07-12T09:00:00+03:00"}}"#
        let payout = try SmenaJSON.decoder().decode(Payout.self, from: Data(json.utf8))
        #expect(payout.netAmount == 2400 && !payout.isInstant && !payout.isInstantAvailable)
        #expect(!PricingInfo().enabled)
    }
}

@Suite("Тарифы и команда: клиент API")
struct BusinessClientTests {
    let transport = FakeTransport()
    let tokens = MemoryTokenStore()
    let base = URL(string: "https://api.example.ru/")!

    func client() async -> SmenaClient {
        await tokens.save(SessionToken(accessToken: "tok-123", expiresAt: msk(2030, 1, 1), telegramId: 100))
        return SmenaClient(baseURL: base, transport: transport, tokens: tokens, now: { Make.now }, onUnauthorized: {})
    }

    func body(_ request: URLRequest?) throws -> [String: Any] {
        let data = try #require(request?.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func decodesTariffsAndSendsChoice() async throws {
        try transport.stub("POST", "/tariffs/preview", body: #"{"data":{"tariff":"business","points":2,"charge":11956,"balance":30000}}"#)
        try transport.stub("POST", "/tariff", body: """
        {"data":{"enabled":true,"vat_pct":22.0,"new_pair_shifts":3,"free_hire_hours":300,"period_days":30,
          "tariffs":[{"code":"start","title":"Старт","monthly":0,"monthly_with_vat":0,"per_point":false,"max_points":1,
            "new_pct":15,"team_pct":6,"guarantee_pct":5,"guarantee_included":false,"hire_fee":15000,"audience":"Разовые смены"}],
          "extras":{"instant_payout_pct":1,"urgent_fee":199,"insurance_fee":29},
          "current":{"tariff":"business","title":"Бизнес","points":2,"until":"2026-07-02T09:30:00+03:00","next":null,
            "next_title":null,"price":9800,"price_with_vat":11956,"new_pct":12,"team_pct":3,"guarantee_pct":3,
            "guarantee_included":false,"hire_fee":10000},"balance":18044,"charged":11956}}
        """)
        let api = await client()
        let preview = try await api.previewTariff(code: "business", points: 2)
        #expect(preview.charge == 11956)
        let sent = try body(transport.lastRequest)
        #expect(sent["tariff"] as? String == "business" && sent["points"] as? Int == 2)
        let state = try await api.changeTariff(code: "business", points: 2)
        #expect(state.current.tariff == "business" && state.current.points == 2 && state.current.until != nil)
        #expect(state.charged == 11956 && state.tariffs.first?.newPct == 15 && state.balance == 18044)
        #expect(transport.lastRequest?.httpMethod == "POST")
    }

    @Test func decodesAutopayAndSendsToggle() async throws {
        try transport.stub("POST", "/tariffs/autopay", body: """
        {"data":{"enabled":true,"vat_pct":22.0,"tariffs":[],"current":{"tariff":"business","title":"Бизнес","points":1},
          "balance":100,"autopay":{"available":true,"enabled":true,"card":{"id":7,"title":"Мир •• 4242"},
          "order":"balance_then_card"}}}
        """)
        let api = await client()
        let state = try await api.setAutopay(enabled: true, methodId: 7)
        #expect(state.autopay.isActive && state.autopay.card == AutopayCard(id: 7, title: "Мир •• 4242"))
        #expect(transport.lastRequest?.url?.path == "/api/v1/tariffs/autopay")
        let sent = try body(transport.lastRequest)
        #expect(sent["enabled"] as? Bool == true && sent["method_id"] as? Int == 7)
        // Старый сервер без поля — продление только с баланса.
        let old = try SmenaJSON.decoder().decode(TariffsState.self, from: Data(#"{"enabled":true}"#.utf8))
        #expect(!old.autopay.available && !old.autopay.isActive)
        #expect(BusinessText.autopayChanged(state.autopay) == "Автопродление включено: Мир •• 4242.")
        #expect(BusinessText.autopayHint(old.autopay).hasPrefix("Сейчас тариф продлевается только с баланса"))
    }

    @Test func decodesTeamLevelInstantAndQuote() async throws {
        try transport.stub("GET", "/team", body: """
        {"data":{"code":"ABCD2345","invite_url":"https://t.me/nasmenu_bot?start=team_ABCD2345","team_pct":6,"new_pct":15,
          "members":[{"worker":{"id":70,"name":"Иван Петров","phone":"+79783330070","rating":4.9,"rating_count":18,"level":"reliable"},
          "source":"auto","status":"active","since":"2026-05-01T10:00:00+03:00","completed":12,"hours":96.5,"team_rate":true,
          "new_pair_left":0,"hire_fee":18300,"free_hire_hours_left":203.5,
          "offer":{"id":5,"status":"pending","fee":18300,"hours":96.5,"message":"В штат","created_at":"2026-06-01T10:00:00+03:00",
            "decided_at":null,"employer":{"id":1,"name":"ООО «Склад»"},"worker":null}}]}}
        """)
        try transport.stub("GET", "/me/level", body: """
        {"data":{"code":"regular","title":"Опытный","completed":5,"rating":4.9,"rating_count":7,"clean":true,
          "instant_free":false,"early_access":false,"perks":["Мгновенная выплата за 1%"],"hint":"До «Надёжного»: ещё 5 подтверждённых смен"}}
        """)
        try transport.stub("POST", "/payouts/9/instant", body: """
        {"data":{"id":9,"amount":2550,"net":2524,"instant":true,"instant_fee":26,"available_at":"2026-06-02T09:30:00+03:00",
          "can_instant":false,"status":"paid","created_at":"2026-06-01T18:00:00+03:00","paid_at":"2026-06-02T09:30:00+03:00",
          "error":null,"shift":{"id":3,"title":"Сборщик","starts_at":"2026-06-01T09:00:00+03:00"}}}
        """)
        try transport.stub("POST", "/teams/join", body: """
        {"data":{"employer":{"id":50,"name":"ООО «Ромашка»"},"source":"invite","teams":[
          {"employer":{"id":50,"name":"ООО «Ромашка»","rating":4.8,"rating_count":23},"source":"invite",
           "since":"2026-06-02T09:30:00+03:00","completed":0,"hours":0}]}}
        """)
        try transport.stub("POST", "/shifts/quote", body: """
        {"data":{"breakdown":{"amount":6000,"commission":900,"commission_pct":15,"guarantee":300,"urgent":199,"insurance":58,
          "vat":321,"fee":1778,"total":7778,"team_only":false},"tariff":"start","guarantee_included":false}}
        """)
        let api = await client()
        let team = try await api.team()
        let member = try #require(team.members.first)
        #expect(member.worker.level == .reliable && member.source == .auto && member.offer?.status == .pending && member.teamRate)
        #expect(member.id == 70 && member.hireFee == 18300)
        #expect(try await api.myLevel().code == .regular)
        let payout = try await api.instantPayout(id: 9)
        #expect(payout.netAmount == 2524 && payout.instantFee == 26 && payout.status == .paid && payout.isInstant)
        let joined = try await api.joinTeam(code: " abcd2345 ")
        #expect(joined.employer.id == 50 && joined.source == .invite && joined.teams.count == 1)
        #expect(try body(transport.lastRequest)["code"] as? String == "abcd2345")
        let quote = try await api.quoteShift(draft(msk(2026, 6, 4, 9), guarantee: true, urgent: true, insurance: true))
        #expect(quote.breakdown.total == 7778)
        let sent = try body(transport.lastRequest)
        #expect(sent["pay"] as? Int == 3000 && sent["slots"] as? Int == 2 && sent["guarantee"] as? Bool == true)
        #expect(sent["urgent"] as? Bool == true && sent["insurance"] as? Bool == true && sent["audience"] as? String == "all")
    }
}

@MainActor
@Suite("Тарифы и команда: демо-режим")
struct BusinessDemoTests {
    let now = msk(2026, 6, 2, 9, 30)

    func employer() -> DemoAPI { let moment = now; return DemoAPI(now: { moment }, registeredAs: .employer) }
    func worker() -> DemoAPI { let moment = now; return DemoAPI(now: { moment }, registeredAs: .worker) }

    @Test func employerChangesTariffFromBalance() async throws {
        let api = employer()
        let before = try await api.tariffs()
        #expect(before.current.tariff == "start" && before.balance == 30_000)
        #expect(try await api.previewTariff(code: "business", points: 2).charge == 11_956)
        let after = try await api.changeTariff(code: "business", points: 2)
        #expect(after.current.tariff == "business" && after.charged == 11_956 && after.balance == 30_000 - 11_956)
        #expect(try await api.me().profile?.tariff?.tariff == "business")
        let history = try await api.walletTransactions(offset: 0, limit: 50).items
        #expect(history.contains { $0.kind == .subscription && $0.amount == -11_956 })
        // Уход на «Старт» — со следующего периода.
        let downgrade = try await api.changeTariff(code: "start", points: 1)
        #expect(downgrade.current.tariff == "business" && downgrade.current.next == "start")
        await #expect(throws: APIError.self) { try await api.changeTariff(code: "network", points: 9) }
    }

    @Test func tariffWithoutMoneyIsRejected() async throws {
        let api = employer()
        do {
            _ = try await api.changeTariff(code: "business", points: 20)
            Issue.record("Ожидалась ошибка: не хватает денег на балансе")
        } catch {
            #expect(status(error) == 409)
        }
        #expect(try await api.tariffs().current.tariff == "start")
    }

    @Test func autopayRenewsFromCardWhenBalanceIsShort() async throws {
        let clock = TestClock(now)
        let api = DemoAPI(now: clock.closure, registeredAs: .employer)
        let initial = try await api.tariffs()
        #expect(initial.autopay.available && !initial.autopay.enabled)
        let on = try await api.setAutopay(enabled: true, methodId: nil)
        #expect(on.autopay.isActive && on.autopay.card?.title == "Мир •• 4242")
        // «Сеть»: 18 178 ₽ из 30 000 — на продление баланса уже не хватит.
        #expect(try await api.changeTariff(code: "network", points: 1).balance == 30_000 - 18_178)
        clock.advance(minutes: 31 * 24 * 60)
        let renewed = try await api.tariffs()
        #expect(renewed.current.tariff == "network" && renewed.balance == 30_000 - 18_178)
        let history = try await api.walletTransactions(offset: 0, limit: 50).items
        #expect(history.contains { $0.kind == .subscription && $0.methodTitle == "Мир •• 4242" })
        // Без карты автопродление выключается; включить снова нельзя, пока карту не привяжут.
        let card = try #require(renewed.autopay.card)
        try await api.removeMethod(id: card.id)
        #expect(try await api.tariffs().autopay.enabled == false)
        do {
            _ = try await api.setAutopay(enabled: true, methodId: nil)
            Issue.record("Ожидалась ошибка: нет карты")
        } catch {
            #expect(status(error) == 409)
        }
        do {
            _ = try await api.setAutopay(enabled: true, methodId: 999)
            Issue.record("Ожидалась ошибка: карта не найдена")
        } catch {
            #expect(status(error) == 404)
        }
        #expect(try await api.setAutopay(enabled: false, methodId: nil).autopay.enabled == false)
    }

    @Test func autopayToggleInTariffsModel() async throws {
        let moment = now
        let model = TariffsModel(api: DemoAPI(now: { moment }, registeredAs: .employer))
        await model.load()
        #expect(model.state?.autopay.isActive == false)
        await model.setAutopay(true)
        #expect(model.state?.autopay.isActive == true && model.notice?.text == "Автопродление включено: Мир •• 4242.")
        await model.setAutopay(false)
        #expect(model.state?.autopay.isActive == false && model.notice?.style == .success)
    }

    @Test func fundingUsesTariffBreakdown() async throws {
        let api = employer()
        let starts = msk(2026, 6, 4, 9)
        let shift = try await api.createShift(draft(starts, guarantee: true, urgent: true, insurance: true))
        #expect(shift.hasGuarantee && shift.isUrgent && shift.hasInsurance)
        let funding = try #require(shift.funding)
        #expect(funding.fee == 1778 && funding.total == 7778 && funding.breakdown?.commission == 900)
        let quote = try await api.quoteShift(draft(starts, audience: "team"))
        #expect(quote.breakdown.commission == 360)
    }

    @Test func teamHireAndRefund() async throws {
        let api = employer()
        let team = try await api.team()
        #expect(team.members.count == 3 && team.inviteUrl.hasSuffix("team_\(team.code)"))
        let ivan = try #require(team.members.first { $0.worker.id == 70 })
        let dmitry = try #require(team.members.first { $0.worker.id == 74 })
        let veteran = try #require(team.members.first { $0.worker.id == 71 })
        #expect(ivan.teamRate && dmitry.source == .invite && dmitry.teamRate)
        #expect(veteran.hireFee == 0 && ivan.hireFee == 18_300)

        let offer = try await api.offerHire(workerId: 70, message: "Кладовщик, 5/2")
        #expect(offer.status == .pending)
        #expect(try await api.tariffs().balance == 30_000 - 18_300)
        await #expect(throws: APIError.self) { try await api.offerHire(workerId: 70, message: "") }
        #expect(try await api.cancelHireOffer(id: offer.id).status == .cancelled)
        #expect(try await api.tariffs().balance == 30_000)

        #expect(try await api.offerHire(workerId: 71, message: "").fee == 0)
        let renewed = try await api.regenerateTeamCode()
        #expect(renewed.code != team.code)
        #expect(try await api.removeTeamMember(workerId: 74).members.count == 2)
    }

    @Test func rosterHidesPhoneOfNewPair() async throws {
        let api = employer()
        let mine = try await api.myShifts(includePast: false)
        let tomorrow = try #require(mine.first { $0.startsAt > now.addingTimeInterval(6 * 3600) })
        let roster = try await api.roster(shiftId: tomorrow.id)
        let stranger = try #require(roster.first { $0.worker.id == 73 }).worker
        #expect(stranger.isPhoneHidden && stranger.phone.isEmpty)
        let member = try #require(roster.first { $0.worker.id == 74 }).worker
        #expect(!member.isPhoneHidden && !member.phone.isEmpty)
    }

    @Test func workerLevelTeamsAndOffers() async throws {
        let api = worker()
        let level = try await api.myLevel()
        #expect(level.code == .regular && !level.instantFree && level.hint.contains("подтверждённых смен"))
        #expect(try await api.me().profile?.level?.code == .regular)
        #expect(try await api.myTeams().count == 2)

        let joined = try await api.joinTeam(code: "klnplus8")
        // С компанией 53 исполнитель уже работал — значит, «знакомы через платформу», а не по приглашению.
        #expect(joined.employer.id == 53 && joined.source == .platform)
        #expect(try await api.joinTeam(code: " agr-slnch ").employer.id == 54)
        #expect(try await api.myTeams().count == 4)
        await #expect(throws: APIError.self) { try await api.joinTeam(code: "NOSUCH22") }

        let offers = try await api.hireOffers()
        let offer = try #require(offers.first)
        #expect(offers.count == 1 && offer.status == .pending)
        #expect(try await api.decideHireOffer(id: offer.id, accept: true).status == .accepted)
        #expect(try await api.myTeams().count == 3)
        await #expect(throws: APIError.self) { try await api.joinTeam(code: "SKLAD777") }
    }

    @Test func teamOnlyShiftsVisibleToTeam() async throws {
        let api = worker()
        let feed = try await api.shifts(city: nil, category: nil, limit: 100, offset: 0).items
        let teamShift = try #require(feed.first { $0.teamOnly })
        #expect(feed.contains { $0.isUrgent })
        _ = try await api.leaveTeam(employerId: 50)
        _ = try await api.leaveTeam(employerId: 52)
        #expect(try await api.shifts(city: nil, category: nil, limit: 100, offset: 0).items.allSatisfy { !$0.teamOnly })
        do {
            _ = try await api.book(shiftId: teamShift.id)
            Issue.record("Смена только для команды не должна бронироваться")
        } catch {
            #expect(status(error) == 403)
        }
    }

    @Test func instantPayout() async throws {
        let api = worker()
        let pending = try #require(try await api.earnings().recent.first { $0.status == .pending })
        #expect(pending.isInstantAvailable && pending.availableAt != nil)
        let instant = try await api.instantPayout(id: pending.id)
        #expect(instant.isInstant && instant.instantFee == Pricing.instantFee(pending.amount, free: false))
        #expect(instant.netAmount == pending.amount - (instant.instantFee ?? 0) && !instant.isInstantAvailable)
    }

    @Test func contactsOpenTwoHoursBefore() async throws {
        let api = worker()
        let bookings = try await api.myBookings(scope: .active, limit: 50)
        let soon = try #require(bookings.min { $0.shift.startsAt < $1.shift.startsAt })
        #expect(soon.employerPhone != nil && soon.contactsOpenAt == nil)
        let later = bookings.filter { $0.shift.startsAt > now.addingTimeInterval(24 * 3600) && $0.employerPhone == nil }
        for booking in later { #expect(booking.contactsOpenAt == booking.shift.startsAt.addingTimeInterval(-2 * 3600)) }
    }

    @Test func profileInstantToggle() async throws {
        let api = worker()
        #expect(try await api.me().profile?.instantPayouts == false)
        let me = try await api.updateProfile(ProfileUpdate(instantPayouts: true))
        #expect(me.profile?.instantPayouts == true)
    }
}

@MainActor
@Suite("Тарифы и команда: модели экранов")
struct BusinessModelTests {
    let now = msk(2026, 6, 2, 9, 30)

    @Test func tariffsModelPreviewsAndConfirms() async throws {
        let moment = now
        let api = DemoAPI(now: { moment }, registeredAs: .employer)
        var refreshed = 0
        let model = TariffsModel(api: api) { refreshed += 1 }
        await model.load()
        let state = try #require(model.state)
        let target = try #require(state.tariffs.first { $0.code == "business" })
        #expect(model.isCurrent(state.tariffs[0]) && !model.isCurrent(target))
        await model.choose(target)
        #expect(model.pending == target && model.preview?.charge == Pricing.withVat(4_900, 22))
        await model.changePoints(2)
        #expect(model.points == 2 && model.preview?.charge == 11_956)
        #expect(await model.confirm())
        #expect(model.pending == nil && model.state?.current.tariff == "business" && refreshed == 1)
        #expect(model.notice?.style == .success)
    }

    @Test func teamModelOffersAndCancelsHire() async throws {
        let moment = now
        let api = DemoAPI(now: { moment }, registeredAs: .employer)
        let model = TeamModel(api: api)
        await model.load()
        let ivan = try #require(model.team?.members.first { $0.worker.id == 70 })
        #expect(await model.offerHire(ivan, message: "  В штат  "))
        let offered = try #require(model.team?.members.first { $0.worker.id == 70 })
        #expect(offered.offer?.status == .pending && offered.offer?.message == "В штат")
        await model.cancelOffer(offered)
        #expect(model.team?.members.first { $0.worker.id == 70 }?.offer?.status != .pending)
        let old = model.team?.code
        await model.regenerateCode()
        #expect(model.team?.code != old)
        let dmitry = try #require(model.team?.members.first { $0.worker.id == 74 })
        await model.remove(dmitry)
        #expect(model.team?.members.count == 2 && model.notice?.style == .info)
    }

    @Test func workerTeamsModelJoinsLeavesAndDecides() async throws {
        let moment = now
        let api = DemoAPI(now: { moment }, registeredAs: .worker)
        let model = WorkerTeamsModel(api: api)
        await model.load()
        #expect(model.loaded && model.level?.code == .regular && model.teams.count == 2 && model.pendingOffers.count == 1)
        model.code = "ab"
        #expect(!(await model.join()) && model.codeIssue != nil)
        model.code = "KLNPLUS8"
        #expect(await model.join())
        #expect(model.code.isEmpty && model.codeIssue == nil && model.teams.count == 3)
        model.code = "NOSUCH22"
        #expect(!(await model.join()) && model.codeIssue != nil)
        let team = try #require(model.teams.first { $0.employer.id == 53 })
        await model.leave(team)
        #expect(model.teams.count == 2)
        let offer = try #require(model.pendingOffers.first)
        await model.decide(offer, accept: false)
        #expect(model.pendingOffers.isEmpty && model.offers.first?.status == .declined)
    }

    @Test func shiftFormShowsTariffPrice() async throws {
        let moment = now
        let api = DemoAPI(now: { moment }, registeredAs: .employer)
        let meta = try await api.meta()
        let sub = Subscription(tariff: "network", title: "Сеть", newPct: 10, teamPct: 2, guaranteePct: 0, guaranteeIncluded: true)
        let form = ShiftFormModel(api: api, meta: meta, city: "Симферополь", tariff: sub, now: { moment })
        form.pay = 2000
        form.slots = 5
        #expect(form.tariffsEnabled && form.guaranteeIncluded)
        #expect(form.breakdown.commission == 1000 && form.breakdown.guarantee == 0)
        #expect(form.draft.guarantee && form.draft.audience == "all")
        form.teamOnly = true
        form.insurance = true
        #expect(form.breakdown.commission == 200 && form.breakdown.insurance == 145 && form.draft.audience == "team")
        #expect(form.prepaymentTotal == form.breakdown.total)

        let plain = ShiftFormModel(api: api, meta: meta, city: "Симферополь", now: { moment })
        plain.urgent = true
        #expect(plain.breakdown.urgent == 199 && plain.breakdown.commissionPct == 15 && plain.draft.urgent)
    }

    @Test func walletTakesPayoutNow() async throws {
        let moment = now
        let api = DemoAPI(now: { moment }, registeredAs: .worker)
        let model = WalletModel(api: api, apiBase: URL(string: "https://api.example.ru/")!)
        await model.load()
        let payout = try #require(model.instantPayouts.first)
        await model.takeNow(payout)
        // В демо у исполнителя не указан банк для СБП: выплата помечена мгновенной, экран показывает причину задержки.
        #expect(model.notice?.style == .error && model.notice?.text.contains("банк") == true)
        #expect(!model.instantPayouts.contains { $0.id == payout.id })
        let earnings = try await api.earnings()
        #expect(earnings.recent.first { $0.id == payout.id }?.isInstant == true)
    }
}
