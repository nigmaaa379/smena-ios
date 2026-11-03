import Foundation
import Observation

/// Реквизиты компании: юрлицо или ИП, автозаполнение по ИНН (ЕГРЮЛ/ЕГРИП) и БИК, подписант договора.
/// Ошибки — по ключам `company.<поле>`, как у сервера. Используется в регистрации и в профиле.
@Observable @MainActor
public final class CompanyFormModel {
    public private(set) var legalForm: String
    public var inn: String
    public var kpp: String
    public var ogrn: String
    public var fullName: String
    public var shortName: String
    public var legalAddress: String
    public var signatoryName: String
    public var signatoryPosition: String
    public private(set) var signatoryBasis: String
    public var signatoryDoc: String
    public var bik: String
    public var bankName: String
    public var account: String
    public var corrAccount: String
    public var docEmail: String

    /// ИНН уже сохранён на сервере — поле только для чтения.
    public let innLocked: Bool
    public let meta: CompanyMeta

    public private(set) var issues: [String: String] = [:]
    /// Подсказка автозаполнения: «Заполнили по ЕГРЮЛ», «Справочник недоступен — заполните вручную».
    public private(set) var lookupNote: String?
    /// Организация не действует (ликвидирована) — заключать договоры от её имени нельзя.
    public private(set) var lookupWarning: String?
    public private(set) var isLookingUp = false
    public private(set) var isLookingUpBank = false
    public private(set) var isSaving = false
    public private(set) var errorMessage: String?

    private let api: any SmenaAPI
    private var lookedUpINN: String?
    private var lookedUpBIK: String?

    /// - Parameter saved: уже сохранённые реквизиты: ИНН тогда менять нельзя.
    public init(api: any SmenaAPI, meta: CompanyMeta, saved: Company? = nil, signatoryPrefill: String = "") {
        self.api = api
        self.meta = meta
        innLocked = saved != nil
        legalForm = saved?.legalForm ?? "ooo"
        inn = saved?.inn ?? ""
        kpp = saved?.kpp ?? ""
        ogrn = saved?.ogrn ?? ""
        fullName = saved?.fullName ?? ""
        shortName = saved?.shortName ?? ""
        legalAddress = saved?.legalAddress ?? ""
        signatoryName = saved?.signatoryName ?? signatoryPrefill
        signatoryPosition = saved?.signatoryPosition ?? ""
        signatoryBasis = saved?.signatoryBasis ?? "charter"
        signatoryDoc = saved?.signatoryDoc ?? ""
        bik = saved?.bik ?? ""
        bankName = saved?.bankName ?? ""
        account = saved?.account ?? ""
        corrAccount = saved?.corrAccount ?? ""
        docEmail = saved?.docEmail ?? ""
        lookedUpINN = saved?.inn
        lookedUpBIK = saved?.bik
    }

    public var isIndividual: Bool { legalForm == "ip" }
    public var bases: [SignatoryBasis] { meta.bases(for: legalForm) }
    public var needsDoc: Bool { signatoryBasis == "power_of_attorney" }

    public func selectForm(_ form: String) {
        guard form != legalForm, !innLocked else { return }
        legalForm = form
        let codes = bases.map(\.code)
        if !codes.contains(signatoryBasis) {
            // Обычно подписывает сам руководитель: по уставу у юрлица, по записи в ЕГРИП у ИП.
            let own = form == "ip" ? "egrip" : "charter"
            signatoryBasis = codes.contains(own) ? own : codes.first ?? ""
        }
        if form == "ip" {
            kpp = ""
            if signatoryPosition.isBlank { signatoryPosition = Requisites.ipPosition }
        } else if signatoryPosition == Requisites.ipPosition {
            signatoryPosition = ""
        }
        for key in ["company.inn", "company.kpp", "company.ogrn", "company.signatory_basis", "company.legal_form"] {
            issues[key] = nil
        }
    }

    public func selectBasis(_ code: String) {
        signatoryBasis = code
        clearIssue("signatory_basis")
    }

    public func clearIssue(_ field: String) {
        issues["company.\(field)"] = nil
    }

    private static func digits(_ raw: String) -> String { raw.filter { $0.isASCII && $0.isNumber } }

    /// ИНН набран целиком и ещё не искали — можно искать в справочнике.
    public var innReadyForLookup: Bool {
        let digits = Self.digits(inn)
        return meta.lookupEnabled && !innLocked && digits.count == (isIndividual ? 12 : 10) && digits != lookedUpINN
            && Validation.isValidINN(digits)
    }

    public var bikReadyForLookup: Bool {
        let digits = Self.digits(bik)
        return meta.lookupEnabled && digits.count == 9 && digits != lookedUpBIK
    }

