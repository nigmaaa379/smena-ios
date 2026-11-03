import Foundation

/// Тексты бизнес-модели: тарифы, своя команда, перевод в штат, уровни — одинаковые в приложении и тестах.
public enum BusinessText {
    public static let teamWhy = "Своя команда — исполнители, которые уже работали у вас или пришли по вашему коду. "
        + "Их смены идут по сниженной комиссии, а смену можно показать только им."
    public static let contactsHidden = "Телефон откроется после первой смены, в своей команде или за 2 часа до начала."
    public static let workerTeamsWhy = "Вступите в команду по коду компании — она сможет звать вас на смены напрямую, "
        + "а вы первыми увидите её смены."
    public static let hireWhy = "Перевод в штат: компания предлагает трудовой договор. Самозанятым брать смены у бывшего "
        + "работодателя нельзя два года после увольнения (422-ФЗ)."

    public static func percent(_ value: Double) -> String { Format.decimal(value) + "%" }

    public static func source(_ source: TeamSource) -> String {
        switch source {
        case .invite: "Пришёл по вашему коду"
        case .platform: "Нашли друг друга в сервисе"
        case .auto: "После первых смен у вас"
        }
    }

    public static func workerSource(_ source: TeamSource) -> String {
        switch source {
        case .invite: "Вступили по коду"
        case .platform: "Вступили по коду после смен"
        case .auto: "После первых смен"
        }
    }

    public static func level(_ code: LevelCode?) -> (title: String, tone: StatusTone)? {
        switch code {
        case .reliable: ("Надёжный", .positive)
        case .regular: ("Опытный", .accent)
        case .new: ("Новичок", .neutral)
        case nil: nil
        }
    }

    public static func hireStatus(_ status: HireStatus) -> (title: String, tone: StatusTone) {
        switch status {
        case .pending: ("Ждёт ответа", .accent)
        case .accepted: ("Принято", .positive)
        case .declined: ("Отказ", .negative)
        case .cancelled: ("Отозвано", .neutral)
        case .expired: ("Истекло", .neutral)
        }
    }

    /// Метки смены в ленте и у владельца: только своей команде, срочно, гарантия, страховка.
    public static func badges(_ shift: Shift) -> [(title: String, tone: StatusTone)] {
        var result: [(title: String, tone: StatusTone)] = []
        if shift.teamOnly { result.append(("Для своей команды", .accent)) }
        if shift.isUrgent { result.append(("Срочно", .negative)) }
        if shift.hasGuarantee { result.append(("Гарантия выхода", .positive)) }
        if shift.hasInsurance { result.append(("Страховка", .neutral)) }
        return result
    }

    /// Цена тарифа: «0 ₽», «4 900 ₽ за точку», «14 900 ₽» — без НДС, как в оферте.
    public static func price(_ tariff: Tariff) -> String {
        if tariff.isFree { return "0\(Format.nbsp)₽" }
        return tariff.perPoint ? "\(Format.money(tariff.monthly)) за точку" : Format.money(tariff.monthly)
    }

    /// Строки условий тарифа для карточки сравнения.
    public static func terms(_ tariff: Tariff, freeHireHours: Int) -> [String] {
        var lines = [
            "Комиссия за новую пару — \(percent(tariff.newPct))",
            "Своя команда — \(percent(tariff.teamPct))",
            tariff.guaranteeIncluded ? "Гарантия выхода включена" : "Гарантия выхода +\(percent(tariff.guaranteePct))",
            tariff.hireFee == 0 ? "Перевод в штат бесплатно"
                : "Перевод в штат \(Format.money(tariff.hireFee)), после \(freeHireHours)\(Format.nbsp)ч — бесплатно",
        ]
        if tariff.maxPoints > 1 {
            lines.append(tariff.perPoint ? "До \(tariff.maxPoints) точек" : "До \(tariff.maxPoints) точек включено")
        }
        return lines
    }

    public static func current(_ sub: Subscription) -> String {
        var text = "«\(sub.title)»"
        if sub.points > 1 { text += ", " + Format.count(sub.points, "точка", "точки", "точек") }
        if let until = sub.until { text += " до \(Format.dayMonth(until))" }
        return text
    }

    /// Что произошло после смены тарифа — для уведомления.
    public static func changed(_ state: TariffsState) -> String {
        let sub = state.current
        if let next = sub.nextTitle, let until = sub.until {
            return "С \(Format.dayMonth(until)) — тариф «\(next)». До этого действует «\(sub.title)»."
        }
        if let charged = state.charged, charged > 0 {
            return "Тариф \(current(sub)) подключён. С баланса списано \(Format.money(charged))."
        }
        return "Тариф «\(sub.title)» подключён."
    }

    /// Подсказка под переключателем автопродления.
    public static func autopayHint(_ autopay: Autopay) -> String {
        if autopay.isActive, let card = autopay.card {
            return "В конце периода спишем с баланса, а если на нём не хватит — с карты "
                + "\(card.title.isEmpty ? "компании" : card.title). Тариф не прервётся."
        }
        return "Сейчас тариф продлевается только с баланса: не хватит денег — перейдёте на «Старт». "
            + "Включите, чтобы недостающее списывалось с карты компании из кошелька."
    }

    /// Сообщение после переключения автопродления.
    public static func autopayChanged(_ autopay: Autopay) -> String {
        if autopay.isActive, let card = autopay.card {
            return "Автопродление включено: \(card.title.isEmpty ? "карта компании" : card.title)."
        }
        return "Автопродление выключено: тариф продлевается только с баланса."
    }

    /// Ставка исполнителя у компании: команда или сколько смен до неё.
    public static func memberRate(_ member: TeamMember, team: Double?, new: Double?) -> String {
        if member.status == .hired { return "В штате" }
        if member.teamRate { return "Ставка команды" + (team.map { " " + percent($0) } ?? "") }
        return "Новая пара" + (new.map { " " + percent($0) } ?? "") + ": ещё "
            + Format.count(member.newPairLeft, "смена", "смены", "смен")
    }

    public static func hirePrice(_ member: TeamMember) -> String {
        if member.hireFee == 0 { return "Бесплатно" }
        return "\(Format.money(member.hireFee)) с НДС · бесплатно через \(Format.decimal(member.freeHireHoursLeft))\(Format.nbsp)ч"
    }

    public static func offerFrom(_ offer: HireOffer) -> String { offer.employer?.name ?? "Компания" }

    /// «Получить сейчас»: сколько удержат за мгновенную выплату.
    public static func instantLabel(_ payout: Payout, free: Bool, pct: Double) -> String {
        let fee = Pricing.instantFee(payout.amount, free: free, pct: pct)
        return fee == 0 ? "Получить сейчас · бесплатно" : "Получить сейчас · −\(Format.money(fee))"
    }
}
