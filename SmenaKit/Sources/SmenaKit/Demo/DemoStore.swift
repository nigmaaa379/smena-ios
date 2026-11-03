import Foundation

struct DemoShift {
    var shift: Shift
    var ownerId: Int64
    /// Места, занятые другими исполнителями (не моделируются поштучно).
    var extraBooked = 0
    /// Когда работодатель внёс оплату смены (безопасная сделка).
    var paidAt: Date?
    /// Чем оплачена смена и название способа для истории кошелька.
    var source: FundingSource?
    var methodTitle: String?
}

struct DemoBooking {
    var record: BookingRecord
    var workerId: Int64
    var ratedByWorker = false
    var ratedByEmployer = false
}

struct DemoPerson {
    var id: Int64
    var profile: Profile
    var inn: String
}

struct DemoPayout {
    var payout: Payout
    var workerId: Int64
    var bookingId: Int? = nil
}

/// Состояние демо-сервера (значимый тип: удобно наполнять в инициализаторе актора).
struct DemoStore {
    let meta: Meta
    let userId: Int64
    var me: Me
    var shifts: [Int: DemoShift] = [:]
    var bookings: [Int: DemoBooking] = [:]
    var payouts: [Int: DemoPayout] = [:]
    var people: [Int64: DemoPerson] = [:]
    var disputes: [Int: Dispute] = [:]
    /// Кошелёк демо-пользователя: карты, номера СБП, счета, баланс компании.
    var wallet = DemoWallet()
    /// Принятие оферты и подписанные акты.
    var documents = DemoDocuments()
    /// Обращения в поддержку и токены устройств.
    var support = DemoSupport()
    /// Тариф компании, своя команда, предложения перейти в штат.
    var business = DemoBusiness()
    private var nextId = 100

    static let noBank = "Исполнитель не указал банк для выплаты по СБП"

    /// Банки — участники СБП (демо-список).
    static let sbpBanks = [
        "Сбербанк", "Т-Банк", "ВТБ", "Альфа-Банк", "Газпромбанк", "Райффайзенбанк", "Озон Банк", "Яндекс Банк",
        "Совкомбанк", "Почта Банк", "ПСБ", "Росбанк", "МТС Банк", "Россельхозбанк", "Уралсиб", "Открытие",
        "Банк РНКБ", "Генбанк", "ЧБРР", "Банк Санкт-Петербург", "Ак Барс", "Хоум Банк", "Ренессанс Банк",
    ]

    static func confirmedTax(_ now: Date) -> TaxInfo {
        TaxInfo(status: .confirmed, form: "npd", formTitle: "Самозанятый (НПД)", checkedAt: now, canBook: true,
                message: "Статус подтверждён: Самозанятый (НПД).")
    }

    static func notRegisteredTax(_ now: Date) -> TaxInfo {
        TaxInfo(status: .notRegistered, checkedAt: now, canBook: false,
                message: "По данным ФНС вы не самозанятый и не ИП. Брать смены могут только самозанятые или ИП. "
                    + "Оформите статус самозанятого в приложении «Мой налог» — это бесплатно и занимает 5–10 минут: "
                    + "нужен паспорт или вход через Госуслуги. Затем нажмите «Проверить снова».")
    }

    static let demoBIK = "044525225"

    /// Реквизиты демо-компании: проходят те же проверки, что на сервере.
    static func demoCompany(inn: String, name: String, signatory: String) -> Company {
        let individual = inn.count == 12
        return Company(
            legalForm: individual ? "ip" : "ooo",
            legalFormTitle: individual ? "Индивидуальный предприниматель" : "Юрлицо (ООО, АО)",
            inn: inn, kpp: individual ? "" : String(inn.prefix(4)) + "01001",
            ogrn: individual ? "304500116000157" : "1027700132195",
            fullName: individual ? "Индивидуальный предприниматель \(signatory)" : name, shortName: name,
            legalAddress: "295000, Республика Крым, г. Симферополь, ул. Киевская, д. 1", source: "registry",
            registryStatus: "active", signatoryName: signatory,
            signatoryPosition: individual ? "Индивидуальный предприниматель" : "Генеральный директор",
            signatoryBasis: individual ? "egrip" : "charter",
            signatoryBasisTitle: individual ? "Запись в ЕГРИП (ИП подписывает сам)" : "Устав",
            bik: demoBIK, bankName: "ПАО Сбербанк",
            account: Validation.withAccountKey(bik: demoBIK, account: "40702810000000012345"),
            corrAccount: "30101810400000000225", docEmail: "docs@example.ru")
    }

