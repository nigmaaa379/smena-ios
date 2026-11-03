import Foundation
import Observation

/// Карточка смены: подробности, запись исполнителя.
@Observable @MainActor
public final class ShiftDetailModel {
    public private(set) var detail: ShiftDetail?
    public private(set) var isLoading = false
    public private(set) var isBooking = false
    public private(set) var errorMessage: String?
    public var notice: Notice?
    /// Активные записи исполнителя — чтобы заранее показать пересечение по времени.
    private var activeBookings: [Booking] = []

    public let shiftId: Int
    private let api: any SmenaAPI
    private let role: Role?
    private let rules: Rules
    private let now: @Sendable () -> Date
    /// Налоговый статус исполнителя из профиля — читается при каждом расчёте, чтобы «Проверить снова» сразу открыло запись.
    private let tax: @MainActor () -> TaxInfo?
    /// Сервер отказал из-за статуса самозанятого — обновить профиль.
    private let onTaxRequired: @MainActor () async -> Void

    public init(api: any SmenaAPI, shiftId: Int, preview: Shift? = nil, role: Role?, rules: Rules,
                now: @escaping @Sendable () -> Date = Date.init, tax: @escaping @MainActor () -> TaxInfo? = { nil },
                onTaxRequired: @escaping @MainActor () async -> Void = {}) {
        self.api = api
        self.tax = tax
        self.onTaxRequired = onTaxRequired
        self.shiftId = shiftId
        self.role = role
        self.rules = rules
        self.now = now
        detail = preview.map { ShiftDetail(shift: $0, myBooking: nil) }
    }

    public var shift: Shift? { detail?.shift }

    public var bookability: Bookability? {
        guard let detail else { return nil }
        return Bookability(shift: detail.shift, myBooking: detail.myBooking, role: role, rules: rules, now: now(),
                           conflict: Bookability.conflict(for: detail.shift, among: activeBookings), tax: tax())
    }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let api = api
        let isWorker = role == .worker
        // Свои записи нужны только исполнителю; если запрос не удался, пересечение всё равно проверит сервер.
        async let mine: [Booking]? = isWorker ? try? await api.myBookings(scope: .active, limit: 50) : nil
        if let loaded = await attempt({ try await api.shift(id: shiftId) }, onError: { errorMessage = $0.userMessage }) {
            detail = loaded
        }
        if let mine = await mine {
            activeBookings = mine
        }
    }

    /// Записаться на смену. Возвращает запись (для перехода в «Мои смены»).
    public func book() async -> Booking? {
        guard !isBooking, bookability == .available else { return nil }
        isBooking = true
        defer { isBooking = false }
        var taxRequired = false
        guard let booking = await attempt({ try await api.book(shiftId: shiftId) }, onError: {
            taxRequired = ($0 as? APIError)?.code == "tax_status_required"
            notice = .error($0)
        }) else {
            if taxRequired { await onTaxRequired() }
            await load()
            return nil
        }
        detail = ShiftDetail(shift: booking.shift, myBooking: booking.record)
        notice = Notice("Вы записаны! Напомним о смене заранее.")
        return booking
    }
}
