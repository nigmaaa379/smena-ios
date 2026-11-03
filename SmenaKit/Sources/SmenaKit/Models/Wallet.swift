import Foundation

/// Для чего сохранён способ: оплата смен (работодатель) или выплаты (исполнитель).
public enum MethodPurpose: String, Codable, Sendable, Hashable {
    case payment
    case payout
}

public enum MethodType: String, Codable, Sendable, Hashable {
    case card
    case sbp
}

public enum MethodStatus: String, Codable, Sendable, Hashable {
    /// Карту ещё подтверждают на странице платёжного партнёра.
    case pending
    case active
}

/// Сохранённая карта или номер для СБП. Полный номер карты и токен провайдера сервер не отдаёт.
public struct PaymentMethod: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var purpose: MethodPurpose
    public var type: MethodType
    public var status: MethodStatus
    public var title: String
    public var cardLast4: String?
    public var cardType: String?
    public var bank: String?
    public var phoneMasked: String?
    public var isDefault: Bool
    /// Страница подтверждения карты у платёжного партнёра — пока карта не подтверждена.
    public var confirmationUrl: String?
    public var createdAt: Date?

    public init(id: Int, purpose: MethodPurpose, type: MethodType, status: MethodStatus = .active, title: String,
                cardLast4: String? = nil, cardType: String? = nil, bank: String? = nil, phoneMasked: String? = nil,
                isDefault: Bool = false, confirmationUrl: String? = nil, createdAt: Date? = nil) {
        self.id = id
        self.purpose = purpose
        self.type = type
        self.status = status
        self.title = title
        self.cardLast4 = cardLast4
        self.cardType = cardType
        self.bank = bank
        self.phoneMasked = phoneMasked
        self.isDefault = isDefault
        self.confirmationUrl = confirmationUrl
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        purpose = try c.decode(MethodPurpose.self, forKey: .purpose)
        type = try c.decode(MethodType.self, forKey: .type)
        // Незнакомый статус (новая версия сервера) — считаем способ неготовым к использованию.
        status = try c.decodeIfPresent(String.self, forKey: .status).map { MethodStatus(rawValue: $0) ?? .pending } ?? .active
        title = try c.decode(String.self, forKey: .title)
        cardLast4 = try c.decodeIfPresent(String.self, forKey: .cardLast4)
        cardType = try c.decodeIfPresent(String.self, forKey: .cardType)
        bank = try c.decodeIfPresent(String.self, forKey: .bank)
        phoneMasked = try c.decodeIfPresent(String.self, forKey: .phoneMasked)
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        confirmationUrl = try c.decodeIfPresent(String.self, forKey: .confirmationUrl)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
    }

    public var isActive: Bool { status == .active }
}

public enum TransactionKind: String, Codable, Sendable, Hashable {
    case payout
    case shiftPayment = "shift_payment"
    case refund
    case topup
    /// Оплата тарифа компании.
    case subscription
    /// Перевод исполнителя в штат (или возврат платы).
    case hire
    /// Новый вид операции, которого приложение ещё не знает (показываем название и сумму с сервера).
    case other

