import Foundation

public enum Role: String, Codable, Sendable, CaseIterable {
    case worker
    case employer
}

/// Текущий пользователь (`GET /api/v1/me`). Telegram ID — общий аккаунт с ботом.
public struct Me: Codable, Sendable, Equatable {
    public var telegramId: Int64
    public var isAdmin: Bool
    public var registered: Bool
    public var profile: Profile?

    public init(telegramId: Int64, isAdmin: Bool, registered: Bool, profile: Profile?) {
        self.telegramId = telegramId
        self.isAdmin = isAdmin
        self.registered = registered
        self.profile = profile
    }
}

public struct Profile: Codable, Sendable, Equatable {
    public var role: Role
    public var fullName: String
    public var companyName: String?
    public var displayName: String
    public var phone: String
    public var region: String
    public var city: String
    public var innMasked: String
    public var birthDate: String?
    public var verified: Bool
    public var blocked: Bool
    public var strikes: Int
    public var maxStrikes: Int
    public var notifyNew: Bool
    public var rating: Double?
    public var ratingCount: Int
    public var payoutBank: String?

    public init(role: Role, fullName: String, companyName: String? = nil, displayName: String, phone: String,
                region: String, city: String, innMasked: String, birthDate: String? = nil, verified: Bool = false,
                blocked: Bool = false, strikes: Int = 0, maxStrikes: Int = 3, notifyNew: Bool = true,
                rating: Double? = nil, ratingCount: Int = 0, payoutBank: String? = nil) {
        self.role = role
        self.fullName = fullName
        self.companyName = companyName
        self.displayName = displayName
        self.phone = phone
        self.region = region
        self.city = city
        self.innMasked = innMasked
        self.birthDate = birthDate
        self.verified = verified
        self.blocked = blocked
        self.strikes = strikes
        self.maxStrikes = maxStrikes
        self.notifyNew = notifyNew
        self.rating = rating
        self.ratingCount = ratingCount
        self.payoutBank = payoutBank
    }

    public var isWorker: Bool { role == .worker }
    public var isEmployer: Bool { role == .employer }
}

/// Вход через Telegram-бота: ссылка для бота и секрет опроса (секрет не покидает приложение).
public struct LoginStart: Codable, Sendable, Equatable {
    public var id: String
    public var secret: String
    public var expiresAt: Date
    public var deepLink: URL
    public var appLink: URL

    public init(id: String, secret: String, expiresAt: Date, deepLink: URL, appLink: URL) {
        self.id = id
        self.secret = secret
        self.expiresAt = expiresAt
        self.deepLink = deepLink
        self.appLink = appLink
    }
}

public struct SessionToken: Codable, Sendable, Equatable {
    public var accessToken: String
    public var tokenType: String
    public var expiresAt: Date
    public var telegramId: Int64

    public init(accessToken: String, tokenType: String = "Bearer", expiresAt: Date, telegramId: Int64) {
        self.accessToken = accessToken
        self.tokenType = tokenType
        self.expiresAt = expiresAt
        self.telegramId = telegramId
    }
}

public enum LoginPoll: Sendable, Equatable {
    case pending
    case approved(SessionToken)
}

public struct WorkerRegistration: Codable, Sendable, Equatable {
    public var role = Role.worker
    public var consent: Bool
    public var fullName: String
    /// ISO-дата `ГГГГ-ММ-ДД`.
    public var birthDate: String
    public var phone: String
    public var city: String
    public var inn: String

    public init(consent: Bool, fullName: String, birthDate: String, phone: String, city: String, inn: String) {
        self.consent = consent
        self.fullName = fullName
        self.birthDate = birthDate
        self.phone = phone
        self.city = city
        self.inn = inn
    }
}

public struct EmployerRegistration: Codable, Sendable, Equatable {
    public var role = Role.employer
    public var consent: Bool
    public var companyName: String
    public var contactName: String
    public var phone: String
    public var city: String
    public var inn: String

    public init(consent: Bool, companyName: String, contactName: String, phone: String, city: String, inn: String) {
        self.consent = consent
        self.companyName = companyName
        self.contactName = contactName
        self.phone = phone
        self.city = city
        self.inn = inn
    }
}

/// Частичное обновление профиля: `nil` — поле не меняется.
public struct ProfileUpdate: Codable, Sendable, Equatable {
    public var city: String?
    public var notifyNew: Bool?
    public var payoutBank: String?

    public init(city: String? = nil, notifyNew: Bool? = nil, payoutBank: String? = nil) {
        self.city = city
        self.notifyNew = notifyNew
        self.payoutBank = payoutBank
    }
}
