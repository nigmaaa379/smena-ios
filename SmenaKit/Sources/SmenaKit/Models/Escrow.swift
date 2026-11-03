import Foundation

// Безопасная сделка: работодатель оплачивает смену заранее, деньги хранятся у платёжного партнёра
// и уходят исполнителю по СБП после подтверждения смены. Спор замораживает оплату до решения поддержки.

/// Оплата смены работодателем.
public enum FundingStatus: String, Codable, Sendable {
    case unfunded
    case pending
    case funded
    case settled
}

/// Блок `funding` смены — приходит только владельцу.
public struct Funding: Codable, Sendable, Equatable, Hashable {
    public var required: Bool
    public var status: FundingStatus
    public var amount: Int
    public var fee: Int
    public var total: Int
    /// Страница оплаты у платёжного партнёра — пока платёж ожидает оплаты.
    public var confirmationUrl: String?
    public var paidAt: Date?
    public var refundedAmount: Int?
    /// Чем оплачена (или оплачивается) смена: страница оплаты, сохранённая карта, баланс компании.
    public var source: FundingSource?
    /// Расшифровка цены: выплаты, комиссия, опции и НДС. Старый сервер не присылает.
    public var breakdown: PriceBreakdown?
    /// Итог после смены: комиссия только по тем, кто вышел.
    public var charged: PriceBreakdown?
    /// Сколько сервис взял фактически (с НДС), когда расчёт по смене закрыт.
    public var feeCharged: Int?

    public init(required: Bool = false, status: FundingStatus = .unfunded, amount: Int = 0, fee: Int = 0, total: Int = 0,
                confirmationUrl: String? = nil, paidAt: Date? = nil, refundedAmount: Int? = nil, source: FundingSource? = nil,
                breakdown: PriceBreakdown? = nil, charged: PriceBreakdown? = nil, feeCharged: Int? = nil) {
        self.required = required
        self.status = status
        self.amount = amount
        self.fee = fee
        self.total = total
        self.confirmationUrl = confirmationUrl
        self.paidAt = paidAt
        self.refundedAmount = refundedAmount
        self.source = source
        self.breakdown = breakdown
        self.charged = charged
        self.feeCharged = feeCharged
    }
}

/// Ответ `GET/POST /shifts/{id}/funding`: статус оплаты и смена после него.
public struct FundingState: Decodable, Sendable, Equatable {
    public var funding: Funding
    public var shift: Shift

    public init(funding: Funding, shift: Shift) {
        self.funding = funding
        self.shift = shift
    }

    private enum CodingKeys: String, CodingKey { case shift }

    public init(from decoder: Decoder) throws {
        funding = try Funding(from: decoder)
        shift = try decoder.container(keyedBy: CodingKeys.self).decode(Shift.self, forKey: .shift)
    }
}

/// Деньги по одной записи.
public enum EscrowStatus: String, Codable, Sendable {
    /// Зарезервированы у платёжного партнёра до подтверждения смены.
    case held
    /// Заморожены спором.
    case disputed
    /// Начислены исполнителю, выплата в пути.
    case released
    case paid
    /// Возвращены работодателю по решению спора.
    case refunded
    /// Запись не состоялась — доля вернётся работодателю.
    case returned
}

public struct BookingEscrow: Codable, Sendable, Equatable, Hashable {
    public var status: EscrowStatus
    public var amount: Int
    public var releaseAt: Date?
    public var payoutStatus: PayoutStatus?
    public var payoutError: String?

    public init(status: EscrowStatus, amount: Int, releaseAt: Date? = nil, payoutStatus: PayoutStatus? = nil,
                payoutError: String? = nil) {
        self.status = status
        self.amount = amount
        self.releaseAt = releaseAt
        self.payoutStatus = payoutStatus
        self.payoutError = payoutError
    }
}

public enum DisputeParty: String, Codable, Sendable {
    case worker
    case employer
}

public enum DisputeStatus: String, Codable, Sendable {
    case open
    case resolved
}

public enum DisputeResolution: String, Codable, Sendable {
    case worker
    case employer
    case split
}

public struct Dispute: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var bookingId: Int
    public var openedBy: DisputeParty
    public var reason: String
    public var reasonTitle: String
    public var comment: String
    public var status: DisputeStatus
    public var resolution: DisputeResolution?
    public var workerAmount: Int?
    public var resolutionComment: String?
    public var createdAt: Date
    public var resolvedAt: Date?

    public init(id: Int, bookingId: Int, openedBy: DisputeParty, reason: String, reasonTitle: String, comment: String,
                status: DisputeStatus = .open, resolution: DisputeResolution? = nil, workerAmount: Int? = nil,
                resolutionComment: String? = nil, createdAt: Date, resolvedAt: Date? = nil) {
        self.id = id
        self.bookingId = bookingId
        self.openedBy = openedBy
        self.reason = reason
        self.reasonTitle = reasonTitle
        self.comment = comment
        self.status = status
        self.resolution = resolution
        self.workerAmount = workerAmount
        self.resolutionComment = resolutionComment
        self.createdAt = createdAt
        self.resolvedAt = resolvedAt
    }
}

