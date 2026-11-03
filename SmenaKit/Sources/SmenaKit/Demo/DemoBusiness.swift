import Foundation

/// Участие исполнителя в команде компании; `base*` — смены и часы до начала демо-истории.
struct DemoMember {
    var employerId: Int64
    var workerId: Int64
    var source: TeamSource
    var since: Date
    var status: MemberStatus = .active
    var baseCompleted = 0
    var baseHours = 0.0
}

struct DemoOffer {
    var offer: HireOffer
    var employerId: Int64
    var workerId: Int64
}

/// Бизнес-модель демо-сервера: тариф компании, своя команда, перевод в штат, уровни и мгновенные выплаты.
struct DemoBusiness {
    var tariff = "start"
    var points = 1
    var until: Date?
    var next: String?
    /// Коды приглашения компаний (у демо-компании — свой).
    var codes: [Int64: String] = [50: "SKLAD777", 51: "HTL5RVRA", 52: "KAFE2NAB", 53: "KLNPLUS8", 54: "AGRSLNCH"]
    var members: [DemoMember] = []
    var offers: [Int: DemoOffer] = [:]
    /// Смены демо-исполнителя до начала истории — чтобы был виден уровень «Опытный».
    var workerBaseCompleted = 0
    /// Исполнитель: мгновенные выплаты по умолчанию.
    var instantPayouts = false
    /// Автопродление тарифа с карты: какая карта выбрана (`nil` — выключено).
    var autopayCard: Int?

    static let regularShifts = 3
    static let reliableShifts = 10
    static let reliableRating = 4.7
    static let reliableMinRatings = 3
    static let hiredText = "Вы перешли в штат этой компании. По закону о самозанятых (422-ФЗ) брать её смены "
        + "как самозанятый нельзя два года после увольнения."

    func member(_ employerId: Int64, _ workerId: Int64) -> DemoMember? {
        members.first { $0.employerId == employerId && $0.workerId == workerId }
    }
}

extension DemoStore {
    /// Своя команда демо-компании: постоянный, приглашённый и давний исполнитель.
    mutating func seedEmployerTeam(now: Date) {
        business.codes[userId] = "YUGSKLD8"
        business.members += [
            DemoMember(employerId: userId, workerId: 70, source: .auto, since: now.addingTimeInterval(-40 * 86_400),
                       baseCompleted: 11, baseHours: 92),
            DemoMember(employerId: userId, workerId: 74, source: .invite, since: now.addingTimeInterval(-5 * 86_400)),
            DemoMember(employerId: userId, workerId: 71, source: .platform, since: now.addingTimeInterval(-200 * 86_400),
                       baseCompleted: 38, baseHours: 312),
        ]
    }

    /// Исполнитель: две команды, предложение перейти в штат, смены «только своей команде» и «Срочно» в ленте.
    mutating func seedWorkerTeams(now: Date, city: String) {
        business.workerBaseCompleted = 3
        business.members += [
            DemoMember(employerId: 50, workerId: userId, source: .auto, since: now.addingTimeInterval(-30 * 86_400),
                       baseCompleted: 4, baseHours: 32),
            DemoMember(employerId: 52, workerId: userId, source: .invite, since: now.addingTimeInterval(-3 * 86_400)),
        ]
        let pricing = meta.pricingInfo
        let fee = Pricing.withVat(Pricing.defaultTariffs[0].hireFee, pricing.vatPct)
        let id = makeId()
        business.offers[id] = DemoOffer(
            offer: HireOffer(id: id, fee: fee, hours: 32,
                             message: "Приглашаем в штат кладовщиком: 5/2, официальное оформление, от 65 000 ₽.",
                             createdAt: now.addingTimeInterval(-3 * 3600),
                             employer: PartyRef(id: 50, name: people[50]?.profile.displayName ?? "Компания")),
            employerId: 50, workerId: userId)
        let earliest = now.addingTimeInterval(TimeInterval(meta.rules.minBookBeforeMin * 60 + 3600))
        let upcoming = shifts.values
            .filter { $0.shift.city == city && $0.ownerId != userId && $0.shift.status == .open && $0.shift.startsAt > earliest }
            .sorted { ($0.shift.startsAt, $0.shift.id) < ($1.shift.startsAt, $1.shift.id) }
        let team = upcoming.first { $0.ownerId == 50 } ?? upcoming.first { $0.ownerId == 52 }
        if let team {
            shifts[team.shift.id]?.shift.audience = "team"
            shifts[team.shift.id]?.shift.guarantee = true
        }
        if let urgent = upcoming.first(where: { $0.shift.id != team?.shift.id && $0.ownerId != team?.ownerId }) {
            shifts[urgent.shift.id]?.shift.urgent = true
        }
    }

