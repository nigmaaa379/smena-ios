import Foundation

// Безопасная сделка в демо-режиме: те же правила и тексты ошибок, что у сервера.
// Оплата смены проходит сразу (без страницы платёжного партнёра), выплата — сразу, если у исполнителя указан банк.
extension DemoAPI {
    var disputes: [Int: Dispute] {
        get { store.disputes }
        set { store.disputes = newValue }
    }

    var escrowRules: EscrowRules { meta.escrowRules }

    var fundingRequired: Bool { escrowRules.enabled && escrowRules.required }

    // MARK: Протокол

    public func funding(shiftId: Int) async throws -> FundingState {
        try await pause()
        let stored = try requireOwnShift(shiftId)
        return FundingState(funding: funding(of: stored) ?? Funding(), shift: ownerView(stored))
    }

    public func startFunding(shiftId: Int, source: FundingSource, methodId: Int?) async throws -> FundingState {
        try await pause()
        var stored = try requireOwnShift(shiftId)
        guard escrowRules.enabled else { throw Self.error(409, "conflict", "Оплата смен через приложение не подключена.") }
        guard !stored.shift.isFunded else { throw Self.error(409, "conflict", "Смена уже оплачена.") }
        guard stored.shift.status == .open else {
            throw Self.error(409, "conflict", "Смена отменена или закрыта — оплата не нужна.")
        }
        guard clock() < stored.shift.startsAt else {
            throw Self.error(409, "conflict", "Смена уже началась — оплатить её нельзя.")
        }
        let total = funding(of: stored)?.total ?? 0
        var methodTitle = "Карта"
        switch source {
        case .card:
            guard let methodId else {
                throw Self.error(422, "validation_failed", "Выберите карту.", details: [FieldError(field: "method_id", message: "Выберите карту.")])
            }
            guard let card = store.wallet.methods[methodId], card.purpose == .payment, card.isActive else {
                throw Self.error(404, "not_found", "Карта не найдена.")
            }
            methodTitle = card.title
        case .balance:
            let available = store.wallet.balanceAvailable
            guard available >= total else {
                throw Self.error(409, "conflict", "На балансе недостаточно денег: нужно \(total) ₽, доступно \(available) ₽. "
                                 + "Пополните баланс по счёту или оплатите картой.")
            }
            store.wallet.balanceAvailable -= total
            store.wallet.balanceLedger.append(WalletTransaction(
                id: "funding-\(shiftId)", kind: .shiftPayment, title: "Оплата смены №\(shiftId) «\(stored.shift.title)»", amount: -total,
                status: .held, statusTitle: "В резерве", at: clock(), shiftId: shiftId, methodTitle: DemoWallet.balanceTitle))
            methodTitle = DemoWallet.balanceTitle
        case .checkout:
            break
        }
        // В демо оплата проходит сразу — без страницы платёжного партнёра.
        stored.shift.funded = true
        stored.paidAt = clock()
        stored.source = source
        stored.methodTitle = methodTitle
        shifts[shiftId] = stored
        return FundingState(funding: funding(of: stored) ?? Funding(), shift: ownerView(stored))
    }

    public func openDispute(bookingId: Int, reason: String, comment: String) async throws -> DisputeOpened {
        try await pause()
        let profile = try requireProfile()
        guard let stored = bookings[bookingId], let owner = shifts[stored.record.shiftId]?.ownerId else {
            throw Self.error(404, "not_found", "Запись не найдена.")
        }
        let party: DisputeParty
        if profile.isWorker && stored.workerId == Self.userId {
            party = .worker
        } else if profile.isEmployer && owner == Self.userId {
            party = .employer
        } else {
            throw Self.error(404, "not_found", "Запись не найдена.")
        }
        let rules = escrowRules
        guard rules.enabled else { throw Self.error(409, "conflict", "Споры доступны только для смен с безопасной сделкой.") }
        let reasons = party == .worker ? meta.reasons.worker : meta.reasons.employer
        guard let picked = reasons.first(where: { $0.code == reason }) else {
            throw Self.error(422, "rule_violation", "Выберите причину спора из списка.")
        }
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (rules.commentMin...rules.commentMax).contains(text.count) else {
            throw Self.error(422, "rule_violation", "Опишите ситуацию: от \(rules.commentMin) до \(rules.commentMax) символов.")
        }
        if let problem = disputeProblem(stored, party: party) {
            throw Self.error(problem.status, problem.status == 409 ? "conflict" : "rule_violation", problem.message)
        }
        let id = store.makeId()
        let dispute = Dispute(id: id, bookingId: bookingId, openedBy: party, reason: picked.code, reasonTitle: picked.title,
                              comment: text, createdAt: clock())
        disputes[id] = dispute
        return DisputeOpened(dispute: dispute, escrow: escrow(of: stored), canDispute: false, bookingId: bookingId,
                             bookingStatus: stored.record.status)
    }

