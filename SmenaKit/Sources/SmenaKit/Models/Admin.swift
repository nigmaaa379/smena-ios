import Foundation

public struct AdminUser: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int64
    public var role: Role
    public var fullName: String
    public var companyName: String?
    public var phone: String
    public var region: String
    public var city: String
    public var inn: String
    public var verified: Bool
    public var blocked: Bool
    public var strikes: Int
    public var rating: Double?
    public var ratingCount: Int
    public var tax: TaxInfo?
    /// Реквизиты для проверки; `nil` — не заполнены (подтвердить нельзя).
    public var company: Company?

    public init(id: Int64, role: Role, fullName: String, companyName: String? = nil, phone: String, region: String,
                city: String, inn: String, verified: Bool = false, blocked: Bool = false, strikes: Int = 0,
                rating: Double? = nil, ratingCount: Int = 0, tax: TaxInfo? = nil, company: Company? = nil) {
        self.id = id
        self.role = role
        self.fullName = fullName
        self.companyName = companyName
        self.phone = phone
        self.region = region
        self.city = city
        self.inn = inn
        self.verified = verified
        self.blocked = blocked
        self.strikes = strikes
        self.rating = rating
        self.ratingCount = ratingCount
        self.tax = tax
        self.company = company
    }
}

public struct AdminPayoutWorker: Codable, Sendable, Equatable, Hashable {
    public var id: Int64
    public var name: String
    public var phone: String
    public var bank: String?
    public var inn: String
}

public struct AdminPayout: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var amount: Int
    public var status: PayoutStatus
    public var createdAt: Date
    public var paidAt: Date?
    public var shift: PayoutShift
    public var worker: AdminPayoutWorker
}

public struct PendingPayouts: Sendable, Equatable {
    public var items: [AdminPayout]
    public var count: Int
    public var total: Int

    public init(items: [AdminPayout], count: Int, total: Int) {
        self.items = items
        self.count = count
        self.total = total
    }
}

public struct AdminStats: Codable, Sendable, Equatable {
    public var workers: Int
    public var employers: Int
    public var employersPending: Int
    public var blocked: Int
    public var openShifts: Int
    public var bookings30d: [String: Int]
    public var fillRate: Double?
    public var payoutsPending: Int
    public var payoutsPaid30d: Int
    public var workersByRegion: [String: Int]
    public var disputesOpen: Int

    public init(workers: Int, employers: Int, employersPending: Int, blocked: Int, openShifts: Int,
                bookings30d: [String: Int], fillRate: Double?, payoutsPending: Int, payoutsPaid30d: Int,
                workersByRegion: [String: Int], disputesOpen: Int = 0) {
        self.workers = workers
        self.employers = employers
        self.employersPending = employersPending
        self.blocked = blocked
        self.openShifts = openShifts
        self.bookings30d = bookings30d
        self.fillRate = fillRate
        self.payoutsPending = payoutsPending
        self.payoutsPaid30d = payoutsPaid30d
        self.workersByRegion = workersByRegion
        self.disputesOpen = disputesOpen
    }

    // `convertFromSnakeCase` turns `bookings_30d` into `bookings30D` on some Foundation
    // builds and `bookings30d` on others, so keys are matched case-insensitively.
    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        func key(_ name: String) throws -> AnyKey {
            if let match = container.allKeys.first(where: { $0.stringValue.lowercased() == name.lowercased() }) {
                return match
            }
            throw DecodingError.keyNotFound(AnyKey(stringValue: name), .init(
                codingPath: container.codingPath, debugDescription: "Missing key \(name)"))
        }
        workers = try container.decode(Int.self, forKey: key("workers"))
        employers = try container.decode(Int.self, forKey: key("employers"))
        employersPending = try container.decode(Int.self, forKey: key("employersPending"))
        blocked = try container.decode(Int.self, forKey: key("blocked"))
        openShifts = try container.decode(Int.self, forKey: key("openShifts"))
        // Dictionary keys may also pass through the snake-case strategy; normalise them back.
        let rawBookings = try container.decode([String: Int].self, forKey: key("bookings30d"))
        bookings30d = Dictionary(rawBookings.map { (SmenaJSON.snakeCased($0.key), $0.value) }, uniquingKeysWith: +)
        fillRate = try container.decodeIfPresent(Double.self, forKey: key("fillRate"))
        payoutsPending = try container.decode(Int.self, forKey: key("payoutsPending"))
        payoutsPaid30d = try container.decode(Int.self, forKey: key("payoutsPaid30d"))
        workersByRegion = try container.decode([String: Int].self, forKey: key("workersByRegion"))
        let disputesKey = container.allKeys.first { $0.stringValue.lowercased() == "disputesopen" }
        disputesOpen = try disputesKey.map { try container.decode(Int.self, forKey: $0) } ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        try container.encode(workers, forKey: AnyKey(stringValue: "workers"))
        try container.encode(employers, forKey: AnyKey(stringValue: "employers"))
        try container.encode(employersPending, forKey: AnyKey(stringValue: "employersPending"))
        try container.encode(blocked, forKey: AnyKey(stringValue: "blocked"))
        try container.encode(openShifts, forKey: AnyKey(stringValue: "openShifts"))
        try container.encode(bookings30d, forKey: AnyKey(stringValue: "bookings30d"))
        try container.encodeIfPresent(fillRate, forKey: AnyKey(stringValue: "fillRate"))
        try container.encode(payoutsPending, forKey: AnyKey(stringValue: "payoutsPending"))
        try container.encode(payoutsPaid30d, forKey: AnyKey(stringValue: "payoutsPaid30d"))
        try container.encode(workersByRegion, forKey: AnyKey(stringValue: "workersByRegion"))
        try container.encode(disputesOpen, forKey: AnyKey(stringValue: "disputesOpen"))
    }
}
