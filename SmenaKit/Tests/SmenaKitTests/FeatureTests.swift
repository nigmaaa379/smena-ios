import Foundation
import Testing
@testable import SmenaKit

@MainActor
@Suite("Приложение и вход")
struct AppFlowTests {
    @Test func demoJourneyFromRegistrationToSignOut() async throws {
        let clock = TestClock()
        let live = DemoAPI(now: clock.closure)
        let app = AppModel(api: live, now: clock.closure) { _ in DemoAPI(now: clock.closure) }
        await app.start()
        #expect(app.phase == .signedOut && app.meta != nil)

        await app.enterDemo()
        #expect(app.isDemo && app.phase == .registration)

        let form = RegistrationModel(api: app.api, meta: try #require(app.meta), now: clock.closure)
        form.fullName = "Анна Смирнова"
        form.phone = "8 978 123 45 67"
        form.inn = "500100732259"
        form.city = "Ялта"
        form.consent = true
        let me = try #require(await form.submit())
        app.didRegister(me)
        #expect(app.phase == .ready && app.role == .worker && app.profile?.city == "Ялта")
        #expect(app.profile?.phone == "+79781234567")

        await app.signOut()
        #expect(!app.isDemo && app.phase == .signedOut && app.me == nil)
    }

    @Test func restoresSavedSession() async {
        let api = DemoAPI(now: TestClock().closure, registeredAs: .employer)
        let app = AppModel(api: api) { _ in DemoAPI() }
        await app.start()
        #expect(app.phase == .ready && app.role == .employer)
    }

    @Test func expiredSessionReturnsToLogin() async {
        let relay = SessionRelay()
        let app = AppModel(api: DemoAPI(registeredAs: .worker), relay: relay) { _ in DemoAPI() }
        await app.start()
        relay.fire()
        #expect(app.phase == .signedOut && app.notice?.style == .info)
    }

    @Test func silentProfileRefreshKeepsScreenOnError() async throws {
        let transport = FakeTransport()
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport,
                                 tokens: MemoryTokenStore(token: SessionToken(accessToken: "t", expiresAt: .distantFuture, telegramId: 1)))
        try transport.stub("GET", "/meta", fixture: "meta")
        try transport.stub("GET", "/me", fixture: "me_worker")
        let app = AppModel(api: client) { _ in DemoAPI() }
        await app.start()
        #expect(app.phase == .ready)
        transport.failure = URLError(.timedOut)
        await app.refreshMe()
        #expect(app.phase == .ready && app.me != nil)
    }

    @Test func offlineStartCanBeRetried() async throws {
        let transport = FakeTransport()
        transport.failure = URLError(.notConnectedToInternet)
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport, tokens: MemoryTokenStore())
        let app = AppModel(api: client) { _ in DemoAPI() }
        await app.start()
        guard case .failed(let message) = app.phase else {
            Issue.record("ожидалась ошибка запуска")
            return
        }
        #expect(message.contains("интернет"))
        transport.failure = nil
        try transport.stub("GET", "/meta", fixture: "meta")
        await app.retry()
        #expect(app.phase == .signedOut)
    }

    @Test func loginPollsUntilApproved() async throws {
        let transport = FakeTransport()
        try transport.stub("POST", "/auth/logins", status: 201, fixture: "login_start")
        let start = try Fixture.payload(LoginStart.self, "login_start")
        let path = "/auth/logins/\(start.id)/session"
        try transport.stub("POST", path, status: 202, fixture: "login_pending")
        try transport.stub("POST", path, status: 202, fixture: "login_pending")
        try transport.stub("POST", path, status: 201, fixture: "login_session")
        let tokens = MemoryTokenStore()
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport, tokens: tokens,
                                 now: { start.expiresAt.addingTimeInterval(-60) })
        let approved = Counter()
        let login = LoginModel(api: client, pollInterval: .milliseconds(1), now: { start.expiresAt.addingTimeInterval(-60) }) {
            await approved.increment()
        }
        let opened = await login.start()
        #expect(opened?.deepLink == start.deepLink && login.isWaiting)
        await login.waitUntilFinished()
        let approvals = await approved.value
        #expect(approvals == 1 && login.state == .idle)
        #expect(await tokens.load() != nil)
        #expect(transport.requests.count == 4)
    }

    @Test func deniedAndExpiredLogins() async throws {
        let transport = FakeTransport()
        try transport.stub("POST", "/auth/logins", status: 201, fixture: "login_start")
        let start = try Fixture.payload(LoginStart.self, "login_start")
        try transport.stub("POST", "/auth/logins/\(start.id)/session", status: 403,
                           body: #"{"error":{"code":"login_denied","message":"Вход отклонён."}}"#)
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport, tokens: MemoryTokenStore())
        let early: @Sendable () -> Date = { start.expiresAt.addingTimeInterval(-60) }
        let denied = LoginModel(api: client, pollInterval: .milliseconds(1), now: early) {}
        await denied.start()
        await denied.waitUntilFinished()
        #expect(denied.state == .denied)

        let late: @Sendable () -> Date = { start.expiresAt.addingTimeInterval(1) }
        let expired = LoginModel(api: client, pollInterval: .milliseconds(1), now: late) {}
        await expired.start()
        await expired.waitUntilFinished()
        #expect(expired.state == .expired)
    }
}