    public func adminDisputes(scope: DisputeScope) async throws -> AdminDisputes {
        try await pause()
        try requireAdmin()
        let all = Array(disputes.values)
        let oldestFirst: (Dispute, Dispute) -> Bool = { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        let items: [Dispute]
        switch scope {
        case .all: items = all.sorted { $0.id > $1.id }
        case .open: items = all.filter { $0.status == .open }.sorted(by: oldestFirst)
        case .resolved: items = all.filter { $0.status == .resolved }.sorted(by: oldestFirst)
        }
        return AdminDisputes(items: items.compactMap { adminDispute($0) }, open: all.filter { $0.status == .open }.count)
    }

    public func resolveDispute(id: Int, workerAmount: Int, comment: String) async throws -> AdminDispute {
        try await pause()
        try requireAdmin()
        guard var dispute = disputes[id], let stored = bookings[dispute.bookingId] else {
            throw Self.error(404, "not_found", "Спор не найден.")
        }
        let shift = try requireShift(stored.record.shiftId).shift
        guard dispute.status == .open else { throw Self.error(409, "conflict", "Спор уже решён.") }
        guard (0...shift.pay).contains(workerAmount) else {
            throw Self.error(422, "rule_violation", "Сумма исполнителю — от 0 до \(shift.pay) ₽.")
        }
        dispute.status = .resolved
        dispute.resolution = workerAmount == shift.pay ? DisputeResolution.worker
            : workerAmount == 0 ? DisputeResolution.employer : DisputeResolution.split
        dispute.workerAmount = workerAmount
        dispute.resolutionComment = String(comment.trimmingCharacters(in: .whitespacesAndNewlines).prefix(escrowRules.commentMax))
        dispute.resolvedAt = clock()
        disputes[id] = dispute
        let wasNoShow = stored.record.status == .noShow
        var completed = stored
        completed.record.status = .completed
        bookings[completed.record.id] = completed
        if wasNoShow && workerAmount > 0, var person = allPeople().first(where: { $0.id == stored.workerId }) {
            // Невыход оказался ошибочным — снимаем штраф.
            person.profile.strikes = max(0, person.profile.strikes - 1)
            save(person)
        }
        if workerAmount > 0 { addPayout(completed, amount: workerAmount) }
        guard let result = adminDispute(dispute) else { throw Self.error(404, "not_found", "Спор не найден.") }
        return result
    }

    // MARK: Правила

    /// Смена для владельца: счётчики мест и статус оплаты.
    func ownerView(_ stored: DemoShift) -> Shift {
        var shift = store.withCounts(stored.shift)
        shift.funding = funding(of: stored)
        return shift
    }

    func funding(of stored: DemoShift) -> Funding? {
        let rules = escrowRules
        guard rules.enabled else { return nil }
        let shift = stored.shift
        let amount = shift.pay * shift.slots
        // С тарифами — расшифровка цены: комиссия новой пары (или команды), опции и НДС, как на сервере.
        let breakdown: PriceBreakdown? = pricing.enabled
            ? Pricing.quote(pay: shift.pay, slots: shift.slots, guarantee: shift.hasGuarantee, urgent: shift.isUrgent,
                            insurance: shift.hasInsurance, teamOnly: shift.teamOnly, rates: pricingRates())
            : nil
        let fee = breakdown?.fee ?? Int((Double(amount * rules.feePct) / 100).rounded())
        let records = bookings.values.filter { $0.record.shiftId == shift.id }
        let finished = shift.status == .cancelled || (
            shift.endsAt <= clock() && !records.contains { $0.record.status.isActive }
                && !records.contains { dispute(forBooking: $0.record.id)?.status == .open })
        let spent = records.reduce(0) { $0 + (payout(forBooking: $1.record.id)?.amount ?? 0) }
        let settled = shift.isFunded && finished
        let status: FundingStatus = settled ? .settled : shift.isFunded ? .funded : .unfunded
        return Funding(required: rules.required, status: status, amount: amount, fee: fee, total: amount + fee,
                       paidAt: shift.isFunded ? stored.paidAt ?? shift.startsAt.addingTimeInterval(-2 * 86_400) : nil,
                       refundedAmount: settled ? max(0, amount + fee - spent) : nil,
                       source: shift.isFunded ? stored.source : nil, breakdown: breakdown)
    }

    func dispute(forBooking bookingId: Int) -> Dispute? {
        disputes.values.first { $0.bookingId == bookingId }
    }

    func payout(forBooking bookingId: Int) -> Payout? {
        payouts.values.first { $0.bookingId == bookingId }?.payout
    }

    /// Деньги по записи — как `booking_escrow` на сервере.
    func escrow(of stored: DemoBooking) -> BookingEscrow? {
        guard let shift = shifts[stored.record.shiftId]?.shift, escrowRules.enabled, shift.isFunded else { return nil }
        let dispute = self.dispute(forBooking: stored.record.id)
        let payout = self.payout(forBooking: stored.record.id)
        var releaseAt: Date?
        let status: EscrowStatus
        if dispute?.status == .open {
            status = .disputed
        } else if let payout {
            status = payout.status == .paid ? .paid : .released
        } else if stored.record.status.isActive {
            releaseAt = shift.endsAt.addingTimeInterval(TimeInterval(escrowRules.autoReleaseH * 3600))
            status = .held
        } else if stored.record.status == .completed {
            status = .refunded
        } else {
            status = .returned
        }
        return BookingEscrow(status: status, amount: payout?.amount ?? shift.pay, releaseAt: releaseAt,
                             payoutStatus: payout?.status,
                             payoutError: payout?.status == .pending ? payout?.error : nil)
    }

    /// Почему спор открыть нельзя: HTTP-статус и сообщение, или `nil`.
    func disputeProblem(_ stored: DemoBooking, party: DisputeParty) -> (status: Int, message: String)? {
        guard let shift = shifts[stored.record.shiftId]?.shift else { return (404, "Запись не найдена.") }
        let allowed: Set<BookingStatus> = party == .worker ? [.checkedIn, .checkedOut, .noShow] : [.checkedIn, .checkedOut]
        if dispute(forBooking: stored.record.id) != nil { return (409, "Спор по этой записи уже открыт.") }
        if !allowed.contains(stored.record.status) {
            return (409, "По этой записи спор открыть нельзя: смена не состоялась или уже подтверждена.")
        }
        if payout(forBooking: stored.record.id) != nil {
            return (409, "Смена уже подтверждена — оплата начислена исполнителю.")
        }
        let now = clock()
        if now < shift.startsAt { return (422, "Спор можно открыть после начала смены.") }
        let hours = party == .employer ? escrowRules.autoReleaseH : escrowRules.disputeWindowH
        if now >= shift.endsAt.addingTimeInterval(TimeInterval(hours * 3600)) { return (422, "Срок для открытия спора истёк.") }
        return nil
    }

    func canDispute(_ stored: DemoBooking, party: DisputeParty) -> Bool {
        escrowRules.enabled && disputeProblem(stored, party: party) == nil
    }

    /// Начислить оплату исполнителю; по оплаченной смене — сразу выплатить по СБП.
    func addPayout(_ stored: DemoBooking, amount: Int) {
        guard let shift = shifts[stored.record.shiftId]?.shift else { return }
        let id = store.makeId()
        payouts[id] = DemoPayout(payout: Payout(id: id, amount: amount, status: .pending, createdAt: clock(),
                                                shift: PayoutShift(id: shift.id, title: shift.title, startsAt: shift.startsAt)),
                                 workerId: stored.workerId, bookingId: stored.record.id)
        executePayout(id)
    }

    /// Автоматическая выплата: в демо проходит сразу, если у исполнителя есть способ выплаты (или указан банк).
    func executePayout(_ id: Int) {
        guard var entry = payouts[id], entry.payout.status == .pending,
              let bookingId = entry.bookingId, let booking = bookings[bookingId],
              let shift = shifts[booking.record.shiftId]?.shift,
              escrowRules.enabled, shift.isFunded else { return }
        let bank = allPeople().first { $0.id == entry.workerId }?.profile.payoutBank ?? ""
        let hasMethod = entry.workerId == Self.userId && store.wallet.hasActive(.payout)
        if bank.trimmingCharacters(in: .whitespaces).isEmpty && !hasMethod {
            entry.payout.error = DemoStore.noBank
        } else {
            entry.payout.status = .paid
            entry.payout.paidAt = clock()
            entry.payout.error = nil
        }
        payouts[id] = entry
    }

    /// Оплата предстоящих смен исполнителя, которую работодатели уже внесли.
    func guaranteedForMe() -> Int {
        guard escrowRules.enabled else { return 0 }
        return bookings.values
            .filter { $0.workerId == Self.userId && $0.record.status.isActive && dispute(forBooking: $0.record.id)?.status != .open }
            .compactMap { shifts[$0.record.shiftId]?.shift }
            .filter(\.isFunded)
            .reduce(0) { $0 + $1.pay }
    }

    func adminDispute(_ dispute: Dispute) -> AdminDispute? {
        guard let stored = bookings[dispute.bookingId], let owned = shifts[stored.record.shiftId] else { return nil }
        let shift = owned.shift
        let everyone = allPeople()
        func participant(_ id: Int64) -> DisputeParticipant? {
            everyone.first { $0.id == id }.map { person in
                DisputeParticipant(id: person.id,
                                   name: person.profile.isEmployer ? person.profile.displayName
                                       : person.profile.fullName,
                                   phone: person.profile.phone)
            }
        }
        return AdminDispute(
            dispute: dispute,
            booking: DisputeBooking(id: stored.record.id, status: stored.record.status, checkinAt: stored.record.checkinAt,
                                    checkoutAt: stored.record.checkoutAt),
            shift: DisputeShift(id: shift.id, title: shift.title, city: shift.city, address: shift.address,
                                startsAt: shift.startsAt, endsAt: shift.endsAt, pay: shift.pay, funded: shift.isFunded),
            worker: participant(stored.workerId), employer: participant(owned.ownerId))
    }
}
