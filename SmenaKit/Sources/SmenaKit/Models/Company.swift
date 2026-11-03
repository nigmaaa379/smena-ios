import Foundation

public enum TaxStatus: String, Codable, Sendable, Hashable {
    case pending
    case confirmed
    case notRegistered = "not_registered"
    case error

    /// Неизвестный статус от будущего сервера читается как «проверяем».
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TaxStatus(rawValue: raw) ?? .pending
    }
}

/// Налоговый статус исполнителя: брать смены могут только самозанятые (НПД) или ИП.
/// Сервер проверяет статус в ФНС сам; `message` — что это значит и что делать.
public struct TaxInfo: Codable, Sendable, Equatable, Hashable {
    public var status: TaxStatus
    /// `npd` — самозанятый, `ip` — индивидуальный предприниматель.
    public var form: String?
    public var formTitle: String?
    public var ogrnip: String?
    public var checkedAt: Date?
    public var canBook: Bool
    public var message: String
    public var myTaxUrl: String

    public static let defaultMyTaxURL = "https://npd.nalog.ru/app/"

    public init(status: TaxStatus = .pending, form: String? = nil, formTitle: String? = nil, ogrnip: String? = nil,
                checkedAt: Date? = nil, canBook: Bool = false, message: String = "",
                myTaxUrl: String = TaxInfo.defaultMyTaxURL) {
        self.status = status
        self.form = form
        self.formTitle = formTitle
        self.ogrnip = ogrnip
        self.checkedAt = checkedAt
        self.canBook = canBook
        self.message = message
        self.myTaxUrl = myTaxUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decodeIfPresent(TaxStatus.self, forKey: .status) ?? .pending
        form = try c.decodeIfPresent(String.self, forKey: .form)
        formTitle = try c.decodeIfPresent(String.self, forKey: .formTitle)
        ogrnip = try c.decodeIfPresent(String.self, forKey: .ogrnip)
        checkedAt = try c.decodeIfPresent(Date.self, forKey: .checkedAt)
        canBook = try c.decodeIfPresent(Bool.self, forKey: .canBook) ?? false
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
        myTaxUrl = try c.decodeIfPresent(String.self, forKey: .myTaxUrl) ?? TaxInfo.defaultMyTaxURL
    }

    /// Статус ещё не определён — сервер досчитает сам.
    public var isChecking: Bool { status == .pending || status == .error }

    /// Ссылка на «Мой налог» — только https.
    public var myTaxLink: URL? {
        guard let url = URL(string: myTaxUrl), url.scheme == "https" else { return nil }
        return url
    }
}

/// Реквизиты компании-заказчика — попадают в договоры и акты.
public struct Company: Codable, Sendable, Equatable, Hashable {
    public var legalForm: String
    public var legalFormTitle: String
    public var inn: String
    public var kpp: String
    public var ogrn: String
    public var fullName: String
    public var shortName: String
    public var legalAddress: String
    /// `registry` — сверено с ЕГРЮЛ/ЕГРИП, `manual` — введено вручную (сверит администратор).
    public var source: String
    public var registryStatus: String
    public var signatoryName: String
    public var signatoryPosition: String
    public var signatoryBasis: String
    public var signatoryBasisTitle: String
    public var signatoryDoc: String
    public var bik: String
    public var bankName: String
    public var account: String
    public var corrAccount: String
    public var docEmail: String
    public var checkedAt: Date?
    public var updatedAt: Date?

