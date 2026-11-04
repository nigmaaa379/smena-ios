import SmenaKit
import SwiftUI

/// Поддержка: обращения пользователя или (в админке) обращения всех пользователей. Переписка — на отдельном экране.
struct SupportView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var model: SupportModel
    @State private var creating = false
    @State private var openedId: Int?
    /// Только что созданное обращение: переписка откроется, когда закроется лист.
    @State private var created: Int?

    init(api: any SmenaAPI, admin: Bool = false, onChanged: @escaping @MainActor () async -> Void = {}) {
        _model = State(initialValue: SupportModel(api: api, admin: admin, onChanged: onChanged))
    }

    private var meta: SupportMeta { app.meta?.supportMeta ?? SupportMeta() }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if model.admin { filters } else { intro }
                content
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 24)
        }
        .refreshable { await model.load() }
        .groundBackground()
        .navigationTitle(model.admin ? "Обращения" : "Поддержка")
        .task { if !model.loaded { await model.load() } }
        .onChange(of: app.pushCount) { Task { await model.load() } }
        .noticeBanner($model.notice)
        .navigationDestination(item: $openedId) { id in
            SupportTicketView(model: model, id: id)
        }
        .sheet(isPresented: $creating, onDismiss: {
            if let id = created {
                created = nil
                openedId = id
            }
        }) {
            NewTicketSheet(meta: meta) { topic, subject, message in
                guard let ticket = await model.create(topic: topic, message: message, subject: subject) else { return false }
                created = ticket.id
                return true
            }
        }
    }

    private var intro: some View {
        PaperCard {
            Text("Напишите нам")
                .font(.smena(.headline))
            Text(SupportText.intro)
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                creating = true
            } label: {
                Label("Новое обращение", systemImage: "plus")
            }
            .buttonStyle(.smena(.pink))
            .accessibilityIdentifier("support.new")
            if let contact = meta.contact, let url = SupportText.contactURL(contact) {
                Button {
                    openURL(url)
                } label: {
                    Label(contact, systemImage: url.scheme == "mailto" ? "envelope" : "paperplane")
                }
                .buttonStyle(.smena(.outline, compact: true))
                .accessibilityIdentifier("support.contact")
            }
        }
    }

    private var filters: some View {
        HStack(spacing: 8) {
            ForEach(SupportFilter.all) { item in
                let status = item.status, title = item.title
                let selected = model.filter == status
                Button {
                    Haptics.selection()
                    Task { await model.select(status) }
                } label: {
                    Text(title)
                }
                .buttonStyle(ChipButtonStyle(isSelected: selected))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(status == nil ? "support.filter.all" : "support.filter.open")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Какие обращения")
    }

    @ViewBuilder
    private var content: some View {
        if !model.loaded, let error = model.errorMessage {
            ErrorState(message: error) { await model.load() }
        } else if !model.loaded {
            LoadingState()
        } else if model.tickets.isEmpty {
            InfoNote(text: model.admin ? (model.filter == .open ? "Все обращения отвечены." : "Обращений пока нет.") : SupportText.empty,
                     systemImage: "bubble.left.and.bubble.right")
        } else {
            ForEach(model.tickets) { ticket in
                TicketRow(ticket: ticket, meta: meta, user: model.admin ? model.user(for: ticket.id) : nil) {
                    openedId = ticket.id
                }
            }
            if model.hasMore {
                AsyncButton {
                    await model.loadMore()
                } label: {
                    Text("Показать ещё")
                }
                .buttonStyle(.smena(.ghost, compact: true))
                .accessibilityIdentifier("support.more")
            }
        }
    }
}

/// Фильтр админки: ждущие ответа или все обращения.
private struct SupportFilter: Identifiable {
    let status: SupportStatus?
    let title: String
    var id: String { status?.rawValue ?? "all" }

    static let all = [SupportFilter(status: .open, title: "Ждут ответа"), SupportFilter(status: nil, title: "Все")]
}

private struct TicketRow: View {
    let ticket: SupportTicket
    let meta: SupportMeta
    let user: SupportUser?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            PaperCard {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: "Обращение № \(ticket.id) · \(SupportText.topic(ticket, meta: meta))")
                            .font(.smena(.captionBold))
                            .foregroundStyle(Theme.inkSoft)
                        Text(ticket.subject)
                            .font(.smena(.headline))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if let user {
                            Text([user.name, user.phone.map(Format.phone)].compactMap { $0 }.joined(separator: ", "))
                                .font(.smena(.callout))
                        }
                        Text(SupportText.preview(ticket))
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        Text(Format.dateTime(ticket.updatedAt))
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 6) {
                        StatusBadge(title: SupportText.status(ticket), tone: ticket.status.tone)
                        if ticket.isUnread {
                            Text("Новый ответ")
                                .font(.smena(.captionBold))
                                .marked()
                                .accessibilityIdentifier("support.unread")
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Открыть переписку")
        .accessibilityIdentifier("support.row")
    }
}

/// Переписка по обращению: сообщения, ответ, закрытие.
struct SupportTicketView: View {
    let model: SupportModel
    let id: Int
    @Environment(AppModel.self) private var app
    @State private var confirmClose = false
    @FocusState private var composerFocused: Bool

    private var ticket: SupportTicket? {
        guard let opened = model.opened, opened.id == id else { return nil }
        return opened
    }

    var body: some View {
        @Bindable var model = model
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if let ticket {
                        header(ticket)
                        ForEach(ticket.thread) { message in
                            MessageBubble(message: message,
                                          author: model.admin
                                            ? SupportText.adminAuthor(message.author, userName: model.user(for: id)?.name)
                                            : SupportText.author(message.author),
                                          mine: model.admin ? message.author == .support : message.author == .user)
                                .id(message.id)
                        }
                        if ticket.isClosed {
                            InfoNote(text: SupportText.closedHint, systemImage: "checkmark.circle")
                        }
                    } else if let error = model.openError {
                        ErrorState(message: error) { await model.open(id: id) }
                    } else {
                        LoadingState()
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: ticket?.thread.last?.id) {
                if let last = ticket?.thread.last?.id { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
            }
        }
        .groundBackground()
        .navigationTitle("Обращение № " + String(id))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { if ticket != nil { composer } }
        .task { await model.open(id: id) }
        .onChange(of: app.pushCount) { Task { await model.open(id: id) } }
        .toolbar {
            if let ticket, !ticket.isClosed {
                ToolbarItem(placement: .primaryAction) {
                    Button("Закрыть") { confirmClose = true }
                        .accessibilityIdentifier("support.close")
                }
            }
        }
        .confirmationDialog("Закрыть обращение?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Вопрос решён — закрыть") { Task { await model.close() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Если вопрос вернётся, напишите в это обращение — оно откроется снова.")
        }
    }

    private func header(_ ticket: SupportTicket) -> some View {
        PaperCard {
            Text(ticket.subject)
                .font(.smena(.headline))
                .fixedSize(horizontal: false, vertical: true)
            LeaderRow(label: "Статус") {
                StatusBadge(title: SupportText.status(ticket), tone: ticket.status.tone)
            }
            LeaderRow("Тема", value: SupportText.topic(ticket, meta: app.meta?.supportMeta ?? SupportMeta()))
            LeaderRow("Создано", value: Format.dateTime(ticket.createdAt))
            if model.admin, let user = model.user(for: ticket.id) {
                LeaderRow("Пользователь", value: user.name ?? "№ \(user.id)", systemImage: "person")
                if let phone = user.phone, !phone.isEmpty {
                    LeaderRow("Телефон", value: Format.phone(phone), systemImage: "phone")
                }
            }
        }
    }

    private var composer: some View {
        @Bindable var model = model
        return HStack(alignment: .bottom, spacing: 10) {
            TextField(ticket?.isClosed == true ? "Вопрос не решён? Напишите" : "Сообщение", text: $model.draft, axis: .vertical)
                .lineLimit(1...5)
                .font(.smena(.body))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.ink.opacity(0.35), lineWidth: 1.5)
                }
                .focused($composerFocused)
                .accessibilityIdentifier("support.composer")
            AsyncButton {
                if await model.send() { composerFocused = false }
            } label: {
                Image(systemName: "paperplane.fill")
                    .accessibilityLabel("Отправить")
            }
            .buttonStyle(.smena(.pink, compact: true))
            .frame(width: 56)
            .disabled(!model.canSend)
            .accessibilityIdentifier("support.send")
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 10)
        .environment(\.surface, .paper)
        .background(Theme.paper.ignoresSafeArea(edges: .bottom))
    }
}

