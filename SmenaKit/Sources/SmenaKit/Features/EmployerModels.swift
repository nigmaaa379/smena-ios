import Foundation
import Observation

/// Смены работодателя: предстоящие и прошедшие.
@Observable @MainActor
public final class EmployerShiftsModel {
    public private(set) var upcoming: [Shift] = []
    public private(set) var past: [Shift] = []
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    public private(set) var errorMessage: String?

    private let api: any SmenaAPI
    private let now: @Sendable () -> Date

    public init(api: any SmenaAPI, now: @escaping @Sendable () -> Date = Date.init) {
        self.api = api
        self.now = now
    }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            hasLoaded = true
        }
        guard let all = await attempt({ try await api.myShifts(includePast: true) },
                                      onError: { errorMessage = $0.userMessage }) else { return }
        let moment = now()
        upcoming = all.filter { $0.endsAt > moment }.sorted { $0.startsAt < $1.startsAt }
        past = all.filter { $0.endsAt <= moment }.sorted { $0.startsAt > $1.startsAt }
    }

    public func insert(_ shift: Shift) {
        upcoming.removeAll { $0.id == shift.id }
        upcoming.append(shift)
        upcoming.sort { $0.startsAt < $1.startsAt }
    }

    public func replace(_ shift: Shift) {
        if let index = upcoming.firstIndex(where: { $0.id == shift.id }) { upcoming[index] = shift }
        if let index = past.firstIndex(where: { $0.id == shift.id }) { past[index] = shift }
    }
}

/// Форма новой смены. Ошибки показываются после первой попытки публикации и обновляются на лету.
@Observable @MainActor
public final class ShiftFormModel {
    public var title = ""
    public var category: String
    public var city: String {
        didSet { if city != oldValue { useCityCenter() } }
    }
    public var address = ""
    public var lat: Double
    public var lon: Double
    public var startsAt: Date
    public var endsAt: Date
    public var pay = 2500
    public var slots = 1
    public var description = ""
    /// Гарантия выхода: замена или возврат денег, если исполнитель не пришёл.
    public var guarantee = false
    /// «Срочно»: смена поднята в ленте и разослана сразу.
    public var urgent = false
    /// Страховка от несчастного случая для каждого исполнителя.
    public var insurance = false
    /// Только своей команде — по ставке команды.
    public var teamOnly = false

    public private(set) var showIssues = false
    public private(set) var isSubmitting = false
    public private(set) var errorMessage: String?

    public let meta: Meta
    /// Тариф компании из профиля: ставки комиссии и опций.
    public let tariff: Subscription?
    private let api: any SmenaAPI
    private let now: @Sendable () -> Date

