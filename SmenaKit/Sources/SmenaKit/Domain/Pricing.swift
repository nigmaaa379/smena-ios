import Foundation

/// Цена смены — те же формулы, что `services/pricing.py` сервера: предпросмотр в форме без запроса.
/// Резерв — по ставке «новая пара» (смена «только своей команде» — сразу по ставке команды),
/// опции — за каждое место, НДС — сверху на услуги сервиса. Окончательную сумму считает сервер при оплате.
public enum Pricing {
    /// Тарифы по умолчанию — если сервер не прислал каталог (демо, старый сервер).
    public static let defaultTariffs: [Tariff] = [
        Tariff(code: "start", title: "Старт", monthly: 0, perPoint: false, maxPoints: 1, newPct: 15, teamPct: 6,
               guaranteePct: 5, hireFee: 15_000, audience: "Разовые смены"),
        Tariff(code: "business", title: "Бизнес", monthly: 4_900, monthlyWithVat: 5_978, perPoint: true, maxPoints: 20,
               newPct: 12, teamPct: 3, guaranteePct: 3, hireFee: 10_000, audience: "От ~55 смен в месяц"),
        Tariff(code: "network", title: "Сеть", monthly: 14_900, monthlyWithVat: 18_178, perPoint: false, maxPoints: 5,
               newPct: 10, teamPct: 2, guaranteePct: 0, guaranteeIncluded: true, hireFee: 0,
               audience: "Сети и склады, до 5 точек"),
    ]

    /// Процент от суммы в рублях с округлением вверх, как на сервере.
    public static func pct(_ amount: Int, _ percent: Double) -> Int {
        guard amount > 0, percent > 0 else { return 0 }
        return Int((Double(amount) * percent / 100 - 1e-9).rounded(.up))
    }

    public static func withVat(_ amount: Int, _ vatPct: Double) -> Int { amount + pct(amount, vatPct) }

    /// Ставки компании: из подписки профиля или тарифа из каталога.
    public struct Rates: Sendable, Equatable {
        public var newPct: Double
        public var teamPct: Double
        public var guaranteePct: Double
        public var vatPct: Double
        public var urgentFee: Int
        public var insuranceFee: Int
        public var guaranteeIncluded: Bool

        public init(newPct: Double, teamPct: Double, guaranteePct: Double, vatPct: Double, urgentFee: Int = 199,
                    insuranceFee: Int = 29, guaranteeIncluded: Bool = false) {
            self.newPct = newPct
            self.teamPct = teamPct
            self.guaranteePct = guaranteePct
            self.vatPct = vatPct
            self.urgentFee = urgentFee
            self.insuranceFee = insuranceFee
            self.guaranteeIncluded = guaranteeIncluded
        }
    }

    public static func rates(_ info: PricingInfo, subscription: Subscription?) -> Rates {
        let tariff = info.tariff(subscription?.tariff) ?? defaultTariffs[0]
        let included = subscription?.guaranteeIncluded ?? tariff.guaranteeIncluded
        return Rates(newPct: subscription?.newPct ?? tariff.newPct, teamPct: subscription?.teamPct ?? tariff.teamPct,
                     guaranteePct: included ? 0 : subscription?.guaranteePct ?? tariff.guaranteePct, vatPct: info.vatPct,
                     urgentFee: info.extras.urgentFee, insuranceFee: info.extras.insuranceFee, guaranteeIncluded: included)
    }

    /// Одна комиссия (PRICING=flat): без НДС сверху и платных опций.
    public static func flat(feePct: Int) -> Rates {
        Rates(newPct: Double(feePct), teamPct: Double(feePct), guaranteePct: 0, vatPct: 0, urgentFee: 0, insuranceFee: 0)
    }

    public static func quote(pay: Int, slots: Int, guarantee: Bool, urgent: Bool, insurance: Bool, teamOnly: Bool,
                             rates: Rates) -> PriceBreakdown {
        let amount = max(pay, 0) * max(slots, 0)
        let commissionPct = teamOnly ? rates.teamPct : rates.newPct
        let commission = pct(amount, commissionPct)
        let guaranteeFee = guarantee || rates.guaranteeIncluded ? pct(amount, rates.guaranteePct) : 0
        let urgentFee = urgent ? rates.urgentFee : 0
        let insuranceFee = insurance ? rates.insuranceFee * max(slots, 0) : 0
        let net = commission + guaranteeFee + urgentFee + insuranceFee
        let vat = pct(net, rates.vatPct)
        return PriceBreakdown(amount: amount, commission: commission, commissionPct: commissionPct, guarantee: guaranteeFee,
                              urgent: urgentFee, insurance: insuranceFee, vat: vat, fee: net + vat,
                              total: amount + net + vat, teamOnly: teamOnly)
    }

    public static func quote(_ draft: ShiftDraft, rates: Rates) -> PriceBreakdown {
        quote(pay: draft.pay, slots: draft.slots, guarantee: draft.guarantee, urgent: draft.urgent,
              insurance: draft.insurance, teamOnly: draft.teamOnly, rates: rates)
    }

    /// Доплата при смене платного тарифа: новый период минус неиспользованный остаток текущего (без НДС).
    public static func switchCharge(current: Tariff, currentPoints: Int, remainingDays: Double, new: Tariff,
                                    newPoints: Int, periodDays: Int = 30) -> Int {
        let days = min(max(remainingDays, 0), Double(periodDays))
        let credit = Int((Double(current.price(points: currentPoints)) * days / Double(periodDays)).rounded(.down))
        return max(new.price(points: newPoints) - credit, 0)
    }

    /// Плата за перевод в штат: после `freeHours` часов совместной работы — бесплатно.
    public static func hireFee(_ tariff: Tariff, hours: Double, freeHours: Int = 300) -> Int {
        hours >= Double(freeHours) ? 0 : tariff.hireFee
    }

    /// Мгновенная выплата: 1 % от суммы, «Надёжным» — бесплатно.
    public static func instantFee(_ amount: Int, free: Bool, pct percent: Double = 1) -> Int {
        free ? 0 : pct(amount, percent)
    }
}
