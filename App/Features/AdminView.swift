import SmenaKit
import SwiftUI

/// Панель администратора: статистика, проверка компаний, выплаты, блокировка.
struct AdminView: View {
    @State private var model: AdminModel
    @FocusState private var idFocused: Bool
    @State private var resolveTarget: AdminDispute?
    @State private var paidTarget: AdminPayout?
    @State private var topupTarget: Topup?
    @State private var confirmBlock = false
    @State private var showSupport = false
    private let api: any SmenaAPI

    init(api: any SmenaAPI) {
        self.api = api
        _model = State(initialValue: AdminModel(api: api))
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let stats = model.stats {
                        StatsReceipt(stats: stats)
                        supportSection
                        employersSection
                        disputesSection
                        payoutsSection
                        topupsSection
                        blockSection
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
            .navigationTitle("Админ")
            .task { await model.load() }
            .navigationDestination(isPresented: $showSupport) {
                SupportView(api: api, admin: true)
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Готово") { idFocused = false }
                }
            }
        }
        .noticeBanner($model.notice)
        .sheet(item: $resolveTarget) { dispute in
            ResolveDisputeSheet(dispute: dispute) { amount, comment in
                await model.resolve(dispute, workerAmount: amount, comment: comment)
            }
        }
        .sheet(item: $topupTarget) { topup in
            ConfirmTopupSheet(topup: topup) { ref in await model.confirmTopup(topup, bankRef: ref) }
        }
        // Необратимые действия админа — только после подтверждения.
        .confirmationDialog("Отметить выплату?", isPresented: Binding(get: { paidTarget != nil }, set: { if !$0 { paidTarget = nil } }),
                            titleVisibility: .visible, presenting: paidTarget) { payout in
            Button("Выплачено") { Task { await model.markPaid(payout) } }
            Button("Не сейчас", role: .cancel) {}
        } message: { payout in
            Text("\(payout.worker.name) — \(Format.money(payout.amount)) по СБП на \(Format.phone(payout.worker.phone)). Отмечайте только после перевода: отменить отметку нельзя.")
        }
        .confirmationDialog("Заблокировать пользователя?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Заблокировать", role: .destructive) { Task { await model.setBlocked(true) } }
            Button("Не блокировать", role: .cancel) {}
        } message: {
            Text("Telegram ID \(model.userIdDraft). Активные записи пользователя будут отменены.")
        }
    }

    /// Обращения в поддержку: сколько ждут ответа, переход к списку и переписке.
    private var supportSection: some View {
        PaperCard {
            HStack(alignment: .firstTextBaseline) {
                Text("Обращения в поддержку")
                    .font(.smena(.headline))
                Spacer(minLength: 8)
                if model.supportOpen > 0 {
                    Text(Format.count(model.supportOpen, "ждёт", "ждут", "ждут")).marked()
                }
            }
            Text(model.supportOpen > 0 ? "Ответ придёт пользователю пушем и в Telegram." : "Все обращения отвечены.")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
            Button {
                showSupport = true
            } label: {
                Label("Открыть обращения", systemImage: "bubble.left.and.bubble.right")
            }
            .buttonStyle(.smena(.ink, compact: true))
            .accessibilityIdentifier("admin.support")
        }
    }

    @ViewBuilder
    private var disputesSection: some View {
        SectionHeading(text: "Споры")
            .padding(.top, 8)
        if model.disputes.isEmpty {
            Text("Открытых споров нет.")
                .font(.smena(.callout))
                .foregroundStyle(Theme.onGroundDim)
        }
        ForEach(model.disputes) { item in
            PaperCard {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.shift.title)
                        .font(.smena(.headline))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text(Format.money(item.shift.pay))
                        .font(.smena(.bodyBold))
                        .marked()
                }
                Text("\(Format.shiftWhen(start: item.shift.startsAt, end: item.shift.endsAt, now: Date())) · \(item.shift.city)")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                DisputeNote(dispute: item.dispute, pay: item.shift.pay)
                if let worker = item.worker {
                    LeaderRow("Исполнитель", value: "\(worker.name), \(Format.phone(worker.phone))", systemImage: "person")
                }
                if let employer = item.employer {
                    LeaderRow("Компания", value: "\(employer.name), \(Format.phone(employer.phone))",
                              systemImage: "building.2")
                }
                LeaderRow("Пришёл", value: item.booking.checkinAt.map(Format.time) ?? "—", systemImage: "location")
                LeaderRow("Ушёл", value: item.booking.checkoutAt.map(Format.time) ?? "—", systemImage: "flag.checkered")
                Button {
                    resolveTarget = item
                } label: {
                    Label("Решить спор", systemImage: "hammer.fill")
                }
                .buttonStyle(.smena(.ink, compact: true))
                .disabled(model.isBusy("dispute-\(item.id)"))
                .accessibilityIdentifier("admin.resolve")
            }
        }
    }

    @ViewBuilder
    private var employersSection: some View {
        SectionHeading(text: "Компании на проверке")
            .padding(.top, 8)
        if model.employers.isEmpty {
            Text("Новых заявок нет.")
                .font(.smena(.callout))
                .foregroundStyle(Theme.onGroundDim)
        }
        ForEach(model.employers) { user in
            PaperCard {
                Text(user.company?.fullName ?? user.companyName ?? user.fullName)
                    .font(.smena(.headline))
                    .fixedSize(horizontal: false, vertical: true)
                LeaderRow("Контакт", value: user.fullName, systemImage: "person")
                LeaderRow("Телефон", value: Format.phone(user.phone), systemImage: "phone")
                LeaderRow("Город", value: user.city, systemImage: "mappin.and.ellipse")
                if let company = user.company {
                    LeaderRow("ИНН", value: company.inn, systemImage: "doc.text")
                    if !company.isIndividual, !company.kpp.isEmpty { LeaderRow("КПП", value: company.kpp) }
                    LeaderRow(company.isIndividual ? "ОГРНИП" : "ОГРН", value: company.ogrn)
                    if !company.legalAddress.isEmpty {
                        LeaderRow("Адрес", value: company.legalAddress, systemImage: "building.2")
                    }
                    LeaderRow("Подписант", value: [company.signatoryName, company.signatoryPosition]
                        .filter { !$0.isEmpty }.joined(separator: ", "), systemImage: "signature")
                    LeaderRow("Основание", value: [company.signatoryBasisTitle.isEmpty ? company.signatoryBasis
                                                                                       : company.signatoryBasisTitle,
                                                   company.signatoryDoc].filter { !$0.isEmpty }.joined(separator: " "))
                    LeaderRow("Банк", value: "\(company.bankName), БИК \(company.bik)", systemImage: "building.columns")
                    LeaderRow("Р/с", value: Requisites.formatAccount(company.account))
                    LeaderRow("Почта", value: company.docEmail, systemImage: "envelope")
                    InfoNote(text: company.fromRegistry ? "Сверено с ЕГРЮЛ/ЕГРИП." : "Введено вручную — сверьте по выписке.",
                             systemImage: company.fromRegistry ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                             tone: company.fromRegistry ? .positive : .accent)
                } else {
                    LeaderRow("ИНН", value: user.inn, systemImage: "doc.text")
                    InfoNote(text: "Реквизиты не заполнены — подтвердить компанию нельзя.",
                             systemImage: "exclamationmark.triangle.fill", tone: .negative)
                }
                HStack(spacing: 10) {
                    AsyncButton { await model.verify(user) } label: {
                        Label("Проверена", systemImage: "checkmark.seal.fill")
                    }
                    .buttonStyle(.smena(.ink, compact: true))
                    .disabled(user.company == nil)
                    AsyncButton(role: .destructive) { await model.reject(user) } label: {
                        Label("Отклонить", systemImage: "xmark")
                    }
                    .buttonStyle(.smena(.danger, compact: true))
                }
                .disabled(model.isBusy("employer-\(user.id)"))
            }
        }
    }

    @ViewBuilder
    private var payoutsSection: some View {
        SectionHeading(text: "Выплаты")
            .padding(.top, 8)
        if model.payouts.items.isEmpty {
            Text("Все выплаты проведены.")
                .font(.smena(.callout))
                .foregroundStyle(Theme.onGroundDim)
        } else {
            ReceiptCard {
                ReceiptTitle(text: "К выплате")
                LeaderRow("Начислений", value: "\(model.payouts.count)", systemImage: "list.number")
                DoubleRule()
                ReceiptTotal(label: "Итого", value: Format.money(model.payouts.total))
            }
        }
        ForEach(model.payouts.items) { payout in
            PaperCard {
                HStack(alignment: .firstTextBaseline) {
                    Text(payout.worker.name)
                        .font(.smena(.headline))
                    Spacer(minLength: 8)
                    Text(Format.money(payout.amount))
                        .font(.smena(.bodyBold))
                        .marked()
                }
                LeaderRow("СБП", value: Format.phone(payout.worker.phone), systemImage: "phone")
                LeaderRow("Банк", value: payout.worker.bank ?? "не указан", systemImage: "building.columns")
                LeaderRow("ИНН", value: payout.worker.inn, systemImage: "doc.text")
                LeaderRow("Смена", value: "\(payout.shift.title), \(Format.dayMonth(payout.shift.startsAt))",
                          systemImage: "calendar")
                Button { paidTarget = payout } label: {
                    Label("Выплачено", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.smena(.ink, compact: true))
                .disabled(model.isBusy("payout-\(payout.id)"))
            }
        }
    }

    @ViewBuilder
    private var topupsSection: some View {
        if !model.topups.isEmpty {
            SectionHeading(text: "Пополнения по счёту")
                .padding(.top, 8)
            ForEach(model.topups) { topup in
                PaperCard {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Счёт \(topup.number)")
                            .font(.smena(.headline))
                        Spacer(minLength: 8)
                        Text(Format.money(topup.amount))
                            .font(.smena(.bodyBold))
                            .marked()
                    }
                    if let payer = topup.invoice.payer {
                        LeaderRow("Плательщик", value: payer.name, systemImage: "building.2")
                        LeaderRow("ИНН", value: payer.inn, systemImage: "doc.text")
                    }
                    LeaderRow("Выставлен", value: Format.dateTime(topup.createdAt), systemImage: "calendar")
                    Text(topup.invoice.purpose)
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { topupTarget = topup } label: {
                        Label("Деньги пришли", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.smena(.ink, compact: true))
                    .disabled(model.isBusy("topup-\(topup.id)"))
                }
            }
        }
    }

    private var blockSection: some View {
        @Bindable var model = model
        return PaperCard {
            Text("Блокировка")
                .font(.smena(.section))
                .textCase(.uppercase)
                .tracking(1)
                .accessibilityAddTraits(.isHeader)
            FormField(label: "Telegram ID", hint: "Активные записи пользователя будут отменены") {
                TextField("123456789", text: $model.userIdDraft)
                    .keyboardType(.numberPad)
                    .focused($idFocused)
            }
            HStack(spacing: 10) {
                Button(role: .destructive) {
                    idFocused = false
                    confirmBlock = true
                } label: {
                    Text("Заблокировать")
                }
                .buttonStyle(.smena(.danger, compact: true))
                AsyncButton {
                    idFocused = false
                    await model.setBlocked(false)
                } label: {
                    Text("Разблокировать")
                }
                .buttonStyle(.smena(.outline, compact: true))
            }
            .disabled(model.userIdDraft.isEmpty)
        }
        .padding(.top, 8)
    }
}