@MainActor
@Suite("Регистрация")
struct RegistrationTests {
    let meta = DemoMeta.meta

    @Test func emptyFormShowsFieldIssues() async {
        let form = RegistrationModel(api: DemoAPI(signedIn: true), meta: meta, now: { Make.now })
        #expect(await form.submit() == nil)
        #expect(Set(form.issues.keys) == ["consent", "full_name", "phone", "inn"])
        form.clearIssue("phone")
        #expect(form.issues["phone"] == nil)
    }

    @Test func minorsCannotRegisterAsWorkers() {
        let form = RegistrationModel(api: DemoAPI(signedIn: true), meta: meta, now: { Make.now })
        form.birthDate = msk(2010, 1, 1)
        form.validate()
        #expect(form.issues["birth_date"] == "Брать смены можно с 18 лет.")
        #expect(form.latestBirthDate == msk(2007, 7, 14, 10))
    }

    @Test func employerRegistersWithCompanyINN() async throws {
        let form = RegistrationModel(api: DemoAPI(signedIn: true), meta: meta, now: { Make.now })
        form.role = .employer
        #expect(await form.submit() == nil)
        #expect(form.company.issues["company.inn"] != nil && form.issues["consent"] != nil)
        let company = form.company
        company.inn = "7707083893"
        #expect(company.innReadyForLookup)
        await company.findByINN()
        #expect(company.fullName.contains("Демо 893") && company.signatoryName == "Петров Пётр Петрович")
        #expect(company.lookupNote?.contains("ЕГРЮЛ") == true && !company.innReadyForLookup)
        company.bik = "044525225"
        await company.findBank()
        #expect(company.bankName == "ПАО Сбербанк" && company.corrAccount == "30101810400000000225")
        company.account = Validation.withAccountKey(bik: "044525225", account: "40702810000000012345")
        company.docEmail = "docs@example.ru"
        form.contactName = "Ольга Ким"
        form.phone = "+7 978 765 43 21"
        form.consent = true
        let me = try #require(await form.submit())
        #expect(me.profile?.isEmployer == true && me.profile?.displayName == "ООО «Демо 893»")
        #expect(me.profile?.company?.inn == "7707083893" && me.profile?.company?.fromRegistry == true)
        #expect(me.profile?.company?.signatoryName == "Петров Пётр Петрович" && me.profile?.fullName == "Ольга Ким")
    }

    @Test func serverFieldErrorsAppearNextToFields() async throws {
        let transport = FakeTransport()
        try transport.stub("POST", "/me/registration", status: 422,
                           body: #"{"error":{"code":"validation_failed","message":"Проверьте поля.","details":[{"field":"inn","message":"Этот ИНН уже зарегистрирован."}]}}"#)
        let tokens = MemoryTokenStore(token: SessionToken(accessToken: "t", expiresAt: .distantFuture, telegramId: 1))
        let client = SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport, tokens: tokens)
        let form = RegistrationModel(api: client, meta: meta, now: { Make.now })
        form.fullName = "Иван Петров"
        form.phone = "9781234567"
        form.inn = "500100732259"
        form.consent = true
        #expect(await form.submit() == nil)
        #expect(form.issues["inn"] == "Этот ИНН уже зарегистрирован.")
        #expect(form.errorMessage == "Проверьте отмеченные поля.")
    }
}

