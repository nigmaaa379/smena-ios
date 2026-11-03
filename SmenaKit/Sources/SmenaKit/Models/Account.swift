import Foundation

public enum Role: String, Codable, Sendable, CaseIterable {
    case worker
    case employer
}

/// Текущий пользователь (`GET /api/v1/me`). Аккаунт один, способов входа может быть несколько:
/// Telegram, почта, телефон, Яндекс ID, VK ID, Apple. `telegramId` — если привязан Telegram (уведомления бота).
public struct Me: Codable, Sendable, Equatable {
    /// Нет у старых версий сервера (там аккаунт = Telegram ID).
    public var userId: Int64?
    public var telegramId: Int64?
    public var isAdmin: Bool
    public var registered: Bool
    public var profile: Profile?
    public var identities: [Identity]?
    /// Данные от способов входа для анкеты (только до регистрации).
    public var prefill: Prefill?
    /// Оферта сервиса: `nil` — старый сервер или анкета не заполнена.
    public var offer: OfferStatus?
    /// Сколько актов ждут подписи пользователя.
    public var documentsAwaiting: Int?
    /// Обращения в поддержку с непрочитанным ответом.
    public var supportUnread: Int?

    public init(userId: Int64? = nil, telegramId: Int64? = nil, isAdmin: Bool, registered: Bool, profile: Profile?,
                identities: [Identity]? = nil, prefill: Prefill? = nil, offer: OfferStatus? = nil, documentsAwaiting: Int? = nil,
                supportUnread: Int? = nil) {
        self.userId = userId
        self.telegramId = telegramId
        self.isAdmin = isAdmin
        self.registered = registered
        self.profile = profile
        self.identities = identities
        self.prefill = prefill
        self.offer = offer
        self.documentsAwaiting = documentsAwaiting
        self.supportUnread = supportUnread
    }

    /// Стабильный идентификатор аккаунта (для старого сервера — Telegram ID).
    public var accountId: Int64 { userId ?? telegramId ?? 0 }

    public var loginMethods: [Identity] { identities ?? [] }

    public func hasIdentity(_ method: AuthMethod) -> Bool {
        loginMethods.contains { $0.provider == method.rawValue }
    }
}

/// Способ входа аккаунта (`/api/v1/me/identities`).
public struct Identity: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int64
    public var provider: String
    public var title: String
    public var display: String
    public var createdAt: Date?
    /// `false` — способ, с которым аккаунт создан в боте: его отвязать нельзя.
    public var removable: Bool

    public init(id: Int64, provider: String, title: String = "", display: String = "", createdAt: Date? = nil,
                removable: Bool = true) {
        self.id = id
        self.provider = provider
        self.title = title
        self.display = display
        self.createdAt = createdAt
        self.removable = removable
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        provider = try c.decode(String.self, forKey: .provider)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        display = try c.decodeIfPresent(String.self, forKey: .display) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        removable = try c.decodeIfPresent(Bool.self, forKey: .removable) ?? true
    }

    public var method: AuthMethod? { AuthMethod(rawValue: provider) }

    /// Название для экрана: от сервера, иначе — известное приложению.
    public var displayTitle: String {
        if !title.isEmpty { return title }
        return method?.title ?? provider
    }
}

/// Подсказки для анкеты: имя, почта, телефон, дата рождения (`ГГГГ-ММ-ДД`) от Яндекса, VK или Apple.
public struct Prefill: Codable, Sendable, Equatable {
    public var fullName: String?
    public var email: String?
    public var phone: String?
    public var birthDate: String?

    public init(fullName: String? = nil, email: String? = nil, phone: String? = nil, birthDate: String? = nil) {
        self.fullName = fullName
        self.email = email
        self.phone = phone
        self.birthDate = birthDate
    }
}

/// Способы входа, которые знает приложение. Сервер присылает включённые в `meta.auth.methods`.
public enum AuthMethod: String, Codable, Sendable, CaseIterable, Identifiable {
    case telegram
    case email
    case phone
    case yandex
    case vk
    case apple

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .telegram: "Telegram"
        case .email: "Почта"
        case .phone: "Телефон"
        case .yandex: "Яндекс ID"
        case .vk: "VK ID"
        case .apple: "Apple"
        }
    }

    /// Вход через страницу провайдера в браузере.
    public var isOAuth: Bool { self == .yandex || self == .vk }

    public var otpChannel: OtpChannel? {
        switch self {
        case .email: .email
        case .phone: .phone
        default: nil
        }
    }
}

public enum OtpChannel: String, Codable, Sendable, Identifiable {
    case email
    case phone

    public var id: String { rawValue }
}

/// Отправленный код: куда (маской), сколько живёт, когда можно запросить снова.
public struct OtpChallenge: Codable, Sendable, Equatable {
    public var id: String
    public var channel: String
    public var maskedDestination: String
    public var expiresAt: Date
    public var resendAfterS: Int
    public var codeLength: Int

