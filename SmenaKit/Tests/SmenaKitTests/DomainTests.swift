import Foundation
import Testing
@testable import SmenaKit

@Suite("Проверка ввода")
struct ValidationTests {
    @Test(arguments: ["500100732259", "784806113663", "7707083893"])
    func validINN(_ inn: String) {
        #expect(Validation.isValidINN(inn))
    }

    @Test(arguments: ["500100732258", "7707083890", "12345", "50010073225a", ""])
    func invalidINN(_ inn: String) {
        #expect(!Validation.isValidINN(inn))
    }

    @Test func selfEmployedNeedsTwelveDigits() {
        #expect(Validation.inn("7707083893", personOnly: true)
            == .failure(FieldIssue(field: "inn", message: "ИНН самозанятого состоит из 12 цифр.")))
        #expect(Validation.inn("5001 0073 2259", personOnly: true) == .success("500100732259"))
        #expect(Validation.inn("7707083893", personOnly: false) == .success("7707083893"))
    }

    @Test(arguments: [("+7 (978) 123-45-67", "+79781234567"), ("89781234567", "+79781234567"),
                      ("9781234567", "+79781234567"), ("7 978 123 45 67", "+79781234567")])
    func phoneNormalisation(raw: String, expected: String) {
        #expect(Validation.phone(raw) == .success(expected))
    }

    @Test func foreignPhoneRejected() {
        guard case .failure(let issue) = Validation.phone("+380501234567") else {
            Issue.record("ожидалась ошибка")
            return
        }
        #expect(issue.field == "phone")
    }

    @Test func nameCollapsesSpacesAndChecksLength() {
        #expect(Validation.name("  Иван   Петров ", field: "full_name") == .success("Иван Петров"))
        #expect(Validation.name("И", field: "full_name")
            == .failure(FieldIssue(field: "full_name", message: "Имя: слишком коротко.")))
        let long = String(repeating: "я", count: 101)
        #expect(Validation.name(long, field: "full_name", label: "ФИО")
            == .failure(FieldIssue(field: "full_name", message: "ФИО: не длиннее 100 символов.")))
    }

    @Test func bankNameRejectsCardNumbers() {
        #expect(Validation.bankName("Т-Банк") == .success("Т-Банк"))
        #expect(Validation.bankName("Сбер «Онлайн»") == .success("Сбер «Онлайн»"))
        guard case .failure(let card) = Validation.bankName("2200 1234 5678 9012") else {
            Issue.record("номер карты должен отклоняться")
            return
        }
        #expect(card.message.contains("номер карты"))
        guard case .failure(let symbols) = Validation.bankName("Bank@") else {
            Issue.record("спецсимволы должны отклоняться")
            return
        }
        #expect(symbols.field == "payout_bank")
    }

    @Test func birthDateAgeLimits() {
        let today = msk(2025, 7, 14, 12)
        #expect(Validation.birthDate(msk(2001, 3, 5), today: today) == .success("2001-03-05"))
        #expect(Validation.birthDate(msk(2007, 7, 14), today: today) == .success("2007-07-14"))
        #expect(Validation.birthDate(msk(2007, 7, 15), today: today)
            == .failure(FieldIssue(field: "birth_date", message: "Брать смены можно с 18 лет.")))
        #expect(Validation.birthDate(msk(1900, 1, 1), today: today)
            == .failure(FieldIssue(field: "birth_date", message: "Проверьте дату рождения.")))
    }

    @Test func collectingIssuesKeepsFirstMessagePerField() {
        var issues: [String: String] = [:]
        #expect(Validation.phone("123").value(collectingInto: &issues) == nil)
        #expect(Validation.name("Анна", field: "full_name").value(collectingInto: &issues) == "Анна")
        #expect(issues.keys.sorted() == ["phone"])
    }
}

@Suite("Черновик смены")
struct ShiftDraftTests {
    let meta: Meta
    let now = msk(2025, 7, 14, 10)

    init() throws {
        meta = try Fixture.payload(Meta.self, "meta")
    }