@MainActor
@Suite("Исполнитель")
struct WorkerFeatureTests {
    let clock = TestClock()
    let api: DemoAPI

    init() {
        api = DemoAPI(now: clock.closure, registeredAs: .worker)
    }

    @Test func feedShowsOpenShiftsInCityAndFilters() async throws {
        let feed = ShiftFeedModel(api: api, city: "Симферополь")
        await feed.refresh()
        #expect(feed.hasLoaded && !feed.shifts.isEmpty)
        #expect(feed.shifts.allSatisfy { $0.city == "Симферополь" && $0.status == .open })
        #expect(feed.shifts.map(\.startsAt) == feed.shifts.map(\.startsAt).sorted())
        let category = try #require(feed.shifts.first?.category)
        await feed.select(category: category)
        #expect(!feed.shifts.isEmpty && feed.shifts.allSatisfy { $0.category == category })
        await feed.select(city: "Ялта")
        #expect(feed.shifts.allSatisfy { $0.city == "Ялта" })
    }

    @Test func feedPagination() async throws {
        let transport = FakeTransport()
        try transport.stub("GET", "/shifts", fixture: "shifts_page")
        let tokens = MemoryTokenStore(token: SessionToken(accessToken: "t", expiresAt: .distantFuture, telegramId: 1))
        let feed = ShiftFeedModel(api: SmenaClient(baseURL: URL(string: "https://x.ru")!, transport: transport, tokens: tokens),
                                  city: "Симферополь")
        await feed.refresh()
        let last = try #require(feed.shifts.last)
        await feed.loadMoreIfNeeded(after: last)
        let offset = transport.lastRequest?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.first { $0.name == "offset" }?.value
        #expect(offset == String(feed.shifts.count) && transport.requests.count == 2)
    }

    @Test func bookFromDetailThenSeeInMyShifts() async throws {
        let feed = ShiftFeedModel(api: api, city: "Симферополь")
        await feed.refresh()
        let target = try #require(feed.shifts.first { $0.startsAt > clock.now.addingTimeInterval(86_400) })
        let detail = ShiftDetailModel(api: api, shiftId: target.id, preview: target, role: .worker, rules: Rules(),
                                      now: clock.closure)
        await detail.load()
        #expect(detail.bookability == .available)
        let booking = try #require(await detail.book())
        #expect(booking.employerPhone != nil && detail.notice?.style == .success)
        guard case .alreadyBooked = detail.bookability else {
            Issue.record("после записи кнопка должна смениться")
            return
        }
        #expect(await detail.book() == nil)

        let mine = MyBookingsModel(api: api, now: clock.closure)
        await mine.load()
        #expect(mine.active.contains { $0.id == booking.id })
    }

    @Test func overlappingBookingIsRejected() async throws {
        let mine = MyBookingsModel(api: api, now: clock.closure)
        await mine.load()
        let soon = try #require(mine.next)
        let feed = ShiftFeedModel(api: api, city: "Симферополь")
        await feed.refresh()
        guard let clash = feed.shifts.first(where: { $0.startsAt < soon.shift.endsAt && soon.shift.startsAt < $0.endsAt }) else {
            return  // в этом городе нет пересекающейся смены — нечего проверять
        }
        let detail = ShiftDetailModel(api: api, shiftId: clash.id, preview: clash, role: .worker, rules: Rules(),
                                      now: clock.closure)
        #expect(await detail.book() == nil)
        #expect(detail.notice?.text.contains("Пересекается") == true)
        // После загрузки карточка заранее показывает пересечение и не отправляет запрос.
        await detail.load()
        #expect(detail.bookability == .overlaps(soon.shift.title))
        #expect(detail.bookability?.message?.contains(soon.shift.title) == true)
    }

