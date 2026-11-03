import Foundation

// Бизнес-модель (`services/pricing.py` сервера): тарифы компаний, опции смены, своя команда,
// перевод в штат и уровни исполнителей. Проценты — от оплаты исполнителю, цены тарифов — без НДС.

extension KeyedDecodingContainer {
    /// Значение по ключу или `fallback`, если ключа нет или пришёл `null`.
    func value<T: Decodable>(_ key: Key, or fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}

/// Тариф компании.
public struct Tariff: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var code: String
    public var title: String
    /// ₽ за 30 дней без НДС; у «Бизнеса» — за каждую точку.
    public var monthly: Int
    public var monthlyWithVat: Int
    public var perPoint: Bool
    public var maxPoints: Int
    /// Комиссия за смену новой пары (первые смены исполнителя у компании).
    public var newPct: Double
    /// Комиссия за смену своей команды.
    public var teamPct: Double
    public var guaranteePct: Double
    public var guaranteeIncluded: Bool
    public var hireFee: Int
    public var audience: String

    public init(code: String, title: String, monthly: Int = 0, monthlyWithVat: Int? = nil, perPoint: Bool = false,
                maxPoints: Int = 1, newPct: Double = 0, teamPct: Double = 0, guaranteePct: Double = 0,
                guaranteeIncluded: Bool = false, hireFee: Int = 0, audience: String = "") {
        self.code = code
        self.title = title
        self.monthly = monthly
        self.monthlyWithVat = monthlyWithVat ?? monthly
        self.perPoint = perPoint
        self.maxPoints = maxPoints
        self.newPct = newPct
        self.teamPct = teamPct
        self.guaranteePct = guaranteePct
        self.guaranteeIncluded = guaranteeIncluded
        self.hireFee = hireFee
        self.audience = audience
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        title = try c.value(.title, or: code)
        monthly = try c.value(.monthly, or: 0)
        monthlyWithVat = try c.value(.monthlyWithVat, or: monthly)
        perPoint = try c.value(.perPoint, or: false)
        maxPoints = try c.value(.maxPoints, or: 1)
        newPct = try c.value(.newPct, or: 0)
        teamPct = try c.value(.teamPct, or: 0)
        guaranteePct = try c.value(.guaranteePct, or: 0)
        guaranteeIncluded = try c.value(.guaranteeIncluded, or: false)
        hireFee = try c.value(.hireFee, or: 0)
        audience = try c.value(.audience, or: "")
    }

    public var id: String { code }
    public var isFree: Bool { monthly == 0 }

    /// Цена за период без НДС: у тарифа «за точку» — умножается на число точек.
    public func price(points: Int = 1) -> Int { monthly * (perPoint ? max(points, 1) : 1) }
}

public struct PricingExtras: Codable, Sendable, Equatable, Hashable {
    public var instantPayoutPct: Double
    public var urgentFee: Int
    public var insuranceFee: Int

    public init(instantPayoutPct: Double = 1, urgentFee: Int = 199, insuranceFee: Int = 29) {
        self.instantPayoutPct = instantPayoutPct
        self.urgentFee = urgentFee
        self.insuranceFee = insuranceFee
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        instantPayoutPct = try c.value(.instantPayoutPct, or: 1)
        urgentFee = try c.value(.urgentFee, or: 199)
        insuranceFee = try c.value(.insuranceFee, or: 29)
    }
}

/// Модель цен из `meta.pricing`: `mode = tariffs` — тарифы и опции, `flat` — одна комиссия `escrow.fee_pct`.
public struct PricingInfo: Codable, Sendable, Equatable {
    public var mode: String
    public var vatPct: Double
    public var newPairShifts: Int
    public var freeHireHours: Int
    public var periodDays: Int
    public var tariffs: [Tariff]
    public var extras: PricingExtras
    /// Обычная выплата уходит через столько часов, мгновенная — сразу.
    public var payoutDelayH: Int
    /// Первые минуты новую смену видят только своя команда и «Надёжные».
    public var earlyAccessMin: Int
    public var contactsBeforeH: Int