    func draft(_ edit: (inout ShiftDraft) -> Void = { _ in }) -> ShiftDraft {
        var draft = ShiftDraft(title: "Сборщик заказов", category: "warehouse", city: "Симферополь",
                               address: "ул. Киевская, 1", lat: 44.95, lon: 34.10, startsAt: msk(2025, 7, 15, 8),
                               endsAt: msk(2025, 7, 15, 20), pay: 2800, slots: 3)
        edit(&draft)
        return draft
    }

    @Test func validDraftHasNoIssues() {
        #expect(draft().issues(meta: meta, now: now).isEmpty)
    }

    @Test func textFieldsAreTrimmedAndMeasured() {
        let issues = draft { $0.title = "  Я "; $0.address = "ул"; $0.description = String(repeating: "a", count: 1001) }
            .issues(meta: meta, now: now)
        #expect(Set(issues.keys) == ["title", "address", "description"])
        #expect(draft { $0.title = "  Сборщик  " }.trimmed().title == "Сборщик")
    }

    @Test func payAndSlotsWithinRules() {
        let issues = draft { $0.pay = 299; $0.slots = 0 }.issues(meta: meta, now: now)
        #expect(issues["pay"] == "Оплата за смену — от 300\u{00A0}₽ до 50\u{00A0}000\u{00A0}₽.")
        #expect(issues["slots"] == "Количество мест — от 1 до 100.")
    }

    @Test func timeRules() {
        let tooSoon = draft { $0.startsAt = now.addingTimeInterval(30 * 60); $0.endsAt = now.addingTimeInterval(5 * 3600) }
        #expect(tooSoon.issues(meta: meta, now: now)["starts_at"] == "Смена должна начинаться не раньше чем через 1\u{00A0}час.")
        let tooFar = draft { $0.startsAt = msk(2025, 10, 1, 8); $0.endsAt = msk(2025, 10, 1, 16) }
        #expect(tooFar.issues(meta: meta, now: now)["starts_at"] != nil)
        let tooLong = draft { $0.endsAt = msk(2025, 7, 16, 8) }
        #expect(tooLong.issues(meta: meta, now: now)["ends_at"] == "Длительность смены — от 1 до 16 часов.")
    }

    @Test func locationMustBeNearCity() {
        let farAway = draft { $0.lat = 45.35; $0.lon = 36.47 }  // Керчь, ~200 км от Симферополя
        #expect(farAway.issues(meta: meta, now: now)["location"] != nil)
        #expect(draft { $0.city = "Москва" }.issues(meta: meta, now: now)["city"] == "Выберите город.")
        #expect(draft { $0.category = "space" }.issues(meta: meta, now: now)["category"] != nil)
    }
}

@Suite("Правила записи")
struct BookingRulesTests {
    @Test func freeCancelBeforeDeadline() {
        let actions = BookingActions(booking: Make.booking(), now: Make.now)
        #expect(actions.canCancel && !actions.cancelIsLate && !actions.canCheckOut && !actions.canRate)
        #expect(actions.checkIn == .notYet(opensAt: msk(2025, 7, 15, 7, 30)))
    }

    @Test func lateCancelWarning() {
        let actions = BookingActions(booking: Make.booking(), now: msk(2025, 7, 14, 21))
        #expect(actions.canCancel && actions.cancelIsLate)
    }

