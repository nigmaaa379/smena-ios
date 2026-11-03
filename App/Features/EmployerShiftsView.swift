import SmenaKit
import SwiftUI

/// Смены компании: предстоящие и прошедшие, публикация новой, переход к составу.
struct EmployerShiftsView: View {
    @Environment(AppModel.self) private var app
    @State private var model: EmployerShiftsModel
    @State private var showForm = false
    /// Стек навигации: после создания неоплаченной смены сразу открываем её состав с оплатой.
    @State private var path: [Shift] = []
    /// Созданная неоплаченная смена — откроем её, когда закроется форма.
    @State private var awaitingFunding: Shift?

    init(api: any SmenaAPI) {
        _model = State(initialValue: EmployerShiftsModel(api: api))
    }

    private var isVerified: Bool { app.profile?.verified == true }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !isVerified {
                        InfoNote(text: "Компания на проверке. Публиковать смены можно после проверки — обычно в течение рабочего дня.",
                                 systemImage: "hourglass", tone: .accent)
                    }
                    content
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 24)
            }
            .refreshable { await model.load() }
            .groundBackground()
            .navigationTitle("Мои смены")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showForm = true
                    } label: {
                        Label("Новая смена", systemImage: "plus")
                    }
                    .disabled(!isVerified)
                    .accessibilityIdentifier("employer.new")
                }
            }
            .navigationDestination(for: Shift.self) { shift in
                RosterView(api: app.api, shift: shift, rules: app.rules,
                           escrow: app.meta?.escrowRules ?? EscrowRules(),
                           walletMeta: app.meta?.walletMeta ?? WalletMeta()) { updated in
                    model.replace(updated)
                }
            }
            .task { await model.load() }
        }
        .sheet(isPresented: $showForm, onDismiss: {
            guard let shift = awaitingFunding else { return }
            awaitingFunding = nil
            path.append(shift)
        }) {
            if let meta = app.meta {
                ShiftFormView(api: app.api, meta: meta, city: app.profile?.city ?? "", tariff: app.profile?.tariff) { shift in
                    model.insert(shift)
                    if let funding = shift.funding, funding.status == .unfunded {
                        app.notice = Notice("Смена создана. Оплатите её — после оплаты исполнители увидят смену в ленте.",
                                            style: .info)
                        awaitingFunding = shift
                    } else {
                        app.notice = Notice("Смена опубликована. Исполнители города получат уведомление.")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasLoaded {
            LoadingState()
        } else if let error = model.errorMessage, model.upcoming.isEmpty, model.past.isEmpty {
            ErrorState(message: error) { await model.load() }
        } else {
            if isVerified {
                Button {
                    showForm = true
                } label: {
                    Label("Опубликовать смену", systemImage: "plus")
                }
                .buttonStyle(.smena(.paper))
                .accessibilityIdentifier("employer.publish")
            }
            if model.upcoming.isEmpty && model.past.isEmpty {
                StateMessage(systemImage: "calendar.badge.plus", title: "Смен пока нет",
                             message: "Опубликуйте смену — исполнители города увидят её в ленте и получат уведомление в Telegram.")
            }
            if !model.upcoming.isEmpty {
                SectionHeading(text: "Предстоящие")
                    .padding(.top, 8)
                ForEach(model.upcoming) { shift in
                    NavigationLink(value: shift) {
                        EmployerShiftCard(shift: shift, now: app.now(), showsCode: true)
                    }
                    .buttonStyle(CardButtonStyle())
                    .accessibilityIdentifier("employer.shift")
                }
            }
            if !model.past.isEmpty {
                SectionHeading(text: "Прошедшие")
                    .padding(.top, 8)
                ForEach(model.past) { shift in
                    NavigationLink(value: shift) {
                        EmployerShiftCard(shift: shift, now: app.now(), showsCode: false)
                    }
                    .buttonStyle(CardButtonStyle())
                }
            }
        }
    }
}

/// Карточка смены компании: время, сколько записалось, код прихода.
struct EmployerShiftCard: View {
    let shift: Shift
    let now: Date
    let showsCode: Bool

    var body: some View {
        PaperCard {
            HStack(alignment: .top, spacing: 12) {
                CategoryIcon(code: shift.category)
                VStack(alignment: .leading, spacing: 3) {
                    Text(shift.title)
                        .font(.smena(.headline))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Format.shiftWhen(start: shift.startsAt, end: shift.endsAt, now: now))
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
                Spacer(minLength: 0)
                ShiftStatusBadge(shift: shift, now: now)
            }
            ShiftBadges(shift: shift)
            DashedDivider()
            LeaderRow("Записались", value: "\(shift.booked) из\(Format.nbsp)\(shift.slots)", systemImage: "person.2")
            LeaderRow("Оплата", value: Format.money(shift.pay), systemImage: "rublesign")
            if let funding = shift.funding, shift.status != .cancelled || funding.status == .settled {
                LeaderRow(label: "Предоплата", systemImage: "checkmark.shield") {
                    StatusBadge(title: funding.status.title, tone: funding.status.tone)
                }
            }
            if showsCode, shift.status == .open, shift.endsAt > now, let code = shift.checkinCode {
                LeaderRow(label: "Код прихода", systemImage: "number") {
                    Text(code).marked()
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Открыть состав смены")
    }
}

struct ShiftStatusBadge: View {
    let shift: Shift
    let now: Date

    var body: some View {
        switch shift.status {
        case .open where now >= shift.endsAt: StatusBadge(title: "Прошла", tone: .neutral)
        case .open where now >= shift.startsAt: StatusBadge(title: "Идёт", tone: .positive)
        case .open: StatusBadge(title: "Открыта", tone: .positive)
        case .cancelled: StatusBadge(title: "Отменена", tone: .neutral)
        case .closed: StatusBadge(title: "Закрыта", tone: .neutral)
        }
    }
}