    public init(mode: String = "flat", vatPct: Double = 0, newPairShifts: Int = 3, freeHireHours: Int = 300,
                periodDays: Int = 30, tariffs: [Tariff] = [], extras: PricingExtras = PricingExtras(),
                payoutDelayH: Int = 0, earlyAccessMin: Int = 0, contactsBeforeH: Int = 2) {
        self.mode = mode
        self.vatPct = vatPct
        self.newPairShifts = newPairShifts
        self.freeHireHours = freeHireHours
        self.periodDays = periodDays
        self.tariffs = tariffs
        self.extras = extras
        self.payoutDelayH = payoutDelayH
        self.earlyAccessMin = earlyAccessMin
        self.contactsBeforeH = contactsBeforeH
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.value(.mode, or: "flat")
        vatPct = try c.value(.vatPct, or: 0)
        newPairShifts = try c.value(.newPairShifts, or: 3)
        freeHireHours = try c.value(.freeHireHours, or: 300)
        periodDays = try c.value(.periodDays, or: 30)
        tariffs = try c.value(.tariffs, or: [])
        extras = try c.value(.extras, or: PricingExtras())
        payoutDelayH = try c.value(.payoutDelayH, or: 0)
        earlyAccessMin = try c.value(.earlyAccessMin, or: 0)
        contactsBeforeH = try c.value(.contactsBeforeH, or: 2)
    }

    public var enabled: Bool { mode == "tariffs" && !tariffs.isEmpty }

    public func tariff(_ code: String?) -> Tariff? { tariffs.first { $0.code == code } ?? tariffs.first }
}

/// Подписка компании: текущий тариф, оплаченный период и тариф со следующего периода.
public struct Subscription: Codable, Sendable, Equatable {
    public var tariff: String
    public var title: String
    public var points: Int
    public var until: Date?
    public var next: String?
    public var nextTitle: String?
    public var price: Int
    public var priceWithVat: Int
    public var newPct: Double
    public var teamPct: Double
    public var guaranteePct: Double
    public var guaranteeIncluded: Bool
    public var hireFee: Int

    public init(tariff: String = "start", title: String = "Старт", points: Int = 1, until: Date? = nil,
                next: String? = nil, nextTitle: String? = nil, price: Int = 0, priceWithVat: Int = 0,
                newPct: Double = 0, teamPct: Double = 0, guaranteePct: Double = 0, guaranteeIncluded: Bool = false,
                hireFee: Int = 0) {
        self.tariff = tariff
        self.title = title
        self.points = points
        self.until = until
        self.next = next
        self.nextTitle = nextTitle
        self.price = price
        self.priceWithVat = priceWithVat
        self.newPct = newPct
        self.teamPct = teamPct
        self.guaranteePct = guaranteePct
        self.guaranteeIncluded = guaranteeIncluded
        self.hireFee = hireFee
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tariff = try c.value(.tariff, or: "start")
        title = try c.value(.title, or: "Старт")
        points = try c.value(.points, or: 1)
        until = try c.decodeIfPresent(Date.self, forKey: .until)
        next = try c.decodeIfPresent(String.self, forKey: .next)
        nextTitle = try c.decodeIfPresent(String.self, forKey: .nextTitle)
        price = try c.value(.price, or: 0)
        priceWithVat = try c.value(.priceWithVat, or: price)
        newPct = try c.value(.newPct, or: 0)
        teamPct = try c.value(.teamPct, or: 0)
        guaranteePct = try c.value(.guaranteePct, or: 0)
        guaranteeIncluded = try c.value(.guaranteeIncluded, or: false)
        hireFee = try c.value(.hireFee, or: 0)
    }
}