    public init(legalForm: String = "ooo", legalFormTitle: String = "", inn: String, kpp: String = "", ogrn: String = "",
                fullName: String, shortName: String = "", legalAddress: String = "", source: String = "manual",
                registryStatus: String = "", signatoryName: String = "", signatoryPosition: String = "",
                signatoryBasis: String = "charter", signatoryBasisTitle: String = "", signatoryDoc: String = "",
                bik: String = "", bankName: String = "", account: String = "", corrAccount: String = "",
                docEmail: String = "", checkedAt: Date? = nil, updatedAt: Date? = nil) {
        self.legalForm = legalForm
        self.legalFormTitle = legalFormTitle
        self.inn = inn
        self.kpp = kpp
        self.ogrn = ogrn
        self.fullName = fullName
        self.shortName = shortName
        self.legalAddress = legalAddress
        self.source = source
        self.registryStatus = registryStatus
        self.signatoryName = signatoryName
        self.signatoryPosition = signatoryPosition
        self.signatoryBasis = signatoryBasis
        self.signatoryBasisTitle = signatoryBasisTitle
        self.signatoryDoc = signatoryDoc
        self.bik = bik
        self.bankName = bankName
        self.account = account
        self.corrAccount = corrAccount
        self.docEmail = docEmail
        self.checkedAt = checkedAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys, _ fallback: String = "") throws -> String {
            try c.decodeIfPresent(String.self, forKey: key) ?? fallback
        }
        legalForm = try text(.legalForm, "ooo")
        legalFormTitle = try text(.legalFormTitle)
        inn = try c.decode(String.self, forKey: .inn)
        kpp = try text(.kpp)
        ogrn = try text(.ogrn)
        fullName = try c.decode(String.self, forKey: .fullName)
        shortName = try text(.shortName)
        legalAddress = try text(.legalAddress)
        source = try text(.source, "manual")
        registryStatus = try text(.registryStatus)
        signatoryName = try text(.signatoryName)
        signatoryPosition = try text(.signatoryPosition)
        signatoryBasis = try text(.signatoryBasis, "charter")
        signatoryBasisTitle = try text(.signatoryBasisTitle)
        signatoryDoc = try text(.signatoryDoc)
        bik = try text(.bik)
        bankName = try text(.bankName)
        account = try text(.account)
        corrAccount = try text(.corrAccount)
        docEmail = try text(.docEmail)
        checkedAt = try c.decodeIfPresent(Date.self, forKey: .checkedAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    public var isIndividual: Bool { legalForm == "ip" }
    public var fromRegistry: Bool { source == "registry" }
    public var displayName: String { shortName.isEmpty ? fullName : shortName }

    public var requisites: CompanyRequisites {
        CompanyRequisites(legalForm: legalForm, inn: inn, kpp: kpp, ogrn: ogrn, fullName: fullName, shortName: shortName,
                          legalAddress: legalAddress, signatoryName: signatoryName, signatoryPosition: signatoryPosition,
                          signatoryBasis: signatoryBasis, signatoryDoc: signatoryDoc, bik: bik, bankName: bankName,
                          account: account, corrAccount: corrAccount, docEmail: docEmail)
    }
}

/// Реквизиты в запросе регистрации и `PUT /api/v1/me/company`. Ошибки сервера — по полям `company.<поле>`.
public struct CompanyRequisites: Codable, Sendable, Equatable, Hashable {
    public var legalForm: String
    public var inn: String
    public var kpp: String
    public var ogrn: String
    public var fullName: String
    public var shortName: String
    public var legalAddress: String
    public var signatoryName: String
    public var signatoryPosition: String
    public var signatoryBasis: String
    public var signatoryDoc: String
    public var bik: String
    public var bankName: String
    public var account: String
    public var corrAccount: String
    public var docEmail: String

    public init(legalForm: String, inn: String, kpp: String = "", ogrn: String, fullName: String, shortName: String = "",
                legalAddress: String = "", signatoryName: String, signatoryPosition: String, signatoryBasis: String,
                signatoryDoc: String = "", bik: String, bankName: String, account: String, corrAccount: String,
                docEmail: String) {
        self.legalForm = legalForm
        self.inn = inn
        self.kpp = kpp
        self.ogrn = ogrn
        self.fullName = fullName
        self.shortName = shortName
        self.legalAddress = legalAddress
        self.signatoryName = signatoryName
        self.signatoryPosition = signatoryPosition
        self.signatoryBasis = signatoryBasis
        self.signatoryDoc = signatoryDoc
        self.bik = bik
        self.bankName = bankName
        self.account = account
        self.corrAccount = corrAccount
        self.docEmail = docEmail
    }
}

/// Сведения ЕГРЮЛ/ЕГРИП по ИНН (`GET /api/v1/lookup/company`) — для автозаполнения формы.
public struct CompanyLookup: Codable, Sendable, Equatable {
    public var legalForm: String
    public var inn: String
    public var kpp: String
    public var ogrn: String
    public var fullName: String
    public var shortName: String
    public var legalAddress: String
    public var status: String
    public var statusTitle: String
    public var active: Bool
    public var managerName: String
    public var managerPost: String

    public init(legalForm: String, inn: String, kpp: String = "", ogrn: String = "", fullName: String,
                shortName: String = "", legalAddress: String = "", status: String = "active", statusTitle: String = "",
                active: Bool = true, managerName: String = "", managerPost: String = "") {
        self.legalForm = legalForm
        self.inn = inn
        self.kpp = kpp
        self.ogrn = ogrn
        self.fullName = fullName
        self.shortName = shortName
        self.legalAddress = legalAddress
        self.status = status
        self.statusTitle = statusTitle
        self.active = active
        self.managerName = managerName
        self.managerPost = managerPost
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        legalForm = try c.decode(String.self, forKey: .legalForm)
        inn = try c.decode(String.self, forKey: .inn)
        kpp = try text(.kpp)
        ogrn = try text(.ogrn)
        fullName = try c.decode(String.self, forKey: .fullName)
        shortName = try text(.shortName)
        legalAddress = try text(.legalAddress)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "active"
        statusTitle = try text(.statusTitle)
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? true
        managerName = try text(.managerName)
        managerPost = try text(.managerPost)
    }
}

/// Банк по БИК (`GET /api/v1/lookup/bank`).
public struct BankLookup: Codable, Sendable, Equatable {
    public var bik: String
    public var name: String
    public var corrAccount: String