    @Test func checkInByLocationAndCheckOut() async throws {
        let mine = MyBookingsModel(api: api, now: clock.closure)
        await mine.load()
        let soon = try #require(mine.next)
        guard case .open = mine.actions(for: soon).checkIn else {
            Issue.record("окно отметки ближайшей смены должно быть открыто")
            return
        }
        #expect(await !mine.checkIn(soon, proof: .location(lat: soon.shift.lat + 0.05, lon: soon.shift.lon)))
        #expect(mine.notice?.text.contains("от объекта") == true)
        #expect(await !mine.checkIn(soon, proof: .code("0000")))
        #expect(await mine.checkIn(soon, proof: .location(lat: soon.shift.lat, lon: soon.shift.lon)))
        let checkedIn = try #require(mine.active.first { $0.id == soon.id })
        #expect(checkedIn.status == .checkedIn && mine.actions(for: checkedIn).canCheckOut)
        await mine.checkOut(checkedIn)
        #expect(mine.active.first { $0.id == soon.id }?.status == .checkedOut)
    }

    @Test func freeAndLateCancellation() async throws {
        let profileChanges = Counter()
        let mine = MyBookingsModel(api: api, now: clock.closure) { await profileChanges.increment() }
        await mine.load()
        let later = try #require(mine.active.last)
        #expect(!mine.actions(for: later).cancelIsLate)
        let free = try #require(await mine.cancel(later))
        #expect(!free.late && free.booking.status == .cancelled)
        #expect(mine.history.first?.id == later.id && !mine.active.contains { $0.id == later.id })

        let soon = try #require(mine.next)
        #expect(mine.actions(for: soon).cancelIsLate)
        let late = try #require(await mine.cancel(soon))
        #expect(late.late && late.strikes == 1 && !late.blocked)
        let changes = await profileChanges.value
        #expect(mine.notice?.style == .info && changes == 1)
    }

    @Test func rateCompletedShiftOnce() async throws {
        let mine = MyBookingsModel(api: api, now: clock.closure)
        await mine.load()
        let completed = try #require(mine.history.first { mine.actions(for: $0).canRate })
        await mine.rate(completed, score: 5)
        let rated = try #require(mine.history.first { $0.id == completed.id })
        #expect(rated.record.rated == true && !mine.actions(for: rated).canRate)
        await mine.rate(completed, score: 4)
        #expect(mine.notice?.style == .error)
    }

    @Test func earningsAndPayoutBank() async throws {
        let changed = ProfileBox()
        let model = EarningsModel(api: api) { changed.me = $0 }
        await model.load()
        let earnings = try #require(model.earnings)
        #expect(earnings.pending == 2400 && earnings.paid == 2600 && earnings.completed == 2)
        #expect(earnings.payoutPhone == "+79781234567" && earnings.recent.count == 2)

        model.bankDraft = "4276 1234 5678 9012"
        #expect(await !model.saveBank())
        #expect(model.bankIssue?.contains("номер карты") == true)
        model.bankDraft = " Т-Банк "
        #expect(await model.saveBank())
        #expect(changed.me?.profile?.payoutBank == "Т-Банк" && model.earnings?.payoutBank == "Т-Банк")
    }
}

/// Захват значения из `@MainActor`-замыкания в тесте.
@MainActor
final class ProfileBox {
    var me: Me?
}

@MainActor
@Suite("Работодатель")
struct EmployerFeatureTests {
    let clock = TestClock()
    let api: DemoAPI

    init() {
        api = DemoAPI(now: clock.closure, registeredAs: .employer)
    }

    @Test func shiftsSplitIntoUpcomingAndPast() async {
        let model = EmployerShiftsModel(api: api, now: clock.closure)
        await model.load()
        #expect(model.upcoming.count == 2 && model.past.count == 1)
        #expect(model.upcoming.allSatisfy { $0.checkinCode?.count == 4 })
    }

