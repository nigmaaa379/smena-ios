import Foundation

/// Проверка реквизитов компании перед отправкой — те же правила, что у сервера.
/// Ключи ошибок — `company.<поле>`, как в ответе сервера, чтобы форма подсвечивала их одинаково.
public enum Requisites {
    public static let ipPosition = "Индивидуальный предприниматель"

    public static func check(_ draft: CompanyRequisites, meta: CompanyMeta = CompanyMeta())
        -> (requisites: CompanyRequisites?, issues: [String: String]) {
        var issues: [String: String] = [:]
        let individual = draft.legalForm == "ip"
        if !["ooo", "ip"].contains(draft.legalForm) { issues["company.legal_form"] = "Выберите форму: юрлицо или ИП." }
        let inn = Validation.companyINN(draft.inn, individual: individual).value(collectingInto: &issues)
        let kpp = individual ? "" : Validation.kpp(draft.kpp).value(collectingInto: &issues)
        let ogrn = Validation.ogrn(draft.ogrn, individual: individual).value(collectingInto: &issues)
        let fullName = Validation.text(draft.fullName, field: "full_name", label: "Полное наименование")
            .value(collectingInto: &issues)
        let shortName = Validation.text(draft.shortName.isBlank ? draft.fullName : draft.shortName, field: "short_name",
                                        label: "Краткое наименование", maxLength: 150).value(collectingInto: &issues)
        let address = individual && draft.legalAddress.isBlank ? "" :
            Validation.text(draft.legalAddress, field: "legal_address", label: "Юридический адрес", minLength: 5)
                .value(collectingInto: &issues)
        let signatory = Validation.name(draft.signatoryName, field: "company.signatory_name", label: "ФИО подписанта")
            .value(collectingInto: &issues)
        let positionRaw = draft.signatoryPosition.isBlank && individual ? ipPosition : draft.signatoryPosition
        let position = Validation.text(positionRaw, field: "signatory_position", label: "Должность", maxLength: 100)
            .value(collectingInto: &issues)
        if !meta.bases(for: draft.legalForm).map(\.code).contains(draft.signatoryBasis) {
            issues["company.signatory_basis"] =
                "Для юрлица — устав или доверенность, для ИП — запись в ЕГРИП или доверенность."
        }
        let doc = draft.signatoryBasis == "power_of_attorney"
            ? Validation.text(draft.signatoryDoc, field: "signatory_doc", label: "Доверенность", minLength: 3,
                              maxLength: 120).value(collectingInto: &issues)
            : ""
        let bik = Validation.bik(draft.bik).value(collectingInto: &issues)
        let bank = Validation.text(draft.bankName, field: "bank_name", label: "Банк", maxLength: 150)
            .value(collectingInto: &issues)
        let account = bik.flatMap { Validation.account(draft.account, bik: $0).value(collectingInto: &issues) }
        let corr = bik.flatMap { Validation.corrAccount(draft.corrAccount, bik: $0).value(collectingInto: &issues) }
        let email = Validation.email(draft.docEmail, field: "company.doc_email").value(collectingInto: &issues)
        guard issues.isEmpty, let inn, let kpp, let ogrn, let fullName, let shortName, let address, let signatory,
              let position, let doc, let bik, let bank, let account, let corr, let email else {
            return (nil, issues)
        }
        return (CompanyRequisites(legalForm: draft.legalForm, inn: inn, kpp: kpp, ogrn: ogrn, fullName: fullName,
                                  shortName: shortName, legalAddress: address, signatoryName: signatory,
                                  signatoryPosition: position, signatoryBasis: draft.signatoryBasis, signatoryDoc: doc,
                                  bik: bik, bankName: bank, account: account, corrAccount: corr, docEmail: email), [:])
    }

    /// Группы цифр для чтения: счёт `40702 810 9 3800 0012345`.
    public static func formatAccount(_ account: String) -> String {
        let a = Array(account)
        guard a.count == 20 else { return account }
        return "\(String(a[0..<5])) \(String(a[5..<8])) \(a[8]) \(String(a[9..<13])) \(String(a[13...]))"
    }
}

extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