    /// Смены пары «компания — исполнитель»: подтверждённые записи и отработанные часы.
    func pairStats(_ employerId: Int64, _ workerId: Int64) -> (completed: Int, hours: Double) {
        let done = bookings.values.filter {
            $0.workerId == workerId && $0.record.status == .completed && shifts[$0.record.shiftId]?.ownerId == employerId
        }
        let base = business.member(employerId, workerId)
        let hours = done.reduce(0.0) { $0 + (shifts[$1.record.shiftId]?.shift.hours ?? 0) } + (base?.baseHours ?? 0)
        return (done.count + (base?.baseCompleted ?? 0), (hours * 10).rounded() / 10)
    }

    /// Смены этого исполнителя идут по ставке своей команды.
    func isTeam(_ employerId: Int64, _ workerId: Int64) -> Bool {
        if let m = business.member(employerId, workerId), m.source == .invite, m.status == .active { return true }
        return pairStats(employerId, workerId).completed >= meta.pricingInfo.newPairShifts
    }

    func inTeam(_ employerId: Int64, _ workerId: Int64) -> Bool { business.member(employerId, workerId)?.status == .active }

    /// Контакты пары открыты: своя команда, уже работали вместе или до начала смены меньше 2 часов.
    func contactsOpen(_ employerId: Int64, _ workerId: Int64, shift: Shift, now: Date) -> Bool {
        !meta.pricingInfo.enabled || inTeam(employerId, workerId) || pairStats(employerId, workerId).completed > 0
            || now >= contactsOpenAt(shift)
    }

    func contactsOpenAt(_ shift: Shift) -> Date {
        shift.startsAt.addingTimeInterval(-TimeInterval(meta.pricingInfo.contactsBeforeH * 3600))
    }

    func workerLevel(_ workerId: Int64, now: Date) -> WorkerLevel {
        let profile = workerId == userId ? me.profile : people[workerId]?.profile
        let completed = bookings.values.filter { $0.workerId == workerId && $0.record.status == .completed }.count
            + (workerId == userId ? business.workerBaseCompleted : profile?.ratingCount ?? 0)
        let since = now.addingTimeInterval(-60 * 86_400)
        let bad = bookings.values.contains { b in
            b.workerId == workerId && (b.record.status == .noShow || b.record.status == .lateCancel)
                && (shifts[b.record.shiftId]?.shift.startsAt ?? .distantPast) >= since
        }
        let clean = !bad && (profile?.strikes ?? 0) == 0
        let ratingCount = profile?.ratingCount ?? 0
        let ratingOk = ratingCount < DemoBusiness.reliableMinRatings || (profile?.rating ?? 0) >= DemoBusiness.reliableRating
        let reliable = completed >= DemoBusiness.reliableShifts && clean && ratingOk
        let code: LevelCode = reliable ? .reliable : completed >= DemoBusiness.regularShifts ? .regular : .new
        var missing: [String] = []
        if completed < DemoBusiness.reliableShifts { missing.append("ещё \(DemoBusiness.reliableShifts - completed) подтверждённых смен") }
        if !clean { missing.append("60 дней без невыходов, поздних отмен и штрафов") }
        if !ratingOk { missing.append("рейтинг от 4,7") }
        let perks: [String] = switch code {
        case .reliable: ["Мгновенные выплаты бесплатно", "Ранний доступ к новым сменам", "Значок «Надёжный» для компаний"]
        case .regular: ["Мгновенная выплата за 1%", "Можно вступать в команды компаний"]
        case .new: ["Мгновенная выплата за 1%"]
        }
        return WorkerLevel(code: code, title: BusinessText.level(code)?.title ?? "Новичок", completed: completed,
                           rating: profile?.rating, ratingCount: ratingCount, clean: clean, instantFree: reliable,
                           earlyAccess: reliable, perks: perks,
                           hint: reliable ? "" : "До «Надёжного»: " + missing.joined(separator: ", "))
    }

