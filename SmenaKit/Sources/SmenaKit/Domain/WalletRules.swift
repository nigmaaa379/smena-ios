import Foundation

/// Тексты и правила кошелька — одинаковые в iOS и Android.
public enum WalletText {
    public static let topupMax = 100_000_000

    /// Сумма операции со знаком: «+2 400 ₽», «−5 000 ₽».
    public static func signedMoney(_ amount: Int) -> String { (amount > 0 ? "+" : "") + Format.money(amount) }

    /// Вторая строка способа (название с банком и номером уже в `title`).
    public static func subtitle(_ method: PaymentMethod) -> String {
        if method.status == .pending { return "Ждёт подтверждения карты" }
        if method.type == .sbp { return "Перевод по номеру телефона" }
        return method.purpose == .payout ? "Выплаты на карту" : "Оплата смен"
    }

    public static let noPayoutMethod = "Добавьте номер для СБП или карту — без них выплаты за смены не дойдут."

    /// Подсказка, если выплаты не прошли или выплачивать некуда.
    public static func payoutHint(_ wallet: Wallet) -> String? {
        guard let summary = wallet.summary else { return nil }
        let hasActive = wallet.payoutMethods.contains { $0.isActive }
        if !hasActive && (summary.pending > 0 || summary.guaranteed > 0) { return noPayoutMethod }
        if summary.failed > 0 {
            return "Выплаты не прошли: \(Format.money(summary.failed)). Проверьте номер и банк или добавьте другой способ — повторим автоматически."
        }
        return nil
    }

    /// Проверка суммы пополнения: `nil` — сумма подходит.
    public static func topupIssue(_ amount: Int?, min: Int) -> String? {
        guard let amount, amount > 0 else { return "Укажите сумму пополнения." }
        if amount < min { return "Минимальная сумма — \(Format.money(min))." }
        if amount > topupMax { return "Слишком большая сумма — не больше \(Format.money(topupMax))." }
        return nil
    }

    /// Сумма из поля ввода: цифры без пробелов и «₽».
    public static func parseAmount(_ text: String) -> Int? {
        let digits = text.filter { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 10, let value = Int64(digits), value <= Int64(Int32.max) else { return nil }
        return Int(value)
    }

    /// Реквизиты счёта одним текстом — для копирования в банк-клиент.
    public static func invoiceText(_ topup: Topup) -> String {
        guard let r = topup.invoice.recipient else {
            return "Счёт \(topup.number) на \(Format.money(topup.amount))\n\(topup.invoice.purpose)"
        }
        var lines = ["Получатель: \(r.name)", "ИНН: \(r.inn)"]
        if !r.kpp.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("КПП: \(r.kpp)") }
        lines += ["Расчётный счёт: \(r.account)", "Банк: \(r.bank)", "БИК: \(r.bik)"]
        if !r.corr.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("Корр. счёт: \(r.corr)") }
        lines += ["Сумма: \(topup.amount) ₽", "Назначение платежа: \(topup.invoice.purpose)"]
        return lines.joined(separator: "\n")
    }

    public static let topupHow = "Оплатите счёт с расчётного счёта компании — назначение платежа укажите точно как в счёте. "
        + "Деньги зачислятся на баланс, когда поступят (обычно 1 рабочий день)."
}

extension TopupStatus {
    public var title: String {
        switch self {
        case .awaiting: return "Ждёт оплаты"
        case .paid: return "Зачислено"
        case .cancelled: return "Отменён"
        }
    }

    public var tone: StatusTone {
        switch self {
        case .awaiting: return .accent
        case .paid: return .positive
        case .cancelled: return .neutral
        }
    }
}

extension TransactionStatus {
    public var tone: StatusTone {
        switch self {
        case .done: return .positive
        case .pending, .held: return .accent
        case .failed: return .negative
        case .cancelled: return .neutral
        }
    }
}

/// Вариант оплаты смены на экране оплаты.
public struct FundingOption: Sendable, Equatable, Hashable, Identifiable {
    public var source: FundingSource
    public var methodId: Int?
    public var title: String
    public var subtitle: String
    public var enabled: Bool

    public init(source: FundingSource, methodId: Int?, title: String, subtitle: String, enabled: Bool = true) {
        self.source = source
        self.methodId = methodId
        self.title = title
        self.subtitle = subtitle
        self.enabled = enabled
    }

    public var id: String { "\(source.rawValue):\(methodId ?? 0)" }

    /// Чем можно оплатить смену: страница оплаты всегда, сохранённые карты, баланс (если денег хватает).
    /// Без кошелька — только страница оплаты.
    public static func options(_ funding: Funding, wallet: Wallet?) -> [FundingOption] {
        var options = [FundingOption(source: .checkout, methodId: nil, title: "Картой или СБП",
                                     subtitle: "На странице оплаты платёжного партнёра")]
        guard let wallet, !wallet.isWorker else { return options }
        for card in wallet.activeCards.sorted(by: { $0.isDefault && !$1.isDefault }) {
            options.append(FundingOption(source: .card, methodId: card.id, title: card.title,
                                         subtitle: "Сохранённая карта" + (card.isDefault ? " · основная" : "")))
        }
        if let balance = wallet.balance, balance.available > 0 || wallet.canTopup {
            let enough = balance.available >= funding.total
            let subtitle = enough ? "Доступно \(Format.money(balance.available))"
                : "Доступно \(Format.money(balance.available)) — не хватает \(Format.money(funding.total - balance.available))"
            options.append(FundingOption(source: .balance, methodId: nil, title: "С баланса компании", subtitle: subtitle,
                                         enabled: enough))
        }
        return options
    }

    /// Вариант по умолчанию: основная карта, иначе баланс (если хватает), иначе страница оплаты.
    public static func preferred(_ options: [FundingOption], wallet: Wallet?) -> FundingOption? {
        if let defaultCard = wallet?.activeCards.first(where: \.isDefault)?.id,
           let card = options.first(where: { $0.source == .card && $0.methodId == defaultCard }) {
            return card
        }
        return options.first { $0.source == .balance && $0.enabled } ?? options.first
    }
}

/// Форма номера для выплат по СБП: телефон и банк из списка участников СБП.
public struct SbpDraft: Sendable, Equatable {
    public var phone: String
    public var bank: String

    public init(phone: String = "", bank: String = "") {
        self.phone = phone
        self.bank = bank
    }

    /// Ошибки по полям `phone`, `bank`; пусто — можно отправлять.
    public func issues() -> [String: String] {
        var issues: [String: String] = [:]
        if case let .failure(issue) = Validation.phone(phone) { issues["phone"] = issue.message }
        if bank.trimmingCharacters(in: .whitespaces).isEmpty { issues["bank"] = "Выберите банк, в котором открыт счёт на этот номер." }
        return issues
    }

    public var normalizedPhone: String? { try? Validation.phone(phone).get() }
}
