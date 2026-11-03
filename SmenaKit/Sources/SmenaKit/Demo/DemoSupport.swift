import Foundation

/// Поддержка демо-режима: обращения в памяти, как на сервере — не больше 5 открытых, ответ поддержки
/// помечает обращение непрочитанным, сообщение пользователя открывает закрытое обращение снова.
/// Демо-пользователь — администратор, поэтому может ответить на своё обращение из админки.
struct DemoSupport {
    static let maxOpen = 5
    static let statusTitles: [SupportStatus: String] = [.open: "Ждёт ответа", .answered: "Есть ответ", .closed: "Закрыто"]

    var tickets: [Int: SupportTicket] = [:]
    var threads: [Int: [SupportMessage]] = [:]
    var nextTicket = 0
    var nextMessage = 0
    /// Токены устройств, которые приложение зарегистрировало в демо.
    var devices: Set<String> = []
}

extension DemoAPI {
    /// Обращение с ответом поддержки и закрытое — чтобы раздел не был пустым.
    static func seedSupport(_ support: inout DemoSupport, meta: SupportMeta, now: Date) {
        let asked = now.addingTimeInterval(-26 * 3600)
        let first = addTicket(&support, meta: meta, topic: "payment", subject: "Когда придут деньги за смену?", at: asked,
                              body: "Здравствуйте! Отработала смену в субботу, работодатель подтвердил. Когда придут деньги на карту?")
        addMessage(&support, ticket: first, author: .support, at: asked.addingTimeInterval(40 * 60),
                   body: "Здравствуйте! Выплата ушла сегодня утром по СБП — банк зачисляет её до 3 рабочих дней. Если не придёт — напишите сюда.")
        setStatus(&support, ticket: first, .answered, unread: true)
        let old = now.addingTimeInterval(-9 * 86_400)
        let second = addTicket(&support, meta: meta, topic: "account", subject: "Как сменить номер телефона", at: old,
                               body: "Сменил номер телефона — как обновить его в анкете?")
        addMessage(&support, ticket: second, author: .support, at: old.addingTimeInterval(2 * 3600),
                   body: "Профиль → «Изменить» → новый номер. Подтвердите его кодом из SMS.")
        setStatus(&support, ticket: second, .closed, unread: false)
    }

    var supportUnread: Int { store.support.tickets.values.filter(\.isUnread).count }

    private var supportMeta: SupportMeta { meta.supportMeta }

    private var supportUser: SupportUser {
        SupportUser(id: Self.userId, name: me.profile?.fullName ?? "Без анкеты", role: me.profile?.role, phone: me.profile?.phone)
    }

    /// Токены устройств, зарегистрированные в демо (для тестов).
    public var registeredDevices: Set<String> { store.support.devices }

    // MARK: Уведомления

    public func registerDevice(token: String, environment: PushEnvironment, appVersion: String) async throws -> PushDevice {
        try await pause()
        try requireSession()
        guard !token.isEmpty else {
            throw Self.error(422, "validation_failed", "Пустой токен устройства.", details: [FieldError(field: "token", message: "Пустой токен устройства.")])
        }
        store.support.devices.insert(token)
        return PushDevice(platform: "ios", environment: environment.rawValue, pushEnabled: meta.push?.ios ?? false)
    }

    public func unregisterDevice(token: String) async throws {
        try await pause()
        try requireSession()
        store.support.devices.remove(token)
    }

    /// В демо отчёты никуда не уходят — сервер их не увидит.
    public func reportCrash(_ report: CrashReport) async throws -> CrashAck {
        CrashAck()
    }

    // MARK: Поддержка

    public func supportTickets(offset: Int, limit: Int) async throws -> SupportTickets {
        try await pause()
        try requireSession()
        let all = sortedTickets().map { view($0, full: false) }
        let page = Array(all.dropFirst(max(0, offset)).prefix(max(1, limit)))
        return SupportTickets(items: page, hasMore: offset + page.count < all.count, unread: supportUnread)
    }

    public func supportTicket(id: Int) async throws -> SupportTicket {
        try await pause()
        try requireSession()
        let ticket = try findTicket(id)
        if ticket.isUnread { store.support.tickets[id]?.unread = false }
        return view(try findTicket(id), full: true)
    }

    public func createSupportTicket(topic: String, message: String, subject: String, bookingId: Int?) async throws -> SupportTicket {
        try await pause()
        try requireSession()
        let body = try checkedBody(message, minimum: supportMeta.minLength)
        if store.support.tickets.values.filter({ !$0.isClosed }).count >= DemoSupport.maxOpen {
            throw Self.error(409, "conflict", "Уже открыто 5 обращений — дождитесь ответа или закройте решённые.")
        }
        let code = supportMeta.topicList.contains { $0.code == topic } ? topic : "other"
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? SupportText.shortSubject(body) : String(trimmed.prefix(120))
        let id = Self.addTicket(&store.support, meta: supportMeta, topic: code, subject: title, at: clock(), body: body,
                                bookingId: bookingId)
        return view(try findTicket(id), full: true)
    }

