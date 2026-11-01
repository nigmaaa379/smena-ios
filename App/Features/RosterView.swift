import SmenaKit
import SwiftUI

/// Состав смены для компании: код прихода, кто записан, подтверждение, невыход, оценка, отмена смены.
struct RosterView: View {
    @Environment(AppModel.self) private var app
    @State private var model: RosterModel
    @State private var rateTarget: RosterEntry?
    @State private var noShowTarget: RosterEntry?
    @State private var showNoShow = false
    @State private var showCancelShift = false
    private let onChange: (Shift) -> Void

    init(api: any SmenaAPI, shift: Shift, rules: Rules, onChange: @escaping (Shift) -> Void) {
        _model = State(initialValue: RosterModel(api: api, shift: shift, rules: rules))
        self.onChange = onChange
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header
                SectionHeading(text: "Состав")
                    .padding(.top, 6)
                entries
                if model.canCancelShift {
                    Button(role: .destructive) {
                        showCancelShift = true
                    } label: {
                        Label("Отменить смену", systemImage: "xmark.octagon")
                    }
                    .buttonStyle(.smena(.ghost))
                    .disabled(model.isCancelling)
                    .padding(.top, 12)
                    .accessibilityIdentifier("roster.cancelShift")
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 12)
        }
        .refreshable { await model.load() }
        .groundBackground()
        .navigationTitle("Смена №\(model.shift.id)")
        .navigationBarTitleDisplayMode(.inline)
        .noticeBanner($model.notice)
        .task { await model.load() }
        .onChange(of: model.shift) { onChange(model.shift) }
        .sheet(item: $rateTarget) { entry in
            RateSheet(title: "Оценка исполнителя", subtitle: "Как отработал смену \(entry.worker.name)?") { score in
                await model.rate(entry, score: score)
            }
        }
        .confirmationDialog("Отметить невыход?", isPresented: $showNoShow, titleVisibility: .visible,
                            presenting: noShowTarget) { entry in
            Button("Не вышел на смену", role: .destructive) { Task { await model.markNoShow(entry) } }
            Button("Отмена", role: .cancel) {}
        } message: { entry in
            Text("\(entry.worker.name) получит штраф. После \(app.rules.maxStrikes) штрафов аккаунт исполнителя блокируется.")
        }
        .confirmationDialog("Отменить смену?", isPresented: $showCancelShift, titleVisibility: .visible) {
            Button("Отменить смену", role: .destructive) { Task { _ = await model.cancelShift() } }
            Button("Не отменять", role: .cancel) {}
        } message: {
            Text("Записанные исполнители получат уведомление в Telegram. Смена исчезнет из ленты.")
        }
    }

    private var header: some View {
        let shift = model.shift
        return ReceiptCard {
            ReceiptTitle(text: shift.title)
            LeaderRow(Format.shiftWhen(start: shift.startsAt, end: shift.endsAt, now: app.now()),
                      value: Format.hours(shift.hours), systemImage: "clock")
            Label(shift.address, systemImage: "mappin.and.ellipse")
                .font(.smena(.caption))
                .fixedSize(horizontal: false, vertical: true)
            LeaderRow("Записались", value: "\(shift.booked) из\(Format.nbsp)\(shift.slots)", systemImage: "person.2")
            LeaderRow("Оплата", value: Format.money(shift.pay), systemImage: "rublesign")
            LeaderRow(label: "Статус") { ShiftStatusBadge(shift: shift, now: app.now()) }
            if shift.status == .open, let code = shift.checkinCode {
                DoubleRule()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Код прихода")
                        .font(.smena(.section))
                        .textCase(.uppercase)
                        .tracking(1)
                    Text(code)
                        .font(.smena(.number))
                        .tracking(6)
                        .marked()
                        .textSelection(.enabled)
                        .accessibilityLabel("Код прихода \(code.map(String.init).joined(separator: " "))")
                    Text("Покажите или продиктуйте исполнителю, если геопозиция не сработала.")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("roster.code")
            }
        }
    }

    @ViewBuilder
    private var entries: some View {
        if !model.hasLoaded {
            LoadingState()
        } else if let error = model.errorMessage, model.entries.isEmpty {
            ErrorState(message: error) { await model.load() }
        } else if model.entries.isEmpty {
            StateMessage(systemImage: "person.2.slash", title: "Пока никто не записался",
                         message: "Исполнители видят смену в ленте. Мы пришлём уведомление, когда кто-то запишется.")
        } else {
            ForEach(model.entries) { entry in
                RosterEntryCard(entry: entry, actions: model.actions(for: entry), isBusy: model.busyId == entry.id,
                                confirm: { await model.confirm(entry) },
                                noShow: {
                                    noShowTarget = entry
                                    showNoShow = true
                                },
                                rate: { rateTarget = entry })
            }
        }
    }
}

private struct RosterEntryCard: View {
    let entry: RosterEntry
    let actions: RosterActions
    let isBusy: Bool
    let confirm: @MainActor () async -> Void
    let noShow: () -> Void
    let rate: () -> Void

    var body: some View {
        PaperCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.worker.name)
                        .font(.smena(.headline))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("★\(Format.nbsp)\(Format.rating(entry.worker.rating, count: entry.worker.ratingCount))\(entry.worker.strikes > 0 ? " · штрафов: \(entry.worker.strikes)" : "")")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
                Spacer(minLength: 0)
                StatusBadge(entry.status, roster: true)
            }
            if entry.checkinAt != nil || entry.checkoutAt != nil {
                TickRow(title: "Пришёл", value: entry.checkinAt.map(Format.time), done: entry.checkinAt != nil)
                TickRow(title: "Ушёл", value: entry.checkoutAt.map(Format.time), done: entry.checkoutAt != nil)
            }
            VStack(alignment: .leading, spacing: 8) {
                if actions.canConfirm {
                    AsyncButton(action: confirm) {
                        Label("Подтвердить смену", systemImage: "checkmark.seal.fill")
                    }
                    .buttonStyle(.smena(.ink, compact: true))
                    .accessibilityIdentifier("roster.confirm")
                }
                if actions.canMarkNoShow {
                    Button(action: noShow) {
                        Label("Не вышел", systemImage: "person.fill.xmark")
                    }
                    .buttonStyle(.smena(.danger, compact: true))
                } else if let available = actions.noShowAvailableAt {
                    Text("Отметить невыход можно после \(Format.time(available))")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
                if actions.canRate {
                    Button(action: rate) {
                        Label("Оценить", systemImage: "star")
                    }
                    .buttonStyle(.smena(.outline, compact: true))
                }
                if let url = Dial.url(entry.worker.phone) {
                    Link(destination: url) {
                        Label(Format.phone(entry.worker.phone), systemImage: "phone.fill")
                    }
                    .buttonStyle(.smena(.outline, compact: true))
                    .accessibilityLabel("Позвонить \(entry.worker.name)")
                }
            }
            .disabled(isBusy)
        }
        .accessibilityElement(children: .contain)
    }
}