/// Статистика сервиса чеком.
private struct StatsReceipt: View {
    let stats: AdminStats

    var body: some View {
        ReceiptCard {
            ReceiptTitle(text: "Сводка")
            LeaderRow("Исполнители", value: Format.grouped(stats.workers), systemImage: "person.2")
            LeaderRow("Компании", value: Format.grouped(stats.employers), systemImage: "building.2")
            LeaderRow("На проверке", value: "\(stats.employersPending)", systemImage: "hourglass")
            LeaderRow("Заблокировано", value: "\(stats.blocked)", systemImage: "lock")
            LeaderRow("Открытых смен", value: "\(stats.openShifts)", systemImage: "calendar")
            LeaderRow("Открытых споров", value: "\(stats.disputesOpen)", systemImage: "exclamationmark.bubble")
            if let fillRate = stats.fillRate {
                LeaderRow("Заполняемость", value: "\(Format.decimal(fillRate))\(Format.nbsp)%",
                          systemImage: "chart.bar")
            }
            if !stats.bookings30d.isEmpty {
                DashedDivider()
                Text("Записи за 30 дней")
                    .font(.smena(.captionBold))
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.inkSoft)
                ForEach(stats.bookings30d.sorted { $0.value > $1.value }, id: \.key) { status, count in
                    LeaderRow(BookingStatus(rawValue: status)?.title ?? status, value: "\(count)")
                }
            }
            if !stats.workersByRegion.isEmpty {
                DashedDivider()
                Text("Исполнители по регионам")
                    .font(.smena(.captionBold))
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.inkSoft)
                ForEach(stats.workersByRegion.sorted { $0.value > $1.value }, id: \.key) { region, count in
                    LeaderRow(region, value: "\(count)")
                }
            }
            DoubleRule()
            LeaderRow("Выплачено за 30 дней", value: Format.money(stats.payoutsPaid30d))
            ReceiptTotal(label: "Ждут выплаты", value: Format.money(stats.payoutsPending))
        }
    }
}

