import Foundation

public enum BookingStatus: String, Codable, Sendable, CaseIterable {
    case booked
    case cancelled
    case lateCancel = "late_cancel"
    case checkedIn = "checked_in"
    case checkedOut = "checked_out"
    case completed
    case noShow = "no_show"
    case shiftCancelled = "shift_cancelled"

    /// Запись «в работе»: занимает время исполнителя.
    public var isActive: Bool { [.booked, .checkedIn, .checkedOut].contains(self) }
}

/// Запись на смену без вложенной смены — окна отметки и сроки уже посчитаны сервером.
public struct BookingRecord: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var shiftId: Int
    public var status: BookingStatus
    public var createdAt: Date
    public var cancelledAt: Date?
    public var checkinAt: Date?
    public var checkoutAt: Date?
    public var checkinOpensAt: Date
    public var checkinClosesAt: Date
    public var freeCancelUntil: Date
    public var rateUntil: Date
    public var rated: Bool?
    /// Деньги по записи, если смена оплачена через безопасную сделку.
    public var escrow: BookingEscrow?
    public var dispute: Dispute?
    public var canDispute: Bool?

    public init(id: Int, shiftId: Int, status: BookingStatus, createdAt: Date, cancelledAt: Date? = nil,
                checkinAt: Date? = nil, checkoutAt: Date? = nil, checkinOpensAt: Date, checkinClosesAt: Date,
                freeCancelUntil: Date, rateUntil: Date, rated: Bool? = nil, escrow: BookingEscrow? = nil,
                dispute: Dispute? = nil, canDispute: Bool = false) {
        self.id = id
        self.shiftId = shiftId
        self.status = status
        self.createdAt = createdAt
        self.cancelledAt = cancelledAt
        self.checkinAt = checkinAt
        self.checkoutAt = checkoutAt
        self.checkinOpensAt = checkinOpensAt
        self.checkinClosesAt = checkinClosesAt
        self.freeCancelUntil = freeCancelUntil
        self.rateUntil = rateUntil
        self.rated = rated
        self.escrow = escrow
        self.dispute = dispute
        self.canDispute = canDispute
    }

    /// Можно открыть спор прямо сейчас.
    public var isDisputable: Bool { canDispute ?? false }
}

/// Запись исполнителя вместе со сменой и телефоном работодателя (пока запись активна).
public struct Booking: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public var record: BookingRecord
    public var shift: Shift
    public var employerPhone: String?
    /// Когда откроются контакты работодателя, если пока скрыты.
    public var contactsOpenAt: Date?

    public init(record: BookingRecord, shift: Shift, employerPhone: String? = nil, contactsOpenAt: Date? = nil) {
        self.record = record
        self.shift = shift
        self.employerPhone = employerPhone
        self.contactsOpenAt = contactsOpenAt
    }

    public var id: Int { record.id }
    public var status: BookingStatus { record.status }

    private enum CodingKeys: String, CodingKey { case shift, employerPhone, contactsOpenAt }

    public init(from decoder: Decoder) throws {
        record = try BookingRecord(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        shift = try container.decode(Shift.self, forKey: .shift)
        employerPhone = try container.decodeIfPresent(String.self, forKey: .employerPhone)
        contactsOpenAt = try container.decodeIfPresent(Date.self, forKey: .contactsOpenAt)
    }
}

public struct BookingCancellation: Decodable, Sendable, Equatable {
    public var booking: Booking
    public var late: Bool
    public var strikes: Int
    public var maxStrikes: Int
    public var blocked: Bool

    public init(booking: Booking, late: Bool, strikes: Int, maxStrikes: Int, blocked: Bool) {
        self.booking = booking
        self.late = late
        self.strikes = strikes
        self.maxStrikes = maxStrikes
        self.blocked = blocked
    }
}

/// Способ отметки прихода: геопозиция у объекта или код, который показывает работодатель.
public enum CheckInProof: Sendable, Equatable {
    case location(lat: Double, lon: Double)
    case code(String)
}

public struct RosterWorker: Codable, Sendable, Equatable, Hashable {
    public var name: String
    /// Пусто, пока телефон скрыт (`phoneHidden`).
    public var phone: String
    public var rating: Double?
    public var ratingCount: Int
    public var strikes: Int
    public var id: Int64?
    /// Телефон откроется после первой смены, в своей команде или за 2 часа до начала.
    public var phoneHidden: Bool?
    public var level: LevelCode?

    public init(name: String, phone: String, rating: Double? = nil, ratingCount: Int = 0, strikes: Int = 0,
                id: Int64? = nil, phoneHidden: Bool = false, level: LevelCode? = nil) {
        self.name = name
        self.phone = phone
        self.rating = rating
        self.ratingCount = ratingCount
        self.strikes = strikes
        self.id = id
        self.phoneHidden = phoneHidden
        self.level = level
    }

    public var isPhoneHidden: Bool { (phoneHidden ?? false) || phone.isEmpty }
}

/// Строка состава смены для работодателя.
public struct RosterEntry: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var status: BookingStatus
    public var createdAt: Date
    public var checkinAt: Date?
    public var checkoutAt: Date?
    public var rated: Bool
    public var worker: RosterWorker
    public var escrow: BookingEscrow?
    public var dispute: Dispute?
    public var canDispute: Bool?

    public init(id: Int, status: BookingStatus, createdAt: Date, checkinAt: Date? = nil, checkoutAt: Date? = nil,
                rated: Bool = false, worker: RosterWorker, escrow: BookingEscrow? = nil, dispute: Dispute? = nil,
                canDispute: Bool = false) {
        self.id = id
        self.status = status
        self.createdAt = createdAt
        self.checkinAt = checkinAt
        self.checkoutAt = checkoutAt
        self.rated = rated
        self.worker = worker
        self.escrow = escrow
        self.dispute = dispute
        self.canDispute = canDispute
    }

    public var isDisputable: Bool { canDispute ?? false }
}

public struct RatingResult: Codable, Sendable, Equatable {
    public var bookingId: Int
    public var score: Int
}