    /// Выплата с полями мгновенной выплаты: обычная уходит через `payout_delay_h`, «Получить сейчас» — сразу.
    func payoutView(_ p: Payout) -> Payout {
        let delay = meta.pricingInfo.payoutDelayH
        let waiting = p.status == .pending && !p.isInstant && delay > 0
        var view = p
        view.net = p.amount - (p.instantFee ?? 0)
        view.availableAt = p.availableAt ?? (waiting ? p.createdAt.addingTimeInterval(TimeInterval(delay * 3600)) : nil)
        view.canInstant = waiting
        return view
    }
}

// MARK: - Протокол

extension DemoAPI {
    var pricing: PricingInfo { meta.pricingInfo }

    private var vat: Double { pricing.vatPct }

    private func tariffOf(_ code: String?) -> Tariff {
        pricing.tariffs.first { $0.code == code } ?? Pricing.defaultTariffs[0]
    }

    private func name(_ id: Int64) -> String {
        if id == Self.userId { return me.profile?.displayName ?? "Компания" }
        return people[id]?.profile.displayName ?? "Компания"
    }

    @discardableResult
    private func requireEmployer() throws -> Profile {
        let profile = try requireProfile()
        guard profile.isEmployer else { throw Self.error(403, "forbidden", "Раздел для работодателей.") }
        return profile
    }

    @discardableResult
    private func requireWorker() throws -> Profile {
        let profile = try requireProfile()
        guard profile.isWorker else { throw Self.error(403, "forbidden", "Раздел для исполнителей.") }
        return profile
    }

    /// Списать с баланса компании (тариф, перевод в штат).
    private func charge(_ kind: TransactionKind, title: String, amount: Int, what: String) throws {
        guard amount > 0 else { return }
        let available = store.wallet.balanceAvailable
        guard available >= amount else {
            throw Self.error(409, "conflict", "\(what): нужно \(amount) ₽ с НДС, на балансе \(available) ₽. "
                             + "Пополните баланс по счёту в кошельке.")
        }
        store.wallet.balanceAvailable -= amount
        store.wallet.balanceLedger.append(WalletTransaction(
            id: "\(kind.rawValue)-\(store.makeId())", kind: kind, title: title, amount: -amount, status: .done,
            statusTitle: "Списано", at: clock(), methodTitle: DemoWallet.balanceTitle))
    }

    private func refund(_ kind: TransactionKind, title: String, amount: Int) {
        guard amount > 0 else { return }
        store.wallet.balanceAvailable += amount
        store.wallet.balanceLedger.append(WalletTransaction(
            id: "\(kind.rawValue)-\(store.makeId())", kind: kind, title: title, amount: amount, status: .done,
            statusTitle: "Возвращено", at: clock(), methodTitle: DemoWallet.balanceTitle))
    }

    // MARK: Тариф

    /// Оплаченный период закончился: переход на запланированный тариф или продление с баланса.
    private func renew() {
        guard let end = store.business.until, end <= clock() else { return }
        if let planned = store.business.next {
            store.business.tariff = planned
            store.business.points = 1
            store.business.until = nil
            store.business.next = nil
            return
        }
        let current = tariffOf(store.business.tariff)
        let price = Pricing.withVat(current.price(points: store.business.points), vat)
        let title = "Тариф «\(current.title)», продление на \(pricing.periodDays) дней"
        let renewed = end.addingTimeInterval(TimeInterval(pricing.periodDays * 86_400))
        if (try? charge(.subscription, title: title, amount: price, what: "Продление")) != nil {
            store.business.until = renewed
        } else if let card = store.business.autopayCard.flatMap({ store.wallet.paymentCard($0) }) {
            // На балансе не хватило — автопродление с карты компании.
            let id = store.makeId()
            store.wallet.chargeCard(.subscription, title: title + " (автопродление)", amount: price, card: card, id: id, at: clock())
            store.business.until = renewed
        } else {
            store.business.tariff = "start"
            store.business.points = 1
            store.business.until = nil
        }
    }

