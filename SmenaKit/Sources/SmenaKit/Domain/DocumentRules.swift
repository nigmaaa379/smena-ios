import Foundation

extension DocumentStatus {
    /// Подпись статуса, если сервер не прислал свою.
    public var fallbackTitle: String {
        switch self {
        case .signed: return "Подписан"
        case .awaiting: return "Ждёт подписи"
        case .cancelled: return "Расторгнут"
        case .issued: return "Ждёт оплаты"
        case .paid: return "Оплачен"
        }
    }

    public var tone: StatusTone {
        switch self {
        case .signed, .paid: return .positive
        case .awaiting, .issued: return .accent
        case .cancelled: return .neutral
        }
    }
}

extension DocumentKind {
    public var fallbackTitle: String {
        switch self {
        case .offer: return "Оферта"
        case .contract: return "Договор"
        case .act: return "Акт"
        case .invoice: return "Счёт"
        }
    }

    /// Иконка SF Symbols для списка.
    public var symbol: String {
        switch self {
        case .offer: return "doc.text"
        case .contract: return "signature"
        case .act: return "checkmark.seal"
        case .invoice: return "doc.plaintext"
        }
    }
}

extension DocumentParty {
    public var title: String {
        switch self {
        case .employer: return "Заказчик"
        case .worker: return "Исполнитель"
        }
    }
}

/// Фильтр списка документов: `kind == nil` — все.
public struct DocumentFilter: Sendable, Hashable, Identifiable {
    public var kind: DocumentKind?
    public var title: String
    public var id: String { kind?.rawValue ?? "all" }

    public init(kind: DocumentKind?, title: String) {
        self.kind = kind
        self.title = title
    }
}

/// Тексты раздела «Документы».
public enum DocumentText {
    public static let filters: [DocumentFilter] = [
        DocumentFilter(kind: nil, title: "Все"),
        DocumentFilter(kind: .contract, title: "Договоры"),
        DocumentFilter(kind: .act, title: "Акты"),
        DocumentFilter(kind: .invoice, title: "Счета"),
        DocumentFilter(kind: .offer, title: "Оферта"),
    ]

    public static let signExplained = "Подпись — простая электронная (63-ФЗ): вход в аккаунт подтверждает, что подписываете вы. "
        + "Мы сохраним время, устройство и контрольную сумму документа."
    public static let offerSummary = "Оферта описывает, как работает сервис: договор по смене заключается между компанией и исполнителем, "
        + "оплата резервируется заранее и выплачивается после смены, споры решает поддержка. "
        + "Документы подписываются простой электронной подписью — действиями в аккаунте."
    public static let offerWhy = "Без принятия оферты нельзя записаться на смену, опубликовать смену или выставить счёт."
    public static let empty = "Документов пока нет. Договор появится, когда вы запишетесь на смену или к вашей смене запишется исполнитель."

    public static func status(_ doc: SmenaDocument) -> String {
        doc.statusTitle.flatMap { $0.isEmpty ? nil : $0 } ?? doc.status.fallbackTitle
    }

    public static func kind(_ doc: SmenaDocument) -> String {
        doc.kindTitle.flatMap { $0.isEmpty ? nil : $0 } ?? doc.kind.fallbackTitle
    }

    /// «№ Д-000123 · 3 000 ₽ · 2 ноября» — номер, сумма (у оферты суммы нет) и дата.
    public static func subtitle(_ doc: SmenaDocument) -> String {
        var parts = ["№ \(doc.number)"]
        if let amount = doc.amount, amount > 0 { parts.append(Format.money(amount)) }
        parts.append(Format.dayMonth(doc.createdAt))
        return parts.joined(separator: " · ")
    }

    /// Для подписи: «Заказчик · ООО Ромашка».
    public static func signer(_ signature: DocumentSignature) -> String {
        "\(signature.party.title) · \(signature.signer)"
    }
}
