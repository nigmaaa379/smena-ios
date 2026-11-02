import Foundation

/// Когда можно отметить приход.
public enum CheckInWindow: Sendable, Equatable {
    /// Ещё рано — окно откроется в указанное время.
    case notYet(opensAt: Date)
    /// Окно открыто до указанного времени.
    case open(closesAt: Date)
    /// Окно закрылось — нужен работодатель.
    case expired
    /// Отметка не нужна (запись отменена, уже отметились и т. п.).
    case unavailable
}

/// Что исполнитель может сделать со своей записью прямо сейчас.
/// Время берётся из полей, которые посчитал сервер, — клиент лишь решает, какие кнопки показать.
public struct BookingActions: Sendable, Equatable {
    public var canCancel: Bool
    /// Отмена позже бесплатного срока — будет предупреждение о штрафе.
    public var cancelIsLate: Bool
    public var checkIn: CheckInWindow
    public var canCheckOut: Bool
    public var canRate: Bool

    public init(booking: Booking, now: Date) {
        let record = booking.record
        let shiftOpen = booking.shift.status == .open
        canCancel = record.status == .booked && shiftOpen && now < booking.shift.startsAt
        cancelIsLate = canCancel && now >= record.freeCancelUntil
        if record.status == .booked && shiftOpen {
            if now < record.checkinOpensAt {
                checkIn = .notYet(opensAt: record.checkinOpensAt)
            } else if now > record.checkinClosesAt {
                checkIn = .expired
            } else {
                checkIn = .open(closesAt: record.checkinClosesAt)
            }
        } else {
            checkIn = .unavailable
        }
        canCheckOut = record.status == .checkedIn
        canRate = record.status == .completed && record.rated != true && now <= record.rateUntil
    }
}

/// Тон статуса для бейджа.
public enum StatusTone: Sendable, Equatable {
    case accent
    case positive
    case neutral
    case negative
}

extension BookingStatus {
    public var title: String {
        switch self {
        case .booked: "Вы записаны"
        case .checkedIn: "На смене"
        case .checkedOut: "Ждёт подтверждения"
        case .completed: "Завершена"
        case .cancelled: "Отменена"
        case .lateCancel: "Поздняя отмена"
        case .noShow: "Невыход"
        case .shiftCancelled: "Смена отменена"
        }
    }

    /// Подпись для работодателя в составе смены.
    public var rosterTitle: String {
        switch self {
        case .booked: "Записан"
        case .checkedIn: "На месте"
        case .checkedOut: "Ушёл, ждёт подтверждения"
        case .completed: "Подтверждено"
        case .cancelled: "Отменил"
        case .lateCancel: "Отменил поздно"
        case .noShow: "Не вышел"
        case .shiftCancelled: "Смена отменена"
        }
    }

    public var tone: StatusTone {
        switch self {
        case .booked: .accent
        case .checkedIn, .checkedOut, .completed: .positive
        case .cancelled, .shiftCancelled: .neutral
        case .lateCancel, .noShow: .negative
        }
    }
}

/// Действия работодателя со строкой состава смены.
public struct RosterActions: Sendable, Equatable {
    public var canConfirm: Bool
    public var canMarkNoShow: Bool
    public var canRate: Bool
    /// Когда станет доступна отметка невыхода (если ещё рано).
    public var noShowAvailableAt: Date?
    /// Спор по смене: деньги замораживаются до решения поддержки.
    public var canDispute: Bool

    public init(entry: RosterEntry, shift: Shift, rules: Rules, now: Date) {
        canConfirm = [.checkedIn, .checkedOut].contains(entry.status) && entry.dispute?.status != .open
        canDispute = entry.isDisputable
        let windowCloses = shift.startsAt.addingTimeInterval(TimeInterval(rules.checkinAfterMin * 60))
        canMarkNoShow = entry.status == .booked && now > windowCloses
        noShowAvailableAt = entry.status == .booked && now <= windowCloses ? windowCloses : nil
        let rateUntil = shift.endsAt.addingTimeInterval(TimeInterval(rules.ratingWindowDays * 86_400))
        canRate = entry.status == .completed && !entry.rated && now <= rateUntil
    }
}

/// Можно ли записаться на смену и почему нет.
public enum Bookability: Sendable, Equatable {
    case available
    case alreadyBooked(BookingRecord)
    case full
    case closed
    case cancelled
    case notWorker
    /// Пересекается по времени с другой активной записью исполнителя (название той смены).
    case overlaps(String)
    /// Исполнитель не подтвердил статус самозанятого или ИП; текст — что делать (от сервера).
    case taxRequired(String)

    public init(shift: Shift, myBooking: BookingRecord?, role: Role?, rules: Rules, now: Date, conflict: Shift? = nil,
                tax: TaxInfo? = nil) {
        if let myBooking, myBooking.status.isActive || myBooking.status == .completed {
            self = .alreadyBooked(myBooking)
        } else if shift.status == .cancelled {
            self = .cancelled
        } else if shift.status != .open
                    || shift.startsAt.timeIntervalSince(now) < TimeInterval(rules.minBookBeforeMin * 60) {
            self = .closed
        } else if shift.freeSlots <= 0 {
            self = .full
        } else if role != .worker {
            self = .notWorker
        } else if let tax, !tax.canBook {
            self = .taxRequired(tax.message.isEmpty ? "Брать смены могут только самозанятые или ИП." : tax.message)
        } else if let conflict {
            self = .overlaps(conflict.title)
        } else {
            self = .available
        }
    }

    /// Смена из активных записей исполнителя, которая пересекается по времени с `shift` (сервер такую запись отклонит).
    public static func conflict(for shift: Shift, among bookings: [Booking]) -> Shift? {
        bookings.first { booking in
            booking.shift.id != shift.id && booking.record.status.isActive
                && booking.shift.startsAt < shift.endsAt && shift.startsAt < booking.shift.endsAt
        }?.shift
    }

    public var message: String? {
        switch self {
        case .available, .alreadyBooked: nil
        case .full: "Свободных мест не осталось."
        case .closed: "Запись на эту смену закрыта."
        case .cancelled: "Смена отменена работодателем."
        case .notWorker: "Записываться на смены могут исполнители."
        case .overlaps(let title): "Пересекается с вашей сменой «\(title)»."
        case .taxRequired(let text): text
        }
    }
}

extension Shift {
    /// Работодатель может отменить смену, пока она открыта и не началась.
    public func canBeCancelledByOwner(now: Date) -> Bool {
        status == .open && now < startsAt
    }

    public func isUpcoming(now: Date) -> Bool { endsAt > now }
}