    public init(from decoder: Decoder) throws {
        self = TransactionKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

public enum TransactionStatus: String, Codable, Sendable, Hashable {
    case pending
    case held
    case done
    case failed
    case cancelled

    public init(from decoder: Decoder) throws {
        self = TransactionStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .pending
    }
}

/// Операция в истории кошелька: выплата, оплата смены, возврат, пополнение. Сумма со знаком.
public struct WalletTransaction: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var kind: TransactionKind
    public var title: String
    public var amount: Int
    public var status: TransactionStatus
    public var statusTitle: String
    public var at: Date
    public var shiftId: Int?
    public var methodTitle: String?
    public var error: String?

    public init(id: String, kind: TransactionKind = .other, title: String, amount: Int, status: TransactionStatus = .pending,
                statusTitle: String = "", at: Date, shiftId: Int? = nil, methodTitle: String? = nil, error: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.amount = amount
        self.status = status
        self.statusTitle = statusTitle
        self.at = at
        self.shiftId = shiftId
        self.methodTitle = methodTitle
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decodeIfPresent(TransactionKind.self, forKey: .kind) ?? .other
        title = try c.decode(String.self, forKey: .title)
        amount = try c.decode(Int.self, forKey: .amount)
        status = try c.decodeIfPresent(TransactionStatus.self, forKey: .status) ?? .pending
        statusTitle = try c.decodeIfPresent(String.self, forKey: .statusTitle) ?? ""
        at = try c.decode(Date.self, forKey: .at)
        shiftId = try c.decodeIfPresent(Int.self, forKey: .shiftId)
        methodTitle = try c.decodeIfPresent(String.self, forKey: .methodTitle)
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

public enum TopupStatus: String, Codable, Sendable, Hashable {
    case awaiting
    case paid
    case cancelled
}

/// Получатель платежа по счёту — номинальный счёт сервиса.
public struct InvoiceRecipient: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var inn: String
    public var kpp: String
    public var account: String
    public var bik: String
    public var bank: String
    public var corr: String

    public init(name: String, inn: String, kpp: String = "", account: String, bik: String, bank: String, corr: String = "") {
        self.name = name
        self.inn = inn
        self.kpp = kpp
        self.account = account
        self.bik = bik
        self.bank = bank
        self.corr = corr
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        inn = try c.decode(String.self, forKey: .inn)
        kpp = try c.decodeIfPresent(String.self, forKey: .kpp) ?? ""
        account = try c.decode(String.self, forKey: .account)
        bik = try c.decode(String.self, forKey: .bik)
        bank = try c.decode(String.self, forKey: .bank)
        corr = try c.decodeIfPresent(String.self, forKey: .corr) ?? ""
    }
}

public struct InvoicePayer: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var inn: String
    public var kpp: String?

    public init(name: String, inn: String, kpp: String? = nil) {
        self.name = name
        self.inn = inn
        self.kpp = kpp
    }
}

public struct Invoice: Codable, Sendable, Equatable, Hashable {
    /// `nil` — реквизиты получателя на сервере не настроены.
    public var recipient: InvoiceRecipient?
    public var purpose: String
    public var payer: InvoicePayer?

    public init(recipient: InvoiceRecipient? = nil, purpose: String, payer: InvoicePayer? = nil) {
        self.recipient = recipient
        self.purpose = purpose
        self.payer = payer
    }
}

/// Пополнение баланса компании по счёту: компания платит со своего расчётного счёта, поддержка зачисляет.
public struct Topup: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var number: String
    public var amount: Int
    public var status: TopupStatus
    public var createdAt: Date
    public var paidAt: Date?
    public var invoice: Invoice
    /// Счёт в PDF (`GET /documents/{id}`); `nil` — старый сервер.
    public var documentId: Int?

    public init(id: Int, number: String, amount: Int, status: TopupStatus, createdAt: Date, paidAt: Date? = nil, invoice: Invoice,
                documentId: Int? = nil) {
        self.id = id
        self.number = number
        self.amount = amount
        self.status = status
        self.createdAt = createdAt
        self.paidAt = paidAt
        self.invoice = invoice
        self.documentId = documentId
    }
}

/// Деньги исполнителя: гарантировано по будущим сменам, к выплате, выплачено.
public struct WorkerSummary: Codable, Sendable, Equatable, Hashable {
    public var guaranteed: Int
    public var pending: Int
    public var paid: Int
    public var month: Int
    public var completed: Int
    /// Выплаты, которые не прошли (например, банк отклонил перевод).
    public var failed: Int

    public init(guaranteed: Int = 0, pending: Int = 0, paid: Int = 0, month: Int = 0, completed: Int = 0, failed: Int = 0) {
        self.guaranteed = guaranteed
        self.pending = pending
        self.paid = paid
        self.month = month
        self.completed = completed
        self.failed = failed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guaranteed = try c.decodeIfPresent(Int.self, forKey: .guaranteed) ?? 0
        pending = try c.decodeIfPresent(Int.self, forKey: .pending) ?? 0
        paid = try c.decodeIfPresent(Int.self, forKey: .paid) ?? 0
        month = try c.decodeIfPresent(Int.self, forKey: .month) ?? 0
        completed = try c.decodeIfPresent(Int.self, forKey: .completed) ?? 0
        failed = try c.decodeIfPresent(Int.self, forKey: .failed) ?? 0
    }
}

/// Баланс компании: свободно, зарезервировано под оплаченные смены, ждёт поступления по счетам.
public struct EmployerBalance: Codable, Sendable, Equatable, Hashable {
    public var available: Int
    public var reserved: Int
    public var awaiting: Int

