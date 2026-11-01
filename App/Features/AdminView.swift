import SmenaKit
import SwiftUI

/// Панель администратора: статистика, проверка компаний, выплаты, блокировка.
struct AdminView: View {
    @State private var model: AdminModel
    @FocusState private var idFocused: Bool

    init(api: any SmenaAPI) {
        _model = State(initialValue: AdminModel(api: api))
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let stats = model.stats {
                        StatsReceipt(stats: stats)
                        employersSection
                        payoutsSection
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
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Готово") { idFocused = false }
                }
            }
        }
        .noticeBanner($model.notice)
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
                Text(user.companyName ?? user.fullName)
                    .font(.smena(.headline))
                    .fixedSize(horizontal: false, vertical: true)
                LeaderRow("Контакт", value: user.fullName, systemImage: "person")
                LeaderRow("Телефон", value: Format.phone(user.phone), systemImage: "phone")
                LeaderRow("Город", value: user.city, systemImage: "mappin.and.ellipse")
                LeaderRow("ИНН", value: user.inn, systemImage: "doc.text")
                HStack(spacing: 10) {
                    AsyncButton { await model.verify(user) } label: {
                        Label("Проверена", systemImage: "checkmark.seal.fill")
                    }
                    .buttonStyle(.smena(.ink, compact: true))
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
                AsyncButton { await model.markPaid(payout) } label: {
                    Label("Выплачено", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.smena(.ink, compact: true))
                .disabled(model.isBusy("payout-\(payout.id)"))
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
                AsyncButton(role: .destructive) {
                    idFocused = false
                    await model.setBlocked(true)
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
