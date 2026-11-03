import Foundation
import Observation

/// Поддержка: обращения пользователя и переписка. Та же модель в админке (`admin`) показывает обращения всех
/// пользователей и отвечает от имени поддержки — ответ придёт пользователю пушем и в Telegram.
@Observable @MainActor
public final class SupportModel {
    public static let page = 50
    /// Ответ в переписке может быть коротким («Спасибо», «Да»).
    public static let replyMinimum = 2

    public let admin: Bool
    public private(set) var tickets: [SupportTicket] = []
    /// Авторы обращений — только в админке.
    public private(set) var users: [Int: SupportUser] = [:]
    /// Админка: ждущие ответа или все обращения.
    public private(set) var filter: SupportStatus?
    public private(set) var hasMore = false
    /// Пользователь: обращения с непрочитанным ответом; админка — сколько ждут ответа.
    public private(set) var counter = 0
    public private(set) var isLoading = false
    public private(set) var loaded = false
    public private(set) var errorMessage: String?
    public var notice: Notice?

    /// Открытое обращение с перепиской.
    public private(set) var opened: SupportTicket?
    public private(set) var openError: String?
    /// Текст ответа в переписке.
    public var draft = ""
    public private(set) var isSending = false

    private let api: any SmenaAPI
    private let onChanged: @MainActor () async -> Void

    /// - Parameter onChanged: после открытия ответа — обновить профиль (счётчик непрочитанных ответов).
    public init(api: any SmenaAPI, admin: Bool = false, onChanged: @escaping @MainActor () async -> Void = {}) {
        self.api = api
        self.admin = admin
        self.onChanged = onChanged
        filter = admin ? .open : nil
    }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        if admin {
            let status = filter
            guard let list = await attempt({ try await api.adminSupport(status: status) },
                                           onError: { errorMessage = $0.userMessage }) else { return }
            tickets = list.items.map(\.ticket)
            for item in list.items { users[item.ticket.id] = item.user }
            hasMore = false
            counter = list.open
        } else {
            guard let page = await attempt({ try await api.supportTickets(offset: 0, limit: Self.page) },
                                           onError: { errorMessage = $0.userMessage }) else { return }
            tickets = page.items
            hasMore = page.hasMore
            counter = page.unread
        }
        loaded = true
    }

    public func select(_ status: SupportStatus?) async {
        if status == filter && loaded { return }
        filter = status
        await load()
    }

    public func loadMore() async {
        guard hasMore, !admin else { return }
        let offset = tickets.count
        guard let page = await attempt({ try await api.supportTickets(offset: offset, limit: Self.page) },
                                       onError: { notice = .error($0) }) else { return }
        let known = Set(tickets.map(\.id))
        tickets += page.items.filter { !known.contains($0.id) }
        hasMore = page.hasMore
        counter = page.unread
    }

    /// Открыть обращение: переписка с сервера; ответ поддержки становится прочитанным.
    public func open(id: Int) async {
        if opened?.id != id {
            opened = nil
            draft = ""
        }
        openError = nil
        let wasUnread = tickets.first { $0.id == id }?.isUnread == true
        let ticket: SupportTicket?
        if admin {
            let full = await attempt({ try await api.adminSupportTicket(id: id) }, onError: { openError = $0.userMessage })
            if let full { users[id] = full.user }
            ticket = full?.ticket
        } else {
            ticket = await attempt({ try await api.supportTicket(id: id) }, onError: { openError = $0.userMessage })
        }
        guard let ticket else { return }
        opened = ticket
        replace(ticket)
        if !admin && wasUnread {
            counter = max(0, counter - 1)
            await onChanged()
        }
    }

    /// Новое обращение. Возвращает его, чтобы экран открыл переписку; `nil` — ошибка показана уведомлением.
    @discardableResult
    public func create(topic: String, message: String, subject: String = "") async -> SupportTicket? {
        let body = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ticket = await attempt({ try await api.createSupportTicket(topic: topic, message: body, subject: title, bookingId: nil) },
                                         onError: { notice = Notice(Self.fieldMessage($0), style: .error) }) else { return nil }
        tickets.insert(Self.summary(ticket), at: 0)
        opened = ticket
        draft = ""
        notice = Notice("Обращение № \(ticket.id) отправлено — ответ придёт уведомлением.")
        return ticket
    }

    public var canSend: Bool { !isSending && draft.trimmingCharacters(in: .whitespacesAndNewlines).count >= Self.replyMinimum }

    /// Отправить `draft` в открытое обращение.
    @discardableResult
    public func send() async -> Bool {
        guard let ticket = opened, canSend else { return false }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        isSending = true
        defer { isSending = false }
        let id = ticket.id
        let updated: SupportTicket?
        if admin {
            updated = await attempt({ try await api.adminReplySupport(id: id, message: text) },
                                    onError: { notice = Notice(Self.fieldMessage($0), style: .error) })?.ticket
        } else {
            updated = await attempt({ try await api.replySupport(id: id, message: text) },
                                    onError: { notice = Notice(Self.fieldMessage($0), style: .error) })
        }
        guard let updated else { return false }
        opened = updated
        draft = ""
        tickets.removeAll { $0.id == updated.id }
        if admin && filter == .open {
            counter = max(0, counter - 1)
        } else {
            tickets.insert(Self.summary(updated), at: 0)
        }
        return true
    }

    /// Закрыть обращение: вопрос решён.
    @discardableResult
    public func close() async -> Bool {
        guard let ticket = opened else { return false }
        let id = ticket.id
        let updated: SupportTicket?
        if admin {
            updated = await attempt({ try await api.adminCloseSupport(id: id) }, onError: { notice = .error($0) })?.ticket
        } else {
            updated = await attempt({ try await api.closeSupportTicket(id: id) }, onError: { notice = .error($0) })
        }
        guard let updated else { return false }
        opened = updated
        if admin && filter == .open {
            if tickets.contains(where: { $0.id == updated.id && $0.status == .open }) { counter = max(0, counter - 1) }
            tickets.removeAll { $0.id == updated.id }
        } else {
            replace(updated)
        }
        notice = Notice("Обращение № \(updated.id) закрыто.", style: .info)
        return true
    }

    public func user(for ticketId: Int) -> SupportUser? { users[ticketId] }

    private func replace(_ ticket: SupportTicket) {
        if let index = tickets.firstIndex(where: { $0.id == ticket.id }) { tickets[index] = Self.summary(ticket) }
    }

    private static func summary(_ ticket: SupportTicket) -> SupportTicket {
        var copy = ticket
        copy.messages = nil
        return copy
    }

    /// Ошибка поля сообщения понятнее общего «Проверьте сообщение».
    private static func fieldMessage(_ error: Error) -> String {
        if case let .server(_, _, _, details)? = error as? APIError, let first = details.first { return first.message }
        return error.userMessage
    }
}