    func subscription() -> Subscription {
        renew()
        let b = store.business
        let t = tariffOf(b.tariff)
        let price = t.price(points: b.points)
        return Subscription(tariff: t.code, title: t.title, points: b.points, until: b.until, next: b.next,
                            nextTitle: b.next.map { tariffOf($0).title }, price: price, priceWithVat: Pricing.withVat(price, vat),
                            newPct: t.newPct, teamPct: t.teamPct, guaranteePct: t.guaranteePct,
                            guaranteeIncluded: t.guaranteeIncluded, hireFee: t.hireFee)
    }

    /// Ставки демо-компании: тариф или одна комиссия, если тарифы не включены.
    func pricingRates() -> Pricing.Rates {
        pricing.enabled ? Pricing.rates(pricing, subscription: subscription()) : Pricing.flat(feePct: escrowRules.feePct)
    }

    private func tariffsState(charged: Int? = nil) -> TariffsState {
        TariffsState(enabled: pricing.enabled, vatPct: vat, newPairShifts: pricing.newPairShifts,
                     freeHireHours: pricing.freeHireHours, periodDays: pricing.periodDays,
                     tariffs: pricing.tariffs.map { t in
                         var copy = t
                         copy.monthlyWithVat = Pricing.withVat(t.monthly, vat)
                         return copy
                     },
                     extras: pricing.extras, current: subscription(), balance: store.wallet.balanceAvailable, charged: charged,
                     autopay: autopay())
    }

    private func autopay() -> Autopay {
        let card = store.business.autopayCard.flatMap { store.wallet.paymentCard($0) }
        return Autopay(available: pricing.enabled && walletMeta.cards, enabled: card != nil,
                       card: card.map { AutopayCard(id: $0.id, title: $0.title) })
    }

    private func validTariff(_ code: String, points: Int) throws -> Tariff {
        guard pricing.enabled else {
            throw Self.error(422, "rule_violation", "Тарифы не подключены: сервис работает с единой комиссией.")
        }
        guard let t = pricing.tariffs.first(where: { $0.code == code }) else {
            throw Self.error(422, "rule_violation", "Неизвестный тариф.")
        }
        guard (1...t.maxPoints).contains(points) else {
            throw Self.error(422, "rule_violation", "На тарифе «\(t.title)» — от 1 до \(t.maxPoints) точек.")
        }
        return t
    }

    private func switchPrice(_ new: Tariff, points: Int) -> Int {
        guard new.monthly > 0 else { return 0 }
        let current = tariffOf(store.business.tariff)
        let remaining = store.business.until.map { max($0.timeIntervalSince(clock()) / 86_400, 0) } ?? 0
        let net = current.monthly > 0
            ? Pricing.switchCharge(current: current, currentPoints: store.business.points, remainingDays: remaining,
                                   new: new, newPoints: points, periodDays: pricing.periodDays)
            : new.price(points: points)
        return Pricing.withVat(net, vat)
    }

    public func tariffs() async throws -> TariffsState {
        try await pause()
        try requireEmployer()
        return tariffsState()
    }

    public func previewTariff(code: String, points: Int) async throws -> TariffPreview {
        try await pause()
        try requireEmployer()
        renew()
        let t = try validTariff(code, points: points)
        return TariffPreview(tariff: code, points: points, charge: switchPrice(t, points: points),
                             balance: store.wallet.balanceAvailable)
    }