    @Test func createShiftForm() async throws {
        let form = ShiftFormModel(api: api, meta: DemoMeta.meta, city: "Симферополь", now: clock.closure)
        #expect(form.issues.isEmpty)
        #expect(await form.submit() == nil)
        #expect(form.issues["title"] != nil && form.issues["address"] != nil && form.errorMessage != nil)

        form.title = "Фасовщик"
        form.address = "ул. Луговая, 6"
        form.pay = 3000
        form.slots = 4
        form.moveStart(to: msk(2025, 7, 16, 10))
        #expect(form.endsAt == msk(2025, 7, 16, 18) && form.hours == 8 && form.hourlyPay == 375)
        form.city = "Ялта"
        #expect(form.lat == DemoMeta.meta.city(named: "Ялта")?.lat)
        let shift = try #require(await form.submit())
        #expect(shift.city == "Ялта" && shift.checkinCode != nil && shift.freeSlots == 4)

        let list = EmployerShiftsModel(api: api, now: clock.closure)
        await list.load()
        #expect(list.upcoming.contains { $0.id == shift.id })
    }

    @Test func rosterActionsOnOngoingShift() async throws {
        let list = EmployerShiftsModel(api: api, now: clock.closure)
        await list.load()
        let ongoing = try #require(list.upcoming.first { $0.startsAt < clock.now })
        let roster = RosterModel(api: api, shift: ongoing, rules: Rules(), now: clock.closure)
        await roster.load()
        #expect(roster.entries.count == 3 && !roster.canCancelShift)

        let present = try #require(roster.entries.first { $0.status == .checkedIn })
        #expect(roster.actions(for: present).canConfirm)
        await roster.confirm(present)
        #expect(roster.entries.first { $0.id == present.id }?.status == .completed)

        let absent = try #require(roster.entries.first { $0.status == .booked })
        #expect(roster.actions(for: absent).canMarkNoShow)
        await roster.markNoShow(absent)
        #expect(roster.entries.first { $0.id == absent.id }?.status == .noShow)

        #expect(await roster.cancelShift() == nil)
        #expect(roster.notice?.style == .error)
    }

    @Test func rateWorkerAfterPastShift() async throws {
        let list = EmployerShiftsModel(api: api, now: clock.closure)
        await list.load()
        let past = try #require(list.past.first)
        let roster = RosterModel(api: api, shift: past, rules: Rules(), now: clock.closure)
        await roster.load()
        let unrated = try #require(roster.entries.first { roster.actions(for: $0).canRate })
        await roster.rate(unrated, score: 5)
        #expect(roster.entries.first { $0.id == unrated.id }?.rated == true)
    }

    @Test func cancelUpcomingShiftNotifiesWorkers() async throws {
        let list = EmployerShiftsModel(api: api, now: clock.closure)
        await list.load()
        let tomorrow = try #require(list.upcoming.first { $0.startsAt > clock.now })
        let roster = RosterModel(api: api, shift: tomorrow, rules: Rules(), now: clock.closure)
        await roster.load()
        #expect(roster.canCancelShift)
        let result = try #require(await roster.cancelShift())
        #expect(result.notified == 2 && roster.shift.status == .cancelled)
        #expect(roster.entries.allSatisfy { $0.status == .shiftCancelled })
    }

    @Test func workersCannotSeeEmployerSections() async {
        let worker = DemoAPI(registeredAs: .worker)
        await #expect(throws: APIError.self) { try await worker.myShifts(includePast: false) }
        await #expect(throws: APIError.self) { try await api.earnings() }
    }
}

