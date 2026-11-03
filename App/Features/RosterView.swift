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
    @State private var disputeTarget: RosterEntry?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    private let onChange: (Shift) -> Void

    init(api: any SmenaAPI, shift: Shift, rules: Rules, escrow: EscrowRules = EscrowRules(),
         walletMeta: WalletMeta = WalletMeta(), onChange: @escaping (Shift) -> Void) {
        _model = State(initialValue: RosterModel(api: api, shift: shift, rules: rules, escrow: escrow, walletMeta: walletMeta))
        self.onChange = onChange
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                // Неоплаченная смена: оплата — главное действие, поэтому карточка идёт первой.
                if model.canPay { fundingCard }
                header
                if !model.canPay { fundingCard }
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
        .onChange(of: model.paymentURL) {
            // Страница оплаты платёжного партнёра открывается в Safari; статус проверим по возвращении.
            guard let url = model.paymentURL else { return }
            model.paymentURL = nil
            guard SafeLinks.isPaymentURL(url, allowAnyHTTPSHost: SafeLinks.allowsTestPaymentHosts) else {
                model.notice = Notice("Сервер вернул некорректную ссылку на оплату.", style: .error)
                return
            }
            openURL(url)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refreshFunding() } }
        }
        .sheet(item: $disputeTarget) { entry in
            DisputeSheet(subtitle: "Спор по смене исполнителя \(entry.worker.name). Поддержка изучит отметки и свяжется с обеими сторонами.",
                         reasons: app.meta?.reasons.employer ?? [],
                         rules: app.meta?.escrowRules ?? EscrowRules()) { reason, comment in
                await model.openDispute(entry, reason: reason, comment: comment)
            }
        }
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

    @ViewBuilder
    private var fundingCard: some View {
        if let funding = model.funding {
            FundingCard(funding: funding, shift: model.shift, canPay: model.canPay, isBusy: model.isFunding,
                        autoReleaseH: model.autoReleaseH,
                        options: funding.status == .unfunded ? model.fundingOptions : [],
                        selected: model.selectedOption,
                        select: { model.selectedOptionId = $0.id },
                        pay: { await model.startFunding() },
                        resume: { await model.continuePayment() },
                        check: { await model.refreshFunding(attempts: 1) })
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
                                now: app.now(),
                                confirm: { await model.confirm(entry) },
                                noShow: {
                                    noShowTarget = entry
                                    showNoShow = true
                                },
                                rate: { rateTarget = entry },
                                dispute: { disputeTarget = entry })
            }
        }
    }
}