/// Решение спора: кому и сколько из оплаты смены, остаток вернётся компании.
private struct ResolveDisputeSheet: View {
    let dispute: AdminDispute
    let submit: @MainActor (Int, String) async -> Bool
    @State private var choice = Choice.worker
    @State private var amountText = ""
    @State private var comment = ""
    @State private var showIssue = false
    @Environment(\.dismiss) private var dismiss

    private enum Choice: Hashable { case worker, employer, split }

    private var pay: Int { dispute.shift.pay }

    private var verdict: DisputeVerdict? {
        switch choice {
        case .worker: return .toWorker
        case .employer: return .toEmployer
        case .split: return DisputeVerdict.parseAmount(amountText, pay: pay).map { .split(workerAmount: $0) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DisputeNote(dispute: dispute.dispute, pay: pay)
                    Picker("Решение", selection: $choice) {
                        Text("Исполнителю").tag(Choice.worker)
                        Text("Компании").tag(Choice.employer)
                        Text("Частично").tag(Choice.split)
                    }
                    .pickerStyle(.segmented)
                    if choice == .split {
                        FormField(label: "Сумма исполнителю", hint: "От 0 до \(Format.money(pay)). Остаток вернётся компании.",
                                  error: showIssue && verdict == nil ? "Введите сумму от 0 до \(Format.money(pay))." : nil) {
                            TextField(String(pay / 2), text: $amountText)
                                .keyboardType(.numberPad)
                        }
                    }
                    if let verdict {
                        let amount = verdict.workerAmount(pay: pay)
                        LeaderRow("Исполнителю", value: Format.money(amount), systemImage: "person")
                        LeaderRow("Возврат компании", value: Format.money(pay - amount), systemImage: "arrow.uturn.backward")
                    }
                    FormField(label: "Комментарий для сторон", hint: "Увидят исполнитель и компания") {
                        TextField("Основание решения", text: $comment, axis: .vertical)
                            .lineLimit(3...6)
                            .padding(.vertical, 10)
                    }
                    AsyncButton {
                        showIssue = true
                        guard let verdict else { return }
                        if await submit(verdict.workerAmount(pay: pay), comment) { dismiss() }
                    } label: {
                        Text("Принять решение")
                    }
                    .buttonStyle(.smena(.ink))
                    .accessibilityIdentifier("admin.resolve.submit")
                }
                .padding(Theme.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Решение спора")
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

/// Зачисление пополнения: админ сверил поступление по выписке номинального счёта.
private struct ConfirmTopupSheet: View {
    let topup: Topup
    let confirm: @MainActor (String) async -> Bool
    @State private var bankRef = ""
    @Environment(\.dismiss) private var dismiss

    private var summary: String {
        let payer = topup.invoice.payer.map { " от " + $0.name } ?? ""
        return "Счёт \(topup.number) на \(Format.money(topup.amount))\(payer)."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(summary)
                        .font(.smena(.body))
                        .fixedSize(horizontal: false, vertical: true)
                    FormField(label: "Платёжное поручение", hint: "Номер и дата из выписки — необязательно") {
                        TextField("№ 15 от 12.07", text: $bankRef)
                            .accessibilityIdentifier("topup.bankRef")
                    }
                    InfoNote(text: "Зачисляйте, только когда деньги видны в выписке номинального счёта: отменить зачисление нельзя.",
                             systemImage: "exclamationmark.triangle.fill", tone: .accent)
                    AsyncButton {
                        if await confirm(bankRef) { dismiss() }
                    } label: {
                        Text("Зачислить \(Format.money(topup.amount))")
                    }
                    .buttonStyle(.smena(.ink))
                    .accessibilityIdentifier("topup.confirm")
                }
                .padding(Theme.gutter)
                .foregroundStyle(Theme.ink)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Зачисление")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }
}