/// Ответ `POST /bookings/{id}/dispute`.
public struct DisputeOpened: Codable, Sendable, Equatable {
    public var dispute: Dispute
    public var escrow: BookingEscrow?
    public var canDispute: Bool
    public var bookingId: Int
    public var bookingStatus: BookingStatus

    public init(dispute: Dispute, escrow: BookingEscrow?, canDispute: Bool, bookingId: Int, bookingStatus: BookingStatus) {
        self.dispute = dispute
        self.escrow = escrow
        self.canDispute = canDispute
        self.bookingId = bookingId
        self.bookingStatus = bookingStatus
    }
}

public struct DisputeReason: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var code: String
    public var title: String
    public var id: String { code }

    public init(code: String, title: String) {
        self.code = code
        self.title = title
    }
}

public struct DisputeReasons: Codable, Sendable, Equatable {
    public var worker: [DisputeReason]
    public var employer: [DisputeReason]

    public init(worker: [DisputeReason] = [], employer: [DisputeReason] = []) {
        self.worker = worker
        self.employer = employer
    }
}

/// Настройки безопасной сделки из `/meta`.
public struct EscrowRules: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var required: Bool
    public var feePct: Int
    public var autoReleaseH: Int
    public var disputeWindowH: Int
    public var commentMin: Int
    public var commentMax: Int

    public init(enabled: Bool = false, required: Bool = false, feePct: Int = 0, autoReleaseH: Int = 24,
                disputeWindowH: Int = 72, commentMin: Int = 10, commentMax: Int = 1000) {
        self.enabled = enabled
        self.required = required
        self.feePct = feePct
        self.autoReleaseH = autoReleaseH
        self.disputeWindowH = disputeWindowH
        self.commentMin = commentMin
        self.commentMax = commentMax
    }
}

public struct DisputeBooking: Codable, Sendable, Equatable, Hashable {
    public var id: Int
    public var status: BookingStatus
    public var checkinAt: Date?
    public var checkoutAt: Date?

    public init(id: Int, status: BookingStatus, checkinAt: Date? = nil, checkoutAt: Date? = nil) {
        self.id = id
        self.status = status
        self.checkinAt = checkinAt
        self.checkoutAt = checkoutAt
    }
}

public struct DisputeShift: Codable, Sendable, Equatable, Hashable {
    public var id: Int
    public var title: String
    public var city: String
    public var address: String
    public var startsAt: Date
    public var endsAt: Date
    public var pay: Int
    public var funded: Bool

    public init(id: Int, title: String, city: String, address: String, startsAt: Date, endsAt: Date, pay: Int,
                funded: Bool) {
        self.id = id
        self.title = title
        self.city = city
        self.address = address
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.pay = pay
        self.funded = funded
    }
}

public struct DisputeParticipant: Codable, Sendable, Equatable, Hashable {
    public var id: Int64
    public var name: String
    public var phone: String

    public init(id: Int64, name: String, phone: String) {
        self.id = id
        self.name = name
        self.phone = phone
    }
}

/// Спор для администратора: суть, смена, обе стороны.
public struct AdminDispute: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public var dispute: Dispute
    public var booking: DisputeBooking
    public var shift: DisputeShift
    public var worker: DisputeParticipant?
    public var employer: DisputeParticipant?
    public var id: Int { dispute.id }

    public init(dispute: Dispute, booking: DisputeBooking, shift: DisputeShift, worker: DisputeParticipant?,
                employer: DisputeParticipant?) {
        self.dispute = dispute
        self.booking = booking
        self.shift = shift
        self.worker = worker
        self.employer = employer
    }

    private enum CodingKeys: String, CodingKey { case booking, shift, worker, employer }

    public init(from decoder: Decoder) throws {
        dispute = try Dispute(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        booking = try container.decode(DisputeBooking.self, forKey: .booking)
        shift = try container.decode(DisputeShift.self, forKey: .shift)
        worker = try container.decodeIfPresent(DisputeParticipant.self, forKey: .worker)
        employer = try container.decodeIfPresent(DisputeParticipant.self, forKey: .employer)
    }
}

public enum DisputeScope: String, Sendable {
    case open
    case resolved
    case all
}

public struct AdminDisputes: Sendable, Equatable {
    public var items: [AdminDispute]
    public var open: Int

    public init(items: [AdminDispute], open: Int) {
        self.items = items
        self.open = open
    }
}