    public init(api: any SmenaAPI, meta: Meta, city: String, tariff: Subscription? = nil,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.api = api
        self.meta = meta
        self.tariff = tariff
        self.now = now
        let place = meta.city(named: city) ?? meta.cities.first
        self.city = place?.name ?? city
        lat = place?.lat ?? 0
        lon = place?.lon ?? 0
        category = meta.categories.first?.code ?? ""
        // По умолчанию — завтра с 9:00 до 17:00 по Москве.
        let calendar = MoscowTime.calendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now())) ?? now()
        startsAt = calendar.date(byAdding: .hour, value: 9, to: tomorrow) ?? tomorrow
        endsAt = calendar.date(byAdding: .hour, value: 17, to: tomorrow) ?? tomorrow
    }

    /// Тарифы и опции включены на сервере (иначе — одна комиссия `escrow.fee_pct`).
    public var tariffsEnabled: Bool { meta.pricingInfo.enabled }

    public var rates: Pricing.Rates {
        tariffsEnabled ? Pricing.rates(meta.pricingInfo, subscription: tariff) : Pricing.flat(feePct: meta.escrowRules.feePct)
    }

    /// На тарифе «Сеть» гарантия входит в тариф.
    public var guaranteeIncluded: Bool { tariffsEnabled && rates.guaranteeIncluded }

    /// Цена смены: выплаты, комиссия по ставке новой пары (или команды), опции, НДС.
    public var breakdown: PriceBreakdown {
        Pricing.quote(pay: pay, slots: slots, guarantee: guarantee || guaranteeIncluded, urgent: urgent,
                      insurance: insurance, teamOnly: teamOnly, rates: rates)
    }

    public var draft: ShiftDraft {
        ShiftDraft(title: title, category: category, city: city, address: address, lat: lat, lon: lon,
                   startsAt: startsAt, endsAt: endsAt, pay: pay, slots: slots, description: description,
                   guarantee: tariffsEnabled && (guarantee || guaranteeIncluded), urgent: tariffsEnabled && urgent,
                   insurance: tariffsEnabled && insurance, audience: teamOnly ? "team" : "all")
    }

    public var issues: [String: String] {
        showIssues ? draft.issues(meta: meta, now: now()) : [:]
    }

    public var hours: Double { max(0, endsAt.timeIntervalSince(startsAt) / 3600) }
    public var hourlyPay: Int { hours > 0 ? Int((Double(pay) / hours).rounded()) : 0 }
    public var cityCenter: City? { meta.city(named: city) }

    /// Смену нужно оплатить заранее — исполнители увидят её после оплаты.
    public var needsPrepayment: Bool { meta.escrowRules.enabled && meta.escrowRules.required }

    /// Сколько внести за смену: оплата × места + комиссия сервиса (с тарифами — опции и НДС).
    public var prepaymentTotal: Int {
        if tariffsEnabled { return breakdown.total }
        let amount = pay * slots
        return amount + Int((Double(amount * meta.escrowRules.feePct) / 100).rounded())
    }

    public func useCityCenter() {
        guard let center = meta.city(named: city) else { return }
        lat = center.lat
        lon = center.lon
    }

    /// Сдвигает окончание вместе с началом, сохраняя длительность.
    public func moveStart(to date: Date) {
        let duration = endsAt.timeIntervalSince(startsAt)
        startsAt = date
        endsAt = date.addingTimeInterval(duration > 0 ? duration : 8 * 3600)
    }

    public func submit() async -> Shift? {
        guard !isSubmitting else { return nil }
        showIssues = true
        errorMessage = nil
        let current = draft.trimmed()
        guard current.issues(meta: meta, now: now()).isEmpty else {
            errorMessage = "Исправьте отмеченные поля."
            return nil
        }
        isSubmitting = true
        defer { isSubmitting = false }
        return await attempt({ try await api.createShift(current) }, onError: { errorMessage = $0.userMessage })
    }
}

/// Состав смены для работодателя: подтверждение, невыход, оценка, отмена смены.
@Observable @MainActor
public final class RosterModel {
    public private(set) var shift: Shift
    public private(set) var entries: [RosterEntry] = []
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    public private(set) var errorMessage: String?
    public private(set) var busyId: Int?
    public private(set) var isCancelling = false
    /// Идёт создание платежа или проверка статуса оплаты.
    public private(set) var isFunding = false
    /// Страница оплаты у платёжного партнёра — экран открывает её и сбрасывает.
    public var paymentURL: URL?
    public var notice: Notice?
    /// Кошелёк компании: сохранённые карты и баланс для оплаты смены. `nil` — только страница оплаты.
    public private(set) var wallet: Wallet?
    /// Выбранный способ оплаты (`FundingOption.id`); `nil` — предложенный по умолчанию.
    public var selectedOptionId: String?

    private let api: any SmenaAPI
    private let rules: Rules
    private let escrow: EscrowRules
    private let walletMeta: WalletMeta
    private let now: @Sendable () -> Date

    public init(api: any SmenaAPI, shift: Shift, rules: Rules, escrow: EscrowRules = EscrowRules(),
                walletMeta: WalletMeta = WalletMeta(), now: @escaping @Sendable () -> Date = Date.init) {
        self.api = api
        self.shift = shift
        self.rules = rules
        self.escrow = escrow
        self.walletMeta = walletMeta
        self.now = now
    }

    public var fundingOptions: [FundingOption] {
        guard let funding else { return [] }
        return FundingOption.options(funding, wallet: wallet)
    }

