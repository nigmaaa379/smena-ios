import Foundation

/// Кошелёк демо-пользователя: карты, номера СБП, счета на пополнение, баланс компании.
struct DemoWallet {
    var methods: [Int: PaymentMethod] = [:]
    var topups: [Int: Topup] = [:]
    var balanceAvailable = 0
    /// Списания и зачисления баланса.
    var balanceLedger: [WalletTransaction] = []

    static let balanceTitle = "Баланс компании"

    /// Номинальный счёт сервиса для пополнения по счёту (демо-реквизиты).
    static let recipient = InvoiceRecipient(
        name: "ООО «НаСмену»", inn: "9102012345", kpp: "910201001", account: "40702810900000012345",
        bik: "044525974", bank: "АО «ТБанк»", corr: "30101810145250000974")

    func methods(_ purpose: MethodPurpose) -> [PaymentMethod] {
        methods.values.filter { $0.purpose == purpose }.sorted { $0.id < $1.id }
    }

    func hasActive(_ purpose: MethodPurpose) -> Bool { methods.values.contains { $0.purpose == purpose && $0.isActive } }

    func defaultTitle(_ purpose: MethodPurpose) -> String? {
        methods.values.first { $0.purpose == purpose && $0.isDefault }?.title
    }

    var awaiting: Int { topups.values.filter { $0.status == .awaiting }.reduce(0) { $0 + $1.amount } }

    /// Действующая карта компании для оплаты: конкретная или основная (если основной нет — первая).
    func paymentCard(_ id: Int? = nil) -> PaymentMethod? {
        let cards = methods(.payment).filter { $0.type == .card && $0.isActive }
        if let id { return cards.first { $0.id == id } }
        return cards.first(where: \.isDefault) ?? cards.first
    }

    /// Списание с сохранённой карты (автопродление тарифа): баланс не меняется, в истории — строка с картой.
    mutating func chargeCard(_ kind: TransactionKind, title: String, amount: Int, card: PaymentMethod, id: Int, at: Date) {
        guard amount > 0 else { return }
        balanceLedger.append(WalletTransaction(id: "autopay-\(id)", kind: kind, title: title, amount: -amount, status: .done,
                                               statusTitle: "Списано с карты", at: at, methodTitle: card.title))
    }

    mutating func credit(_ paid: Topup, at: Date) {
        balanceAvailable += paid.amount
        balanceLedger.append(WalletTransaction(id: "topup-\(paid.id)", kind: .topup, title: "Пополнение по счёту \(paid.number)",
                                               amount: paid.amount, status: .done, statusTitle: "Готово", at: at))
    }
}

extension DemoStore {
    /// Стартовый кошелёк компании в демо: основная карта и оплаченный счёт на 30 000 ₽.
    mutating func seedEmployerWallet(now: Date) {
        let card = PaymentMethod(id: makeId(), purpose: .payment, type: .card, title: "Мир •• 4242", cardLast4: "4242",
                                 cardType: "Мир", isDefault: true, createdAt: now.addingTimeInterval(-20 * 86_400))
        wallet.methods[card.id] = card
        var paid = makeTopup(30_000, at: now.addingTimeInterval(-10 * 86_400))
        paid.status = .paid
        paid.paidAt = paid.createdAt.addingTimeInterval(86_400)
        wallet.topups[paid.id] = paid
        wallet.credit(paid, at: paid.paidAt ?? now)
    }

    mutating func makeTopup(_ amount: Int, at: Date) -> Topup {
        let id = makeId()
        let number = "НС-" + String(format: "%06d", id)
        let payer = me.profile?.company.map { InvoicePayer(name: $0.fullName, inn: $0.inn, kpp: $0.kpp.isEmpty ? nil : $0.kpp) }
        return Topup(id: id, number: number, amount: amount, status: .awaiting, createdAt: at,
                     invoice: Invoice(recipient: DemoWallet.recipient, purpose: "Пополнение баланса по счёту \(number). Без НДС",
                                      payer: payer),
                     documentId: DemoDocuments.invoiceBase + id)
    }
}

extension DemoAPI {
    var walletMeta: WalletMeta { meta.walletMeta }

    // MARK: Протокол

    public func wallet() async throws -> Wallet {
        try await pause()
        let profile = try requireProfile()
        return profile.isWorker ? workerWallet() : employerWallet()
    }

    public func walletTransactions(offset: Int, limit: Int) async throws -> Page<WalletTransaction> {
        try await pause()
        let profile = try requireProfile()
        let all = profile.isWorker ? workerTransactions() : employerTransactions()
        let page = Array(all.dropFirst(offset).prefix(limit))
        return Page(items: page, hasMore: all.count > offset + limit, offset: offset)
    }

