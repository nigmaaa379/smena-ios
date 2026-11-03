import Foundation

/// Вид документа: оферта, договор и акт по смене, счёт на пополнение.
public enum DocumentKind: String, Codable, Sendable, Hashable, CaseIterable {
    case offer
    case contract
    case act
    case invoice
}

public enum DocumentStatus: String, Codable, Sendable, Hashable {
    case signed
    /// Акт ждёт подписи стороны.
    case awaiting
    case cancelled
    /// Счёт выставлен, ждёт оплаты.
    case issued
    case paid
}

/// Сторона документа.
public enum DocumentParty: String, Codable, Sendable, Hashable {
    case employer
    case worker
}

/// Простая электронная подпись стороны: кто, когда и как подписал.
public struct DocumentSignature: Codable, Sendable, Equatable, Hashable {
    public var party: DocumentParty
    public var signer: String
    public var signedAt: Date
    public var how: String?

    public init(party: DocumentParty, signer: String, signedAt: Date, how: String? = nil) {
        self.party = party
        self.signer = signer
        self.signedAt = signedAt
        self.how = how
    }
}

/// Документ из `GET /api/v1/documents`: содержимое и PDF — на сервере, здесь — карточка и подписи.
public struct SmenaDocument: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var kind: DocumentKind
    public var kindTitle: String?
    public var number: String
    public var title: String
    public var status: DocumentStatus
    public var statusTitle: String?
    public var amount: Int?
    public var createdAt: Date
    public var shiftId: Int?
    public var bookingId: Int?
    public var topupId: Int?
    /// Вторая сторона: компания для исполнителя, исполнитель для компании, получатель для счёта.
    public var counterparty: String?
    /// Можно подписать сейчас (акт, который ждёт подписи пользователя).
    public var canSign: Bool?
    /// SHA-256 содержимого: та же сумма — в PDF и в журнале подписей.
    public var contentHash: String?
    public var signatures: [DocumentSignature]?

    public init(id: Int, kind: DocumentKind, kindTitle: String? = nil, number: String, title: String, status: DocumentStatus,
                statusTitle: String? = nil, amount: Int? = nil, createdAt: Date, shiftId: Int? = nil, bookingId: Int? = nil,
                topupId: Int? = nil, counterparty: String? = nil, canSign: Bool? = nil, contentHash: String? = nil,
                signatures: [DocumentSignature]? = nil) {
        self.id = id
        self.kind = kind
        self.kindTitle = kindTitle
        self.number = number
        self.title = title
        self.status = status
        self.statusTitle = statusTitle
        self.amount = amount
        self.createdAt = createdAt
        self.shiftId = shiftId
        self.bookingId = bookingId
        self.topupId = topupId
        self.counterparty = counterparty
        self.canSign = canSign
        self.contentHash = contentHash
        self.signatures = signatures
    }

    public var isSignable: Bool { canSign ?? false }
    public var allSignatures: [DocumentSignature] { signatures ?? [] }
    public func signature(_ party: DocumentParty) -> DocumentSignature? { allSignatures.first { $0.party == party } }
}

/// Страница документов и сколько актов ждут подписи пользователя.
public struct DocumentList: Sendable, Equatable {
    public var items: [SmenaDocument]
    public var hasMore: Bool
    public var awaiting: Int

    public init(items: [SmenaDocument], hasMore: Bool, awaiting: Int) {
        self.items = items
        self.hasMore = hasMore
        self.awaiting = awaiting
    }
}

/// Ответ `POST /documents/{id}/link`: ссылка на PDF живёт несколько минут и открывается без токена.
public struct DocumentLink: Codable, Sendable, Equatable {
    public var url: String
    public var expiresAt: Date?
    public var filename: String?

    public init(url: String, expiresAt: Date? = nil, filename: String? = nil) {
        self.url = url
        self.expiresAt = expiresAt
        self.filename = filename
    }
}

/// Статус оферты пользователя (`me.offer`).
public struct OfferStatus: Codable, Sendable, Equatable {
    public var version: String
    public var accepted: Bool
    public var url: String?
    public var acceptedAt: Date?
    /// Сервер не даст записаться, опубликовать смену или выставить счёт, пока оферта не принята.
    public var required: Bool?

    public init(version: String, accepted: Bool, url: String? = nil, acceptedAt: Date? = nil, required: Bool? = true) {
        self.version = version
        self.accepted = accepted
        self.url = url
        self.acceptedAt = acceptedAt
        self.required = required
    }

    public var needsAcceptance: Bool { (required ?? true) && !accepted }
}

/// Ответ `POST /legal/offer/accept`.
public struct OfferAcceptance: Codable, Sendable, Equatable {
    public var offer: OfferStatus
    public var document: SmenaDocument

    public init(offer: OfferStatus, document: SmenaDocument) {
        self.offer = offer
        self.document = document
    }
}

/// Документы в `meta`.
public struct DocumentsMeta: Codable, Sendable, Equatable {
    public var offerVersion: String?
    public var offerUrl: String?
    public var offerRequired: Bool?

    public init(offerVersion: String? = nil, offerUrl: String? = nil, offerRequired: Bool? = nil) {
        self.offerVersion = offerVersion
        self.offerUrl = offerUrl
        self.offerRequired = offerRequired
    }
}