    public init(available: Int = 0, reserved: Int = 0, awaiting: Int = 0) {
        self.available = available
        self.reserved = reserved
        self.awaiting = awaiting
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = try c.decodeIfPresent(Int.self, forKey: .available) ?? 0
        reserved = try c.decodeIfPresent(Int.self, forKey: .reserved) ?? 0
        awaiting = try c.decodeIfPresent(Int.self, forKey: .awaiting) ?? 0
    }
}

public enum WalletRole: String, Codable, Sendable, Hashable {
    case worker
    case employer
}

/// Ответ `GET /wallet`: у исполнителя — выплаты, у компании — баланс, карты и счета.
public struct Wallet: Codable, Sendable, Equatable {
    public var role: WalletRole
    public var summary: WorkerSummary?
    public var balance: EmployerBalance?
    public var payoutMethods: [PaymentMethod]
    public var paymentMethods: [PaymentMethod]
    public var canAddCard: Bool
    public var canTopup: Bool
    public var topupMin: Int
    public var topups: [Topup]
    public var transactions: [WalletTransaction]

    public init(role: WalletRole, summary: WorkerSummary? = nil, balance: EmployerBalance? = nil,
                payoutMethods: [PaymentMethod] = [], paymentMethods: [PaymentMethod] = [], canAddCard: Bool = false,
                canTopup: Bool = false, topupMin: Int = 1000, topups: [Topup] = [], transactions: [WalletTransaction] = []) {
        self.role = role
        self.summary = summary
        self.balance = balance
        self.payoutMethods = payoutMethods
        self.paymentMethods = paymentMethods
        self.canAddCard = canAddCard
        self.canTopup = canTopup
        self.topupMin = topupMin
        self.topups = topups
        self.transactions = transactions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decode(WalletRole.self, forKey: .role)
        summary = try c.decodeIfPresent(WorkerSummary.self, forKey: .summary)
        balance = try c.decodeIfPresent(EmployerBalance.self, forKey: .balance)
        payoutMethods = try c.decodeIfPresent([PaymentMethod].self, forKey: .payoutMethods) ?? []
        paymentMethods = try c.decodeIfPresent([PaymentMethod].self, forKey: .paymentMethods) ?? []
        canAddCard = try c.decodeIfPresent(Bool.self, forKey: .canAddCard) ?? false
        canTopup = try c.decodeIfPresent(Bool.self, forKey: .canTopup) ?? false
        topupMin = try c.decodeIfPresent(Int.self, forKey: .topupMin) ?? 1000
        topups = try c.decodeIfPresent([Topup].self, forKey: .topups) ?? []
        transactions = try c.decodeIfPresent([WalletTransaction].self, forKey: .transactions) ?? []
    }

    public var isWorker: Bool { role == .worker }
    /// Способы своей роли: выплаты исполнителя или карты компании.
    public var methods: [PaymentMethod] { isWorker ? payoutMethods : paymentMethods }
    public var activeCards: [PaymentMethod] { paymentMethods.filter { $0.isActive && $0.type == .card } }
}

/// Ответ `POST /wallet/payout-methods/card`: карту вводят на странице по `url` (виджет платёжного партнёра).
public struct CardLink: Codable, Sendable, Equatable {
    public var method: PaymentMethod
    public var url: String?
    public var expiresAt: Date?

    public init(method: PaymentMethod, url: String? = nil, expiresAt: Date? = nil) {
        self.method = method
        self.url = url
        self.expiresAt = expiresAt
    }
}

/// Что включено в кошельке на сервере (`meta.wallet`).
public struct WalletMeta: Codable, Sendable, Equatable {
    public var cards: Bool
    public var topups: Bool
    public var topupMin: Int
    public var sbp: Bool

    public init(cards: Bool = false, topups: Bool = false, topupMin: Int = 1000, sbp: Bool = true) {
        self.cards = cards
        self.topups = topups
        self.topupMin = topupMin
        self.sbp = sbp
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cards = try c.decodeIfPresent(Bool.self, forKey: .cards) ?? false
        topups = try c.decodeIfPresent(Bool.self, forKey: .topups) ?? false
        topupMin = try c.decodeIfPresent(Int.self, forKey: .topupMin) ?? 1000
        sbp = try c.decodeIfPresent(Bool.self, forKey: .sbp) ?? true
    }
}

/// Чем оплатить смену.
public enum FundingSource: String, Codable, Sendable, Hashable {
    /// Картой или СБП на странице платёжного партнёра.
    case checkout
    /// Сохранённой картой.
    case card
    /// С баланса компании.
    case balance
}