    public func sbpBanks() async throws -> [String] {
        try await pause()
        _ = try requireProfile()
        return DemoStore.sbpBanks
    }

    public func addSbpPayout(phone: String, bank: String) async throws -> PaymentMethod {
        try await pause()
        guard try requireProfile().isWorker else { throw Self.error(403, "forbidden", "Раздел для исполнителей.") }
        let draft = SbpDraft(phone: phone, bank: bank)
        try throwIfInvalid(draft.issues())
        if !DemoStore.sbpBanks.contains(bank) { try throwIfInvalid(["bank": "Выберите банк из списка участников СБП."]) }
        guard let normalized = draft.normalizedPhone else { throw Self.error(422, "validation_failed", "Проверьте номер.") }
        let digits = Array(normalized.dropFirst(2))
        let masked = "+7 \(String(digits.prefix(3))) ***-**-\(String(digits.suffix(2)))"
        if store.wallet.methods(.payout).contains(where: { $0.type == .sbp && $0.phoneMasked == masked && $0.bank == bank }) {
            throw Self.error(409, "conflict", "Этот номер с этим банком уже добавлен.")
        }
        let method = PaymentMethod(id: store.makeId(), purpose: .payout, type: .sbp, title: "СБП · \(bank) · \(masked)", bank: bank,
                                   phoneMasked: masked, isDefault: !store.wallet.hasActive(.payout), createdAt: clock())
        store.wallet.methods[method.id] = method
        retryPayouts()
        return method
    }

    public func startPayoutCard() async throws -> CardLink {
        try await pause()
        guard try requireProfile().isWorker else { throw Self.error(403, "forbidden", "Раздел для исполнителей.") }
        guard walletMeta.cards else { throw Self.error(409, "conflict", "Выплаты на карту пока не подключены.") }
        // В демо карта «сохраняется» сразу — без страницы ввода карты.
        let method = PaymentMethod(id: store.makeId(), purpose: .payout, type: .card, title: "Карта •• 1881", cardLast4: "1881",
                                   cardType: "Мир", isDefault: !store.wallet.hasActive(.payout), createdAt: clock())
        store.wallet.methods[method.id] = method
        retryPayouts()
        return CardLink(method: method)
    }

    public func startCardBinding() async throws -> PaymentMethod {
        try await pause()
        guard try requireProfile().isEmployer else {
            throw Self.error(403, "forbidden", "Карты для оплаты смен есть только у компаний.")
        }
        guard walletMeta.cards else { throw Self.error(409, "conflict", "Сохранение карт пока не подключено.") }
        let last4 = String(format: "%04d", 1000 + store.wallet.methods.count * 1111 % 9000)
        let method = PaymentMethod(id: store.makeId(), purpose: .payment, type: .card, title: "Visa •• \(last4)", cardLast4: last4,
                                   cardType: "Visa", isDefault: !store.wallet.hasActive(.payment), createdAt: clock())
        store.wallet.methods[method.id] = method
        return method
    }

    public func setDefaultMethod(id: Int) async throws -> PaymentMethod {
        try await pause()
        _ = try requireProfile()
        guard let method = store.wallet.methods[id] else { throw Self.error(404, "not_found", "Способ не найден.") }
        guard method.isActive else { throw Self.error(409, "conflict", "Карта ещё не подтверждена.") }
        for (key, var other) in store.wallet.methods where other.purpose == method.purpose {
            other.isDefault = key == id
            store.wallet.methods[key] = other
        }
        return store.wallet.methods[id] ?? method
    }

    public func removeMethod(id: Int) async throws {
        try await pause()
        _ = try requireProfile()
        guard let method = store.wallet.methods.removeValue(forKey: id) else {
            throw Self.error(404, "not_found", "Способ не найден.")
        }
        if method.isDefault, var next = store.wallet.methods(method.purpose).first(where: \.isActive) {
            next.isDefault = true
            store.wallet.methods[next.id] = next
        }
        // Без карты автопродление выключается — как на сервере.
        if store.business.autopayCard == id { store.business.autopayCard = nil }
    }

    public func createTopup(amount: Int) async throws -> Topup {
        try await pause()
        guard try requireProfile().isEmployer else { throw Self.error(403, "forbidden", "Пополнение доступно только компаниям.") }
        guard walletMeta.topups else { throw Self.error(409, "conflict", "Пополнение по счёту пока не подключено.") }
        try requireOffer()
        if let issue = WalletText.topupIssue(amount, min: walletMeta.topupMin) { try throwIfInvalid(["amount": issue]) }
        if store.wallet.topups.values.filter({ $0.status == .awaiting }).count >= 5 {
            throw Self.error(409, "conflict", "Уже выставлено 5 неоплаченных счетов — оплатите или отмените их.")
        }
        let topup = store.makeTopup(amount, at: clock())
        store.wallet.topups[topup.id] = topup
        return topup
    }