private struct RosterEntryCard: View {
    let entry: RosterEntry
    let actions: RosterActions
    let isBusy: Bool
    let now: Date
    let confirm: @MainActor () async -> Void
    let noShow: () -> Void
    let rate: () -> Void
    let dispute: () -> Void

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
            if entry.worker.level == .reliable {
                StatusBadge(title: "Надёжный", tone: .positive)
            }
            if entry.checkinAt != nil || entry.checkoutAt != nil {
                TickRow(title: "Пришёл", value: entry.checkinAt.map(Format.time), done: entry.checkinAt != nil)
                TickRow(title: "Ушёл", value: entry.checkoutAt.map(Format.time), done: entry.checkoutAt != nil)
            }
            if let escrow = entry.escrow {
                EscrowRow(escrow: escrow, hint: escrow.employerHint(now: now))
            }
            if let dispute = entry.dispute {
                DisputeNote(dispute: dispute)
            }
            VStack(alignment: .leading, spacing: 8) {
                if actions.canConfirm {
                    AsyncButton(action: confirm) {
                        Label(entry.escrow == nil ? "Подтвердить смену" : "Подтвердить и выплатить",
                              systemImage: "checkmark.seal.fill")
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
                if actions.canDispute {
                    Button(action: dispute) {
                        Label("Открыть спор", systemImage: "exclamationmark.bubble")
                    }
                    .buttonStyle(.smena(.outline, compact: true))
                    .accessibilityIdentifier("roster.dispute")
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
                } else if entry.worker.isPhoneHidden {
                    Text(BusinessText.contactsHidden)
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(isBusy)
        }
        .accessibilityElement(children: .contain)
    }
}

/// Предоплата смены: статус, сумма и кнопка оплаты.
private struct FundingCard: View {
    let funding: Funding
    let shift: Shift
    let canPay: Bool
    let isBusy: Bool
    let autoReleaseH: Int
    /// Чем оплатить: страница оплаты, сохранённые карты, баланс. Один вариант — выбор не показываем.
    let options: [FundingOption]
    let selected: FundingOption?
    let select: (FundingOption) -> Void
    let pay: @MainActor () async -> Void
    /// Вернуться на страницу уже созданной оплаты.
    let resume: @MainActor () async -> Void
    let check: @MainActor () async -> Void

    var body: some View {
        PaperCard {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label("Оплата смены", systemImage: "checkmark.shield.fill")
                    .font(.smena(.headline))
                Spacer(minLength: 0)
                StatusBadge(title: funding.status.title, tone: funding.status.tone)
            }
            Text(EscrowText.funding(funding))
                .font(.smena(.callout))
                .fixedSize(horizontal: false, vertical: true)
            LeaderRow("К оплате", value: Format.money(funding.total), systemImage: "rublesign")
            Text(EscrowText.fundingBreakdown(funding, shift: shift))
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if let b = funding.breakdown, b.fee > 0 {
                LeaderRow("Комиссия \(BusinessText.percent(b.commissionPct))", value: Format.money(b.commission),
                          systemImage: "percent")
                if b.guarantee > 0 { LeaderRow("Гарантия выхода", value: Format.money(b.guarantee), systemImage: "shield") }
                if b.urgent > 0 { LeaderRow("Срочно", value: Format.money(b.urgent), systemImage: "bolt") }
                if b.insurance > 0 { LeaderRow("Страховка", value: Format.money(b.insurance), systemImage: "cross.case") }
                if b.vat > 0 { LeaderRow("НДС", value: Format.money(b.vat)) }
            }
            if let charged = funding.feeCharged {
                LeaderRow("Услуги по факту", value: Format.money(charged), systemImage: "checkmark.circle")
            }
            if funding.status == .funded {
                Text("Подтвердите смену — оплата сразу уйдёт исполнителю по СБП. Без подтверждения она уйдёт автоматически "
                     + "через \(Format.count(autoReleaseH, "час", "часа", "часов")) после окончания смены.")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if canPay {
                if options.count > 1 {
                    optionPicker
                }
                if funding.status == .pending {
                    AsyncButton(action: resume) {
                        Label("Продолжить оплату", systemImage: "creditcard.fill")
                    }
                    .buttonStyle(.smena(.pink))
                    .disabled(isBusy)
                    .accessibilityIdentifier("roster.pay")
                } else {
                    AsyncButton(action: pay) {
                        Label(EscrowText.payButton(funding), systemImage: selected?.source == .balance ? "banknote.fill" : "creditcard.fill")
                    }
                    .buttonStyle(.smena(.pink))
                    .disabled(isBusy || selected?.enabled == false)
                    .accessibilityIdentifier("roster.pay")
                }
                if funding.status == .pending {
                    AsyncButton(action: check) {
                        Text("Я оплатил — проверить")
                    }
                    .buttonStyle(.smena(.outline, compact: true))
                    .disabled(isBusy)
                }
                Text("Оплата картой или через СБП на странице платёжного партнёра. Деньги хранятся до окончания смены.")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("roster.funding")
    }

    private var optionPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Чем оплатить")
                .font(.smena(.captionBold))
                .textCase(.uppercase)
                .tracking(0.4)
                .foregroundStyle(Theme.inkSoft)
            ForEach(options) { option in
                let isSelected = option.id == selected?.id
                Button {
                    select(option)
                    Haptics.selection()
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .font(.smena(.body))
                            Text(option.subtitle)
                                .font(.smena(.caption))
                                .foregroundStyle(option.enabled ? Theme.inkSoft : Theme.negative)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!option.enabled || isBusy)
                .opacity(option.enabled ? 1 : 0.6)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("roster.option.\(option.id)")
            }
        }
    }
}
