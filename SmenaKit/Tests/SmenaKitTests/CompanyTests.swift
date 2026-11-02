import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SmenaKit

@Suite("Самозанятые и реквизиты компаний")
struct CompanyTests {
    static let bik = "044525225"
    let sberAccount = Validation.withAccountKey(bik: CompanyTests.bik, account: "40702810000000012345")

    func requisites(inn: String = "7707083893") -> CompanyRequisites {
        let ip = inn.count == 12
        return CompanyRequisites(
            legalForm: ip ? "ip" : "ooo", inn: inn, kpp: ip ? "" : "770701001", ogrn: ip ? "304500116000157" : "1027700132195",
            fullName: "Общество с ограниченной ответственностью «Южный склад»", shortName: "ООО «Южный склад»",
            legalAddress: "295000, г. Симферополь, ул. Киевская, д. 1", signatoryName: "Олег Савченко",
            signatoryPosition: "Генеральный директор", signatoryBasis: ip ? "egrip" : "charter", bik: Self.bik,
            bankName: "ПАО Сбербанк", account: sberAccount, corrAccount: "30101810400000000225", docEmail: "docs@example.ru")
    }

    /// Ошибка API из вызова или `nil`, если вызов прошёл.
    private func caught(_ body: () async throws -> Void) async -> APIError? {
        do {
            try await body()
            return nil
        } catch {
            return error as? APIError
        }
    }

    private func isBad(_ result: Result<String, FieldIssue>) -> Bool {
        if case .failure = result { return true }
        return false
    }

    @Test func accountKeys() {
        #expect(Validation.accountKeyOK(bik: Self.bik, account: sberAccount))
        #expect(Validation.accountKeyOK(bik: Self.bik, account: "30101810400000000225", corr: true))
        let last = Int(String(sberAccount.last!))!
        let broken = String(sberAccount.prefix(19)) + String((last + 1) % 10)
        #expect(!Validation.accountKeyOK(bik: Self.bik, account: broken))
        #expect(isBad(Validation.account(broken, bik: Self.bik)))
        #expect(isBad(Validation.account("30101810400000000225", bik: Self.bik)))
        #expect(isBad(Validation.bik("123456789")))
        #expect(isBad(Validation.corrAccount("30101810400000000226", bik: Self.bik)))
        #expect(!isBad(Validation.corrAccount("30101810400000000225", bik: Self.bik)))
    }

    @Test func ogrnAndKpp() {
        #expect(Validation.isValidOGRN("1027700132195"))
        #expect(Validation.isValidOGRN("304500116000157"))
        #expect(!Validation.isValidOGRN("1027700132196"))
        #expect((try? Validation.kpp("7707 01001").get()) == "770701001")
        #expect(isBad(Validation.kpp("77070100")))
        #expect(isBad(Validation.companyINN("500100732259", individual: false)))
        #expect(!isBad(Validation.companyINN("7707083893", individual: false)))
    }