    public init(bik: String, name: String, corrAccount: String = "") {
        self.bik = bik
        self.name = name
        self.corrAccount = corrAccount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bik = try c.decode(String.self, forKey: .bik)
        name = try c.decode(String.self, forKey: .name)
        corrAccount = try c.decodeIfPresent(String.self, forKey: .corrAccount) ?? ""
    }
}

/// Повторная проверка статуса самозанятого; `inn` — исправленный ИНН (пока статус не подтверждён).
public struct TaxCheckRequest: Codable, Sendable, Equatable {
    public var inn: String?
    public init(inn: String? = nil) { self.inn = inn }
}

/// Кто может брать смены и куда идти оформлять самозанятость.
public struct TaxMeta: Codable, Sendable, Equatable {
    public var forms: [CodeTitle]
    public var myTaxUrl: String
    public var howToRegister: String

    public static let defaultHowTo =
        "Оформите статус самозанятого в приложении «Мой налог» — это бесплатно и занимает 5–10 минут."

    public init(forms: [CodeTitle] = [CodeTitle(code: "npd", title: "Самозанятый (НПД)"),
                                      CodeTitle(code: "ip", title: "Индивидуальный предприниматель")],
                myTaxUrl: String = TaxInfo.defaultMyTaxURL, howToRegister: String = TaxMeta.defaultHowTo) {
        self.forms = forms
        self.myTaxUrl = myTaxUrl
        self.howToRegister = howToRegister
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = TaxMeta()
        forms = try c.decodeIfPresent([CodeTitle].self, forKey: .forms) ?? fallback.forms
        myTaxUrl = try c.decodeIfPresent(String.self, forKey: .myTaxUrl) ?? fallback.myTaxUrl
        howToRegister = try c.decodeIfPresent(String.self, forKey: .howToRegister) ?? fallback.howToRegister
    }
}

public struct CodeTitle: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var code: String
    public var title: String
    public var id: String { code }
    public init(code: String, title: String) {
        self.code = code
        self.title = title
    }
}

/// Основание подписи договора и для каких форм (`ooo`, `ip`) оно подходит.
public struct SignatoryBasis: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var code: String
    public var title: String
    public var forms: [String]
    public var id: String { code }
    public init(code: String, title: String, forms: [String] = []) {
        self.code = code
        self.title = title
        self.forms = forms
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        title = try c.decode(String.self, forKey: .title)
        forms = try c.decodeIfPresent([String].self, forKey: .forms) ?? []
    }
}

/// Справочники формы реквизитов и включено ли автозаполнение по ИНН и БИК.
public struct CompanyMeta: Codable, Sendable, Equatable {
    public var lookupEnabled: Bool
    public var legalForms: [CodeTitle]
    public var signatoryBases: [SignatoryBasis]

    public init(lookupEnabled: Bool = false,
                legalForms: [CodeTitle] = [CodeTitle(code: "ooo", title: "Юрлицо (ООО, АО)"),
                                           CodeTitle(code: "ip", title: "Индивидуальный предприниматель")],
                signatoryBases: [SignatoryBasis] = [
                    SignatoryBasis(code: "charter", title: "Устав", forms: ["ooo"]),
                    SignatoryBasis(code: "power_of_attorney", title: "Доверенность", forms: ["ooo", "ip"]),
                    SignatoryBasis(code: "egrip", title: "Запись в ЕГРИП (ИП подписывает сам)", forms: ["ip"]),
                ]) {
        self.lookupEnabled = lookupEnabled
        self.legalForms = legalForms
        self.signatoryBases = signatoryBases
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = CompanyMeta()
        lookupEnabled = try c.decodeIfPresent(Bool.self, forKey: .lookupEnabled) ?? false
        legalForms = try c.decodeIfPresent([CodeTitle].self, forKey: .legalForms) ?? fallback.legalForms
        signatoryBases = try c.decodeIfPresent([SignatoryBasis].self, forKey: .signatoryBases) ?? fallback.signatoryBases
    }

    public func bases(for form: String) -> [SignatoryBasis] { signatoryBases.filter { $0.forms.contains(form) } }
    public func formTitle(_ code: String) -> String { legalForms.first { $0.code == code }?.title ?? code }
    public func basisTitle(_ code: String) -> String { signatoryBases.first { $0.code == code }?.title ?? code }
}
