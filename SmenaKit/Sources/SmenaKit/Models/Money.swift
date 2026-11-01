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
    /// Почему автоматическая выплата ещё не прошла (например, не указан банк).
    public var error: String?

    public init(id: Int, amount: Int, status: PayoutStatus, createdAt: Date, paidAt: Date? = nil, shift: PayoutShift,
                error: String? = nil) {
        self.id = id
        self.amount = amount
        self.status = status
        self.createdAt = createdAt
        self.paidAt = paidAt
        self.shift = shift
        self.error = error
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
    /// Оплата предстоящих смен, которую работодатели уже внесли.
    public var guaranteed: Int?

    public init(pending: Int, paid: Int, month: Int, completed: Int, payoutBank: String?, payoutPhone: String,
                recent: [Payout], guaranteed: Int = 0) {
        self.pending = pending
        self.paid = paid
        self.month = month
        self.completed = completed
        self.payoutBank = payoutBank
        self.payoutPhone = payoutPhone
        self.recent = recent
        self.guaranteed = guaranteed
    }
}