    @Test func requisitesCheck() {
        let meta = DemoMeta.meta.companyMeta
        let ok = Requisites.check(requisites(), meta: meta)
        #expect(ok.requisites != nil && ok.issues.isEmpty)
        var broken = requisites()
        broken.inn = "1"
        broken.kpp = ""
        broken.ogrn = "1"
        broken.signatoryBasis = "egrip"
        broken.account = "1"
        broken.docEmail = "x"
        let bad = Requisites.check(broken, meta: meta)
        #expect(bad.requisites == nil)
        #expect(Set(bad.issues.keys) == ["company.inn", "company.kpp", "company.ogrn", "company.signatory_basis",
                                         "company.account", "company.doc_email"])
        var poa = requisites()
        poa.signatoryBasis = "power_of_attorney"
        #expect(Set(Requisites.check(poa, meta: meta).issues.keys) == ["company.signatory_doc"])
        var ip = requisites(inn: "500100732259")
        ip.legalAddress = ""
        ip.signatoryPosition = ""
        let checkedIP = Requisites.check(ip, meta: meta)
        #expect(checkedIP.issues.isEmpty, "\(checkedIP.issues)")
        #expect(checkedIP.requisites?.signatoryPosition == "Индивидуальный предприниматель")
        let key = sberAccount[sberAccount.index(sberAccount.startIndex, offsetBy: 8)]
        #expect(Requisites.formatAccount(sberAccount) == "40702 810 \(key) 0000 0012345")
    }

    @Test func employerRegistersWithRequisites() async throws {
        let api = DemoAPI(signedIn: true)
        var wrongBIK = requisites()
        wrongBIK.bik = "1"
        let error = await caught {
            _ = try await api.registerEmployer(EmployerRegistration(consent: true, phone: "+79787654321", city: "Ялта",
                                                                    company: wrongBIK))
        }
        #expect(Set(error?.fieldErrors.keys.map { $0 } ?? []) == ["company.bik"])
        let me = try await api.registerEmployer(EmployerRegistration(consent: true, phone: "+79787654321", city: "Ялта",
                                                                     company: requisites()))
        let company = try #require(me.profile?.company)
        #expect(me.profile?.companyName == "ООО «Южный склад»" && me.profile?.fullName == "Олег Савченко")
        #expect(company.fromRegistry && company.signatoryBasisTitle == "Устав")
        #expect(try await api.company() == company)
        let locked = await caught {
            _ = try await api.updateCompany(requisites(inn: "7728168971"))
        }
        #expect(Set(locked?.fieldErrors.keys.map { $0 } ?? []) == ["company.inn"])
        var renamed = requisites()
        renamed.shortName = "ООО «Склад»"
        let updated = try await api.updateCompany(renamed)
        #expect(updated.profile?.companyName == "ООО «Склад»")
    }

    @MainActor
    @Test func savedCompanyFormLocksINN() async throws {
        let api = DemoAPI(registeredAs: .employer)
        let saved = try #require(try await api.me().profile?.company)
        let form = CompanyFormModel(api: api, meta: DemoMeta.meta.companyMeta, saved: saved)
        #expect(form.innLocked && !form.innReadyForLookup && form.inn == saved.inn)
        form.shortName = "ООО «Новый склад»"
        let me = try #require(await form.save())
        #expect(me.profile?.displayName == "ООО «Новый склад»")
        form.selectBasis("power_of_attorney")
        #expect(await form.save() == nil)
        #expect(form.issues["company.signatory_doc"] != nil)
    }

    @MainActor
    @Test func liquidatedCompanyCannotRegister() async throws {
        let form = CompanyFormModel(api: DemoAPI(signedIn: true), meta: DemoMeta.meta.companyMeta)
        form.inn = "7728168971"
        await form.findByINN()
        #expect(form.lookupWarning != nil)
        form.bik = Self.bik
        await form.findBank()
        form.account = sberAccount
        form.docEmail = "docs@example.ru"
        #expect(form.collect() == nil && form.issues["company.inn"] == form.lookupWarning)
        form.selectForm("ip")
        #expect(form.bases.map(\.code).contains("egrip") && form.isIndividual)
    }

    @Test func lookups() async throws {
        let api = DemoAPI(signedIn: true)
        let company = try await api.lookupCompany(inn: "7707083893")
        #expect(company.legalForm == "ooo" && !isBad(Validation.kpp(company.kpp)) && Validation.isValidOGRN(company.ogrn))
        #expect(try await api.lookupCompany(inn: "7728168971").active == false)
        #expect(try await api.lookupCompany(inn: "500100732259").legalForm == "ip")
        let error = await caught {
            _ = try await api.lookupCompany(inn: "7707083894")
        }
        #expect(error?.status == 422 && error?.fieldErrors["inn"] != nil)
        #expect(try await api.lookupBank(bik: Self.bik).name == "ПАО Сбербанк")
        let other = try await api.lookupBank(bik: "044030653")
        #expect(!isBad(Validation.corrAccount(other.corrAccount, bik: "044030653")))
    }

    @Test func workerWithoutSelfEmploymentCannotBook() async throws {
        let api = DemoAPI(signedIn: true, npdRegistered: false)
        let me = try await api.registerWorker(WorkerRegistration(consent: true, fullName: "Анна Смирнова",
                                                                 birthDate: "2000-04-12", phone: "+79781234567",
                                                                 city: "Симферополь", inn: "500100732259"))
        let tax = try #require(me.profile?.tax)
        #expect(tax.status == .notRegistered && me.profile?.canBook == false && tax.myTaxLink != nil)
        let mine = try await api.myBookings(scope: .active, limit: 50)
        let shift = try #require(try await api.shifts(city: nil, category: nil, limit: 50, offset: 0).items.first {
            Bookability(shift: $0, myBooking: nil, role: .worker, rules: DemoMeta.meta.rules, now: Date(),
                        conflict: Bookability.conflict(for: $0, among: mine)) == .available
        })
        let bookability = Bookability(shift: shift, myBooking: nil, role: .worker, rules: DemoMeta.meta.rules, now: Date(),
                                      tax: tax)
        guard case .taxRequired = bookability else {
            Issue.record("без статуса запись недоступна: \(bookability)")
            return
        }
        let error = await caught {
            _ = try await api.book(shiftId: shift.id)
        }
        #expect(error?.code == "tax_status_required")
        // Оформил самозанятость в «Мой налог» и проверил снова.
        await api.setNPDRegistered(true)
        let checked = try await api.checkTaxStatus(inn: "500100732259")
        #expect(checked.profile?.canBook == true && checked.profile?.tax?.status == .confirmed)
        _ = try await api.book(shiftId: shift.id)
        await #expect(throws: APIError.self) { _ = try await api.checkTaxStatus(inn: "500100732259") }
    }

    @MainActor
    @Test func detailRefreshesProfileWhenServerRequiresTax() async throws {
        let api = DemoAPI(signedIn: true, npdRegistered: false)
        _ = try await api.registerWorker(WorkerRegistration(consent: true, fullName: "Анна Смирнова",
                                                            birthDate: "2000-04-12", phone: "+79781234567",
                                                            city: "Симферополь", inn: "500100732259"))
        let mine = try await api.myBookings(scope: .active, limit: 50)
        let shift = try #require(try await api.shifts(city: nil, category: nil, limit: 50, offset: 0).items.first {
            Bookability(shift: $0, myBooking: nil, role: .worker, rules: DemoMeta.meta.rules, now: Date(),
                        conflict: Bookability.conflict(for: $0, among: mine)) == .available
        })
        let refreshed = Counter()
        // Профиль в приложении устарел (статус ещё «подтверждён»), а сервер уже требует статус.
        let detail = ShiftDetailModel(api: api, shiftId: shift.id, preview: shift, role: .worker,
                                      rules: DemoMeta.meta.rules, tax: { nil }, onTaxRequired: { await refreshed.increment() })
        await detail.load()
        #expect(detail.bookability == .available)
        #expect(await detail.book() == nil)
        #expect(await refreshed.value == 1)
    }

    @Test func adminSeesRequisitesAndNeedsThemToVerify() async throws {
        let api = DemoAPI(registeredAs: .employer)
        let pending = try await api.pendingEmployers()
        #expect(!pending.isEmpty && pending.allSatisfy { $0.company != nil })
        #expect(pending.first { $0.id == 61 }?.company?.source == "manual")
        #expect(try await api.verifyEmployer(id: 60).verified)
    }

    @Test func oldServerProfileDecodes() throws {
        let root = try #require(try JSONSerialization.jsonObject(with: Fixture.data("me_worker")) as? [String: Any])
        let me = try #require(root["data"] as? [String: Any])
        var profile = try #require(me["profile"] as? [String: Any])
        profile["tax"] = nil
        profile["company"] = nil
        let old = try SmenaJSON.decoder().decode(Profile.self, from: JSONSerialization.data(withJSONObject: profile))
        #expect(old.tax == nil && old.canBook)
        profile["tax"] = ["status": "not_registered", "can_book": false, "message": "Нет статуса",
                          "my_tax_url": "https://npd.nalog.ru/app/"]
        let decoded = try SmenaJSON.decoder().decode(Profile.self, from: JSONSerialization.data(withJSONObject: profile))
        #expect(!decoded.canBook && decoded.tax?.status == .notRegistered)
        let future = try SmenaJSON.decoder().decode(TaxInfo.self, from: Data(#"{"status":"mystery","my_tax_url":"javascript:alert(1)"}"#.utf8))
        #expect(future.status == .pending && future.myTaxLink == nil)
    }

    @Test func clientSendsNestedSnakeCaseCompany() async throws {
        let transport = FakeTransport()
        try transport.stub("POST", "/me/registration", fixture: "me_worker")
        try transport.stub("GET", "/lookup/bank",
                           body: #"{"data":{"bik":"044525225","name":"ПАО Сбербанк","corr_account":"30101810400000000225"}}"#)
        try transport.stub("POST", "/me/tax-check", fixture: "me_worker")
        let tokens = MemoryTokenStore(token: SessionToken(accessToken: "t", expiresAt: .distantFuture, telegramId: 1))
        let api = SmenaClient(baseURL: URL(string: "https://api.example.ru/")!, transport: transport, tokens: tokens)
        _ = try await api.registerEmployer(EmployerRegistration(consent: true, phone: "+79787654321", city: "Ялта",
                                                                company: requisites()))
        let body = try transport.lastBody()
        #expect(body["role"] as? String == "employer")
        let company = try #require(body["company"] as? [String: Any])
        #expect(company["signatory_basis"] as? String == "charter")
        #expect(company["account"] as? String == sberAccount)
        #expect(company["doc_email"] as? String == "docs@example.ru")
        #expect(try await api.lookupBank(bik: Self.bik).corrAccount == "30101810400000000225")
        #expect(transport.lastRequest?.url?.query == "bik=044525225")
        _ = try await api.checkTaxStatus(inn: nil)
        #expect(transport.lastRequest?.httpMethod == "POST" && transport.lastRequest?.url?.path == "/api/v1/me/tax-check")
    }
}