    /// Включить автопродление (основная карта, если не выбрана другая) или выключить.
    public func setAutopay(enabled: Bool, methodId: Int?) async throws -> TariffsState {
        try await pause()
        try requireEmployer()
        guard enabled else {
            store.business.autopayCard = nil
            return tariffsState()
        }
        guard pricing.enabled, walletMeta.cards else {
            throw Self.error(409, "conflict", "Автопродление с карты пока не подключено.")
        }
        let card: PaymentMethod
        if let methodId {
            guard let found = store.wallet.paymentCard(methodId) else { throw Self.error(404, "not_found", "Карта не найдена.") }
            card = found
        } else {
            guard let found = store.wallet.paymentCard() else {
                throw Self.error(409, "conflict", "Сначала привяжите карту компании в кошельке.")
            }
            card = found
        }
        store.business.autopayCard = card.id
        return tariffsState()
    }

    public func changeTariff(code: String, points: Int) async throws -> TariffsState {
        try await pause()
        try requireEmployer()
        renew()
        let new = try validTariff(code, points: points)
        let current = tariffOf(store.business.tariff)
        if new.code == current.code && points == store.business.points {
            guard store.business.next != nil else {
                throw Self.error(409, "conflict", "Тариф «\(new.title)» уже подключён.")
            }
            store.business.next = nil
            return tariffsState(charged: 0)
        }
        if new.monthly == 0 {
            let active = store.business.until.map { $0 > clock() } ?? false
            if current.monthly > 0 && active {
                store.business.next = new.code
            } else {
                store.business.tariff = new.code
                store.business.points = 1
                store.business.until = nil
                store.business.next = nil
            }
            return tariffsState(charged: 0)
        }
        let price = switchPrice(new, points: points)
        try charge(.subscription, title: "Тариф «\(new.title)»" + (new.perPoint ? ", точек: \(points)" : "")
                   + ", \(pricing.periodDays) дней", amount: price, what: "Для тарифа «\(new.title)»")
        store.business.tariff = new.code
        store.business.points = points
        store.business.until = clock().addingTimeInterval(TimeInterval(pricing.periodDays * 86_400))
        store.business.next = nil
        return tariffsState(charged: price)
    }

    public func quoteShift(_ draft: ShiftDraft) async throws -> ShiftQuote {
        try await pause()
        try requireEmployer()
        let rates = pricingRates()
        let included = pricing.enabled && rates.guaranteeIncluded
        let breakdown = Pricing.quote(pay: draft.pay, slots: draft.slots, guarantee: draft.guarantee || included,
                                      urgent: draft.urgent, insurance: draft.insurance, teamOnly: draft.teamOnly, rates: rates)
        return ShiftQuote(breakdown: breakdown, tariff: pricing.enabled ? subscription().tariff : "flat",
                          guaranteeIncluded: included)
    }

    // MARK: Своя команда (компания)

    private func hirePrice(hours: Double) -> Int {
        guard pricing.enabled else { return 0 }
        return Pricing.withVat(Pricing.hireFee(tariffOf(store.business.tariff), hours: hours,
                                               freeHours: pricing.freeHireHours), vat)
    }

    private func pendingOffer(_ employerId: Int64, _ workerId: Int64) -> HireOffer? {
        store.business.offers.values
            .first { $0.employerId == employerId && $0.workerId == workerId && $0.offer.status == .pending }?.offer
    }

    private func teamView() -> Team {
        renew()
        let me = Self.userId
        let code = store.business.codes[me] ?? "YUGSKLD8"
        store.business.codes[me] = code
        let t = tariffOf(store.business.tariff)
        let members: [TeamMember] = store.business.members.filter { $0.employerId == me }.compactMap { m in
            guard let profile = people[m.workerId]?.profile else { return nil }
            let stats = store.pairStats(me, m.workerId)
            let teamRate = store.isTeam(me, m.workerId)
            return TeamMember(
                worker: TeamWorker(id: m.workerId, name: profile.fullName, phone: profile.phone, rating: profile.rating,
                                   ratingCount: profile.ratingCount, level: store.workerLevel(m.workerId, now: clock()).code),
                source: m.source, status: m.status, since: m.since, completed: stats.completed, hours: stats.hours,
                teamRate: teamRate, newPairLeft: teamRate ? 0 : max(pricing.newPairShifts - stats.completed, 0),
                hireFee: hirePrice(hours: stats.hours),
                freeHireHoursLeft: max(((Double(pricing.freeHireHours) - stats.hours) * 10).rounded() / 10, 0),
                offer: pendingOffer(me, m.workerId))
        }
        return Team(code: code, inviteUrl: "https://t.me/\(meta.botUsername)?start=team_\(code)",
                    teamPct: pricing.enabled ? t.teamPct : nil, newPct: pricing.enabled ? t.newPct : nil, members: members)
    }

