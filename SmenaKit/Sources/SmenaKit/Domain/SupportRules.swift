import Foundation

extension SupportStatus {
    public var fallbackTitle: String {
        switch self {
        case .open: return "Ждёт ответа"
        case .answered: return "Есть ответ"
        case .closed: return "Закрыто"
        }
    }

    public var tone: StatusTone {
        switch self {
        case .answered: return .accent
        case .open, .closed: return .neutral
        }
    }
}

/// Тексты и проверки раздела «Поддержка».
public enum SupportText {
    public static let intro = "Напишите, что случилось: ответ придёт сюда, пушем и в Telegram, если он привязан. "
        + "Обычно отвечаем в течение рабочего дня."
    public static let empty = "Обращений пока нет. Если что-то не получается с оплатой, сменой или документами — напишите нам."
    public static let closedHint = "Обращение закрыто. Напишите сообщение, если вопрос не решён, — оно откроется снова."

    public static func status(_ ticket: SupportTicket) -> String {
        if let title = ticket.statusTitle, !title.isEmpty { return title }
        return ticket.status.fallbackTitle
    }

    public static func topic(_ ticket: SupportTicket, meta: SupportMeta) -> String {
        if let title = ticket.topicTitle, !title.isEmpty { return title }
        return meta.topicList.first { $0.code == ticket.topic }?.title ?? "Другое"
    }

    public static func author(_ author: SupportAuthor) -> String {
        switch author {
        case .user: return "Вы"
        case .support: return "Поддержка"
        }
    }

    /// Подпись автора для администратора: пользователь — по имени.
    public static func adminAuthor(_ author: SupportAuthor, userName: String?) -> String {
        switch author {
        case .user:
            let name = userName?.trimmingCharacters(in: .whitespaces) ?? ""
            return name.isEmpty ? "Пользователь" : name
        case .support: return "Поддержка"
        }
    }

    private static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Строка под заголовком в списке: последнее сообщение, ответ поддержки — с подписью.
    public static func preview(_ ticket: SupportTicket) -> String {
        guard let last = ticket.lastMessage else { return "№ \(ticket.id)" }
        let text = collapsed(last.body)
        let short = text.count <= 90 ? text : String(text.prefix(89)).trimmingCharacters(in: .whitespaces) + "…"
        return (last.author == .support ? "Поддержка: " : "") + short
    }

    /// Тема обращения из первого сообщения, если пользователь не написал свою.
    public static func shortSubject(_ body: String) -> String {
        let text = collapsed(body)
        return text.count <= 60 ? text : String(text.prefix(59)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Ошибка сообщения; `nil` — можно отправлять или поле ещё пустое. `minimum` — для ответа в переписке 2 символа.
    public static func messageError(_ text: String, meta: SupportMeta, minimum: Int? = nil) -> String? {
        let length = text.trimmingCharacters(in: .whitespacesAndNewlines).count
        let min = minimum ?? meta.minLength
        if length == 0 { return nil }
        if length < min { return "Опишите вопрос подробнее — от \(min) символов." }
        if length > meta.maxLength { return "Не длиннее \(meta.maxLength) символов." }
        return nil
    }

    public static func canSend(_ text: String, meta: SupportMeta, minimum: Int? = nil) -> Bool {
        let length = text.trimmingCharacters(in: .whitespacesAndNewlines).count
        return length >= (minimum ?? meta.minLength) && length <= meta.maxLength
    }

    /// Внешний контакт поддержки: e-mail → `mailto:`, `@username` → Telegram, https-адрес → как есть.
    public static func contactURL(_ contact: String?) -> URL? {
        let value = (contact ?? "").trimmingCharacters(in: .whitespaces)
        if value.isEmpty { return nil }
        if value.hasPrefix("@") {
            let name = value.dropFirst()
            guard !name.isEmpty, name.allSatisfy({ ($0.isLetter || $0.isNumber || $0 == "_") && $0.isASCII }) else { return nil }
            return URL(string: "https://t.me/\(name)")
        }
        if value.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil {
            return URL(string: "mailto:\(value)")
        }
        if value.hasPrefix("https://"), let url = URL(string: value), url.host != nil { return url }
        return nil
    }
}

/// Токен APNs из `didRegisterForRemoteNotificationsWithDeviceToken` — в hex, как его ждёт сервер.
public enum PushToken {
    public static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}
