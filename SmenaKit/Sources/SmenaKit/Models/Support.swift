import Foundation

/// Статус обращения в поддержку.
public enum SupportStatus: String, Codable, Sendable, Hashable, CaseIterable {
    /// Ждёт ответа поддержки.
    case open
    /// Поддержка ответила.
    case answered
    case closed
}

public enum SupportAuthor: String, Codable, Sendable, Hashable {
    case user
    case support
}

public struct SupportMessage: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var author: SupportAuthor
    public var body: String
    public var createdAt: Date

    public init(id: Int, author: SupportAuthor, body: String, createdAt: Date) {
        self.id = id
        self.author = author
        self.body = body
        self.createdAt = createdAt
    }
}

/// Обращение в поддержку (`/api/v1/support/tickets`): тема, статус, переписка.
public struct SupportTicket: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: Int
    public var topic: String
    public var topicTitle: String?
    public var subject: String
    public var status: SupportStatus
    public var statusTitle: String?
    /// Есть ответ поддержки, который пользователь ещё не открыл.
    public var unread: Bool?
    public var bookingId: Int?
    public var createdAt: Date
    public var updatedAt: Date
    public var lastMessage: SupportMessage?
    /// Вся переписка — только в ответе на одно обращение.
    public var messages: [SupportMessage]?

    public init(id: Int, topic: String, topicTitle: String? = nil, subject: String, status: SupportStatus,
                statusTitle: String? = nil, unread: Bool? = false, bookingId: Int? = nil, createdAt: Date, updatedAt: Date,
                lastMessage: SupportMessage? = nil, messages: [SupportMessage]? = nil) {
        self.id = id
        self.topic = topic
        self.topicTitle = topicTitle
        self.subject = subject
        self.status = status
        self.statusTitle = statusTitle
        self.unread = unread
        self.bookingId = bookingId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastMessage = lastMessage
        self.messages = messages
    }

    public var isUnread: Bool { unread ?? false }
    public var isClosed: Bool { status == .closed }
    public var thread: [SupportMessage] { messages ?? [] }
}

/// Обращения пользователя и сколько из них с непрочитанным ответом.
public struct SupportTickets: Sendable, Equatable {
    public var items: [SupportTicket]
    public var hasMore: Bool
    public var unread: Int

    public init(items: [SupportTicket], hasMore: Bool, unread: Int) {
        self.items = items
        self.hasMore = hasMore
        self.unread = unread
    }
}

/// Автор обращения — для администратора.
public struct SupportUser: Codable, Sendable, Equatable, Hashable {
    public var id: Int64
    public var name: String?
    public var role: Role?
    public var phone: String?

    public init(id: Int64, name: String? = nil, role: Role? = nil, phone: String? = nil) {
        self.id = id
        self.name = name
        self.role = role
        self.phone = phone
    }
}

/// Обращение в админке: то же обращение и кто написал.
public struct AdminSupportTicket: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public var ticket: SupportTicket
    public var user: SupportUser

    public var id: Int { ticket.id }

    public init(ticket: SupportTicket, user: SupportUser) {
        self.ticket = ticket
        self.user = user
    }

    private enum CodingKeys: String, CodingKey { case user }

    public init(from decoder: Decoder) throws {
        ticket = try SupportTicket(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        user = try container.decodeIfPresent(SupportUser.self, forKey: .user) ?? SupportUser(id: 0)
    }
}

/// Обращения для администратора и сколько всего ждут ответа.
public struct AdminSupportList: Sendable, Equatable {
    public var items: [AdminSupportTicket]
    public var open: Int

    public init(items: [AdminSupportTicket], open: Int) {
        self.items = items
        self.open = open
    }
}

public struct SupportTopic: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var code: String
    public var title: String
    public var id: String { code }

    public init(code: String, title: String) {
        self.code = code
        self.title = title
    }
}

/// Поддержка в `meta`: темы обращений, длина сообщения, контакт для связи вне приложения.
public struct SupportMeta: Codable, Sendable, Equatable {
    public var topics: [SupportTopic]?
    public var messageMin: Int?
    public var messageMax: Int?
    public var contact: String?

    public init(topics: [SupportTopic]? = nil, messageMin: Int? = nil, messageMax: Int? = nil, contact: String? = nil) {
        self.topics = topics
        self.messageMin = messageMin
        self.messageMax = messageMax
        self.contact = contact
    }

    public static let defaultTopics = [
        SupportTopic(code: "payment", title: "Оплата и выплаты"),
        SupportTopic(code: "shift", title: "Смена и запись"),
        SupportTopic(code: "documents", title: "Документы"),
        SupportTopic(code: "account", title: "Аккаунт и вход"),
        SupportTopic(code: "other", title: "Другое"),
    ]

    public var topicList: [SupportTopic] { (topics?.isEmpty == false ? topics : nil) ?? Self.defaultTopics }
    public var minLength: Int { messageMin ?? 10 }
    public var maxLength: Int { messageMax ?? 2000 }
}

/// На каких платформах сервер умеет слать пуши (настроены ключи APNs и FCM).
public struct PushMeta: Codable, Sendable, Equatable {
    public var ios: Bool?
    public var android: Bool?

    public init(ios: Bool? = nil, android: Bool? = nil) {
        self.ios = ios
        self.android = android
    }
}

/// Ответ `POST /api/v1/devices`.
public struct PushDevice: Codable, Sendable, Equatable {
    public var platform: String
    public var environment: String?
    public var pushEnabled: Bool?

    public init(platform: String, environment: String? = nil, pushEnabled: Bool? = nil) {
        self.platform = platform
        self.environment = environment
        self.pushEnabled = pushEnabled
    }
}

/// Окружение APNs: отладочная сборка получает токены песочницы.
public enum PushEnvironment: String, Sendable {
    case sandbox
    case production
}