    public func team() async throws -> Team {
        try await pause()
        try requireEmployer()
        return teamView()
    }

    public func regenerateTeamCode() async throws -> Team {
        try await pause()
        try requireEmployer()
        let alphabet: [Character] = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let seed: Int = store.makeId()
        var code = ""
        for index in 0..<8 {
            let position: Int = (seed * 31 + index * 7 + index * index) % alphabet.count
            code.append(alphabet[position])
        }
        store.business.codes[Self.userId] = code
        return teamView()
    }

    public func removeTeamMember(workerId: Int64) async throws -> Team {
        try await pause()
        try requireEmployer()
        guard let index = store.business.members.firstIndex(where: {
            $0.employerId == Self.userId && $0.workerId == workerId && $0.status == .active
        }) else { throw Self.error(404, "not_found", "Исполнителя нет в вашей команде.") }
        store.business.members.remove(at: index)
        return teamView()
    }

    public func offerHire(workerId: Int64, message: String) async throws -> HireOffer {
        try await pause()
        try requireEmployer()
        guard let m = store.business.member(Self.userId, workerId) else {
            throw Self.error(404, "not_found", "Перевести в штат можно исполнителя, который работал у вас или состоит в команде.")
        }
        guard m.status != .hired else { throw Self.error(409, "conflict", "Исполнитель уже перешёл в ваш штат.") }
        guard pendingOffer(Self.userId, workerId) == nil else {
            throw Self.error(409, "conflict", "Предложение уже отправлено — ждём ответа исполнителя.")
        }
        let stats = store.pairStats(Self.userId, workerId)
        let fee = hirePrice(hours: stats.hours)
        let worker = people[workerId]?.profile.fullName ?? "Исполнитель"
        try charge(.hire, title: "Перевод в штат: \(worker)", amount: fee, what: "Перевод в штат")
        let id = store.makeId()
        let text = String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        let offer = HireOffer(id: id, fee: fee, hours: stats.hours, message: text, createdAt: clock(),
                              employer: PartyRef(id: Self.userId, name: name(Self.userId)),
                              worker: PartyRef(id: workerId, name: worker))
        store.business.offers[id] = DemoOffer(offer: offer, employerId: Self.userId, workerId: workerId)
        return offer
    }

    public func cancelHireOffer(id: Int) async throws -> HireOffer {
        try await pause()
        try requireEmployer()
        guard let stored = store.business.offers[id], stored.employerId == Self.userId else {
            throw Self.error(404, "not_found", "Предложение не найдено.")
        }
        guard stored.offer.status == .pending else { throw Self.error(409, "conflict", "На предложение уже ответили.") }
        refund(.hire, title: "Возврат: перевод в штат отменён", amount: stored.offer.fee)
        var updated = stored.offer
        updated.status = .cancelled
        updated.decidedAt = clock()
        store.business.offers[id]?.offer = updated
        return updated
    }

    // MARK: Команды и уровень (исполнитель)

    private func workerTeams() -> [WorkerTeam] {
        store.business.members.filter { $0.workerId == Self.userId && $0.status == .active }.map { m in
            let stats = store.pairStats(m.employerId, Self.userId)
            let profile = people[m.employerId]?.profile
            return WorkerTeam(employer: TeamEmployer(id: m.employerId, name: profile?.displayName ?? "Компания",
                                                     rating: profile?.rating, ratingCount: profile?.ratingCount ?? 0),
                              source: m.source, since: m.since, completed: stats.completed, hours: stats.hours)
        }
    }

    public func myTeams() async throws -> [WorkerTeam] {
        try await pause()
        try requireWorker()
        return workerTeams()
    }