    static func masked(_ inn: String) -> String { String(repeating: "•", count: max(0, inn.count - 4)) + inn.suffix(4) }

    init(meta: Meta, userId: Int64) {
        self.meta = meta
        self.userId = userId
        me = Self.freshMe(userId: userId, now: Date(timeIntervalSince1970: 0))
    }

    /// Новый демо-аккаунт: вход через Telegram.
    static func freshMe(userId: Int64, now: Date) -> Me {
        Me(userId: userId, telegramId: 100_000 + userId, isAdmin: true, registered: false, profile: nil,
           identities: [Identity(id: 1, provider: AuthMethod.telegram.rawValue, title: "Telegram", display: "@demo_user",
                                 createdAt: now)])
    }

    mutating func makeId() -> Int {
        nextId += 1
        return nextId
    }

    /// Смена с актуальными счётчиками мест.
    func withCounts(_ shift: Shift) -> Shift {
        let counted: Set<BookingStatus> = [.booked, .checkedIn, .checkedOut, .completed]
        let own = bookings.values.filter { $0.record.shiftId == shift.id && counted.contains($0.record.status) }.count
        var copy = shift
        copy.booked = min(shift.slots, own + (shifts[shift.id]?.extraBooked ?? 0))
        copy.freeSlots = max(0, shift.slots - copy.booked)
        return copy
    }

    mutating func makeRecord(shift: Shift, status: BookingStatus, createdAt: Date) -> BookingRecord {
        let rules = meta.rules
        return BookingRecord(
            id: makeId(), shiftId: shift.id, status: status, createdAt: createdAt,
            checkinOpensAt: shift.startsAt.addingTimeInterval(TimeInterval(-rules.checkinBeforeMin * 60)),
            checkinClosesAt: shift.startsAt.addingTimeInterval(TimeInterval(rules.checkinAfterMin * 60)),
            freeCancelUntil: shift.startsAt.addingTimeInterval(TimeInterval(-rules.freeCancelHours * 3600)),
            rateUntil: shift.endsAt.addingTimeInterval(TimeInterval(rules.ratingWindowDays * 86_400)))
    }

    // MARK: Наполнение

    private struct Template {
        var title: String
        var category: String
        var employer: Int64
        var pay: Int
        var hours: Double
        var slots: Int
        var address: String
        var description: String
    }

