import Foundation

/// Демо-сервер в памяти: те же правила, что у настоящего API, но без сети и Telegram.
/// Нужен для демо-режима (посмотреть приложение без аккаунта), SwiftUI-превью и тестов моделей.
public actor DemoAPI: SmenaAPI {
    typealias StoredShift = DemoShift
    typealias StoredBooking = DemoBooking

    public static let userId: Int64 = 1

    let meta: Meta
    let clock: @Sendable () -> Date
    let latency: Duration
    var signedIn: Bool
    var store: DemoStore
    /// Последний запрошенный код привязки: канал и адрес.
    var pendingOtp: (channel: OtpChannel, destination: String)?
    /// Что «ответит ФНС» при регистрации исполнителя: `false` — не самозанятый (для демо и тестов).
    var npdRegistered: Bool

    var me: Me {
        get { store.me }
        set { store.me = newValue }
    }
    var shifts: [Int: DemoShift] {
        get { store.shifts }
        set { store.shifts = newValue }
    }
    var bookings: [Int: DemoBooking] {
        get { store.bookings }
        set { store.bookings = newValue }
    }
    var payouts: [Int: DemoPayout] {
        get { store.payouts }
        set { store.payouts = newValue }
    }
    var people: [Int64: DemoPerson] {
        get { store.people }
        set { store.people = newValue }
    }

    /// - Parameters:
    ///   - registeredAs: сразу зарегистрированный пользователь (для превью и тестов); `nil` — пройти регистрацию.
    ///   - latency: искусственная задержка, чтобы в демо были видны состояния загрузки.
    ///   - offerAccepted: оферта уже принята (у готового профиля); `false` — показать экран принятия.
    public init(now: @escaping @Sendable () -> Date = Date.init, registeredAs role: Role? = nil,
                signedIn: Bool = false, latency: Duration = .zero, npdRegistered: Bool = true,
                offerAccepted: Bool = true) {
        meta = DemoMeta.meta
        self.npdRegistered = npdRegistered
        clock = now
        self.latency = latency
        self.signedIn = signedIn || role != nil
        var store = DemoStore(meta: meta, userId: Self.userId)
        let start = now()
        store.seedMarketplace(now: start)
        switch role {
        case .worker:
            store.applyWorker(fullName: "Анна Смирнова", birthDate: "2000-04-12", phone: "+79781234567",
                              city: "Симферополь", inn: "500100732259", now: start)
        case .employer:
            store.applyEmployer(
                requisites: DemoStore.demoCompany(inn: "7707083893", name: "ООО «Южный склад»", signatory: "Олег Савченко"),
                contact: "Олег Савченко", phone: "+79787654321", city: "Симферополь", now: start)
            store.seedEmployerWallet(now: start)
            store.seedEmployerTeam(now: start)
        case nil:
            break
        }
        if role == .worker { store.seedWorkerTeams(now: start, city: "Симферополь") }
        if offerAccepted { store.documents.offerAcceptedAt = DemoDocuments.acceptedEarlier }
        if role != nil { Self.seedSupport(&store.support, meta: DemoMeta.meta.supportMeta, now: start) }
        self.store = store
    }

    // MARK: Вход

    public func startLogin() async throws -> LoginStart {
        try await pause()
        let expires = clock().addingTimeInterval(600)
        return LoginStart(id: "demo", secret: "demo", expiresAt: expires,
                          deepLink: URL(string: "https://t.me/\(meta.botUsername)?start=login_demo")!,
                          appLink: URL(string: "tg://resolve?domain=\(meta.botUsername)&start=login_demo")!)
    }

    public func pollLogin(id: String, secret: String, code: String?) async throws -> LoginPoll {
        try await pause()
        signedIn = true
        return .approved(demoToken(method: "telegram"))
    }

    public func startOtp(channel: OtpChannel, destination: String) async throws -> OtpChallenge {
        try await pause()
        return try challenge(channel: channel, destination: destination)
    }

    public func verifyOtp(id: String, code: String) async throws -> SessionToken {
        try await pause()
        try checkCode(code)
        signedIn = true
        return demoToken(method: id.hasSuffix("phone") ? "phone" : "email")
    }

    public func startOAuth(_ method: AuthMethod) async throws -> OAuthStart {
        try await pause()
        throw Self.unavailableInDemo
    }

    public func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws -> SessionToken {
        try await pause()
        throw Self.unavailableInDemo
    }

    public func hasSession() async -> Bool { signedIn }

    public func logout() async { signedIn = false }

    // MARK: Профиль

    public func meta() async throws -> Meta { try await pause(); return meta }

    public func me() async throws -> Me {
        try await pause()
        try requireSession()
        return meView()
    }

    public func registerWorker(_ registration: WorkerRegistration) async throws -> Me {
        try await pause()
        try requireSession()
        var issues: [String: String] = [:]
        if !registration.consent { issues["consent"] = "Нужно согласие на обработку данных." }
        let name = Validation.name(registration.fullName, field: "full_name", label: "ФИО").value(collectingInto: &issues)
        let phone = Validation.phone(registration.phone).value(collectingInto: &issues)
        let inn = Validation.inn(registration.inn, personOnly: true).value(collectingInto: &issues)
        if meta.city(named: registration.city) == nil { issues["city"] = "Выберите город из списка." }
        try throwIfInvalid(issues)
        store.applyWorker(fullName: name!, birthDate: registration.birthDate, phone: phone!, city: registration.city,
                          inn: inn!, now: clock(), tax: taxForRegistration(clock()))
        return meView()
    }

    public func registerEmployer(_ registration: EmployerRegistration) async throws -> Me {
        try await pause()
        try requireSession()
        var issues: [String: String] = [:]
        if !registration.consent { issues["consent"] = "Нужно согласие на обработку данных." }
        let checked = Requisites.check(registration.company, meta: meta.companyMeta)
        issues.merge(checked.issues) { first, _ in first }
        let contact = registration.contactName.isBlank
            ? checked.requisites?.signatoryName
            : Validation.name(registration.contactName, field: "contact_name", label: "Контактное лицо")
                .value(collectingInto: &issues)
        let phone = Validation.phone(registration.phone).value(collectingInto: &issues)
        if meta.city(named: registration.city) == nil { issues["city"] = "Выберите город из списка." }
        try throwIfInvalid(issues)
        store.applyEmployer(requisites: companyOf(checked.requisites!), contact: contact!, phone: phone!,
                            city: registration.city, now: clock())
        return meView()
    }

    public func updateProfile(_ update: ProfileUpdate) async throws -> Me {
        try await pause()
        var profile = try requireProfile()
        var issues: [String: String] = [:]
        if let city = update.city {
            if let region = meta.region(ofCity: city) {
                profile.city = city
                profile.region = region.name
            } else {
                issues["city"] = "Выберите город из списка."
            }
        }
        if let notify = update.notifyNew { profile.notifyNew = notify }
        if let instant = update.instantPayouts {
            if profile.isWorker {
                store.business.instantPayouts = instant
            } else {
                issues["instant_payouts"] = "Мгновенные выплаты — для исполнителей."
            }
        }
        if let bank = update.payoutBank {
            if bank.isEmpty {
                profile.payoutBank = nil
            } else if let clean = Validation.bankName(bank).value(collectingInto: &issues) {
                profile.payoutBank = clean
            }
        }
        try throwIfInvalid(issues)
        me.profile = profile
        if !(profile.payoutBank ?? "").isEmpty {
            // Реквизиты появились — повторяем застрявшие выплаты.
            for entry in payouts.values where entry.workerId == Self.userId { executePayout(entry.payout.id) }
        }
        return meView()
    }

    public func deleteAccount() async throws {
        try await pause()
        try requireSession()
        bookings = bookings.filter { $0.value.workerId != Self.userId }
        shifts = shifts.filter { $0.value.ownerId != Self.userId }
        me = DemoStore.freshMe(userId: Self.userId, now: clock())
        store.support = DemoSupport()
        signedIn = false
    }

    // MARK: Способы входа

    public func linkTelegram() async throws -> LoginStart {
        try await pause()
        throw Self.unavailableInDemo
    }

    public func linkOAuth(_ method: AuthMethod) async throws -> OAuthStart {
        try await pause()
        throw Self.unavailableInDemo
    }

    public func linkOtp(channel: OtpChannel, destination: String) async throws -> OtpChallenge {
        try await pause()
        try requireSession()
        return try challenge(channel: channel, destination: destination)
    }

    public func confirmLinkOtp(id: String, code: String) async throws -> Identity {
        try await pause()
        try requireSession()
        try checkCode(code)
        guard let pending = pendingOtp else { throw Self.error(404, "not_found", "Код не найден. Запросите новый.") }
        pendingOtp = nil
        let display = pending.channel == .phone ? Format.phone(pending.destination) : pending.destination
        if me.loginMethods.contains(where: { $0.provider == pending.channel.rawValue && $0.display == display }) {
            throw Self.error(409, "identity_exists", "Этот способ уже привязан к аккаунту.")
        }
        let identity = Identity(id: (me.loginMethods.map(\.id).max() ?? 0) + 1, provider: pending.channel.rawValue,
                                title: pending.channel == .phone ? "Телефон" : "Почта", display: display,
                                createdAt: clock())
        me.identities = me.loginMethods + [identity]
        return identity
    }

    public func linkApple(identityToken: String, nonce: String, fullName: String?) async throws -> Identity {
        try await pause()
        throw Self.unavailableInDemo
    }

    public func unlinkIdentity(id: Int64) async throws {
        try await pause()
        try requireSession()
        guard let identity = me.loginMethods.first(where: { $0.id == id }) else {
            throw Self.error(404, "not_found", "Способ входа не найден.")
        }
        if me.loginMethods.count <= 1 {
            throw Self.error(409, "last_identity", "Это единственный способ входа — сначала добавьте другой.")
        }
        if !identity.removable { throw Self.error(409, "identity_locked", "Этот способ входа отвязать нельзя.") }
        me.identities = me.loginMethods.filter { $0.id != id }
    }

    private static var unavailableInDemo: APIError {
        error(503, "method_unavailable", "В демо-режиме этот способ входа недоступен.")
    }

    private func demoToken(method: String) -> SessionToken {
        SessionToken(accessToken: "demo", expiresAt: clock().addingTimeInterval(30 * 86_400), refreshToken: "demo-refresh",
                     refreshExpiresAt: clock().addingTimeInterval(60 * 86_400), userId: Self.userId, method: method)
    }

    private func challenge(channel: OtpChannel, destination: String) throws -> OtpChallenge {
        var issues: [String: String] = [:]
        let normalized: String?
        switch channel {
        case .phone:
            normalized = Validation.phone(destination).mapError { FieldIssue(field: "destination", message: $0.message) }
                .value(collectingInto: &issues)
        case .email:
            normalized = Validation.email(destination).value(collectingInto: &issues)
        }
        try throwIfInvalid(issues)
        guard let normalized else { throw Self.error(422, "validation_failed", "Проверьте адрес.") }
        pendingOtp = (channel, normalized)
        return OtpChallenge(id: "demo-otp-\(channel.rawValue)", channel: channel.rawValue,
                            maskedDestination: channel == .phone ? Format.phone(normalized) : normalized,
                            expiresAt: clock().addingTimeInterval(600), resendAfterS: 30, codeLength: 6)
    }

    /// В демо подходит любой код из шести цифр.
    private func checkCode(_ code: String) throws {
        guard code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw Self.error(400, "otp_invalid", "В демо-режиме подходит любой код из 6 цифр.")
        }
    }

    // MARK: Смены

    public func shifts(city: String?, category: String?, limit: Int, offset: Int) async throws -> Page<Shift> {
        try await pause()
        let profile = try requireProfile()
        let target = city ?? profile.city
        let now = clock()
        let minBook = TimeInterval(meta.rules.minBookBeforeMin * 60)
        let open = shifts.values
            .filter { $0.shift.city == target && $0.shift.status == .open && $0.ownerId != Self.userId }
            .filter { !$0.shift.teamOnly || store.inTeam($0.ownerId, Self.userId) }
            .filter { $0.shift.startsAt.timeIntervalSince(now) >= minBook }
            .filter { !fundingRequired || $0.shift.isFunded }
            .filter { category == nil || $0.shift.category == category }
            .map { store.withCounts($0.shift) }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
        let page = Array(open.dropFirst(offset).prefix(limit))
        return Page(items: page, hasMore: open.count > offset + limit, offset: offset)
    }

    public func shift(id: Int) async throws -> ShiftDetail {
        try await pause()
        _ = try requireProfile()
        let stored = try requireShift(id)
        var shift = store.withCounts(stored.shift)
        if stored.ownerId == Self.userId {
            shift = ownerView(stored)
        } else {
            shift.checkinCode = nil
        }
        let mine = bookings.values
            .filter { $0.record.shiftId == id && $0.workerId == Self.userId }
            .max { $0.record.createdAt < $1.record.createdAt }
            .map(recordWithRating)
        return ShiftDetail(shift: shift, myBooking: mine)
    }

    public func createShift(_ draft: ShiftDraft) async throws -> Shift {
        try await pause()
        let profile = try requireProfile()
        guard profile.isEmployer else { throw Self.error(403, "forbidden", "Создавать смены могут только работодатели.") }
        try requireOffer()
        let clean = draft.trimmed()
        let issues = clean.issues(meta: meta, now: clock())
        if let message = issues.values.sorted().first {
            throw Self.error(422, "rule_violation", message)
        }
        guard let category = meta.category(clean.category), let region = meta.region(ofCity: clean.city) else {
            throw Self.error(422, "rule_violation", "Выберите категорию и город.")
        }
        guard ["all", "team"].contains(draft.audience) else {
            throw Self.error(422, "rule_violation", "Кому показывать смену: всем или только своей команде.")
        }
        let paidOptions = pricing.enabled
        let id = store.makeId()
        let shift = Shift(id: id, title: clean.title, category: category.code, categoryTitle: category.title,
                          region: region.name, city: clean.city, address: clean.address, lat: clean.lat, lon: clean.lon,
                          startsAt: clean.startsAt, endsAt: clean.endsAt, pay: clean.pay, slots: clean.slots,
                          description: clean.description,
                          employer: EmployerSummary(name: profile.displayName, rating: profile.rating,
                                                    ratingCount: profile.ratingCount),
                          checkinCode: String(format: "%04d", 1000 + id % 9000), funded: !escrowRules.enabled,
                          audience: draft.audience, guarantee: paidOptions && draft.guarantee,
                          urgent: paidOptions && draft.urgent, insurance: paidOptions && draft.insurance)
        let stored = StoredShift(shift: shift, ownerId: Self.userId)
        shifts[id] = stored
        return ownerView(stored)
    }

    public func cancelShift(id: Int) async throws -> ShiftCancellation {
        try await pause()
        var stored = try requireOwnShift(id)
        guard stored.shift.status == .open else { throw Self.error(409, "conflict", "Смена уже отменена или закрыта.") }
        guard clock() < stored.shift.startsAt else {
            throw Self.error(409, "conflict", "Смена уже началась — отменить её нельзя.")
        }
        stored.shift.status = .cancelled
        shifts[id] = stored
        var notified = 0
        for (key, booking) in bookings where booking.record.shiftId == id && booking.record.status.isActive {
            bookings[key]?.record.status = .shiftCancelled
            notified += 1
        }
        return ShiftCancellation(shift: ownerView(stored), notified: notified)
    }

    public func myShifts(includePast: Bool) async throws -> [Shift] {
        try await pause()
        guard try requireProfile().isEmployer else { throw Self.error(403, "forbidden", "Раздел для работодателей.") }
        let now = clock()
        return shifts.values
            .filter { $0.ownerId == Self.userId && (includePast || $0.shift.endsAt > now) }
            .map { ownerView($0) }
            .sorted { includePast ? $0.startsAt > $1.startsAt : $0.startsAt < $1.startsAt }
    }

    public func roster(shiftId: Int) async throws -> [RosterEntry] {
        try await pause()
        _ = try requireOwnShift(shiftId)
        return bookings.values
            .filter { $0.record.shiftId == shiftId }
            .sorted { $0.record.createdAt < $1.record.createdAt }
            .map { stored in
                let person = people[stored.workerId]
                let owned = shifts[shiftId]
                let open = owned.map { store.contactsOpen(Self.userId, stored.workerId, shift: $0.shift, now: clock()) } ?? true
                return RosterEntry(
                    id: stored.record.id, status: stored.record.status, createdAt: stored.record.createdAt,
                    checkinAt: stored.record.checkinAt, checkoutAt: stored.record.checkoutAt,
                    rated: stored.ratedByEmployer,
                    worker: RosterWorker(name: person?.profile.fullName ?? "Исполнитель",
                                         phone: open ? person?.profile.phone ?? "+79780000000" : "",
                                         rating: person?.profile.rating, ratingCount: person?.profile.ratingCount ?? 0,
                                         strikes: person?.profile.strikes ?? 0, id: stored.workerId, phoneHidden: !open,
                                         level: pricing.enabled ? store.workerLevel(stored.workerId, now: clock()).code : nil),
                    escrow: escrow(of: stored), dispute: dispute(forBooking: stored.record.id),
                    canDispute: canDispute(stored, party: .employer))
            }
    }

    // MARK: Записи

    public func book(shiftId: Int) async throws -> Booking {
        try await pause()
        let profile = try requireProfile()
        guard profile.isWorker else { throw Self.error(403, "forbidden", "Записываться на смены могут только исполнители.") }
        try requireOffer()
        guard !profile.blocked else {
            throw Self.error(403, "forbidden", "Аккаунт заблокирован за отмены или невыходы. Напишите в поддержку.")
        }
        guard profile.canBook else {
            throw Self.error(403, "tax_status_required", profile.tax?.message ?? "Брать смены могут только самозанятые или ИП.")
        }
        let stored = try requireShift(shiftId)
        let shift = store.withCounts(stored.shift)
        let now = clock()
        guard shift.status == .open else { throw Self.error(409, "conflict", "Смена отменена работодателем.") }
        if shift.teamOnly && !store.inTeam(stored.ownerId, Self.userId) {
            throw Self.error(403, "forbidden", "Эта смена — только для своей команды компании.")
        }
        if fundingRequired && !shift.isFunded {
            throw Self.error(409, "conflict", "Работодатель ещё не оплатил смену — запись откроется после оплаты.")
        }
        guard shift.startsAt.timeIntervalSince(now) >= TimeInterval(meta.rules.minBookBeforeMin * 60) else {
            throw Self.error(409, "conflict", "Запись на эту смену уже закрыта.")
        }
        let mine = bookings.values.filter { $0.workerId == Self.userId }
        if mine.contains(where: { $0.record.shiftId == shiftId && ($0.record.status.isActive || $0.record.status == .completed) }) {
            throw Self.error(409, "conflict", "Вы уже записаны на эту смену.")
        }
        if let overlap = mine.first(where: { booking in
            guard booking.record.status.isActive, let other = shifts[booking.record.shiftId]?.shift else { return false }
            return other.startsAt < shift.endsAt && shift.startsAt < other.endsAt
        }), let title = shifts[overlap.record.shiftId]?.shift.title {
            throw Self.error(409, "conflict", "Пересекается с другой вашей сменой: «\(title)».")
        }
        guard shift.freeSlots > 0 else { throw Self.error(409, "conflict", "Свободных мест не осталось.") }
        let record = store.makeRecord(shift: shift, status: .booked, createdAt: now)
        bookings[record.id] = StoredBooking(record: record, workerId: Self.userId)
        return try view(record.id)
    }

    public func myBookings(scope: BookingScope, limit: Int) async throws -> [Booking] {
        try await pause()
        guard try requireProfile().isWorker else { throw Self.error(403, "forbidden", "Раздел для исполнителей.") }
        let mine = bookings.values.filter { $0.workerId == Self.userId }
        let picked = scope == .active ? mine.filter { $0.record.status.isActive } : mine
        let sorted = picked.sorted { lhs, rhs in
            let left = shifts[lhs.record.shiftId]?.shift.startsAt ?? .distantPast
            let right = shifts[rhs.record.shiftId]?.shift.startsAt ?? .distantPast
            return scope == .active ? left < right : left > right
        }
        return try sorted.prefix(limit).map { try view($0.record.id) }
    }

    public func cancelBooking(id: Int) async throws -> BookingCancellation {
        try await pause()
        var stored = try requireOwnBooking(id)
        guard stored.record.status == .booked else { throw Self.error(409, "conflict", "Эту запись уже нельзя отменить.") }
        let shift = try requireShift(stored.record.shiftId).shift
        let now = clock()
        guard now < shift.startsAt else { throw Self.error(409, "conflict", "Смена уже началась — отменить запись нельзя.") }
        let late = now >= stored.record.freeCancelUntil
        stored.record.status = late ? .lateCancel : .cancelled
        stored.record.cancelledAt = now
        bookings[id] = stored
        var profile = try requireProfile()
        if late {
            profile.strikes += 1
            profile.blocked = profile.strikes >= meta.rules.maxStrikes
            me.profile = profile
        }
        return BookingCancellation(booking: try view(id), late: late, strikes: profile.strikes,
                                   maxStrikes: meta.rules.maxStrikes, blocked: profile.blocked)
    }

    public func checkIn(bookingId: Int, proof: CheckInProof) async throws -> Booking {
        try await pause()
        var stored = try requireOwnBooking(bookingId)
        if stored.record.status == .checkedIn { throw Self.error(409, "conflict", "Вы уже отметились на этой смене.") }
        guard stored.record.status == .booked else { throw Self.error(409, "conflict", "По этой записи отметка недоступна.") }
        let shift = try requireShift(stored.record.shiftId).shift
        let now = clock()
        if now < stored.record.checkinOpensAt {
            throw Self.error(422, "rule_violation",
                             "Отметиться можно с \(Format.time(stored.record.checkinOpensAt)) (\(meta.rules.checkinBeforeMin) мин до начала).")
        }
        if now > stored.record.checkinClosesAt {
            throw Self.error(422, "rule_violation", "Время для отметки прихода истекло. Свяжитесь с работодателем.")
        }
        switch proof {
        case let .location(lat, lon):
            let distance = Geo.distanceMeters(lat1: lat, lon1: lon, lat2: shift.lat, lon2: shift.lon)
            if distance > Double(meta.rules.checkinRadiusM) {
                throw Self.error(422, "rule_violation",
                                 "Вы в \(Int(distance)) м от объекта, нужно не дальше \(meta.rules.checkinRadiusM) м. "
                                 + "Подойдите ближе или введите код у работодателя.")
            }
        case let .code(code):
            guard code.trimmingCharacters(in: .whitespaces) == shift.checkinCode else {
                throw Self.error(422, "rule_violation", "Неверный код. Уточните его у работодателя на объекте.")
            }
        }
        stored.record.status = .checkedIn
        stored.record.checkinAt = now
        bookings[bookingId] = stored
        return try view(bookingId)
    }

    public func checkOut(bookingId: Int) async throws -> Booking {
        try await pause()
        var stored = try requireOwnBooking(bookingId)
        guard stored.record.status == .checkedIn else { throw Self.error(409, "conflict", "Сначала отметьте приход на смену.") }
        stored.record.status = .checkedOut
        stored.record.checkoutAt = clock()
        bookings[bookingId] = stored
        return try view(bookingId)
    }

    public func confirm(bookingId: Int) async throws -> BookingRecord {
        try await pause()
        var stored = try requireEmployerBooking(bookingId)
        guard [.checkedIn, .checkedOut].contains(stored.record.status) else {
            throw Self.error(409, "conflict", "Подтвердить можно только смену, на которую исполнитель отметился.")
        }
        if dispute(forBooking: bookingId)?.status == .open {
            throw Self.error(409, "conflict", "По смене открыт спор — решение примет поддержка НаСмену.")
        }
        stored.record.status = .completed
        bookings[bookingId] = stored
        let shift = try requireShift(stored.record.shiftId).shift
        addPayout(stored, amount: shift.pay)
        return recordWithRating(stored, forEmployer: true)
    }

    public func markNoShow(bookingId: Int) async throws -> BookingRecord {
        try await pause()
        var stored = try requireEmployerBooking(bookingId)
        guard stored.record.status == .booked else {
            throw Self.error(409, "conflict", "Исполнитель уже отметился или запись неактивна.")
        }
        guard clock() > stored.record.checkinClosesAt else {
            throw Self.error(422, "rule_violation", "Отметить невыход можно после закрытия окна отметки прихода.")
        }
        stored.record.status = .noShow
        bookings[bookingId] = stored
        people[stored.workerId]?.profile.strikes += 1
        return recordWithRating(stored, forEmployer: true)
    }

    public func rate(bookingId: Int, score: Int) async throws -> RatingResult {
        try await pause()
        guard (1...5).contains(score) else { throw Self.error(422, "rule_violation", "Оценка — от 1 до 5.") }
        guard var stored = bookings[bookingId], let owner = shifts[stored.record.shiftId]?.ownerId else {
            throw Self.error(404, "not_found", "Запись не найдена.")
        }
        let byWorker = stored.workerId == Self.userId
        guard byWorker || owner == Self.userId else { throw Self.error(404, "not_found", "Запись не найдена.") }
        guard stored.record.status == .completed else {
            throw Self.error(409, "conflict", "Оценить можно только подтверждённую смену.")
        }
        guard clock() <= stored.record.rateUntil else { throw Self.error(422, "rule_violation", "Срок для оценки этой смены истёк.") }
        if byWorker ? stored.ratedByWorker : stored.ratedByEmployer {
            throw Self.error(409, "conflict", "Вы уже оценили эту смену.")
        }
        if byWorker { stored.ratedByWorker = true } else { stored.ratedByEmployer = true }
        bookings[bookingId] = stored
        return RatingResult(bookingId: bookingId, score: score)
    }

    public func earnings() async throws -> Earnings {
        try await pause()
        let profile = try requireProfile()
        guard profile.isWorker else { throw Self.error(403, "forbidden", "Раздел для исполнителей.") }
        let mine = payouts.values.filter { $0.workerId == Self.userId }.map(\.payout)
        let monthStart = MoscowTime.calendar.dateInterval(of: .month, for: clock())?.start ?? .distantPast
        let completed = bookings.values.filter { $0.workerId == Self.userId && $0.record.status == .completed }.count
        return Earnings(
            pending: mine.filter { $0.status == .pending }.reduce(0) { $0 + $1.amount },
            paid: mine.filter { $0.status == .paid }.reduce(0) { $0 + $1.amount },
            month: mine.filter { $0.createdAt >= monthStart }.reduce(0) { $0 + $1.amount },
            completed: completed, payoutBank: profile.payoutBank, payoutPhone: profile.phone,
            recent: mine.sorted { $0.createdAt > $1.createdAt }.prefix(10).map { store.payoutView($0) },
            guaranteed: guaranteedForMe())
    }

    // MARK: Администратор

    public func adminStats() async throws -> AdminStats {
        try await pause()
        try requireAdmin()
        let everyone = allPeople()
        let workers = everyone.filter { $0.profile.isWorker }
        let employers = everyone.filter { $0.profile.isEmployer }
        let now = clock()
        let recent = bookings.values.filter { $0.record.createdAt > now.addingTimeInterval(-30 * 86_400) }
        let byStatus = Dictionary(grouping: recent, by: { $0.record.status.rawValue }).mapValues(\.count)
        let finished = recent.filter { [.completed, .noShow].contains($0.record.status) }
        let fill = finished.isEmpty ? nil
            : Double(finished.filter { $0.record.status == .completed }.count) / Double(finished.count) * 100
        let paid = payouts.values.filter { $0.payout.status == .paid && ($0.payout.paidAt ?? .distantPast) > now.addingTimeInterval(-30 * 86_400) }
        return AdminStats(
            workers: workers.count, employers: employers.count,
            employersPending: employers.filter { !$0.profile.verified }.count,
            blocked: everyone.filter { $0.profile.blocked }.count,
            openShifts: shifts.values.filter { $0.shift.status == .open && $0.shift.startsAt > now }.count,
            bookings30d: byStatus, fillRate: fill.map { ($0 * 10).rounded() / 10 },
            payoutsPending: payouts.values.filter { $0.payout.status == .pending }.reduce(0) { $0 + $1.payout.amount },
            payoutsPaid30d: paid.reduce(0) { $0 + $1.payout.amount },
            workersByRegion: Dictionary(grouping: workers, by: { $0.profile.region }).mapValues(\.count),
            disputesOpen: disputes.values.filter { $0.status == .open }.count)
    }

    public func pendingEmployers() async throws -> [AdminUser] {
        try await pause()
        try requireAdmin()
        return allPeople().filter { $0.profile.isEmployer && !$0.profile.verified && !$0.profile.blocked }
            .sorted { $0.id < $1.id }.map(adminUser)
    }

    public func verifyEmployer(id: Int64) async throws -> AdminUser {
        try await pause()
        try requireAdmin()
        var person = try requirePendingEmployer(id)
        guard person.profile.company != nil else {
            throw Self.error(409, "conflict", "Компания ещё не заполнила реквизиты — подтвердить нельзя.")
        }
        person.profile.verified = true
        save(person)
        return adminUser(person)
    }

    public func rejectEmployer(id: Int64) async throws -> AdminUser {
        try await pause()
        try requireAdmin()
        var person = try requirePendingEmployer(id)
        person.profile.blocked = true
        save(person)
        return adminUser(person)
    }

    public func setBlocked(userId: Int64, blocked: Bool) async throws -> AdminUser {
        try await pause()
        try requireAdmin()
        guard var person = allPeople().first(where: { $0.id == userId }) else {
            throw Self.error(404, "not_found", "Пользователь не найден.")
        }
        person.profile.blocked = blocked
        if !blocked { person.profile.strikes = 0 }
        save(person)
        return adminUser(person)
    }

    public func pendingPayouts() async throws -> PendingPayouts {
        try await pause()
        try requireAdmin()
        let items = payouts.values.filter { $0.payout.status == .pending }
            .sorted { $0.payout.createdAt < $1.payout.createdAt }
            .map(adminPayout)
        return PendingPayouts(items: items, count: items.count, total: items.reduce(0) { $0 + $1.amount })
    }

    public func markPayoutPaid(id: Int) async throws -> AdminPayout {
        try await pause()
        try requireAdmin()
        guard var entry = payouts[id] else { throw Self.error(404, "not_found", "Выплата не найдена.") }
        guard entry.payout.status == .pending else { throw Self.error(409, "conflict", "Выплата уже отмечена.") }
        entry.payout.status = .paid
        entry.payout.paidAt = clock()
        entry.payout.error = nil
        payouts[id] = entry
        return adminPayout(entry)
    }
}