/// `GET /api/v1/tariffs`: тарифы, текущая подписка и баланс, из которого она оплачивается.
public struct TariffsState: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var vatPct: Double
    public var newPairShifts: Int
    public var freeHireHours: Int
    public var periodDays: Int
    public var tariffs: [Tariff]
    public var extras: PricingExtras
    public var current: Subscription
    public var balance: Int
    /// Сколько списано при смене тарифа (только в ответе `POST /tariff`).
    public var charged: Int?
    /// Автопродление с карты; старый сервер не присылает — продление только с баланса.
    public var autopay: Autopay

    public init(enabled: Bool = false, vatPct: Double = 0, newPairShifts: Int = 3, freeHireHours: Int = 300,
                periodDays: Int = 30, tariffs: [Tariff] = [], extras: PricingExtras = PricingExtras(),
                current: Subscription = Subscription(), balance: Int = 0, charged: Int? = nil,
                autopay: Autopay = Autopay()) {
        self.enabled = enabled
        self.vatPct = vatPct
        self.newPairShifts = newPairShifts
        self.freeHireHours = freeHireHours
        self.periodDays = periodDays
        self.tariffs = tariffs
        self.extras = extras
        self.current = current
        self.balance = balance
        self.charged = charged
        self.autopay = autopay
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.value(.enabled, or: false)
        vatPct = try c.value(.vatPct, or: 0)
        newPairShifts = try c.value(.newPairShifts, or: 3)
        freeHireHours = try c.value(.freeHireHours, or: 300)
        periodDays = try c.value(.periodDays, or: 30)
        tariffs = try c.value(.tariffs, or: [])
        extras = try c.value(.extras, or: PricingExtras())
        current = try c.value(.current, or: Subscription())
        balance = try c.value(.balance, or: 0)
        charged = try c.decodeIfPresent(Int.self, forKey: .charged)
        autopay = try c.value(.autopay, or: Autopay())
    }
}

/// Карта компании, с которой продлевается тариф.
public struct AutopayCard: Codable, Sendable, Equatable, Hashable {
    public var id: Int
    public var title: String

    public init(id: Int, title: String = "") {
        self.id = id
        self.title = title
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = try c.value(.title, or: "")
    }
}

/// Автопродление тарифа: в конце периода сервер списывает с баланса, а если не хватает — с сохранённой карты.
/// `available` — на сервере подключены тарифы и оплата картой.
public struct Autopay: Codable, Sendable, Equatable {
    public var available: Bool
    public var enabled: Bool
    public var card: AutopayCard?
    public var order: String

    /// Включено и есть карта — тариф не прервётся, даже если на балансе не хватит.
    public var isActive: Bool { enabled && card != nil }

    public init(available: Bool = false, enabled: Bool = false, card: AutopayCard? = nil, order: String = "balance_then_card") {
        self.available = available
        self.enabled = enabled
        self.card = card
        self.order = order
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = try c.value(.available, or: false)
        enabled = try c.value(.enabled, or: false)
        card = try c.decodeIfPresent(AutopayCard.self, forKey: .card)
        order = try c.value(.order, or: "balance_then_card")
    }
}

/// `POST /api/v1/tariffs/preview`: сколько спишется с баланса при переходе (с НДС).
public struct TariffPreview: Codable, Sendable, Equatable {
    public var tariff: String
    public var points: Int
    public var charge: Int
    public var balance: Int

    public init(tariff: String, points: Int = 1, charge: Int = 0, balance: Int = 0) {
        self.tariff = tariff
        self.points = points
        self.charge = charge
        self.balance = balance
    }
}

/// Расшифровка цены смены: выплаты исполнителям и услуги сервиса (`fee` — с НДС).
public struct PriceBreakdown: Codable, Sendable, Equatable, Hashable {
    public var amount: Int
    public var commission: Int
    public var commissionPct: Double
    public var guarantee: Int
    public var urgent: Int
    public var insurance: Int
    public var vat: Int
    public var fee: Int
    public var total: Int
    public var teamOnly: Bool