    private static let templates: [Template] = [
        Template(title: "Сборщик заказов на склад", category: "warehouse", employer: 50, pay: 2800, hours: 12, slots: 6,
                 address: "ул. Промышленная, 12", description: "Сборка заказов по ТСД, работа в тёплом складе. Обед за счёт компании."),
        Template(title: "Горничная в отель", category: "hospitality", employer: 51, pay: 2600, hours: 8, slots: 3,
                 address: "наб. Ленина, 5", description: "Уборка номеров после выезда гостей. Форма выдаётся."),
        Template(title: "Помощник повара", category: "food", employer: 52, pay: 2400, hours: 10, slots: 2,
                 address: "ул. Пушкина, 21", description: "Заготовки, нарезка, поддержание порядка на кухне. Нужна медкнижка."),
        Template(title: "Уборка офиса после ремонта", category: "cleaning", employer: 53, pay: 3000, hours: 6, slots: 4,
                 address: "пр. Победы, 88", description: "Мытьё окон и полов, вынос строительного мусора. Инвентарь наш."),
        Template(title: "Сбор урожая черешни", category: "agro", employer: 54, pay: 2200, hours: 8, slots: 15,
                 address: "с. Солнечное, сад № 3", description: "Сбор в ящики, развоз от точки сбора. Головной убор обязателен."),
        Template(title: "Грузчик на разгрузку фуры", category: "warehouse", employer: 50, pay: 1800, hours: 4, slots: 2,
                 address: "ул. Складская, 4", description: "Разгрузка коробок до 20 кг, есть тележки."),
        Template(title: "Промоутер на дегустацию", category: "promo", employer: 52, pay: 1500, hours: 5, slots: 2,
                 address: "ТЦ «Центральный», 1 этаж", description: "Угощать гостей и рассказывать о новинках меню."),
        Template(title: "Продавец-кассир", category: "retail", employer: 53, pay: 2500, hours: 10, slots: 1,
                 address: "ул. Гагарина, 14", description: "Работа на кассе и выкладка товара. Обучение на месте."),
        Template(title: "Курьер на велосипеде", category: "delivery", employer: 50, pay: 2000, hours: 6, slots: 3,
                 address: "ул. Киевская, 41", description: "Доставка по району до 3 км. Велосипед и сумка выдаются."),
        Template(title: "Разнорабочий на стройку", category: "construction", employer: 54, pay: 3200, hours: 9, slots: 5,
                 address: "мкр. Новый, участок 7", description: "Подсобные работы, перенос материалов. Спецодежда выдаётся."),
    ]

    private static let employers: [(Int64, String, Double, Int)] = [
        (50, "ООО «Ромашка Логистик»", 4.8, 23), (51, "Отель «Ривьера»", 4.6, 41), (52, "Кафе «Набережная»", 4.9, 12),
        (53, "Клининг Плюс", 4.5, 8), (54, "Агрохолдинг «Солнечный»", 4.7, 15),
    ]

    private static let workers: [(Int64, String, Double?, Int, Int)] = [
        (70, "Иван Петров", 4.9, 18, 0), (71, "Мария Соколова", 4.7, 9, 0), (72, "Артём Ким", nil, 0, 0),
        (73, "Алина Руденко", 4.4, 5, 1), (74, "Дмитрий Ли", 5.0, 3, 0),
    ]

