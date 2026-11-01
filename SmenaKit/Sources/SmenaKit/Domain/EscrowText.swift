import Foundation

/// Тексты и правила безопасной сделки — общие для экранов исполнителя, работодателя и администратора.
public enum EscrowText {
    public static let guaranteed = "Оплата гарантирована"
    public static let guaranteedHint =
        "Работодатель уже внёс оплату — деньги ждут у платёжного партнёра и придут вам по СБП после смены."
    public static let noBankHint = "Укажите банк в профиле — выплата по СБП уйдёт автоматически."

    public static func funding(_ funding: Funding) -> String {
        switch funding.status {
        case .unfunded: return "Не оплачена — исполнители увидят смену после оплаты"
        case .pending: return "Ожидаем оплату"
        case .funded: return "Оплачена · \(Format.money(funding.total)) на безопасной сделке"
        case .settled:
            if let refunded = funding.refundedAmount, refunded > 0 {
                return "Расчёт завершён · возврат \(Format.money(refunded))"
            }
            return "Расчёт завершён"
        }
    }

    public static func payButton(_ funding: Funding) -> String { "Оплатить \(Format.money(funding.total))" }

    /// Пояснение к оплате смены: сколько и за что.
    public static func fundingBreakdown(_ funding: Funding, shift: Shift) -> String {
        let base = "\(Format.money(shift.pay)) × \(Format.count(shift.slots, "место", "места", "мест")) = \(Format.money(funding.amount))"
        return funding.fee > 0 ? "\(base) + комиссия сервиса \(Format.money(funding.fee))" : base
    }
}

extension FundingStatus {
    public var title: String {
        switch self {
        case .unfunded: return "Не оплачена"
        case .pending: return "Ждём оплату"
        case .funded: return "Оплачена"
        case .settled: return "Расчёт завершён"
        }
    }

    public var tone: StatusTone {
        switch self {
        case .unfunded: return .negative
        case .pending: return .accent
        case .funded: return .positive
        case .settled: return .neutral
        }
    }
}

extension EscrowStatus {
    public var title: String {
        switch self {
        case .held: return "Оплата гарантирована"
        case .disputed: return "Оплата заморожена спором"
        case .released: return "Оплата начислена"
        case .paid: return "Оплата выплачена"
        case .refunded: return "Оплата возвращена работодателю"
        case .returned: return "Оплата вернётся работодателю"
        }
    }

    public var tone: StatusTone {
        switch self {
        case .held, .released: return .accent
        case .paid: return .positive
        case .disputed: return .negative
        case .refunded, .returned: return .neutral
        }
    }
}

extension BookingEscrow {
    /// Подробности о деньгах по записи для исполнителя.
    public func workerHint(now: Date) -> String? {
        switch status {
        case .held:
            if let releaseAt, releaseAt > now {
                return "Деньги зарезервированы. Если работодатель не подтвердит смену, оплата придёт автоматически \(Format.dateTime(releaseAt))."
            }
            return "Деньги зарезервированы и придут после подтверждения смены."
        case .disputed: return "Деньги ждут решения поддержки — обычно это занимает до 3 рабочих дней."
        case .released: return payoutError.map { "Выплата не прошла: \($0)." } ?? "Выплата по СБП в пути."
        case .paid: return "\(Format.money(amount)) отправлены вам по СБП."
        case .refunded: return "По решению поддержки оплата возвращена работодателю."
        case .returned: return nil
        }
    }

    /// Подробности о деньгах по записи для работодателя.
    public func employerHint(now: Date) -> String? {
        switch status {
        case .held:
            guard let releaseAt, releaseAt > now else { return nil }
            return "Без подтверждения оплата уйдёт исполнителю автоматически \(Format.dateTime(releaseAt))."
        case .disputed: return "Оплата заморожена до решения поддержки."
        case .released: return payoutError.map { "Выплата задерживается: \($0)." } ?? "Выплата исполнителю в пути."
        case .paid: return "\(Format.money(amount)) выплачены исполнителю."
        case .refunded: return "Оплата вернётся вам."
        case .returned: return "Доля вернётся вам после расчёта по смене."
        }
    }
}

extension Dispute {
    /// Строка о споре для карточек.
    public func summary(pay: Int? = nil) -> String {
        switch status {
        case .open: return "Спор открыт: \(reasonTitle)"
        case .resolved:
            switch resolution {
            case .worker: return "Спор решён в пользу исполнителя"
            case .employer: return "Спор решён в пользу работодателя"
            case .split, nil:
                guard let workerAmount else { return "Спор решён" }
                let of = pay.map { " из \(Format.money($0))" } ?? ""
                return "Спор решён: исполнителю \(Format.money(workerAmount))\(of)"
            }
        }
    }

    public var isOpen: Bool { status == .open }
}

extension DisputeParty {
    public var title: String {
        switch self {
        case .worker: return "Исполнитель"
        case .employer: return "Работодатель"
        }
    }
}

/// Черновик спора: причина из списка + комментарий нужной длины.
public struct DisputeDraft: Sendable, Equatable {
    public var reason: String?
    public var comment: String

    public init(reason: String? = nil, comment: String = "") {
        self.reason = reason
        self.comment = comment
    }

    public func issue(rules: EscrowRules) -> String? {
        let length = comment.trimmingCharacters(in: .whitespacesAndNewlines).count
        if reason == nil { return "Выберите причину." }
        if length < rules.commentMin {
            return "Опишите ситуацию подробнее — минимум \(Format.count(rules.commentMin, "символ", "символа", "символов"))."
        }
        if length > rules.commentMax { return "Слишком длинный комментарий — до \(rules.commentMax) символов." }
        return nil
    }
}

/// Решение спора администратором: сколько получит исполнитель.
public enum DisputeVerdict: Sendable, Equatable, Hashable {
    case toWorker
    case toEmployer
    case split(workerAmount: Int)

    public func workerAmount(pay: Int) -> Int {
        switch self {
        case .toWorker: return pay
        case .toEmployer: return 0
        case let .split(amount): return amount
        }
    }

    /// Сумма из поля ввода: `nil` — если не число или вне 0…pay.
    public static func parseAmount(_ text: String, pay: Int) -> Int? {
        guard let value = Int(text.filter(\.isNumber)), (0...pay).contains(value) else { return nil }
        return value
    }
}
