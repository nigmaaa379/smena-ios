import Foundation
import Observation

/// «Мои смены» исполнителя: активные записи и история, отметка прихода/ухода, отмена, оценка.
@Observable @MainActor
public final class MyBookingsModel {
    public private(set) var active: [Booking] = []
    public private(set) var history: [Booking] = []
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    public private(set) var errorMessage: String?
    /// Запись, по которой сейчас идёт запрос (кнопки блокируются).
    public private(set) var busyId: Int?
    public var notice: Notice?

    private let api: any SmenaAPI
    private let now: @Sendable () -> Date
    /// Профиль меняется после поздней отмены (штрафы) — сообщаем приложению.
    private let onProfileChange: @MainActor () async -> Void

    public init(api: any SmenaAPI, now: @escaping @Sendable () -> Date = Date.init,
                onProfileChange: @escaping @MainActor () async -> Void = {}) {
        self.api = api
        self.now = now
        self.onProfileChange = onProfileChange
    }

    public func actions(for booking: Booking) -> BookingActions {
        BookingActions(booking: booking, now: now())
    }

    /// Ближайшая активная запись — для карточки «Следующая смена».
    public var next: Booking? { active.first }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            hasLoaded = true
        }
        let loaded = await attempt({
            async let current = api.myBookings(scope: .active, limit: 50)
            async let all = api.myBookings(scope: .all, limit: 50)
            return try await (current, all)
        }, onError: { errorMessage = $0.userMessage })
        guard let (current, all) = loaded else { return }
        active = current
        history = all.filter { !$0.status.isActive }
    }

    public func cancel(_ booking: Booking) async -> BookingCancellation? {
        guard let result = await perform(booking, { try await self.api.cancelBooking(id: booking.id) }) else { return nil }
        apply(result.booking)
        if result.blocked {
            notice = Notice("Запись отменена. Аккаунт заблокирован: \(result.strikes) из \(result.maxStrikes) штрафов.",
                            style: .error)
        } else if result.late {
            notice = Notice("Запись отменена поздно — начислен штраф (\(result.strikes) из \(result.maxStrikes)).",
                            style: .info)
        } else {
            notice = Notice("Запись отменена без штрафа.")
        }
        if result.late { await onProfileChange() }
        return result
    }

    @discardableResult
    public func checkIn(_ booking: Booking, proof: CheckInProof) async -> Bool {
        guard let updated = await perform(booking, { try await self.api.checkIn(bookingId: booking.id, proof: proof) }) else {
            return false
        }
        apply(updated)
        notice = Notice("Приход отмечен. Хорошей смены!")
        return true
    }

    public func checkOut(_ booking: Booking) async {
        guard let updated = await perform(booking, { try await self.api.checkOut(bookingId: booking.id) }) else { return }
        apply(updated)
        notice = Notice("Уход отмечен. После подтверждения работодателем начислим оплату.")
    }

    public func rate(_ booking: Booking, score: Int) async {
        guard await perform(booking, { try await self.api.rate(bookingId: booking.id, score: score) }) != nil else { return }
        var rated = booking
        rated.record.rated = true
        apply(rated)
        notice = Notice("Спасибо за оценку!")
    }

    /// Спор по смене: оплата замораживается до решения поддержки.
    @discardableResult
    public func openDispute(_ booking: Booking, reason: String, comment: String) async -> Bool {
        guard let opened = await perform(booking, {
            try await self.api.openDispute(bookingId: booking.id, reason: reason, comment: comment)
        }) else { return false }
        var updated = booking
        updated.record.status = opened.bookingStatus
        updated.record.dispute = opened.dispute
        updated.record.escrow = opened.escrow ?? booking.record.escrow
        updated.record.canDispute = opened.canDispute
        apply(updated)
        notice = Notice("Спор открыт. Оплата заморожена — поддержка разберётся и сообщит решение в Telegram.", style: .info)
        return true
    }

    private func perform<T: Sendable>(_ booking: Booking, _ operation: () async throws -> T) async -> T? {
        guard busyId == nil else { return nil }
        busyId = booking.id
        defer { busyId = nil }
        return await attempt(operation, onError: { notice = .error($0) })
    }

    /// Обновляет запись в списках: активные — по времени начала, завершённые уходят в историю.
    private func apply(_ booking: Booking) {
        active.removeAll { $0.id == booking.id }
        history.removeAll { $0.id == booking.id }
        if booking.status.isActive {
            active.append(booking)
            active.sort { $0.shift.startsAt < $1.shift.startsAt }
        } else {
            history.insert(booking, at: 0)
        }
    }
}
