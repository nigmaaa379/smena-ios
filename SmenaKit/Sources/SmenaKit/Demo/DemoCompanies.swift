import Foundation

/// Статус самозанятого, реквизиты компаний и справочники ЕГРЮЛ/банков в демо-режиме.
extension DemoAPI {
    /// Демо-«ФНС»: что ответит проверка статуса (для демо и тестов).
    public func setNPDRegistered(_ registered: Bool) { npdRegistered = registered }

    func taxForRegistration(_ now: Date) -> TaxInfo {
        npdRegistered ? DemoStore.confirmedTax(now) : DemoStore.notRegisteredTax(now)
    }

    /// В демо реквизиты «сверены с ЕГРЮЛ», если ИНН есть в справочнике.
    func companyOf(_ requisites: CompanyRequisites) -> Company {
        let now = clock()
        let found = registryLookup(requisites.inn)
        let companyMeta = meta.companyMeta
        return Company(legalForm: requisites.legalForm, legalFormTitle: companyMeta.formTitle(requisites.legalForm),
                       inn: requisites.inn, kpp: requisites.kpp, ogrn: requisites.ogrn, fullName: requisites.fullName,
                       shortName: requisites.shortName, legalAddress: requisites.legalAddress,
                       source: found != nil ? "registry" : "manual", registryStatus: found?.status ?? "",
                       signatoryName: requisites.signatoryName, signatoryPosition: requisites.signatoryPosition,
                       signatoryBasis: requisites.signatoryBasis,
                       signatoryBasisTitle: companyMeta.basisTitle(requisites.signatoryBasis),
                       signatoryDoc: requisites.signatoryDoc, bik: requisites.bik, bankName: requisites.bankName,
                       account: requisites.account, corrAccount: requisites.corrAccount, docEmail: requisites.docEmail,
                       checkedAt: found != nil ? now : nil, updatedAt: now)
    }

    public func checkTaxStatus(inn: String?) async throws -> Me {
        try await pause()
        var profile = try requireProfile()
        guard profile.isWorker else { throw Self.error(403, "forbidden", "Проверка статуса — только для исполнителей.") }
        if let inn {
            guard profile.tax?.status != .confirmed else {
                throw Self.error(409, "inn_locked", "Статус уже подтверждён — ИНН изменить нельзя.")
            }
            var issues: [String: String] = [:]
            let clean = Validation.inn(inn, personOnly: true).value(collectingInto: &issues)
            try throwIfInvalid(issues)
            profile.innMasked = DemoStore.masked(clean!)
        }
        profile.tax = taxForRegistration(clock())
        me.profile = profile
        return meView()
    }

    public func company() async throws -> Company {
        try await pause()
        let profile = try requireProfile()
        guard profile.isEmployer else { throw Self.error(403, "forbidden", "Реквизиты есть только у компаний.") }
        guard let company = profile.company else { throw Self.error(404, "not_found", "Реквизиты ещё не заполнены.") }
        return company
    }

    public func updateCompany(_ requisites: CompanyRequisites) async throws -> Me {
        try await pause()
        var profile = try requireProfile()
        guard profile.isEmployer else { throw Self.error(403, "forbidden", "Реквизиты есть только у компаний.") }
        let checked = Requisites.check(requisites, meta: meta.companyMeta)
        var issues = checked.issues
        if let saved = profile.company, let clean = checked.requisites, clean.inn != saved.inn {
            issues["company.inn"] = "ИНН компании изменить нельзя — напишите в поддержку."
        }
        try throwIfInvalid(issues)
        let company = companyOf(checked.requisites!)
        profile.company = company
        profile.companyName = company.displayName
        profile.displayName = company.displayName
        me.profile = profile
        return meView()
    }

    public func lookupCompany(inn: String) async throws -> CompanyLookup {
        try await pause()
        try requireSession()
        let digits = inn.filter { $0.isASCII && $0.isNumber }
        var issues: [String: String] = [:]
        _ = Validation.companyINN(digits, individual: digits.count == 12).value(collectingInto: &issues)
        if let message = issues.values.first {
            throw Self.error(422, "validation_failed", "Проверьте ИНН.", details: [FieldError(field: "inn", message: message)])
        }
        guard let found = registryLookup(digits) else {
            throw Self.error(404, "not_found", "Организация с таким ИНН не найдена — заполните реквизиты вручную.")
        }
        return found
    }

    public func lookupBank(bik: String) async throws -> BankLookup {
        try await pause()
        try requireSession()
        var issues: [String: String] = [:]
        guard let clean = Validation.bik(bik).value(collectingInto: &issues) else {
            throw Self.error(422, "validation_failed", "Проверьте БИК.",
                             details: [FieldError(field: "bik", message: issues.values.first ?? "")])
        }
        if clean == DemoStore.demoBIK { return BankLookup(bik: clean, name: "ПАО Сбербанк", corrAccount: "30101810400000000225") }
        let corr = Validation.withAccountKey(bik: clean, account: "301018100" + "00000000" + String(clean.suffix(3)), corr: true)
        return BankLookup(bik: clean, name: "ТЕСТОВЫЙ БАНК", corrAccount: corr)
    }

    /// Демо-ЕГРЮЛ: любой корректный ИНН «находится»; 7728168971 — ликвидированная компания.
    func registryLookup(_ inn: String) -> CompanyLookup? {
        guard Validation.isValidINN(inn) else { return nil }
        if inn.count == 12 {
            return CompanyLookup(legalForm: "ip", inn: inn, ogrn: "304500116000157",
                                 fullName: "Индивидуальный предприниматель Иванов Иван Иванович",
                                 shortName: "ИП Иванов И. И.", status: "active", statusTitle: "Действует",
                                 managerName: "Иванов Иван Иванович", managerPost: "Индивидуальный предприниматель")
        }
        let liquidated = inn == "7728168971"
        let tail = String(inn.suffix(3))
        return CompanyLookup(legalForm: "ooo", inn: inn, kpp: String(inn.prefix(4)) + "01001", ogrn: "1027700132195",
                             fullName: "Общество с ограниченной ответственностью «Демо \(tail)»",
                             shortName: "ООО «Демо \(tail)»",
                             legalAddress: "295000, Республика Крым, г. Симферополь, ул. Киевская, д. 1",
                             status: liquidated ? "liquidated" : "active",
                             statusTitle: liquidated ? "Ликвидирована" : "Действует", active: !liquidated,
                             managerName: "Петров Пётр Петрович", managerPost: "Генеральный директор")
    }
}