    public func joinTeam(code: String) async throws -> TeamJoin {
        try await pause()
        try requireWorker()
        var normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            .replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        if normalized.hasPrefix("TEAM_") { normalized.removeFirst(5) }
        guard let employerId = store.business.codes.first(where: { $0.value == normalized && $0.key != Self.userId })?.key else {
            throw Self.error(404, "not_found", "Код команды не найден. Проверьте его у компании.")
        }
        if let existing = store.business.member(employerId, Self.userId) {
            guard existing.status != .hired else { throw Self.error(409, "conflict", DemoBusiness.hiredText) }
            return TeamJoin(employer: PartyRef(id: employerId, name: name(employerId)), source: existing.source,
                            teams: workerTeams())
        }
        let met = bookings.values.contains { $0.workerId == Self.userId && shifts[$0.record.shiftId]?.ownerId == employerId }
        let source: TeamSource = met ? .platform : .invite
        store.business.members.append(DemoMember(employerId: employerId, workerId: Self.userId, source: source, since: clock()))
        return TeamJoin(employer: PartyRef(id: employerId, name: name(employerId)), source: source, teams: workerTeams())
    }

    public func leaveTeam(employerId: Int64) async throws -> [WorkerTeam] {
        try await pause()
        try requireWorker()
        guard let index = store.business.members.firstIndex(where: {
            $0.employerId == employerId && $0.workerId == Self.userId && $0.status == .active
        }) else { throw Self.error(404, "not_found", "Вы не состоите в этой команде.") }
        store.business.members.remove(at: index)
        return workerTeams()
    }

    public func hireOffers() async throws -> [HireOffer] {
        try await pause()
        try requireWorker()
        return store.business.offers.values.filter { $0.workerId == Self.userId }
            .sorted { $0.offer.createdAt > $1.offer.createdAt }
            .map { stored in
                var offer = stored.offer
                offer.employer = PartyRef(id: stored.employerId, name: name(stored.employerId))
                return offer
            }
    }

    public func decideHireOffer(id: Int, accept: Bool) async throws -> HireOffer {
        try await pause()
        try requireWorker()
        guard let stored = store.business.offers[id], stored.workerId == Self.userId else {
            throw Self.error(404, "not_found", "Предложение не найдено.")
        }
        guard stored.offer.status == .pending else { throw Self.error(409, "conflict", "Предложение уже не действует.") }
        var updated = stored.offer
        updated.status = accept ? .accepted : .declined
        updated.decidedAt = clock()
        store.business.offers[id]?.offer = updated
        if accept {
            if let index = store.business.members.firstIndex(where: {
                $0.employerId == stored.employerId && $0.workerId == Self.userId
            }) {
                store.business.members[index].status = .hired
            } else {
                store.business.members.append(DemoMember(employerId: stored.employerId, workerId: Self.userId, source: .auto,
                                                         since: clock(), status: .hired))
            }
        }
        updated.employer = PartyRef(id: stored.employerId, name: name(stored.employerId))
        return updated
    }

    public func myLevel() async throws -> WorkerLevel {
        try await pause()
        try requireWorker()
        return store.workerLevel(Self.userId, now: clock())
    }

    public func instantPayout(id: Int) async throws -> Payout {
        try await pause()
        try requireWorker()
        guard let entry = payouts[id], entry.workerId == Self.userId else {
            throw Self.error(404, "not_found", "Выплата не найдена.")
        }
        guard pricing.payoutDelayH > 0 else { throw Self.error(422, "rule_violation", "Мгновенные выплаты не подключены.") }
        guard entry.payout.status == .pending else { throw Self.error(409, "conflict", "Эта выплата уже отправлена.") }
        if !entry.payout.isInstant {
            let fee = Pricing.instantFee(entry.payout.amount, free: store.workerLevel(Self.userId, now: clock()).instantFree,
                                         pct: pricing.extras.instantPayoutPct)
            var payout = entry.payout
            payout.instant = true
            payout.instantFee = fee
            payout.net = payout.amount - fee
            payout.availableAt = clock()
            payout.canInstant = false
            payouts[id]?.payout = payout
        }
        executePayout(id)
        return store.payoutView(payouts[id]?.payout ?? entry.payout)
    }
}