    public init(id: String, channel: String, maskedDestination: String, expiresAt: Date, resendAfterS: Int = 60,
                codeLength: Int = 6) {
        self.id = id
        self.channel = channel
        self.maskedDestination = maskedDestination
        self.expiresAt = expiresAt
        self.resendAfterS = resendAfterS
        self.codeLength = codeLength
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        channel = try c.decode(String.self, forKey: .channel)
        maskedDestination = try c.decodeIfPresent(String.self, forKey: .maskedDestination) ?? ""
        expiresAt = try c.decode(Date.self, forKey: .expiresAt)
        resendAfterS = try c.decodeIfPresent(Int.self, forKey: .resendAfterS) ?? 60
        codeLength = try c.decodeIfPresent(Int.self, forKey: .codeLength) ?? 6
    }
}

/// Вход через Яндекс ID или VK ID: страница провайдера и секрет для обмена (секрет не покидает приложение).
public struct OAuthStart: Codable, Sendable, Equatable {
    public var id: String
    public var secret: String
    public var expiresAt: Date
    public var authorizeUrl: URL
    public var callbackScheme: String?

    public init(id: String, secret: String, expiresAt: Date, authorizeUrl: URL, callbackScheme: String? = "nasmenu") {
        self.id = id
        self.secret = secret
        self.expiresAt = expiresAt
        self.authorizeUrl = authorizeUrl
        self.callbackScheme = callbackScheme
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
    /// Статус самозанятого или ИП (только у исполнителя). Старый сервер не присылает — запись не ограничена.
    public var tax: TaxInfo?
    /// Реквизиты компании (только у работодателя; `nil` — ещё не заполнены).
    public var company: Company?
    /// Исполнитель: забирать выплаты сразу после подтверждения смены (удержание 1 %, «Надёжным» — бесплатно).
    public var instantPayouts: Bool?
    /// Исполнитель: уровень «Новичок» / «Опытный» / «Надёжный».
    public var level: WorkerLevel?
    /// Компания: текущий тариф (если включены тарифы).
    public var tariff: Subscription?

    public init(role: Role, fullName: String, companyName: String? = nil, displayName: String, phone: String,
                region: String, city: String, innMasked: String, birthDate: String? = nil, verified: Bool = false,
                blocked: Bool = false, strikes: Int = 0, maxStrikes: Int = 3, notifyNew: Bool = true,
                rating: Double? = nil, ratingCount: Int = 0, payoutBank: String? = nil, tax: TaxInfo? = nil,
                company: Company? = nil, instantPayouts: Bool? = nil, level: WorkerLevel? = nil,
                tariff: Subscription? = nil) {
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
        self.tax = tax
        self.company = company
        self.instantPayouts = instantPayouts
        self.level = level
        self.tariff = tariff
    }

    public var isWorker: Bool { role == .worker }
    /// Можно ли брать смены: исполнитель с подтверждённым статусом (или старый сервер без проверки).
    public var canBook: Bool { isWorker && (tax?.canBook ?? true) }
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

/// Сессия: короткий access-токен и долгий refresh-токен для его продления.
/// Старые сохранённые токены (без refresh) читаются и просто истекают, как раньше.
public struct SessionToken: Codable, Sendable, Equatable {
    public var accessToken: String
    public var tokenType: String
    public var expiresAt: Date
    /// Только у старых версий сервера.
    public var telegramId: Int64?
    public var refreshToken: String?
    public var refreshExpiresAt: Date?
    public var userId: Int64?
    public var method: String?

    public init(accessToken: String, tokenType: String = "Bearer", expiresAt: Date, telegramId: Int64? = nil,
                refreshToken: String? = nil, refreshExpiresAt: Date? = nil, userId: Int64? = nil, method: String? = nil) {
        self.accessToken = accessToken
        self.tokenType = tokenType
        self.expiresAt = expiresAt
        self.telegramId = telegramId
        self.refreshToken = refreshToken
        self.refreshExpiresAt = refreshExpiresAt
        self.userId = userId
        self.method = method
    }

    public func isValid(at now: Date) -> Bool { expiresAt > now }

    public func canRefresh(at now: Date) -> Bool {
        guard refreshToken != nil, let refreshExpiresAt else { return false }
        return refreshExpiresAt > now
    }
}

public enum LoginPoll: Sendable, Equatable {
    case pending
    case approved(SessionToken)
    /// Вход был привязкой способа к текущему аккаунту — сессия не меняется.
    case linked(Identity)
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

/// Регистрация компании: телефон и город профиля, контактное лицо (пусто — подписант) и реквизиты.
public struct EmployerRegistration: Codable, Sendable, Equatable {
    public var role = Role.employer
    public var consent: Bool
    public var contactName: String
    public var phone: String
    public var city: String
    public var company: CompanyRequisites

    public init(consent: Bool, contactName: String = "", phone: String, city: String, company: CompanyRequisites) {
        self.consent = consent
        self.contactName = contactName
        self.phone = phone
        self.city = city
        self.company = company
    }
}

/// Частичное обновление профиля: `nil` — поле не меняется.
public struct ProfileUpdate: Codable, Sendable, Equatable {
    public var city: String?
    public var notifyNew: Bool?
    public var payoutBank: String?
    /// Исполнитель: мгновенные выплаты по умолчанию.
    public var instantPayouts: Bool?

    public init(city: String? = nil, notifyNew: Bool? = nil, payoutBank: String? = nil, instantPayouts: Bool? = nil) {
        self.city = city
        self.notifyNew = notifyNew
        self.payoutBank = payoutBank
        self.instantPayouts = instantPayouts
    }
}