    /// Чужие работодатели, исполнители и открытые смены во всех городах.
    mutating func seedMarketplace(now: Date) {
        for (id, name, rating, count) in Self.employers {
            people[id] = DemoPerson(id: id, profile: Profile(
                role: .employer, fullName: "Менеджер", companyName: name, displayName: name,
                phone: "+7978555\(String(format: "%04d", id))", region: "Крым", city: "Симферополь",
                innMasked: "••••••7389", verified: true, rating: rating, ratingCount: count), inn: "7707083893")
        }
        for (id, name, city, region, inn) in [(Int64(60), "ИП Новиков", "Ялта", "Крым", "500100732259"),
                                              (61, "ООО «Южный берег»", "Донецк", "ДНР", "7707083893")] {
            var company = Self.demoCompany(inn: inn, name: name, signatory: "Новиков Сергей Петрович")
            if id == 61 {
                company.source = "manual"
                company.registryStatus = ""
            }
            people[id] = DemoPerson(id: id, profile: Profile(
                role: .employer, fullName: "Новиков Сергей", companyName: name, displayName: name,
                phone: "+7978444\(String(format: "%04d", id))", region: region, city: city, innMasked: Self.masked(inn),
                company: company), inn: inn)
        }
        for (id, name, rating, count, strikes) in Self.workers {
            people[id] = DemoPerson(id: id, profile: Profile(
                role: .worker, fullName: name, displayName: name, phone: "+7978333\(String(format: "%04d", id))",
                region: "Крым", city: "Симферополь", innMasked: "••••••2259", strikes: strikes, rating: rating,
                ratingCount: count, payoutBank: "Сбербанк", tax: Self.confirmedTax(now)), inn: "500100732259")
        }

        let calendar = MoscowTime.calendar
        let today = calendar.startOfDay(for: now)
        for (cityIndex, city) in meta.cities.enumerated() {
            for slot in 0..<4 {
                let template = Self.templates[(cityIndex * 3 + slot) % Self.templates.count]
                let start: Date
                switch slot {
                case 0: start = MoscowTime.nextRoundHour(after: now, plusHours: 2)
                case 1: start = calendar.date(byAdding: DateComponents(day: 1, hour: 8), to: today)!
                case 2: start = calendar.date(byAdding: DateComponents(day: 1, hour: 14), to: today)!
                default: start = calendar.date(byAdding: DateComponents(day: 2 + cityIndex % 3, hour: 9), to: today)!
                }
                let offset = Double(slot - 2) * 0.006
                let shift = makeShift(template, city: city, start: start, lat: city.lat + offset, lon: city.lon - offset)
                let taken = slot == 1 ? max(0, template.slots - 1) : template.slots / 3
                shifts[shift.id] = DemoShift(shift: shift, ownerId: template.employer, extraBooked: taken)
            }
        }

        seedDispute(now: now, today: today)
        for (worker, amount, daysAgo, paid) in [(Int64(70), 2800, 2, false), (73, 2200, 1, false), (71, 2600, 10, true)] {
            let id = makeId()
            let created = now.addingTimeInterval(TimeInterval(-daysAgo * 86_400))
            payouts[id] = DemoPayout(payout: Payout(
                id: id, amount: amount, status: paid ? .paid : .pending, createdAt: created,
                paidAt: paid ? created.addingTimeInterval(86_400) : nil,
                shift: PayoutShift(id: 0, title: "Сборщик заказов на склад", startsAt: created.addingTimeInterval(-43_200))),
                workerId: worker)
        }
    }

    /// Спор для раздела администратора: работодатель не подтверждает отработанную смену.
    private mutating func seedDispute(now: Date, today: Date) {
        guard let city = meta.cities.first else { return }
        let template = Self.templates[1]
        let start = MoscowTime.calendar.date(byAdding: DateComponents(day: -1, hour: 10), to: today)!
        var shift = makeShift(template, city: city, start: start, lat: city.lat + 0.01, lon: city.lon + 0.01)
        shift.status = .closed
        shifts[shift.id] = DemoShift(shift: shift, ownerId: template.employer, paidAt: start.addingTimeInterval(-2 * 86_400))
        var record = makeRecord(shift: shift, status: .checkedOut, createdAt: start.addingTimeInterval(-86_400))
        record.checkinAt = start.addingTimeInterval(-420)
        record.checkoutAt = shift.endsAt
        bookings[record.id] = DemoBooking(record: record, workerId: 73)
        let id = makeId()
        disputes[id] = Dispute(
            id: id, bookingId: record.id, openedBy: .worker, reason: "not_confirmed",
            reasonTitle: "Работодатель не подтверждает смену",
            comment: "Отработала всю смену, ушла в 18:00 с разрешения администратора, но смену не подтверждают и не отвечают на звонки.",
            createdAt: max(shift.endsAt, now.addingTimeInterval(-3 * 3600)))
    }

    private mutating func makeShift(_ template: Template, city: City, start: Date, lat: Double, lon: Double,
                                    owner: (name: String, rating: Double?, count: Int)? = nil) -> Shift {
        let category = meta.category(template.category)
        let region = meta.region(ofCity: city.name)?.name ?? ""
        let employer = owner ?? Self.employers.first { $0.0 == template.employer }.map { ($0.1, $0.2, $0.3) }
            ?? ("Работодатель", nil, 0)
        let id = makeId()
        return Shift(id: id, title: template.title, category: template.category,
                     categoryTitle: category?.title ?? template.category, region: region, city: city.name,
                     address: template.address, lat: lat, lon: lon, startsAt: start,
                     endsAt: start.addingTimeInterval(template.hours * 3600), pay: template.pay, slots: template.slots,
                     description: template.description,
                     employer: EmployerSummary(name: employer.name, rating: employer.rating, ratingCount: employer.count),
                     checkinCode: String(format: "%04d", 1000 + (id * 37) % 9000), funded: true)
    }