    public var selectedOption: FundingOption? {
        let options = fundingOptions
        return options.first { $0.id == selectedOptionId && $0.enabled } ?? FundingOption.preferred(options, wallet: wallet)
    }

    /// Тихо подгружает кошелёк, если смену ещё не оплатили и на сервере включены карты или пополнение.
    public func loadWallet() async {
        guard walletMeta.cards || walletMeta.topups, funding?.status == .unfunded else { return }
        wallet = try? await api.wallet()
    }

    /// Через сколько часов после конца смены оплата уходит исполнителю без подтверждения.
    public var autoReleaseH: Int { escrow.autoReleaseH }

    public var funding: Funding? { shift.funding }

    /// Оплату можно внести, пока смена открыта и не началась.
    public var canPay: Bool {
        guard let funding, [.unfunded, .pending].contains(funding.status) else { return false }
        return shift.canBeCancelledByOwner(now: now())
    }

    public func actions(for entry: RosterEntry) -> RosterActions {
        RosterActions(entry: entry, shift: shift, rules: rules, now: now())
    }

    public var canCancelShift: Bool { shift.canBeCancelledByOwner(now: now()) }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            hasLoaded = true
        }
        let loaded = await attempt({
            async let detail = api.shift(id: shift.id)
            async let roster = api.roster(shiftId: shift.id)
            return try await (detail, roster)
        }, onError: { errorMessage = $0.userMessage })
        guard let (detail, roster) = loaded else { return }
        shift = detail.shift
        entries = roster
        if wallet == nil { await loadWallet() }
    }

    public func confirm(_ entry: RosterEntry) async {
        guard let record = await perform(entry, { try await self.api.confirm(bookingId: entry.id) }) else { return }
        update(entry.id) { $0.apply(record) }
        if let escrow = record.escrow {
            if escrow.status == .paid {
                notice = Notice("Смена подтверждена — \(Format.money(escrow.amount)) отправлены исполнителю по СБП.")
            } else if let error = escrow.payoutError {
                notice = Notice("Смена подтверждена. Выплата задерживается: \(error).", style: .info)
            } else {
                notice = Notice("Смена подтверждена — выплата исполнителю в пути.")
            }
        } else {
            notice = Notice("Смена подтверждена — исполнителю начислена оплата.")
        }
    }

    /// Спор по записи: оплата замораживается до решения поддержки.
    @discardableResult
    public func openDispute(_ entry: RosterEntry, reason: String, comment: String) async -> Bool {
        guard let opened = await perform(entry, {
            try await self.api.openDispute(bookingId: entry.id, reason: reason, comment: comment)
        }) else { return false }
        update(entry.id) {
            $0.status = opened.bookingStatus
            $0.dispute = opened.dispute
            $0.escrow = opened.escrow ?? $0.escrow
            $0.canDispute = opened.canDispute
        }
        notice = Notice("Спор открыт. Оплата заморожена — поддержка свяжется с вами и исполнителем.", style: .info)
        return true
    }

    /// Создаёт оплату смены выбранным способом. Ссылку на страницу оплаты экран откроет в браузере.
    public func startFunding() async {
        await startFunding(with: selectedOption)
    }

    public func startFunding(with option: FundingOption?) async {
        guard !isFunding else { return }
        isFunding = true
        defer { isFunding = false }
        let source = option?.source ?? .checkout
        guard let state = await attempt({ try await api.startFunding(shiftId: shift.id, source: source, methodId: option?.methodId) },
                                        onError: { notice = .error($0) }) else { return }
        apply(state)
        switch state.funding.status {
        case .pending:
            openPayment(state.funding.confirmationUrl)
        case .funded:
            switch source {
            case .balance: notice = Notice("Оплачено с баланса компании — смену видят исполнители.")
            case .card:
                let card = option?.title ?? ""
                notice = Notice(card.isEmpty ? "Оплачено картой — смену видят исполнители." : "Оплачено картой \(card) — смену видят исполнители.")
            case .checkout: notice = Notice("Смена оплачена — теперь её видят исполнители.")
            }
            wallet = nil
        case .unfunded, .settled: break
        }
    }

    /// Вернуться на страницу оплаты, начатой раньше (её ссылка уже есть в статусе).
    public func continuePayment() async {
        if funding?.status == .pending, let url = funding?.confirmationUrl {
            openPayment(url)
        } else {
            await startFunding(with: fundingOptions.first)
        }
    }

    private func openPayment(_ link: String?) {
        // Открываем только страницу платёжного партнёра: ссылка с сервера не должна вести куда угодно.
        let url = link.flatMap { URL(string: $0) }
        if SafeLinks.isPaymentURL(url, allowAnyHTTPSHost: SafeLinks.allowsTestPaymentHosts) {
            paymentURL = url
        } else {
            notice = Notice("Сервер вернул некорректную ссылку на оплату. Обратитесь в поддержку.", style: .error)
        }
    }

    /// Проверяет оплату после возврата со страницы оплаты: платёжный партнёр подтверждает платёж с задержкой,
    /// поэтому статус опрашивается, пока он «ожидает оплаты» (до `attempts` раз).
    public func refreshFunding(attempts: Int = 10, interval: Duration = .seconds(3)) async {
        guard !isFunding, funding?.status == .pending else { return }
        isFunding = true
        defer { isFunding = false }
        for index in 0..<attempts {
            guard let state = await attempt({ try await api.funding(shiftId: shift.id) },
                                            onError: { notice = .error($0) }) else { return }
            apply(state)
            switch state.funding.status {
            case .pending:
                if index < attempts - 1 { try? await Task.sleep(for: interval) }
            case .funded:
                notice = Notice("Оплата прошла — смена опубликована для исполнителей.")
                return
            case .unfunded:
                notice = Notice("Оплата не прошла или отменена. Попробуйте ещё раз.", style: .error)
                return
            case .settled:
                return
            }
        }
        notice = Notice("Платёж ещё обрабатывается — статус обновится автоматически, когда партнёр его подтвердит.",
                        style: .info)
    }

    private func apply(_ state: FundingState) {
        var updated = state.shift
        updated.funding = state.funding
        shift = updated
    }

    public func markNoShow(_ entry: RosterEntry) async {
        guard let record = await perform(entry, { try await self.api.markNoShow(bookingId: entry.id) }) else { return }
        update(entry.id) { $0.apply(record) }
        notice = Notice("Невыход отмечен.", style: .info)
    }

    public func rate(_ entry: RosterEntry, score: Int) async {
        guard await perform(entry, { try await self.api.rate(bookingId: entry.id, score: score) }) != nil else { return }
        update(entry.id) { $0.rated = true }
        notice = Notice("Оценка сохранена.")
    }

    /// Отменяет смену; записанным исполнителям придёт уведомление в Telegram.
    public func cancelShift() async -> ShiftCancellation? {
        guard !isCancelling else { return nil }
        isCancelling = true
        defer { isCancelling = false }
        guard let result = await attempt({ try await api.cancelShift(id: shift.id) }, onError: { notice = .error($0) }) else {
            return nil
        }
        shift = result.shift
        entries = entries.map { entry in
            var copy = entry
            if copy.status.isActive { copy.status = .shiftCancelled }
            return copy
        }
        notice = Notice(result.notified > 0
                        ? "Смена отменена. Уведомили \(Format.count(result.notified, "исполнителя", "исполнителей", "исполнителей"))."
                        : "Смена отменена.", style: .info)
        return result
    }

    private func perform<T: Sendable>(_ entry: RosterEntry, _ operation: () async throws -> T) async -> T? {
        guard busyId == nil else { return nil }
        busyId = entry.id
        defer { busyId = nil }
        return await attempt(operation, onError: { notice = .error($0) })
    }

    private func update(_ id: Int, _ change: (inout RosterEntry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
    }
}

extension RosterEntry {
    /// Обновляет запись после действия работодателя: статус, деньги и спор.
    mutating func apply(_ record: BookingRecord) {
        status = record.status
        escrow = record.escrow
        dispute = record.dispute
        canDispute = record.canDispute
    }
}
