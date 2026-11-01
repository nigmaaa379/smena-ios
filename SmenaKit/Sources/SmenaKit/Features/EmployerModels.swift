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

    public private(set) var showIssues = false
    public private(set) var isSubmitting = false
    public private(set) var errorMessage: String?

    public let meta: Meta
    private let api: any SmenaAPI
    private let now: @Sendable () -> Date

    public init(api: any SmenaAPI, meta: Meta, city: String, now: @escaping @Sendable () -> Date = Date.init) {
        self.api = api
        self.meta = meta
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

    public var draft: ShiftDraft {
        ShiftDraft(title: title, category: category, city: city, address: address, lat: lat, lon: lon,
                   startsAt: startsAt, endsAt: endsAt, pay: pay, slots: slots, description: description)
    }

    public var issues: [String: String] {
        showIssues ? draft.issues(meta: meta, now: now()) : [:]
    }

    public var hours: Double { max(0, endsAt.timeIntervalSince(startsAt) / 3600) }
    public var hourlyPay: Int { hours > 0 ? Int((Double(pay) / hours).rounded()) : 0 }
    public var cityCenter: City? { meta.city(named: city) }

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
    public var notice: Notice?

    private let api: any SmenaAPI
    private let rules: Rules
    private let now: @Sendable () -> Date

    public init(api: any SmenaAPI, shift: Shift, rules: Rules, now: @escaping @Sendable () -> Date = Date.init) {
        self.api = api
        self.shift = shift
        self.rules = rules
        self.now = now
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
    }

    public func confirm(_ entry: RosterEntry) async {
        guard let record = await perform(entry, { try await self.api.confirm(bookingId: entry.id) }) else { return }
        update(entry.id) { $0.status = record.status }
        notice = Notice("Смена подтверждена — исполнителю начислена оплата.")
    }

    public func markNoShow(_ entry: RosterEntry) async {
        guard let record = await perform(entry, { try await self.api.markNoShow(bookingId: entry.id) }) else { return }
        update(entry.id) { $0.status = record.status }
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