    /// Регистрация исполнителя + его история: смена скоро (окно отметки открыто), завершённые смены, выплаты.
    mutating func applyWorker(fullName: String, birthDate: String, phone: String, city: String, inn: String, now: Date,
                              tax: TaxInfo? = nil) {
        let region = meta.region(ofCity: city)?.name ?? ""
        me.registered = true
        me.profile = Profile(role: .worker, fullName: fullName, displayName: fullName, phone: phone, region: region,
                             city: city, innMasked: String(repeating: "•", count: max(0, inn.count - 4)) + inn.suffix(4),
                             birthDate: birthDate, verified: true, maxStrikes: meta.rules.maxStrikes, rating: 4.9,
                             ratingCount: 7, tax: tax ?? Self.confirmedTax(now))
        guard let place = meta.city(named: city) else { return }
        let calendar = MoscowTime.calendar
        let today = calendar.startOfDay(for: now)
        let minute = calendar.component(.minute, from: now)
        let soon = calendar.date(byAdding: .minute, value: 20 + (5 - minute % 5) % 5, to: now)!
        let soonStart = calendar.date(bySetting: .second, value: 0, of: soon) ?? soon

        let plan: [(Template, Date, BookingStatus, Bool, PayoutStatus?)] = [
            (Self.templates[0], soonStart, .booked, false, nil),
            (Self.templates[3], calendar.date(byAdding: DateComponents(day: 3, hour: 9), to: today)!, .booked, false, nil),
            (Self.templates[2], calendar.date(byAdding: DateComponents(day: -1, hour: 9), to: today)!, .completed, false, .pending),
            (Self.templates[1], calendar.date(byAdding: DateComponents(day: -6, hour: 10), to: today)!, .completed, true, .paid),
            (Self.templates[5], calendar.date(byAdding: DateComponents(day: -9, hour: 8), to: today)!, .cancelled, false, nil),
        ]
        for (index, (template, start, status, rated, payout)) in plan.enumerated() {
            let offset = 0.002 * Double(index + 1)
            let shift = makeShift(template, city: place, start: start, lat: place.lat + offset, lon: place.lon + offset)
            shifts[shift.id] = DemoShift(shift: shift, ownerId: template.employer, extraBooked: template.slots / 2)
            var record = makeRecord(shift: shift, status: status, createdAt: start.addingTimeInterval(-2 * 86_400))
            if status == .completed {
                record.checkinAt = start.addingTimeInterval(-600)
                record.checkoutAt = shift.endsAt
            }
            if status == .cancelled { record.cancelledAt = start.addingTimeInterval(-86_400) }
            bookings[record.id] = DemoBooking(record: record, workerId: userId, ratedByWorker: rated)
            if let payout {
                let id = makeId()
                payouts[id] = DemoPayout(payout: Payout(
                    id: id, amount: shift.pay, status: payout, createdAt: shift.endsAt,
                    paidAt: payout == .paid ? shift.endsAt.addingTimeInterval(86_400) : nil,
                    shift: PayoutShift(id: shift.id, title: shift.title, startsAt: shift.startsAt),
                    error: payout == .pending ? Self.noBank : nil), workerId: userId, bookingId: record.id)
            }
        }
    }