    public init(amount: Int = 0, commission: Int = 0, commissionPct: Double = 0, guarantee: Int = 0, urgent: Int = 0,
                insurance: Int = 0, vat: Int = 0, fee: Int? = nil, total: Int? = nil, teamOnly: Bool = false) {
        self.amount = amount
        self.commission = commission
        self.commissionPct = commissionPct
        self.guarantee = guarantee
        self.urgent = urgent
        self.insurance = insurance
        self.vat = vat
        let fee = fee ?? commission + guarantee + urgent + insurance + vat
        self.fee = fee
        self.total = total ?? amount + fee
        self.teamOnly = teamOnly
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(amount: try c.value(.amount, or: 0), commission: try c.value(.commission, or: 0),
                  commissionPct: try c.value(.commissionPct, or: 0), guarantee: try c.value(.guarantee, or: 0),
                  urgent: try c.value(.urgent, or: 0), insurance: try c.value(.insurance, or: 0),
                  vat: try c.value(.vat, or: 0), fee: try c.decodeIfPresent(Int.self, forKey: .fee),
                  total: try c.decodeIfPresent(Int.self, forKey: .total), teamOnly: try c.value(.teamOnly, or: false))
    }
}

/// `POST /api/v1/shifts/quote`: цена смены с опциями до публикации.
public struct ShiftQuote: Codable, Sendable, Equatable {
    public var breakdown: PriceBreakdown
    public var tariff: String
    public var guaranteeIncluded: Bool

    public init(breakdown: PriceBreakdown, tariff: String = "start", guaranteeIncluded: Bool = false) {
        self.breakdown = breakdown
        self.tariff = tariff
        self.guaranteeIncluded = guaranteeIncluded
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        breakdown = try c.decode(PriceBreakdown.self, forKey: .breakdown)
        tariff = try c.value(.tariff, or: "start")
        guaranteeIncluded = try c.value(.guaranteeIncluded, or: false)
    }
}

public enum TeamSource: String, Codable, Sendable {
    /// Компания пригласила сама по коду — сразу ставка команды.
    case invite
    /// Вступил по коду, но познакомились через сервис.
    case platform
    /// Попал в команду сам после первых смен у компании.
    case auto
}

public enum MemberStatus: String, Codable, Sendable {
    case active
    case hired
}

public enum HireStatus: String, Codable, Sendable {
    case pending
    case accepted
    case declined
    case cancelled
    case expired
}

public enum LevelCode: String, Codable, Sendable {
    case new
    case regular
    case reliable
}

public struct PartyRef: Codable, Sendable, Equatable, Hashable {
    public var id: Int64
    public var name: String

    public init(id: Int64, name: String) {
        self.id = id
        self.name = name
    }
}

/// Предложение компании перейти в штат: плата списана с баланса и вернётся, если исполнитель откажется.
public struct HireOffer: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var status: HireStatus
    public var fee: Int
    public var hours: Double
    public var message: String
    public var createdAt: Date
    public var decidedAt: Date?
    public var employer: PartyRef?
    public var worker: PartyRef?

    public init(id: Int, status: HireStatus = .pending, fee: Int = 0, hours: Double = 0, message: String = "",
                createdAt: Date, decidedAt: Date? = nil, employer: PartyRef? = nil, worker: PartyRef? = nil) {
        self.id = id
        self.status = status
        self.fee = fee
        self.hours = hours
        self.message = message
        self.createdAt = createdAt
        self.decidedAt = decidedAt
        self.employer = employer
        self.worker = worker
    }
}

public struct TeamWorker: Codable, Sendable, Equatable, Hashable {
    public var id: Int64
    public var name: String
    public var phone: String?
    public var rating: Double?
    public var ratingCount: Int?
    public var level: LevelCode?

    public init(id: Int64, name: String, phone: String = "", rating: Double? = nil, ratingCount: Int = 0,
                level: LevelCode? = nil) {
        self.id = id
        self.name = name
        self.phone = phone
        self.rating = rating
        self.ratingCount = ratingCount
        self.level = level
    }
}