    public func replySupport(id: Int, message: String) async throws -> SupportTicket {
        try await pause()
        try requireSession()
        _ = try findTicket(id)
        let body = try checkedBody(message, minimum: 2)
        Self.addMessage(&store.support, ticket: id, author: .user, at: clock(), body: body)
        Self.setStatus(&store.support, ticket: id, .open, unread: store.support.tickets[id]?.isUnread ?? false)
        return view(try findTicket(id), full: true)
    }

    public func closeSupportTicket(id: Int) async throws -> SupportTicket {
        try await pause()
        try requireSession()
        _ = try findTicket(id)
        Self.setStatus(&store.support, ticket: id, .closed, unread: false)
        return view(try findTicket(id), full: true)
    }

    // MARK: Поддержка (администратор)

    public func adminSupport(status: SupportStatus?) async throws -> AdminSupportList {
        try await pause()
        try requireAdmin()
        let items = sortedTickets().filter { status == nil || $0.status == status }
            .map { AdminSupportTicket(ticket: view($0, full: false), user: supportUser) }
        return AdminSupportList(items: items, open: store.support.tickets.values.filter { $0.status == .open }.count)
    }

    public func adminSupportTicket(id: Int) async throws -> AdminSupportTicket {
        try await pause()
        try requireAdmin()
        return AdminSupportTicket(ticket: view(try findTicket(id), full: true), user: supportUser)
    }

    public func adminReplySupport(id: Int, message: String) async throws -> AdminSupportTicket {
        try await pause()
        try requireAdmin()
        _ = try findTicket(id)
        let body = try checkedBody(message, minimum: 2)
        Self.addMessage(&store.support, ticket: id, author: .support, at: clock(), body: body)
        Self.setStatus(&store.support, ticket: id, .answered, unread: true)
        return AdminSupportTicket(ticket: view(try findTicket(id), full: true), user: supportUser)
    }

    public func adminCloseSupport(id: Int) async throws -> AdminSupportTicket {
        try await pause()
        try requireAdmin()
        _ = try findTicket(id)
        Self.setStatus(&store.support, ticket: id, .closed, unread: store.support.tickets[id]?.isUnread ?? false)
        return AdminSupportTicket(ticket: view(try findTicket(id), full: true), user: supportUser)
    }

    // MARK: Хранилище

    private func sortedTickets() -> [SupportTicket] {
        store.support.tickets.values.sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
    }

    private func findTicket(_ id: Int) throws -> SupportTicket {
        guard let ticket = store.support.tickets[id] else { throw Self.error(404, "not_found", "Обращение не найдено.") }
        return ticket
    }

    private func view(_ ticket: SupportTicket, full: Bool) -> SupportTicket {
        var view = ticket
        let thread = store.support.threads[ticket.id] ?? []
        view.lastMessage = thread.last
        view.messages = full ? thread : nil
        return view
    }

    private func checkedBody(_ text: String, minimum: Int) throws -> String {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.count < minimum {
            throw Self.error(422, "validation_failed", "Проверьте сообщение.",
                             details: [FieldError(field: "message", message: "Опишите вопрос подробнее — от \(minimum) символов.")])
        }
        if body.count > supportMeta.maxLength {
            throw Self.error(422, "validation_failed", "Проверьте сообщение.",
                             details: [FieldError(field: "message", message: "Не длиннее \(supportMeta.maxLength) символов.")])
        }
        return body
    }

    @discardableResult
    private static func addTicket(_ support: inout DemoSupport, meta: SupportMeta, topic: String, subject: String, at: Date,
                                  body: String, bookingId: Int? = nil) -> Int {
        support.nextTicket += 1
        let id = support.nextTicket
        let title = meta.topicList.first { $0.code == topic }?.title ?? "Другое"
        support.tickets[id] = SupportTicket(id: id, topic: topic, topicTitle: title, subject: subject, status: .open,
                                            statusTitle: DemoSupport.statusTitles[.open], unread: false, bookingId: bookingId,
                                            createdAt: at, updatedAt: at)
        addMessage(&support, ticket: id, author: .user, at: at, body: body)
        return id
    }

    private static func addMessage(_ support: inout DemoSupport, ticket: Int, author: SupportAuthor, at: Date, body: String) {
        support.nextMessage += 1
        support.threads[ticket, default: []].append(SupportMessage(id: support.nextMessage, author: author, body: body, createdAt: at))
        support.tickets[ticket]?.updatedAt = at
    }

    private static func setStatus(_ support: inout DemoSupport, ticket: Int, _ status: SupportStatus, unread: Bool) {
        support.tickets[ticket]?.status = status
        support.tickets[ticket]?.statusTitle = DemoSupport.statusTitles[status]
        support.tickets[ticket]?.unread = unread
    }
}