    /// Регистрация работодателя (в демо компания сразу проверена) + смены с составом в разных статусах.
    mutating func applyEmployer(requisites: Company, contact: String, phone: String, city: String, now: Date) {
        let region = meta.region(ofCity: city)?.name ?? ""
        let company = requisites.displayName
        var saved = requisites
        saved.updatedAt = now
        me.registered = true
        me.profile = Profile(role: .employer, fullName: contact, companyName: company, displayName: company, phone: phone,
                             region: region, city: city, innMasked: Self.masked(requisites.inn),
                             verified: true, maxStrikes: meta.rules.maxStrikes, rating: 4.8, ratingCount: 11,
                             company: saved)
        guard let place = meta.city(named: city) else { return }
        let calendar = MoscowTime.calendar
        let today = calendar.startOfDay(for: now)
        let owner = (name: company, rating: Optional(4.8), count: 11)
        let started = calendar.date(bySetting: .second, value: 0, of: now.addingTimeInterval(-90 * 60)) ?? now
        let plan: [(Template, Date, [(Int64, BookingStatus, Bool)])] = [
            (Self.templates[0], started, [(70, .checkedIn, false), (71, .booked, false), (72, .checkedOut, false)]),
            (Self.templates[8], calendar.date(byAdding: DateComponents(day: 1, hour: 9), to: today)!,
             [(73, .booked, false), (74, .booked, false)]),
            (Self.templates[5], calendar.date(byAdding: DateComponents(day: -2, hour: 9), to: today)!,
             [(70, .completed, false), (74, .completed, true)]),
        ]
        for (index, (template, start, roster)) in plan.enumerated() {
            let offset = 0.003 * Double(index + 1)
            let shift = makeShift(template, city: place, start: start, lat: place.lat - offset, lon: place.lon + offset,
                                  owner: owner)
            shifts[shift.id] = DemoShift(shift: shift, ownerId: userId)
            for (worker, status, rated) in roster {
                var record = makeRecord(shift: shift, status: status, createdAt: start.addingTimeInterval(-86_400))
                if [.checkedIn, .checkedOut, .completed].contains(status) { record.checkinAt = start.addingTimeInterval(-300) }
                if [.checkedOut, .completed].contains(status) { record.checkoutAt = min(now, shift.endsAt) }
                bookings[record.id] = DemoBooking(record: record, workerId: worker, ratedByEmployer: rated)
                if status == .completed {
                    let id = makeId()
                    payouts[id] = DemoPayout(payout: Payout(
                        id: id, amount: shift.pay, status: .paid, createdAt: shift.endsAt,
                        paidAt: shift.endsAt.addingTimeInterval(600),
                        shift: PayoutShift(id: shift.id, title: shift.title, startsAt: shift.startsAt)),
                        workerId: worker, bookingId: record.id)
                }
            }
        }
    }
}

// MARK: - Вспомогательное для DemoAPI

extension DemoAPI {
    func pause() async throws {
        if latency > .zero { try await Task.sleep(for: latency) }
    }

    static func error(_ status: Int, _ code: String, _ message: String, details: [FieldError] = []) -> APIError {
        .server(status: status, code: code, message: message, details: details)
    }

    func requireSession() throws {
        guard signedIn else { throw Self.error(401, "unauthorized", "Войдите заново.") }
    }

    func requireProfile() throws -> Profile {
        try requireSession()
        guard let profile = me.profile, me.registered else {
            throw Self.error(403, "registration_required", "Сначала завершите регистрацию.")
        }
        return profile
    }

    func requireAdmin() throws {
        try requireSession()
        guard me.isAdmin else { throw Self.error(403, "forbidden", "Доступно только администратору.") }
    }

    func throwIfInvalid(_ issues: [String: String]) throws {
        guard !issues.isEmpty else { return }
        let details = issues.sorted { $0.key < $1.key }.map { FieldError(field: $0.key, message: $0.value) }
        throw Self.error(422, "validation_failed", "Проверьте поля формы.", details: details)
    }

    func requireShift(_ id: Int) throws -> DemoShift {
        guard let stored = shifts[id] else { throw Self.error(404, "not_found", "Смена не найдена.") }
        return stored
    }

    func requireOwnShift(_ id: Int) throws -> DemoShift {
        _ = try requireProfile()
        let stored = try requireShift(id)
        guard stored.ownerId == Self.userId else { throw Self.error(404, "not_found", "Смена не найдена.") }
        return stored
    }

