import Foundation
import Testing
@testable import SmenaKit

@Suite("Безопасная сделка")
struct EscrowTests {
    let clock = TestClock()

    @Test func metaDescribesEscrow() async throws {
        let meta = try await DemoAPI(now: clock.closure).meta()
        #expect(meta.escrowRules.enabled && meta.escrowRules.required)
        #expect(meta.reasons.worker.map(\.code) == ["wrong_no_show", "not_confirmed", "conditions", "other"])
        #expect(meta.reasons.employer.count == 3)
    }

    @Test func newShiftIsHiddenUntilFunded() async throws {
        let employer = DemoAPI(now: clock.closure, registeredAs: .employer)
        let start = msk(2025, 7, 16, 9)
        let shift = try await employer.createShift(ShiftDraft(
            title: "Сборщик заказов", category: "warehouse", city: "Симферополь", address: "ул. Ленина, 1",
            lat: 44.95, lon: 34.1, startsAt: start, endsAt: start.addingTimeInterval(8 * 3600), pay: 2400, slots: 2,
            description: ""))
        #expect(!shift.isFunded)
        let funding = try #require(shift.funding)
        #expect(funding.status == .unfunded && funding.amount == 4800)

        let paid = try await employer.startFunding(shiftId: shift.id)
        #expect(paid.funding.status == .funded && paid.shift.isFunded && paid.funding.paidAt != nil)
        #expect(try await employer.funding(shiftId: shift.id).funding.status == .funded)
        // Повторная оплата отклоняется: смена уже оплачена.
        await #expect(throws: APIError.self) { _ = try await employer.startFunding(shiftId: shift.id) }
        #expect(try await employer.funding(shiftId: shift.id).funding.status == .funded)
    }

