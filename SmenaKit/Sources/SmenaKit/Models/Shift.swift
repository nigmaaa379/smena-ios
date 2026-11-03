import Foundation

public enum ShiftStatus: String, Codable, Sendable {
    case open
    case cancelled
    case closed
}

public struct EmployerSummary: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var rating: Double?
    public var ratingCount: Int

    public init(name: String, rating: Double? = nil, ratingCount: Int = 0) {
        self.name = name
        self.rating = rating
        self.ratingCount = ratingCount
    }
}

public struct Shift: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var title: String
    public var category: String
    public var categoryTitle: String
    public var region: String
    public var city: String
    public var address: String
    public var lat: Double
    public var lon: Double
    public var startsAt: Date
    public var endsAt: Date
    public var hours: Double
    public var pay: Int
    public var slots: Int
    public var booked: Int
    public var freeSlots: Int
    public var description: String
    public var status: ShiftStatus
    public var employer: EmployerSummary?
    /// Код отметки прихода — приходит только владельцу смены.
    public var checkinCode: String?
    /// «Оплата гарантирована»: работодатель внёс оплату до начала смены (безопасная сделка).
    public var funded: Bool?
    /// Статус оплаты — только владельцу смены, если подключена безопасная сделка.
    public var funding: Funding?
    /// `all` — всем, `team` — только своей команде компании (ставка команды). Старый сервер не присылает.
    public var audience: String?
    /// Гарантия выхода: замена исполнителя или возврат денег.
    public var guarantee: Bool?
    /// «Срочно»: поднята в ленте и разослана сразу.
    public var urgent: Bool?
    /// Страховка от несчастного случая на смене.
    public var insurance: Bool?

    public init(id: Int, title: String, category: String, categoryTitle: String, region: String, city: String,
                address: String, lat: Double, lon: Double, startsAt: Date, endsAt: Date, pay: Int, slots: Int,
                booked: Int = 0, description: String = "", status: ShiftStatus = .open,
                employer: EmployerSummary? = nil, checkinCode: String? = nil, funded: Bool = false,
                funding: Funding? = nil, audience: String = "all", guarantee: Bool = false, urgent: Bool = false,
                insurance: Bool = false) {
        self.id = id
        self.title = title
        self.category = category
        self.categoryTitle = categoryTitle
        self.region = region
        self.city = city
        self.address = address
        self.lat = lat
        self.lon = lon
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.hours = (endsAt.timeIntervalSince(startsAt) / 360).rounded() / 10
        self.pay = pay
        self.slots = slots
        self.booked = booked
        self.freeSlots = max(slots - booked, 0)
        self.description = description
        self.status = status
        self.employer = employer
        self.checkinCode = checkinCode
        self.funded = funded
        self.funding = funding
        self.audience = audience
        self.guarantee = guarantee
        self.urgent = urgent
        self.insurance = insurance
    }

    /// Оплата внесена заранее — исполнитель видит «Оплата гарантирована».
    public var isFunded: Bool { funded ?? false }

    /// Смена только для своей команды компании.
    public var teamOnly: Bool { audience == "team" }
    public var hasGuarantee: Bool { guarantee ?? false }
    public var isUrgent: Bool { urgent ?? false }
    public var hasInsurance: Bool { insurance ?? false }

    /// Оплата за час — для сравнения смен разной длины.
    public var hourlyPay: Int { hours > 0 ? Int((Double(pay) / hours).rounded()) : pay }
}

/// Карточка смены с записью текущего исполнителя (`GET /api/v1/shifts/{id}`).
public struct ShiftDetail: Decodable, Sendable, Equatable {
    public var shift: Shift
    public var myBooking: BookingRecord?

    public init(shift: Shift, myBooking: BookingRecord?) {
        self.shift = shift
        self.myBooking = myBooking
    }

    private enum CodingKeys: String, CodingKey { case myBooking }

    public init(from decoder: Decoder) throws {
        shift = try Shift(from: decoder)
        myBooking = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(BookingRecord.self, forKey: .myBooking)
    }
}

public struct ShiftDraft: Codable, Sendable, Equatable {
    public var title: String
    public var category: String
    public var city: String
    public var address: String
    public var lat: Double
    public var lon: Double
    public var startsAt: Date
    public var endsAt: Date
    public var pay: Int
    public var slots: Int
    public var description: String
    /// Опции смены: гарантия выхода, «Срочно», страховка, кому показывать (`all` | `team`).
    public var guarantee: Bool
    public var urgent: Bool
    public var insurance: Bool
    public var audience: String

    public init(title: String, category: String, city: String, address: String, lat: Double, lon: Double,
                startsAt: Date, endsAt: Date, pay: Int, slots: Int, description: String = "", guarantee: Bool = false,
                urgent: Bool = false, insurance: Bool = false, audience: String = "all") {
        self.title = title
        self.category = category
        self.city = city
        self.address = address
        self.lat = lat
        self.lon = lon
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.pay = pay
        self.slots = slots
        self.description = description
        self.guarantee = guarantee
        self.urgent = urgent
        self.insurance = insurance
        self.audience = audience
    }

    public var teamOnly: Bool { audience == "team" }
}

public struct ShiftCancellation: Codable, Sendable, Equatable {
    public var shift: Shift
    public var notified: Int
}

public struct Page<Item: Sendable & Equatable>: Sendable, Equatable {
    public var items: [Item]
    public var hasMore: Bool
    public var offset: Int

    public init(items: [Item], hasMore: Bool, offset: Int) {
        self.items = items
        self.hasMore = hasMore
        self.offset = offset
    }
}