/// Исполнитель своей команды компании.
public struct TeamMember: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var worker: TeamWorker
    public var source: TeamSource
    public var status: MemberStatus
    public var since: Date
    public var completed: Int
    public var hours: Double
    /// Смены этого исполнителя уже идут по ставке своей команды.
    public var teamRate: Bool
    public var newPairLeft: Int
    /// Плата за перевод в штат с НДС; 0 — бесплатно.
    public var hireFee: Int
    public var freeHireHoursLeft: Double
    public var offer: HireOffer?

    public init(worker: TeamWorker, source: TeamSource = .auto, status: MemberStatus = .active, since: Date,
                completed: Int = 0, hours: Double = 0, teamRate: Bool = false, newPairLeft: Int = 0, hireFee: Int = 0,
                freeHireHoursLeft: Double = 0, offer: HireOffer? = nil) {
        self.worker = worker
        self.source = source
        self.status = status
        self.since = since
        self.completed = completed
        self.hours = hours
        self.teamRate = teamRate
        self.newPairLeft = newPairLeft
        self.hireFee = hireFee
        self.freeHireHoursLeft = freeHireHoursLeft
        self.offer = offer
    }

    public var id: Int64 { worker.id }
}

/// `GET /api/v1/team`: код приглашения и состав.
public struct Team: Codable, Sendable, Equatable {
    public var code: String
    public var inviteUrl: String
    public var teamPct: Double?
    public var newPct: Double?
    public var members: [TeamMember]

    public init(code: String, inviteUrl: String = "", teamPct: Double? = nil, newPct: Double? = nil,
                members: [TeamMember] = []) {
        self.code = code
        self.inviteUrl = inviteUrl
        self.teamPct = teamPct
        self.newPct = newPct
        self.members = members
    }
}

public struct TeamEmployer: Codable, Sendable, Equatable, Hashable {
    public var id: Int64
    public var name: String
    public var rating: Double?
    public var ratingCount: Int?

    public init(id: Int64, name: String, rating: Double? = nil, ratingCount: Int = 0) {
        self.id = id
        self.name = name
        self.rating = rating
        self.ratingCount = ratingCount
    }
}

/// Команда компании, в которой состоит исполнитель.
public struct WorkerTeam: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var employer: TeamEmployer
    public var source: TeamSource
    public var since: Date
    public var completed: Int
    public var hours: Double

    public init(employer: TeamEmployer, source: TeamSource = .auto, since: Date, completed: Int = 0, hours: Double = 0) {
        self.employer = employer
        self.source = source
        self.since = since
        self.completed = completed
        self.hours = hours
    }

    public var id: Int64 { employer.id }
}

/// `POST /api/v1/teams/join`: в какую команду вступили и обновлённый список команд.
public struct TeamJoin: Codable, Sendable, Equatable {
    public var employer: PartyRef
    public var source: TeamSource
    public var teams: [WorkerTeam]

    public init(employer: PartyRef, source: TeamSource = .platform, teams: [WorkerTeam] = []) {
        self.employer = employer
        self.source = source
        self.teams = teams
    }
}

/// Уровень исполнителя: «Новичок» → «Опытный» → «Надёжный» (бесплатные мгновенные выплаты, ранний доступ).
public struct WorkerLevel: Codable, Sendable, Equatable {
    public var code: LevelCode
    public var title: String
    public var completed: Int
    public var rating: Double?
    public var ratingCount: Int
    public var clean: Bool
    public var instantFree: Bool
    public var earlyAccess: Bool
    public var perks: [String]
    public var hint: String

    public init(code: LevelCode = .new, title: String = "Новичок", completed: Int = 0, rating: Double? = nil,
                ratingCount: Int = 0, clean: Bool = true, instantFree: Bool = false, earlyAccess: Bool = false,
                perks: [String] = [], hint: String = "") {
        self.code = code
        self.title = title
        self.completed = completed
        self.rating = rating
        self.ratingCount = ratingCount
        self.clean = clean
        self.instantFree = instantFree
        self.earlyAccess = earlyAccess
        self.perks = perks
        self.hint = hint
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.value(.code, or: .new)
        title = try c.value(.title, or: "Новичок")
        completed = try c.value(.completed, or: 0)
        rating = try c.decodeIfPresent(Double.self, forKey: .rating)
        ratingCount = try c.value(.ratingCount, or: 0)
        clean = try c.value(.clean, or: true)
        instantFree = try c.value(.instantFree, or: false)
        earlyAccess = try c.value(.earlyAccess, or: false)
        perks = try c.value(.perks, or: [])
        hint = try c.value(.hint, or: "")
    }
}