    @Test func workerSeesGuaranteedPayAndAutoPayout() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .worker)
        let feed = try await api.shifts(city: "Симферополь", category: nil, limit: 50, offset: 0)
        #expect(!feed.items.isEmpty && feed.items.allSatisfy(\.isFunded))
        let active = try await api.myBookings(scope: .active, limit: 50)
        #expect(active.allSatisfy { $0.record.escrow?.status == .held })
        #expect(active.allSatisfy { !$0.record.isDisputable }) // смены ещё не начались
        let earnings = try await api.earnings()
        #expect(earnings.guaranteed == active.reduce(0) { $0 + $1.shift.pay })
        let pending = try #require(earnings.recent.first { $0.status == .pending })
        #expect(pending.error != nil)

        // Банк указан — выплата по оплаченной смене уходит автоматически.
        _ = try await api.updateProfile(ProfileUpdate(payoutBank: "Т-Банк"))
        let after = try await api.earnings()
        #expect(after.pending == 0)
        #expect(after.recent.first { $0.id == pending.id }?.status == .paid)
    }

    @Test func employerConfirmPaysOutAndDisputeFreezes() async throws {
        let api = DemoAPI(now: clock.closure, registeredAs: .employer)
        let now = clock.now
        let rules = Rules()
        let running = try #require(try await api.myShifts(includePast: true).first { $0.startsAt < now && $0.endsAt > now })
        let roster = try await api.roster(shiftId: running.id)
        let present = try #require(roster.first { $0.status == .checkedIn })
        #expect(present.escrow?.status == .held)
        let confirmed = try await api.confirm(bookingId: present.id)
        #expect(confirmed.escrow?.status == .paid && confirmed.escrow?.payoutStatus == .paid)

        let left = try #require(roster.first { $0.status == .checkedOut })
        #expect(left.isDisputable)
        #expect(RosterActions(entry: left, shift: running, rules: rules, now: now).canDispute)
        await #expect(throws: APIError.self) {
            try await api.openDispute(bookingId: left.id, reason: "unknown", comment: "Ушёл через час после начала смены.")
        }
        await #expect(throws: APIError.self) {
            try await api.openDispute(bookingId: left.id, reason: "not_worked", comment: "коротко")
        }
        let opened = try await api.openDispute(bookingId: left.id, reason: "not_worked",
                                               comment: "Ушёл через час после начала смены.")
        #expect(opened.dispute.openedBy == .employer && opened.escrow?.status == .disputed && !opened.canDispute)
        let frozen = try #require(try await api.roster(shiftId: running.id).first { $0.id == left.id })
        #expect(!RosterActions(entry: frozen, shift: running, rules: rules, now: now).canConfirm)
        await #expect(throws: APIError.self) { try await api.confirm(bookingId: left.id) }

        let disputes = try await api.adminDisputes(scope: .open)
        #expect(disputes.open == 2) // + спор из демо-маркетплейса
        #expect(try await api.adminStats().disputesOpen == 2)
        let mine = try #require(disputes.items.first { $0.dispute.bookingId == left.id })
        #expect(mine.shift.pay == running.pay)
        await #expect(throws: APIError.self) { try await api.resolveDispute(id: mine.id, workerAmount: running.pay + 1, comment: "") }
        let resolved = try await api.resolveDispute(id: mine.id, workerAmount: 1000, comment: "Отработал половину смены.")
        #expect(resolved.dispute.status == .resolved && resolved.dispute.resolution == .split)
        #expect(resolved.booking.status == .completed)
        let after = try #require(try await api.roster(shiftId: running.id).first { $0.id == left.id })
        #expect(after.escrow?.status == .paid && after.escrow?.amount == 1000)
        await #expect(throws: APIError.self) { try await api.resolveDispute(id: mine.id, workerAmount: 0, comment: "") }
        #expect(try await api.adminDisputes(scope: .open).open == 1)
    }

    @Test func disputeDraftAndVerdict() {
        let rules = DemoMeta.meta.escrowRules
        #expect(DisputeDraft().issue(rules: rules) != nil)
        #expect(DisputeDraft(reason: "other", comment: "мало").issue(rules: rules) != nil)
        #expect(DisputeDraft(reason: "other", comment: "Работодатель не отвечает").issue(rules: rules) == nil)
        #expect(DisputeVerdict.toWorker.workerAmount(pay: 2800) == 2800)
        #expect(DisputeVerdict.toEmployer.workerAmount(pay: 2800) == 0)
        #expect(DisputeVerdict.parseAmount("1 200", pay: 2800) == 1200)
        #expect(DisputeVerdict.parseAmount("3000", pay: 2800) == nil)
    }

    @Test func decodesFundingAndAdminDispute() throws {
        let funding = #"""
        {"data": {"required": true, "status": "pending", "amount": 4800, "fee": 0, "total": 4800,
          "confirmation_url": "https://yoomoney.ru/checkout/payments/v2/contract?orderId=1", "paid_at": null,
          "refunded_amount": null,
          "shift": {"id": 7, "title": "Сборщик", "category": "warehouse", "category_title": "Склад", "region": "Крым",
            "city": "Симферополь", "address": "ул. Ленина, 1", "lat": 44.95, "lon": 34.1,
            "starts_at": "2025-07-16T09:00:00+03:00", "ends_at": "2025-07-16T17:00:00+03:00", "hours": 8, "pay": 2400, "slots": 2,
            "free_slots": 2,
            "booked": 0, "description": "", "status": "open", "funded": false}}}
        """#
        let state = try SmenaJSON.decoder().decode(DataEnvelope<FundingState>.self, from: Data(funding.utf8)).data
        #expect(state.funding.status == .pending && state.funding.confirmationUrl?.hasPrefix("https://") == true)
        #expect(state.shift.id == 7 && !state.shift.isFunded)

        let dispute = #"""
        {"data": [{"id": 3, "booking_id": 11, "opened_by": "worker", "reason": "not_confirmed",
          "reason_title": "Работодатель не подтверждает смену", "comment": "Отработала всю смену", "status": "open",
          "resolution": null, "worker_amount": null, "resolution_comment": null,
          "created_at": "2025-07-15T18:30:00+03:00", "resolved_at": null,
          "booking": {"id": 11, "status": "checked_out", "checkin_at": "2025-07-15T08:55:00+03:00", "checkout_at": null},
          "shift": {"id": 7, "title": "Горничная", "city": "Ялта", "address": "наб. Ленина, 5",
            "starts_at": "2025-07-15T09:00:00+03:00", "ends_at": "2025-07-15T18:00:00+03:00", "pay": 2600, "funded": true},
          "worker": {"id": 73, "name": "Ирина", "phone": "+79780000073"}, "employer": null}],
         "meta": {"open": 1}}
        """#
        let envelope = try SmenaJSON.decoder().decode(ListEnvelope<AdminDispute>.self, from: Data(dispute.utf8))
        let (items, meta) = (envelope.data, envelope.meta)
        #expect(items.first?.dispute.reasonTitle == "Работодатель не подтверждает смену")
        #expect(items.first?.booking.status == .checkedOut && items.first?.shift.funded == true)
        #expect(items.first?.worker?.name == "Ирина" && items.first?.employer == nil && meta?.open == 1)
    }
}