    @Test func checkInWindow() {
        let booking = Make.booking()
        #expect(BookingActions(booking: booking, now: msk(2025, 7, 15, 7, 45)).checkIn
            == .open(closesAt: msk(2025, 7, 15, 9)))
        #expect(BookingActions(booking: booking, now: msk(2025, 7, 15, 9, 1)).checkIn == .expired)
        #expect(!BookingActions(booking: booking, now: msk(2025, 7, 15, 8)).canCancel)
    }

    @Test func checkedInCanCheckOut() {
        let actions = BookingActions(booking: Make.booking(status: .checkedIn), now: msk(2025, 7, 15, 19))
        #expect(actions.canCheckOut && actions.checkIn == .unavailable && !actions.canCancel)
    }

    @Test func rateOnlyCompletedWithinWindow() {
        #expect(BookingActions(booking: Make.booking(status: .completed), now: msk(2025, 7, 16)).canRate)
        #expect(!BookingActions(booking: Make.booking(status: .completed, rated: true), now: msk(2025, 7, 16)).canRate)
        #expect(!BookingActions(booking: Make.booking(status: .completed), now: msk(2025, 7, 30)).canRate)
        #expect(!BookingActions(booking: Make.booking(status: .checkedOut), now: msk(2025, 7, 16)).canRate)
    }

    @Test func cancelledShiftBlocksActions() {
        let actions = BookingActions(booking: Make.booking(shift: Make.shift(status: .cancelled)), now: Make.now)
        #expect(!actions.canCancel && actions.checkIn == .unavailable)
    }

    @Test func rosterActions() {
        let shift = Make.shift()
        let rules = Rules()
        let early = RosterActions(entry: Make.roster(status: .booked), shift: shift, rules: rules, now: msk(2025, 7, 15, 8, 30))
        #expect(!early.canMarkNoShow && early.noShowAvailableAt == msk(2025, 7, 15, 9))
        let late = RosterActions(entry: Make.roster(status: .booked), shift: shift, rules: rules, now: msk(2025, 7, 15, 9, 1))
        #expect(late.canMarkNoShow && !late.canConfirm)
        #expect(RosterActions(entry: Make.roster(status: .checkedOut), shift: shift, rules: rules, now: Make.now).canConfirm)
        #expect(RosterActions(entry: Make.roster(status: .completed), shift: shift, rules: rules, now: msk(2025, 7, 16)).canRate)
    }

    @Test func bookability() {
        let rules = Rules()
        let shift = Make.shift()
        #expect(Bookability(shift: shift, myBooking: nil, role: .worker, rules: rules, now: Make.now) == .available)
        #expect(Bookability(shift: Make.shift(slots: 2, booked: 2), myBooking: nil, role: .worker, rules: rules,
                            now: Make.now) == .full)
        #expect(Bookability(shift: shift, myBooking: nil, role: .worker, rules: rules,
                            now: msk(2025, 7, 15, 7, 40)) == .closed)
        #expect(Bookability(shift: shift, myBooking: nil, role: .employer, rules: rules, now: Make.now) == .notWorker)
        let record = Make.record(shift: shift)
        #expect(Bookability(shift: shift, myBooking: record, role: .worker, rules: rules, now: Make.now)
            == .alreadyBooked(record))
        let cancelled = Make.record(shift: shift, status: .cancelled)
        #expect(Bookability(shift: shift, myBooking: cancelled, role: .worker, rules: rules, now: Make.now) == .available)
    }

    @Test func overlapWithOwnBookings() {
        let rules = Rules()
        let shift = Make.shift(id: 1, startsAt: msk(2025, 7, 15, 8), hours: 12)
        let evening = Make.booking(shift: Make.shift(id: 2, startsAt: msk(2025, 7, 15, 19), hours: 4))
        let nextDay = Make.booking(shift: Make.shift(id: 3, startsAt: msk(2025, 7, 15, 20), hours: 4))
        let cancelled = Make.booking(shift: Make.shift(id: 4, startsAt: msk(2025, 7, 15, 9), hours: 4), status: .cancelled)
        let same = Make.booking(shift: shift)
        #expect(Bookability.conflict(for: shift, among: [nextDay, cancelled, same]) == nil)
        let conflict = Bookability.conflict(for: shift, among: [nextDay, evening])
        #expect(conflict?.id == 2)
        #expect(Bookability(shift: shift, myBooking: nil, role: .worker, rules: rules, now: Make.now, conflict: conflict)
            == .overlaps(evening.shift.title))
        #expect(Bookability(shift: shift, myBooking: nil, role: .employer, rules: rules, now: Make.now, conflict: conflict)
            == .notWorker)
    }

    @Test func statusPresentation() {
        #expect(BookingStatus.lateCancel.tone == .negative && BookingStatus.completed.tone == .positive)
        #expect(BookingStatus.allCases.allSatisfy { !$0.title.isEmpty && !$0.rosterTitle.isEmpty })
    }
}