private struct MessageBubble: View {
    let message: SupportMessage
    let author: String
    let mine: Bool

    var body: some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "\(author) · \(Format.dateTime(message.createdAt))")
                    .font(.smena(.captionBold))
                    .foregroundStyle(mine ? Theme.markerInk.opacity(0.75) : Theme.inkSoft)
                Text(message.body)
                    .font(.smena(.body))
                    .foregroundStyle(mine ? Theme.markerInk : Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(12)
            .background(mine ? Theme.pinkSoft : Theme.paper, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            if !mine { Spacer(minLength: 40) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("support.message")
    }
}

/// Новое обращение: тема, заголовок (необязательно), что случилось.
private struct NewTicketSheet: View {
    let meta: SupportMeta
    let submit: @MainActor (String, String, String) async -> Bool
    @State private var topic: String?
    @State private var subject = ""
    @State private var message = ""
    @State private var showIssue = false
    @Environment(\.dismiss) private var dismiss

    private var issue: String? {
        if topic == nil { return "Выберите тему." }
        if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Опишите вопрос." }
        return SupportText.messageError(message, meta: meta)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Тема")
                            .font(.smena(.captionBold))
                            .textCase(.uppercase)
                            .tracking(0.4)
                            .foregroundStyle(Theme.inkSoft)
                        ForEach(meta.topicList) { item in
                            Button {
                                topic = item.code
                                Haptics.selection()
                            } label: {
                                Label(item.title, systemImage: topic == item.code ? "largecircle.fill.circle" : "circle")
                                    .font(.smena(.body))
                                    .foregroundStyle(Theme.ink)
                                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(topic == item.code ? .isSelected : [])
                            .accessibilityIdentifier("support.topic.\(item.code)")
                        }
                        if showIssue, topic == nil {
                            Label("Выберите тему.", systemImage: "exclamationmark.circle.fill")
                                .font(.smena(.caption))
                                .foregroundStyle(Theme.negative)
                        }
                    }
                    FormField(label: "Коротко о вопросе", hint: "Необязательно — иначе возьмём начало сообщения") {
                        TextField("Например: не пришла оплата", text: $subject)
                            .accessibilityIdentifier("support.subject")
                    }
                    FormField(label: "Что случилось",
                              hint: "\(message.count) из \(meta.maxLength) · смена, дата, сумма — чем подробнее, тем быстрее ответим",
                              error: showIssue && topic != nil ? issue : nil) {
                        TextField("Опишите ситуацию", text: $message, axis: .vertical)
                            .lineLimit(4...8)
                            .padding(.vertical, 10)
                            .accessibilityIdentifier("support.message.field")
                    }
                    AsyncButton {
                        showIssue = true
                        guard issue == nil, let topic else { return }
                        if await submit(topic, subject, message) { dismiss() }
                    } label: {
                        Text("Отправить")
                    }
                    .buttonStyle(.smena(.pink))
                    .accessibilityIdentifier("support.submit")
                }
                .padding(Theme.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .paperFill()
            .navigationTitle("Новое обращение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}
