import Foundation
import Observation

/// Регистрация исполнителя (самозанятый) или работодателя. Проверки — как на сервере,
/// ошибки сервера по полям показываются там же, где локальные.
@Observable @MainActor
public final class RegistrationModel {
    public var role: Role = .worker
    public var fullName = ""
    public var birthDate: Date
    public var phone = ""
    public var city: String
    public var inn = ""
    public var companyName = ""
    public var contactName = ""
    public var consent = false

    public private(set) var issues: [String: String] = [:]
    public private(set) var isSubmitting = false
    public private(set) var errorMessage: String?

    public let meta: Meta
    private let api: any SmenaAPI
    private let now: @Sendable () -> Date

    public init(api: any SmenaAPI, meta: Meta, now: @escaping @Sendable () -> Date = Date.init) {
        self.api = api
        self.meta = meta
        self.now = now
        city = meta.cities.first?.name ?? ""
        birthDate = MoscowTime.calendar.date(byAdding: .year, value: -25, to: now()) ?? now()
    }

    /// Самая поздняя допустимая дата рождения (18 лет) — граница для выбора даты.
    public var latestBirthDate: Date {
        MoscowTime.calendar.date(byAdding: .year, value: -18, to: now()) ?? now()
    }

    public var earliestBirthDate: Date {
        MoscowTime.calendar.date(byAdding: .year, value: -100, to: now()) ?? now()
    }

    public func clearIssue(_ field: String) {
        issues[field] = nil
        errorMessage = nil
    }

    /// Проверяет форму; при ошибках заполняет `issues`.
    @discardableResult
    public func validate() -> Bool {
        issues = [:]
        _ = makeRequest()
        return issues.isEmpty
    }

    private enum Request {
        case worker(WorkerRegistration)
        case employer(EmployerRegistration)
    }

    private func makeRequest() -> Request? {
        var found: [String: String] = [:]
        if !consent { found["consent"] = "Нужно согласие на обработку персональных данных." }
        if meta.city(named: city) == nil { found["city"] = "Выберите город из списка." }
        let phoneValue = Validation.phone(phone).value(collectingInto: &found)
        let request: Request?
        switch role {
        case .worker:
            let name = Validation.name(fullName, field: "full_name", label: "ФИО").value(collectingInto: &found)
            let birth = Validation.birthDate(birthDate, today: now()).value(collectingInto: &found)
            let innValue = Validation.inn(inn, personOnly: true).value(collectingInto: &found)
            if let name, let birth, let phoneValue, let innValue, found.isEmpty {
                request = .worker(WorkerRegistration(consent: consent, fullName: name, birthDate: birth,
                                                     phone: phoneValue, city: city, inn: innValue))
            } else {
                request = nil
            }
        case .employer:
            let company = Validation.name(companyName, field: "company_name", label: "Название компании")
                .value(collectingInto: &found)
            let contact = Validation.name(contactName, field: "contact_name", label: "Контактное лицо")
                .value(collectingInto: &found)
            let innValue = Validation.inn(inn, personOnly: false).value(collectingInto: &found)
            if let company, let contact, let phoneValue, let innValue, found.isEmpty {
                request = .employer(EmployerRegistration(consent: consent, companyName: company, contactName: contact,
                                                         phone: phoneValue, city: city, inn: innValue))
            } else {
                request = nil
            }
        }
        issues = found
        return request
    }

    /// Отправляет регистрацию. Возвращает обновлённого пользователя или `nil` при ошибке.
    public func submit() async -> Me? {
        guard !isSubmitting else { return nil }
        errorMessage = nil
        guard let request = makeRequest() else { return nil }
        isSubmitting = true
        defer { isSubmitting = false }
        return await attempt({
            switch request {
            case .worker(let registration): try await api.registerWorker(registration)
            case .employer(let registration): try await api.registerEmployer(registration)
            }
        }, onError: { error in
            let fields = (error as? APIError)?.fieldErrors ?? [:]
            issues.merge(fields) { local, _ in local }
            errorMessage = fields.isEmpty ? error.userMessage : "Проверьте отмеченные поля."
        })
    }
}