    /// Найти организацию по ИНН и подставить наименование, адрес, КПП, ОГРН и руководителя.
    public func findByINN() async {
        guard !isLookingUp, meta.lookupEnabled else { return }
        let digits = Self.digits(inn)
        lookedUpINN = digits
        isLookingUp = true
        lookupWarning = nil
        defer { isLookingUp = false }
        let api = api
        if let found = await attempt({ try await api.lookupCompany(inn: digits) }, onError: { lookupFailed($0, field: "inn") }) {
            apply(found)
        }
    }

    public func findBank() async {
        guard !isLookingUpBank, meta.lookupEnabled else { return }
        let digits = Self.digits(bik)
        lookedUpBIK = digits
        isLookingUpBank = true
        defer { isLookingUpBank = false }
        let api = api
        guard let found = await attempt({ try await api.lookupBank(bik: digits) }, onError: { lookupFailed($0, field: "bik") })
        else { return }
        bankName = found.name
        if !found.corrAccount.isEmpty { corrAccount = found.corrAccount }
        for field in ["bik", "bank_name", "corr_account"] { clearIssue(field) }
    }

    private func lookupFailed(_ error: Error, field: String) {
        let apiError = error as? APIError
        switch apiError?.status {
        case 422: issues["company.\(field)"] = apiError?.fieldErrors[field] ?? error.userMessage
        case 503: lookupNote = "Автозаполнение сейчас недоступно — заполните реквизиты вручную."
        case 404:
            lookupNote = field == "inn"
                ? "Не нашли организацию в ЕГРЮЛ/ЕГРИП — проверьте ИНН или заполните вручную."
                : "Банк с таким БИК не найден — проверьте БИК."
        default: lookupNote = error.userMessage
        }
    }

    private func apply(_ found: CompanyLookup) {
        if found.legalForm != legalForm { selectForm(found.legalForm) }
        if !found.kpp.isEmpty { kpp = found.kpp }
        if !found.ogrn.isEmpty { ogrn = found.ogrn }
        fullName = found.fullName
        shortName = found.shortName
        if !found.legalAddress.isEmpty { legalAddress = found.legalAddress }
        if !found.managerName.isEmpty, signatoryName.isBlank || isIndividual { signatoryName = found.managerName }
        if !found.managerPost.isEmpty, signatoryPosition.isBlank { signatoryPosition = found.managerPost }
        for field in ["inn", "kpp", "ogrn", "full_name", "short_name", "legal_address", "legal_form"] { clearIssue(field) }
        lookupNote = (found.legalForm == "ip" ? "Заполнили по ЕГРИП" : "Заполнили по ЕГРЮЛ") + " — проверьте и дополните."
        if found.active {
            lookupWarning = nil
        } else {
            let status = found.statusTitle.isEmpty ? "" : " (\(found.statusTitle))"
            lookupWarning = "Организация не действует\(status) — заключать договоры от её имени нельзя."
        }
    }

    public var draft: CompanyRequisites {
        CompanyRequisites(legalForm: legalForm, inn: inn, kpp: isIndividual ? "" : kpp, ogrn: ogrn, fullName: fullName,
                          shortName: shortName, legalAddress: legalAddress, signatoryName: signatoryName,
                          signatoryPosition: signatoryPosition, signatoryBasis: signatoryBasis,
                          signatoryDoc: needsDoc ? signatoryDoc : "", bik: bik, bankName: bankName, account: account,
                          corrAccount: corrAccount, docEmail: docEmail)
    }

    /// Проверить форму; ошибки — в `issues`.
    public func collect() -> CompanyRequisites? {
        let checked = Requisites.check(draft, meta: meta)
        issues = checked.issues
        if checked.requisites != nil, let lookupWarning {
            issues["company.inn"] = lookupWarning
            return nil
        }
        return checked.requisites
    }

    /// Ошибки сервера `company.<поле>` — к полям формы.
    public func absorb(_ fields: [String: String]) {
        for (key, value) in fields where key.hasPrefix("company.") { issues[key] = value }
    }

    /// Сохранить реквизиты из профиля (`PUT /me/company`).
    public func save() async -> Me? {
        guard !isSaving else { return nil }
        errorMessage = nil
        guard let requisites = collect() else {
            errorMessage = "Проверьте отмеченные поля."
            return nil
        }
        isSaving = true
        defer { isSaving = false }
        let api = api
        return await attempt({ try await api.updateCompany(requisites) }, onError: { error in
            let fields = (error as? APIError)?.fieldErrors ?? [:]
            absorb(fields)
            errorMessage = fields.isEmpty ? error.userMessage : "Проверьте отмеченные поля."
        })
    }
}
