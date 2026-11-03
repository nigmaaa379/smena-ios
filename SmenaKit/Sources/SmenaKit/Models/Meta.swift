import Foundation

/// Справочники и правила сервиса (`GET /api/v1/meta`).
public struct Meta: Codable, Sendable, Equatable {
    public var regions: [Region]
    public var categories: [ShiftCategory]
    public var rules: Rules
    public var consentText: String
    public var timezone: String
    public var botUsername: String
    /// Безопасная сделка (нет у старых версий сервера).
    public var escrow: EscrowRules?
    public var disputeReasons: DisputeReasons?
    /// Способы входа (нет у старых версий сервера — там только Telegram).
    public var auth: AuthSettings?
    /// Самозанятость исполнителей и реквизиты компаний (нет у старых версий сервера).
    public var tax: TaxMeta?
    public var company: CompanyMeta?
    /// Кошелёк: карты, пополнение по счёту (нет у старых версий сервера).
    public var wallet: WalletMeta?
    /// Оферта и документы (нет у старых версий сервера).
    public var documents: DocumentsMeta?
    /// Поддержка и пуши (нет у старых версий сервера).
    public var support: SupportMeta?
    public var push: PushMeta?
    /// Тарифы и опции смены (нет у старых версий сервера — там одна комиссия `escrow.fee_pct`).
    public var pricing: PricingInfo?

    public init(regions: [Region], categories: [ShiftCategory], rules: Rules, consentText: String,
                timezone: String, botUsername: String, escrow: EscrowRules? = nil, disputeReasons: DisputeReasons? = nil,
                auth: AuthSettings? = nil, tax: TaxMeta? = nil, company: CompanyMeta? = nil,
                wallet: WalletMeta? = nil, documents: DocumentsMeta? = nil, support: SupportMeta? = nil, push: PushMeta? = nil,
                pricing: PricingInfo? = nil) {
        self.regions = regions
        self.categories = categories
        self.rules = rules
        self.consentText = consentText
        self.timezone = timezone
        self.botUsername = botUsername
        self.escrow = escrow
        self.disputeReasons = disputeReasons
        self.auth = auth
        self.tax = tax
        self.company = company
        self.wallet = wallet
        self.documents = documents
        self.support = support
        self.push = push
        self.pricing = pricing
    }

    /// `bot_username` может быть `null`, если бот на сервере не настроен.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        regions = try c.decode([Region].self, forKey: .regions)
        categories = try c.decode([ShiftCategory].self, forKey: .categories)
        rules = try c.decode(Rules.self, forKey: .rules)
        consentText = try c.decode(String.self, forKey: .consentText)
        timezone = try c.decode(String.self, forKey: .timezone)
        botUsername = try c.decodeIfPresent(String.self, forKey: .botUsername) ?? ""
        escrow = try c.decodeIfPresent(EscrowRules.self, forKey: .escrow)
        disputeReasons = try c.decodeIfPresent(DisputeReasons.self, forKey: .disputeReasons)
        auth = try c.decodeIfPresent(AuthSettings.self, forKey: .auth)
        tax = try c.decodeIfPresent(TaxMeta.self, forKey: .tax)
        company = try c.decodeIfPresent(CompanyMeta.self, forKey: .company)
        wallet = try c.decodeIfPresent(WalletMeta.self, forKey: .wallet)
        documents = try c.decodeIfPresent(DocumentsMeta.self, forKey: .documents)
        support = try c.decodeIfPresent(SupportMeta.self, forKey: .support)
        push = try c.decodeIfPresent(PushMeta.self, forKey: .push)
        pricing = try c.decodeIfPresent(PricingInfo.self, forKey: .pricing)
    }

    public var supportMeta: SupportMeta { support ?? SupportMeta() }

    public var pricingInfo: PricingInfo { pricing ?? PricingInfo() }

    public var taxMeta: TaxMeta { tax ?? TaxMeta() }
    public var companyMeta: CompanyMeta { company ?? CompanyMeta() }
    public var walletMeta: WalletMeta { wallet ?? WalletMeta() }

    public var authSettings: AuthSettings { auth ?? AuthSettings() }

    public var escrowRules: EscrowRules { escrow ?? EscrowRules() }
    public var reasons: DisputeReasons { disputeReasons ?? DisputeReasons() }

    public var cities: [City] { regions.flatMap(\.cities) }

    public func city(named name: String) -> City? { cities.first { $0.name == name } }

    public func region(ofCity name: String) -> Region? {
        regions.first { region in region.cities.contains { $0.name == name } }
    }

    public func category(_ code: String) -> ShiftCategory? { categories.first { $0.code == code } }
}