@MainActor
@Suite("Администратор")
struct AdminFeatureTests {
    @Test func moderationAndPayouts() async throws {
        let model = AdminModel(api: DemoAPI(now: TestClock().closure, registeredAs: .worker))
        await model.load()
        let stats = try #require(model.stats)
        #expect(stats.employersPending == 2 && model.employers.count == 2)
        #expect(model.payouts.count == 3 && model.payouts.total == 2800 + 2200 + 2400)

        let company = try #require(model.employers.first)
        await model.verify(company)
        #expect(model.employers.count == 1 && model.stats?.employersPending == 1)
        await model.reject(try #require(model.employers.first))
        #expect(model.employers.isEmpty)

        let payout = try #require(model.payouts.items.first)
        await model.markPaid(payout)
        #expect(model.payouts.count == 2 && model.payouts.total == 7400 - payout.amount)

        model.userIdDraft = "abc"
        await model.setBlocked(true)
        #expect(model.notice?.style == .error)
        model.userIdDraft = "7a3" // не «подчищаем» до 73 — это был бы другой пользователь
        await model.setBlocked(true)
        #expect(model.notice?.style == .error && model.userIdDraft == "7a3")
        model.userIdDraft = "73"
        await model.setBlocked(true)
        #expect(model.notice?.text.contains("заблокирован") == true && model.userIdDraft.isEmpty)
        #expect(model.stats?.blocked == 2)
    }
}

@Suite("Демо-сервер")
struct DemoAPITests {
    @Test func requiresRegistrationAndHidesCodes() async throws {
        let api = DemoAPI(now: { Make.now }, signedIn: true)
        do {
            _ = try await api.shifts(city: nil, category: nil, limit: 10, offset: 0)
            Issue.record("без регистрации лента недоступна")
        } catch let error as APIError {
            #expect(error.needsRegistration)
        }
        let worker = DemoAPI(now: { Make.now }, registeredAs: .worker)
        let page = try await worker.shifts(city: "Мариуполь", category: nil, limit: 2, offset: 0)
        #expect(page.items.count == 2 && page.hasMore)
        let detail = try await worker.shift(id: try #require(page.items.first).id)
        #expect(detail.shift.checkinCode == nil)
    }

    @Test func lastSlotThenFull() async throws {
        let api = DemoAPI(now: { Make.now }, registeredAs: .worker)
        let page = try await api.shifts(city: "Луганск", category: nil, limit: 50, offset: 0)
        let lastSlot = try #require(page.items.first { $0.freeSlots == 1 })
        let booking = try await api.book(shiftId: lastSlot.id)
        #expect(booking.shift.freeSlots == 0)
        let detail = try await api.shift(id: lastSlot.id)
        #expect(detail.shift.freeSlots == 0 && detail.myBooking?.status == .booked)
    }

    @Test func lateCancellationsBlockAfterLimit() async throws {
        let api = DemoAPI(now: { Make.now }, registeredAs: .worker)
        let soon = try #require(try await api.myBookings(scope: .active, limit: 10).first)
        var result = try await api.cancelBooking(id: soon.id)
        #expect(result.late && result.strikes == 1 && !result.blocked)
        for city in ["Ялта", "Евпатория"] {
            let page = try await api.shifts(city: city, category: nil, limit: 1, offset: 0)
            let booking = try await api.book(shiftId: try #require(page.items.first).id)
            result = try await api.cancelBooking(id: booking.id)
        }
        #expect(result.strikes == 3 && result.blocked)
        let page = try await api.shifts(city: "Феодосия", category: nil, limit: 1, offset: 0)
        do {
            _ = try await api.book(shiftId: try #require(page.items.first).id)
            Issue.record("заблокированный исполнитель не может записываться")
        } catch let error as APIError {
            #expect(error.status == 403)
        }
    }

    @Test(arguments: [msk(2025, 7, 14, 3, 7), msk(2025, 7, 14, 10), msk(2025, 7, 14, 23, 53), msk(2025, 12, 31, 22, 41)])
    func demoIsUsableAtAnyHour(start: Date) async throws {
        let worker = DemoAPI(now: { start }, registeredAs: .worker)
        #expect(try await !worker.shifts(city: "Симферополь", category: nil, limit: 20, offset: 0).items.isEmpty)
        let soon = try #require(try await worker.myBookings(scope: .active, limit: 10).first)
        guard case .open = BookingActions(booking: soon, now: start).checkIn else {
            Issue.record("в демо окно отметки ближайшей смены должно быть открыто")
            return
        }
        let employer = DemoAPI(now: { start }, registeredAs: .employer)
        let shifts = try await employer.myShifts(includePast: true)
        #expect(shifts.contains { $0.startsAt < start && $0.endsAt > start })
    }
}