    func requireOwnBooking(_ id: Int) throws -> DemoBooking {
        _ = try requireProfile()
        guard let stored = bookings[id], stored.workerId == Self.userId else {
            throw Self.error(404, "not_found", "Запись не найдена.")
        }
        return stored
    }

    func requireEmployerBooking(_ id: Int) throws -> DemoBooking {
        _ = try requireProfile()
        guard let stored = bookings[id], shifts[stored.record.shiftId]?.ownerId == Self.userId else {
            throw Self.error(404, "not_found", "Запись не найдена.")
        }
        return stored
    }

    func recordWithRating(_ stored: DemoBooking) -> BookingRecord {
        recordWithRating(stored, forEmployer: false)
    }

    func recordWithRating(_ stored: DemoBooking, forEmployer: Bool) -> BookingRecord {
        var record = stored.record
        record.rated = forEmployer ? stored.ratedByEmployer : stored.ratedByWorker
        record.escrow = escrow(of: stored)
        record.dispute = dispute(forBooking: stored.record.id)
        record.canDispute = canDispute(stored, party: forEmployer ? .employer : .worker)
        return record
    }

    /// Запись исполнителя в формате API: телефон работодателя — только пока запись активна.
    func view(_ id: Int) throws -> Booking {
        guard let stored = bookings[id], let owned = shifts[stored.record.shiftId] else {
            throw Self.error(404, "not_found", "Запись не найдена.")
        }
        var shift = store.withCounts(owned.shift)
        shift.checkinCode = nil
        let active = stored.record.status.isActive
        let open = store.contactsOpen(owned.ownerId, Self.userId, shift: owned.shift, now: clock())
        let phone = active && open ? people[owned.ownerId]?.profile.phone ?? "+79785550050" : nil
        return Booking(record: recordWithRating(stored), shift: shift, employerPhone: phone,
                       contactsOpenAt: active && !open ? store.contactsOpenAt(owned.shift) : nil)
    }

    func allPeople() -> [DemoPerson] {
        var everyone = Array(people.values)
        if let profile = me.profile, me.registered {
            everyone.append(DemoPerson(id: Self.userId, profile: profile, inn: ""))
        }
        return everyone
    }

    func save(_ person: DemoPerson) {
        if person.id == Self.userId {
            me.profile = person.profile
        } else {
            people[person.id] = person
        }
    }

    func requirePendingEmployer(_ id: Int64) throws -> DemoPerson {
        guard let person = people[id], person.profile.isEmployer, !person.profile.verified, !person.profile.blocked else {
            throw Self.error(404, "not_found", "Заявка компании не найдена.")
        }
        return person
    }

    func adminUser(_ person: DemoPerson) -> AdminUser {
        AdminUser(id: person.id, role: person.profile.role, fullName: person.profile.fullName,
                  companyName: person.profile.companyName, phone: person.profile.phone, region: person.profile.region,
                  city: person.profile.city, inn: person.inn, verified: person.profile.verified,
                  blocked: person.profile.blocked, strikes: person.profile.strikes, rating: person.profile.rating,
                  ratingCount: person.profile.ratingCount, tax: person.profile.tax, company: person.profile.company)
    }

    func adminPayout(_ entry: DemoPayout) -> AdminPayout {
        let person = entry.workerId == Self.userId
            ? allPeople().first { $0.id == Self.userId }
            : people[entry.workerId]
        return AdminPayout(id: entry.payout.id, amount: entry.payout.amount, status: entry.payout.status,
                           createdAt: entry.payout.createdAt, paidAt: entry.payout.paidAt, shift: entry.payout.shift,
                           worker: AdminPayoutWorker(id: entry.workerId, name: person?.profile.fullName ?? "Исполнитель",
                                                     phone: person?.profile.phone ?? "", bank: person?.profile.payoutBank,
                                                     inn: person?.inn ?? ""))
    }
}