/// Включённые на сервере способы входа и параметры кодов. Старый сервер — только Telegram.
public struct AuthSettings: Codable, Sendable, Equatable {
    public var methods: [String]
    public var otpLength: Int
    public var otpResendS: Int

    public init(methods: [String] = ["telegram"], otpLength: Int = 6, otpResendS: Int = 60) {
        self.methods = methods
        self.otpLength = otpLength
        self.otpResendS = otpResendS
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        methods = try c.decodeIfPresent([String].self, forKey: .methods) ?? ["telegram"]
        otpLength = try c.decodeIfPresent(Int.self, forKey: .otpLength) ?? 6
        otpResendS = try c.decodeIfPresent(Int.self, forKey: .otpResendS) ?? 60
    }

    /// Способы, известные приложению, в порядке сервера, без повторов.
    public var available: [AuthMethod] {
        var seen = Set<AuthMethod>()
        return methods.compactMap(AuthMethod.init(rawValue:)).filter { seen.insert($0).inserted }
    }
}

public struct Region: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var name: String
    public var cities: [City]
    public var id: String { name }

    public init(name: String, cities: [City]) {
        self.name = name
        self.cities = cities
    }
}

public struct City: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var name: String
    public var lat: Double
    public var lon: Double
    public var id: String { name }

    public init(name: String, lat: Double, lon: Double) {
        self.name = name
        self.lat = lat
        self.lon = lon
    }
}

public struct ShiftCategory: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var code: String
    public var title: String
    public var id: String { code }

    public init(code: String, title: String) {
        self.code = code
        self.title = title
    }
}

/// Правила сервиса — те же числа, что проверяет сервер. Клиент использует их для подсказок заранее.
public struct Rules: Codable, Sendable, Equatable {
    public var freeCancelHours: Int
    public var maxStrikes: Int
    public var checkinBeforeMin: Int
    public var checkinAfterMin: Int
    public var checkinRadiusM: Int
    public var ratingWindowDays: Int
    public var autoConfirmAfterH: Int
    public var minBookBeforeMin: Int
    public var minLeadMin: Int
    public var maxAheadDays: Int
    public var minDurationH: Int
    public var maxDurationH: Int
    public var minPay: Int
    public var maxPay: Int
    public var maxSlots: Int
    public var maxDistanceFromCityKm: Int

    public init(freeCancelHours: Int = 12, maxStrikes: Int = 3, checkinBeforeMin: Int = 30, checkinAfterMin: Int = 60,
                checkinRadiusM: Int = 300, ratingWindowDays: Int = 7, autoConfirmAfterH: Int = 24,
                minBookBeforeMin: Int = 30, minLeadMin: Int = 60, maxAheadDays: Int = 60, minDurationH: Int = 1,
                maxDurationH: Int = 16, minPay: Int = 300, maxPay: Int = 50_000, maxSlots: Int = 100,
                maxDistanceFromCityKm: Int = 40) {
        self.freeCancelHours = freeCancelHours
        self.maxStrikes = maxStrikes
        self.checkinBeforeMin = checkinBeforeMin
        self.checkinAfterMin = checkinAfterMin
        self.checkinRadiusM = checkinRadiusM
        self.ratingWindowDays = ratingWindowDays
        self.autoConfirmAfterH = autoConfirmAfterH
        self.minBookBeforeMin = minBookBeforeMin
        self.minLeadMin = minLeadMin
        self.maxAheadDays = maxAheadDays
        self.minDurationH = minDurationH
        self.maxDurationH = maxDurationH
        self.minPay = minPay
        self.maxPay = maxPay
        self.maxSlots = maxSlots
        self.maxDistanceFromCityKm = maxDistanceFromCityKm
    }
}