@Suite("Форматирование")
struct FormatTests {
    @Test func money() {
        #expect(Format.money(2800) == "2\u{00A0}800\u{00A0}₽")
        #expect(Format.money(300) == "300\u{00A0}₽")
        #expect(Format.money(1_250_000) == "1\u{00A0}250\u{00A0}000\u{00A0}₽")
        #expect(Format.grouped(0) == "0")
    }

    @Test(arguments: [(1, "место"), (2, "места"), (5, "мест"), (11, "мест"), (21, "место"), (104, "места"), (112, "мест")])
    func plurals(count: Int, word: String) {
        #expect(Format.plural(count, "место", "места", "мест") == word)
    }

    @Test func numbers() {
        #expect(Format.hours(12) == "12\u{00A0}ч" && Format.hours(7.5) == "7,5\u{00A0}ч")
        #expect(Format.rating(4.83, count: 12) == "4,8 · 12\u{00A0}оценок")
        #expect(Format.rating(nil, count: 0) == "Новый")
        #expect(Format.distance(meters: 349.6) == "350\u{00A0}м" && Format.distance(meters: 1234) == "1,2\u{00A0}км")
        #expect(Format.minutes(90) == "1\u{00A0}ч 30\u{00A0}мин" && Format.minutes(30) == "30\u{00A0}минут")
    }

    @Test func datesInMoscowTime() {
        let now = msk(2025, 7, 14, 23, 30)
        #expect(Format.shiftWhen(start: msk(2025, 7, 15, 8), end: msk(2025, 7, 15, 20), now: now)
            == "Завтра, 08:00–20:00")
        #expect(Format.day(msk(2025, 7, 14, 1), now: now) == "Сегодня")
        #expect(Format.day(msk(2025, 7, 18, 9), now: now) == "пт, 18\u{00A0}июля")
        #expect(Format.dateTime(msk(2025, 12, 1, 9, 5)) == "1\u{00A0}декабря, 09:05")
    }

    @Test func countdown() {
        let now = msk(2025, 7, 14, 10)
        #expect(Format.countdown(to: msk(2025, 7, 14, 10, 40), now: now) == "через 40\u{00A0}мин")
        #expect(Format.countdown(to: msk(2025, 7, 14, 12, 15), now: now) == "через 2\u{00A0}ч 15\u{00A0}мин")
        #expect(Format.countdown(to: msk(2025, 7, 17, 10), now: now) == "через 3\u{00A0}дня")
        #expect(Format.countdown(to: now, now: now) == "сейчас")
    }

    @Test func phoneDisplay() {
        #expect(Format.phone("+79781234567") == "+7 978 123-45-67")
        #expect(Format.phone("123") == "123")
    }

    @Test func geoMatchesServerFormula() {
        let simferopolToYalta = Geo.distanceMeters(lat1: 44.952, lon1: 34.102, lat2: 44.495, lon2: 34.166)
        #expect(abs(simferopolToYalta - 51_100) < 600)
        #expect(Geo.distanceMeters(lat1: 45, lon1: 34, lat2: 45, lon2: 34) == 0)
    }

    @Test func categorySymbols() {
        #expect(CategoryStyle.symbol(for: "warehouse") == "shippingbox")
        #expect(CategoryStyle.symbol(for: "unknown") == "briefcase")
    }
}

@Suite("Адрес сервера")
struct ServerAddressTests {
    @Test(arguments: [("api.example.ru", "https://api.example.ru"), ("https://api.example.ru/", "https://api.example.ru"),
                      ("http://192.168.1.20:8080", "http://192.168.1.20:8080"), ("http://localhost:8080", "http://localhost:8080"),
                      ("http://mac-mini.local:8080/", "http://mac-mini.local:8080")])
    func accepted(raw: String, expected: String) throws {
        #expect(try ServerAddress.parse(raw).get().absoluteString == expected)
    }

    @Test(arguments: ["http://api.example.ru", "ftp://x.ru", "", "https://", "https://x.ru?a=1", "http://172.32.0.1"])
    func rejected(raw: String) {
        guard case .failure(let issue) = ServerAddress.parse(raw) else {
            Issue.record("адрес \(raw) должен отклоняться")
            return
        }
        #expect(issue.field == "server")
    }
}