    public func cancelTopup(id: Int) async throws -> Topup {
        try await pause()
        _ = try requireProfile()
        guard var topup = store.wallet.topups[id] else { throw Self.error(404, "not_found", "Счёт не найден.") }
        guard topup.status == .awaiting else { throw Self.error(409, "conflict", "Счёт уже оплачен или отменён.") }
        topup.status = .cancelled
        store.wallet.topups[id] = topup
        return topup
    }

    public func adminTopups(status: TopupStatus) async throws -> [Topup] {
        try await pause()
        try requireAdmin()
        return store.wallet.topups.values.filter { $0.status == status }.sorted { $0.createdAt < $1.createdAt }
    }

    public func confirmTopup(id: Int, bankRef: String) async throws -> Topup {
        try await pause()
        try requireAdmin()
        guard var topup = store.wallet.topups[id] else { throw Self.error(404, "not_found", "Счёт не найден.") }
        guard topup.status == .awaiting else { throw Self.error(409, "conflict", "Счёт уже зачислен или отменён.") }
        topup.status = .paid
        topup.paidAt = clock()
        store.wallet.topups[id] = topup
        store.wallet.credit(topup, at: clock())
        return topup
    }

    // MARK: Ответы

    func workerWallet() -> Wallet {
        let mine = payouts.values.filter { $0.workerId == Self.userId }.map(\.payout)
        let monthStart = MoscowTime.calendar.dateInterval(of: .month, for: clock())?.start ?? .distantPast
        let summary = WorkerSummary(
            guaranteed: guaranteedForMe(),
            pending: mine.filter { $0.status == .pending }.reduce(0) { $0 + $1.amount },
            paid: mine.filter { $0.status == .paid }.reduce(0) { $0 + $1.amount },
            month: mine.filter { $0.createdAt >= monthStart }.reduce(0) { $0 + $1.amount },
            completed: bookings.values.filter { $0.workerId == Self.userId && $0.record.status == .completed }.count)
        return Wallet(role: .worker, summary: summary, payoutMethods: store.wallet.methods(.payout), canAddCard: walletMeta.cards,
                      transactions: Array(workerTransactions().prefix(20)))
    }

    func workerTransactions() -> [WalletTransaction] {
        let main = store.wallet.defaultTitle(.payout)
        return payouts.values.filter { $0.workerId == Self.userId }.map { entry in
            let payout = entry.payout
            let paid = payout.status == .paid
            return WalletTransaction(id: "payout-\(payout.id)", kind: .payout, title: "Смена «\(payout.shift.title)»", amount: payout.amount,
                                     status: paid ? .done : .pending, statusTitle: paid ? "Выплачено" : "Ждёт выплаты",
                                     at: payout.paidAt ?? payout.createdAt, shiftId: payout.shift.id,
                                     methodTitle: paid ? main ?? "СБП" : nil, error: paid ? nil : payout.error)
        }.sorted { $0.at > $1.at }
    }

    func employerWallet() -> Wallet {
        let reserved = shifts.values.filter { $0.ownerId == Self.userId }
            .compactMap { funding(of: $0) }.filter { $0.status == .funded }.reduce(0) { $0 + $1.total }
        let w = store.wallet
        return Wallet(role: .employer,
                      balance: EmployerBalance(available: w.balanceAvailable, reserved: reserved, awaiting: w.awaiting),
                      paymentMethods: w.methods(.payment), canAddCard: walletMeta.cards, canTopup: walletMeta.topups,
                      topupMin: walletMeta.topupMin,
                      topups: Array(w.topups.values.sorted { $0.createdAt > $1.createdAt }.prefix(10)),
                      transactions: Array(employerTransactions().prefix(20)))
    }

    func employerTransactions() -> [WalletTransaction] {
        let fromShifts: [WalletTransaction] = shifts.values
            .filter { $0.ownerId == Self.userId && $0.shift.isFunded && $0.source != .balance }
            .compactMap { stored in
                guard let funding = funding(of: stored) else { return nil }
                let done = funding.status == .settled
                return WalletTransaction(id: "funding-\(stored.shift.id)", kind: .shiftPayment,
                                         title: "Оплата смены №\(stored.shift.id) «\(stored.shift.title)»", amount: -funding.total,
                                         status: done ? .done : .held, statusTitle: done ? "Готово" : "В резерве",
                                         at: funding.paidAt ?? clock(), shiftId: stored.shift.id, methodTitle: stored.methodTitle ?? "Карта")
            }
        return (fromShifts + store.wallet.balanceLedger).sorted { $0.at > $1.at }
    }

    /// После добавления способа выплаты — повторить зависшие выплаты.
    func retryPayouts() {
        for id in payouts.keys { executePayout(id) }
    }
}
