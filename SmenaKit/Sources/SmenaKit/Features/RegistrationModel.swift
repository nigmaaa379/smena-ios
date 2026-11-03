import Foundation
import Observation

/// Регистрация исполнителя (самозанятый или ИП) или компании с реквизитами. Проверки — как на сервере,
/// ошибки сервера по полям показываются там же, где локальные.
@Observable @MainActor
public final class RegistrationModel {
    public var role: Role = .worker
    public var fullName = ""
    public var birthDate: Date
    public var phone = ""
    public var city: String
    public var inn = ""
    /// Контактное лицо компании; пусто — подписант договора.
    public var contactName = ""
    /// Реквизиты компании — для договоров и актов.
    public let company: CompanyFormModel
    public var consent = false

    public private(set) var issues: [String: String] = [:]
    public private(set) var isSubmitting = false
    public private(set) var errorMessage: String?

    public let meta: Meta
    private let api: any SmenaAPI
    private let now: @Sendable () -> Date

    /// - Parameter prefill: имя, телефон и дата рождения от Яндекс ID, VK ID или Apple — подставляются,
    ///   их можно поправить.
    public init(api: any SmenaAPI, meta: Meta, prefill: Prefill? = nil, now: @escaping @Sendable () -> Date = Date.init) {
        self.api = api
        self.meta = meta
        self.now = now
        city = meta.cities.first?.name ?? ""
        birthDate = MoscowTime.calendar.date(byAdding: .year, value: -25, to: now()) ?? now()
        let name = prefill?.fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        company = CompanyFormModel(api: api, meta: meta.companyMeta, signatoryPrefill: name)
        fullName = name
        contactName = name
        if let raw = prefill?.phone, case .success(let normalized) = Validation.phone(raw) {
            phone = Format.phone(normalized)
        }
        if let born = Self.prefilledBirthDate(prefill?.birthDate), born <= latestBirthDate, born >= earliestBirthDate {
            birthDate = born
        }
    }

    /// Дата `ГГГГ-ММ-ДД` от провайдера — полдень по Москве, чтобы день не сдвинулся.
    private static func prefilledBirthDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let parts = raw.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, raw.count == 10 else { return nil }
        guard let date = MoscowTime.date(year: parts[0], month: parts[1], day: parts[2], hour: 12) else { return nil }
        let check = MoscowTime.calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == parts[0], check.month == parts[1], check.day == parts[2] else { return nil }
        return date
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
        return issues.isEmpty && (role == .worker || company.issues.isEmpty)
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
            let requisites = company.collect()
            let contact = contactName.isBlank ? "" : Validation.name(contactName, field: "contact_name",
                                                                     label: "Контактное лицо").value(collectingInto: &found)
            if let requisites, let contact, let phoneValue, found.isEmpty {
                request = .employer(EmployerRegistration(consent: consent, contactName: contact, phone: phoneValue,
                                                         city: city, company: requisites))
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
        guard let request = makeRequest() else {
            if issues.isEmpty, !company.issues.isEmpty { errorMessage = "Проверьте отмеченные поля реквизитов." }
            return nil
        }
        isSubmitting = true
        defer { isSubmitting = false }
        return await attempt({
            switch request {
            case .worker(let registration): try await api.registerWorker(registration)
            case .employer(let registration): try await api.registerEmployer(registration)
            }
        }, onError: { error in
            let fields = (error as? APIError)?.fieldErrors ?? [:]
            issues.merge(fields.filter { !$0.key.hasPrefix("company.") }) { local, _ in local }
            company.absorb(fields)
            errorMessage = fields.isEmpty ? error.userMessage : "Проверьте отмеченные поля."
        })
    }
}
