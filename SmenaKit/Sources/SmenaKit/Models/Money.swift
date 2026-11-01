import Foundation

public enum PayoutStatus: String, Codable, Sendable {
    case pending
    case paid
}

public struct PayoutShift: Codable, Sendable, Equatable, Hashable {
    public var id: Int
    public var title: String
    public var startsAt: Date

    public init(id: Int, title: String, startsAt: Date) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
    }
}

public struct Payout: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var amount: Int
    public var status: PayoutStatus
    public var createdAt: Date
    public var paidAt: Date?
    public var shift: PayoutShift

    public init(id: Int, amount: Int, status: PayoutStatus, createdAt: Date, paidAt: Date? = nil, shift: PayoutShift) {
        self.id = id
        self.amount = amount
        self.status = status
        self.createdAt = createdAt
        self.paidAt = paidAt
        self.shift = shift
    }
}

/// Заработок исполнителя: начислено к выплате, выплачено, за месяц.
public struct Earnings: Codable, Sendable, Equatable {
    public var pending: Int
    public var paid: Int
    public var month: Int
    public var completed: Int
    public var payoutBank: String?
    public var payoutPhone: String
    public var recent: [Payout]

    public init(pending: Int, paid: Int, month: Int, completed: Int, payoutBank: String?, payoutPhone: String,
                recent: [Payout]) {
        self.pending = pending
        self.paid = paid
        self.month = month
        self.completed = completed
        self.payoutBank = payoutBank
        self.payoutPhone = payoutPhone
        self.recent = recent
    }
}
