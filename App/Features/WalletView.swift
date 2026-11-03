import SmenaKit
import SwiftUI
import UIKit

/// Кошелёк. Исполнитель: сколько гарантировано и выплачено, куда выплачивать (СБП, карта), история.
/// Компания: баланс, карты для оплаты смен, пополнение по счёту, история.
struct WalletView: View {
    @Environment(AppModel.self) private var app
    @State private var model: WalletModel
    @State private var showSbp = false
    @State private var methodTarget: PaymentMethod?
    @FocusState private var amountFocused: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    init(api: any SmenaAPI, apiBase: URL) {
        _model = State(initialValue: WalletModel(api: api, apiBase: apiBase))
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let wallet = model.wallet {
                        if wallet.isWorker {
                            workerSummary(wallet)
                            if let hint = WalletText.payoutHint(wallet) {
                                InfoNote(text: hint, systemImage: "exclamationmark.circle.fill", tone: .accent)
                                    .accessibilityIdentifier("wallet.payoutHint")
                            }
                            instantPayouts
                            payoutMethods(wallet)
                        } else {
                            employerBalance(wallet)
                            paymentMethods(wallet)
                            if wallet.canTopup { topupSection(wallet) }
                        }
                        history
                    } else if let error = model.errorMessage {
                        ErrorState(message: error) { await model.load() }
                    } else {
                        LoadingState()
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await model.load() }
            .groundBackground()
            .navigationTitle("Кошелёк")
            .task { await model.load() }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Готово") { amountFocused = false }
                }
            }
        }
        .noticeBanner($model.notice)
        .onChange(of: model.externalURL) {
            // Ввод и подтверждение карты — на странице платёжного партнёра в Safari; по возвращении обновим кошелёк.
            guard let url = model.externalURL else { return }
            model.externalURL = nil
            openURL(url)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.onResume() } }
        }
        .sheet(isPresented: $showSbp) {
            SbpSheet(model: model)
        }
        .sheet(item: $model.openedTopup) { topup in
            TopupSheet(topup: topup, openPDF: { await model.openInvoicePDF(topup) }) { await model.cancelTopup(topup) }
        }
        .confirmationDialog(methodTarget?.title ?? "", isPresented: Binding(get: { methodTarget != nil },
                                                                           set: { if !$0 { methodTarget = nil } }),
                            titleVisibility: .visible, presenting: methodTarget) { method in
            if method.status == .pending, method.confirmationUrl != nil {
                Button("Продолжить подтверждение") { model.continueConfirmation(method) }
            }
            if method.isActive, !method.isDefault {
                Button("Сделать основным") { Task { await model.makeDefault(method) } }
            }
            Button("Удалить", role: .destructive) { Task { await model.remove(method) } }
            Button("Отмена", role: .cancel) {}
        } message: { method in
            Text(WalletText.subtitle(method))
        }
    }

    // MARK: Исполнитель

    private func workerSummary(_ wallet: Wallet) -> some View {
        let summary = wallet.summary ?? WorkerSummary()
        return ReceiptCard {
            ReceiptTitle(text: "Заработок")
            if summary.guaranteed > 0 {
                LeaderRow(EscrowText.guaranteed, value: Format.money(summary.guaranteed), systemImage: "checkmark.shield")
                    .accessibilityIdentifier("wallet.guaranteed")
            }
            LeaderRow("Выплачено всего", value: Format.money(summary.paid), systemImage: "checkmark.circle")
            LeaderRow("За этот месяц", value: Format.money(summary.month), systemImage: "calendar")
            LeaderRow("Смен завершено", value: "\(summary.completed)", systemImage: "flag.checkered")
            DoubleRule()
            ReceiptTotal(label: "К выплате", value: Format.money(summary.pending))
        }
        .accessibilityIdentifier("wallet.summary")
    }

    /// «Получить сейчас»: выплаты, которые иначе уйдут через `payout_delay_h` часов.
    @ViewBuilder
    private var instantPayouts: some View {
        if !model.instantPayouts.isEmpty {
            let free = app.profile?.level?.instantFree == true
            let pct = app.meta?.pricingInfo.extras.instantPayoutPct ?? 1
            SectionHeading(text: "Можно получить сейчас")
                .padding(.top, 8)
            ForEach(model.instantPayouts) { payout in
                PaperCard {
                    LeaderRow(payout.shift.title, value: Format.money(payout.amount), systemImage: "rublesign.circle")
                    if let availableAt = payout.availableAt {
                        Text("Без удержаний придёт \(Format.dateTime(availableAt)).")
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                    }
                    AsyncButton {
                        await model.takeNow(payout)
                    } label: {
                        Label(BusinessText.instantLabel(payout, free: free, pct: pct), systemImage: "bolt.fill")
                    }
                    .buttonStyle(.smena(.pink, compact: true))
                    .disabled(model.takingId != nil)
                    .accessibilityIdentifier("wallet.instant")
                }
            }
        }
    }

    @ViewBuilder
    private func payoutMethods(_ wallet: Wallet) -> some View {
        SectionHeading(text: "Куда выплачивать")
            .padding(.top, 8)
        if wallet.payoutMethods.isEmpty {
            Text("Выплаты за смены приходят по СБП на номер телефона или на карту.")
                .font(.smena(.callout))
                .foregroundStyle(Theme.onGroundDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(wallet.payoutMethods) { method in
            MethodRow(method: method, isBusy: model.busyMethodId == method.id) { methodTarget = method }
        }
        HStack(spacing: 10) {
            Button {
                showSbp = true
            } label: {
                Label("Добавить СБП", systemImage: "phone.fill")
            }
            .buttonStyle(.smena(.paper, compact: true))
            .accessibilityIdentifier("wallet.addSbp")
            if wallet.canAddCard {
                AsyncButton {
                    await model.addPayoutCard()
                } label: {
                    Label("Добавить карту", systemImage: "creditcard.fill")
                }
                .buttonStyle(.smena(.ghost, compact: true))
                .accessibilityIdentifier("wallet.addCard")
            }
        }
    }

    // MARK: Компания

    private func employerBalance(_ wallet: Wallet) -> some View {
        let balance = wallet.balance ?? EmployerBalance()
        return ReceiptCard {
            ReceiptTitle(text: "Баланс компании")
            LeaderRow("Зарезервировано под смены", value: Format.money(balance.reserved), systemImage: "lock.fill")
            if balance.awaiting > 0 {
                LeaderRow("Ждут оплаты по счетам", value: Format.money(balance.awaiting), systemImage: "doc.text")
            }
            DoubleRule()
            ReceiptTotal(label: "Доступно", value: Format.money(balance.available))
            Text("С баланса оплачиваются смены — без страницы оплаты и комиссии банка за каждую смену.")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("wallet.balance")
    }

    @ViewBuilder
    private func paymentMethods(_ wallet: Wallet) -> some View {
        if wallet.canAddCard || !wallet.paymentMethods.isEmpty {
            SectionHeading(text: "Карты для оплаты")
                .padding(.top, 8)
            ForEach(wallet.paymentMethods) { method in
                MethodRow(method: method, isBusy: model.busyMethodId == method.id) { methodTarget = method }
            }
            if wallet.canAddCard {
                AsyncButton {
                    await model.addPaymentCard()
                } label: {
                    Label("Привязать карту", systemImage: "creditcard.fill")
                }
                .buttonStyle(.smena(.paper, compact: true))
                .accessibilityIdentifier("wallet.addCard")
                Text("Сохранённой картой смену можно оплатить в одно нажатие.")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.onGroundDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func topupSection(_ wallet: Wallet) -> some View {
        @Bindable var model = model
        SectionHeading(text: "Пополнение по счёту")
            .padding(.top, 8)
        PaperCard {
            FormField(label: "Сумма, ₽", hint: "От \(Format.money(wallet.topupMin))", error: model.topupIssue) {
                TextField("50 000", text: $model.topupText)
                    .keyboardType(.numberPad)
                    .focused($amountFocused)
                    .accessibilityIdentifier("wallet.topupAmount")
            }
            AsyncButton {
                amountFocused = false
                await model.createTopup()
            } label: {
                Label("Выставить счёт", systemImage: "doc.text.fill")
            }
            .buttonStyle(.smena(.ink, compact: true))
            .accessibilityIdentifier("wallet.topupSubmit")
            Text(WalletText.topupHow)
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(wallet.topups) { topup in
            Button {
                model.openedTopup = topup
            } label: {
                PaperCard {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Счёт \(topup.number)")
                                .font(.smena(.headline))
                            Text(Format.dateTime(topup.createdAt))
                                .font(.smena(.caption))
                                .foregroundStyle(Theme.inkSoft)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(Format.money(topup.amount))
                                .font(.smena(.bodyBold))
                            StatusBadge(title: topup.status.title, tone: topup.status.tone)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Открыть реквизиты")
        }
    }

    // MARK: История

    @ViewBuilder
    private var history: some View {
        SectionHeading(text: "История")
            .padding(.top, 8)
        if model.transactions.isEmpty {
            Text(model.wallet?.isWorker ?? true ? "Здесь появятся выплаты за смены." : "Здесь появятся оплаты смен и пополнения.")
                .font(.smena(.callout))
                .foregroundStyle(Theme.onGroundDim)
        }
        ForEach(model.transactions) { item in
            TransactionRow(item: item)
        }
        if model.hasMore {
            AsyncButton {
                await model.loadMore()
            } label: {
                Text("Показать ещё")
            }
            .buttonStyle(.smena(.ghost, compact: true))
            .accessibilityIdentifier("wallet.more")
        }
    }
}

/// Способ оплаты или выплаты: название, пояснение, «основной», меню действий.
private struct MethodRow: View {
    let method: PaymentMethod
    let isBusy: Bool
    let actions: () -> Void

    var body: some View {
        PaperCard {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: method.type == .sbp ? "phone.fill" : "creditcard.fill")
                    .font(.smena(.headline))
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(method.title)
                        .font(.smena(.headline))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(WalletText.subtitle(method))
                        .font(.smena(.caption))
                        .foregroundStyle(method.status == .pending ? Theme.markerInk : Theme.inkSoft)
                }
                Spacer(minLength: 8)
                if method.isDefault, method.isActive {
                    StatusBadge(title: "Основной", tone: .positive)
                }
                if isBusy {
                    ProgressView()
                } else {
                    Button(action: actions) {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Действия: \(method.title)")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Операция в истории: что, когда, сумма со знаком и статус.
private struct TransactionRow: View {
    let item: WalletTransaction

    var body: some View {
        PaperCard {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.smena(.headline))
                        .fixedSize(horizontal: false, vertical: true)
                    Text([Format.dateTime(item.at), item.methodTitle].compactMap { $0 }.joined(separator: " · "))
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(WalletText.signedMoney(item.amount))
                        .font(.smena(.bodyBold))
                        .foregroundStyle(item.amount > 0 ? Theme.positive : Theme.ink)
                    StatusBadge(title: item.statusTitle, tone: item.status.tone)
                }
            }
            if let error = item.error, item.status == .failed || item.status == .pending {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Номер для выплат по СБП: телефон и банк из списка участников СБП.
private struct SbpSheet: View {
    @Bindable var model: WalletModel
    @State private var bankQuery = ""
    @Environment(\.dismiss) private var dismiss

    private var matchingBanks: [String] {
        let query = bankQuery.trimmingCharacters(in: .whitespaces).lowercased()
        let list = query.isEmpty ? model.banks : model.banks.filter { $0.lowercased().contains(query) }
        return Array(list.prefix(12))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Выплаты за смены придут переводом по СБП. Номер карты не нужен.")
                        .font(.smena(.body))
                        .fixedSize(horizontal: false, vertical: true)
                    FormField(label: "Телефон", hint: "Номер, к которому привязан счёт в банке", error: model.sbpIssues["phone"]) {
                        TextField("+7 978 123-45-67", text: $model.sbp.phone)
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .accessibilityIdentifier("sbp.phone")
                    }
                    FormField(label: "Банк", hint: model.sbp.bank.isEmpty ? "Начните вводить название" : "Выбран: \(model.sbp.bank)",
                              error: model.sbpIssues["bank"]) {
                        TextField("Сбербанк, Т-Банк, РНКБ…", text: $bankQuery)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("sbp.bank")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(matchingBanks, id: \.self) { bank in
                            Button {
                                model.sbp.bank = bank
                                bankQuery = bank
                                Haptics.selection()
                            } label: {
                                Label(bank, systemImage: model.sbp.bank == bank ? "largecircle.fill.circle" : "circle")
                                    .font(.smena(.body))
                                    .foregroundStyle(Theme.ink)
                                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(model.sbp.bank == bank ? .isSelected : [])
                        }
                    }
                    AsyncButton {
                        if await model.addSbp() { dismiss() }
                    } label: {
                        Text("Сохранить")
                    }
                    .buttonStyle(.smena(.ink))
                    .accessibilityIdentifier("sbp.submit")
                }
                .padding(Theme.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Номер для СБП")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task { await model.prepareSbp() }
        }
    }
}

/// Счёт на пополнение: реквизиты, назначение платежа, копирование, отмена.
private struct TopupSheet: View {
    let topup: Topup
    let openPDF: @MainActor () async -> Void
    let cancel: @MainActor () async -> Void
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(Format.money(topup.amount))
                            .font(.smena(.title))
                        Spacer(minLength: 8)
                        StatusBadge(title: topup.status.title, tone: topup.status.tone)
                    }
                    if let recipient = topup.invoice.recipient {
                        VStack(alignment: .leading, spacing: 8) {
                            LeaderRow("Получатель", value: recipient.name)
                            LeaderRow("ИНН", value: recipient.inn)
                            if !recipient.kpp.isEmpty { LeaderRow("КПП", value: recipient.kpp) }
                            LeaderRow("Счёт", value: recipient.account)
                            LeaderRow("Банк", value: recipient.bank)
                            LeaderRow("БИК", value: recipient.bik)
                            if !recipient.corr.isEmpty { LeaderRow("Корр. счёт", value: recipient.corr) }
                        }
                    } else {
                        InfoNote(text: "Реквизиты для оплаты пока не настроены — обратитесь в поддержку.",
                                 systemImage: "exclamationmark.circle.fill", tone: .accent)
                    }
                    if let payer = topup.invoice.payer {
                        LeaderRow("Плательщик", value: "\(payer.name), ИНН \(payer.inn)")
                    }
                    FormField(label: "Назначение платежа") {
                        Text(topup.invoice.purpose)
                            .textSelection(.enabled)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if topup.documentId != nil {
                        AsyncButton {
                            await openPDF()
                        } label: {
                            Label("Счёт в PDF", systemImage: "arrow.down.doc")
                        }
                        .buttonStyle(.smena(.outline))
                        .accessibilityIdentifier("topup.pdf")
                    }
                    if topup.status == .awaiting {
                        Button {
                            UIPasteboard.general.string = WalletText.invoiceText(topup)
                            copied = true
                            Haptics.selection()
                        } label: {
                            Label(copied ? "Скопировано" : "Скопировать реквизиты",
                                  systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.smena(.ink))
                        .accessibilityIdentifier("topup.copy")
                        InfoNote(text: WalletText.topupHow, systemImage: "clock")
                        AsyncButton(role: .destructive) {
                            await cancel()
                        } label: {
                            Text("Отменить счёт")
                        }
                        .buttonStyle(.smena(.danger, compact: true))
                    } else if let paidAt = topup.paidAt {
                        InfoNote(text: "Зачислено на баланс \(Format.dateTime(paidAt)).", systemImage: "checkmark.circle.fill",
                                 tone: .positive)
                    }
                }
                .padding(Theme.gutter)
                .foregroundStyle(Theme.ink)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Счёт \(topup.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }
}
