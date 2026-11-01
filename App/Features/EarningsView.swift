import SmenaKit
import SwiftUI

/// Заработок: чек «к выплате», выплаченное, банк для СБП и последние начисления.
struct EarningsView: View {
    @State private var model: EarningsModel
    @FocusState private var bankFocused: Bool

    init(api: any SmenaAPI, onProfileChange: @escaping @MainActor (Me) -> Void) {
        _model = State(initialValue: EarningsModel(api: api, onProfileChange: onProfileChange))
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let earnings = model.earnings {
                        summary(earnings)
                        if earnings.payoutBank?.isEmpty ?? true, earnings.recent.contains(where: { $0.error != nil }) {
                            InfoNote(text: EscrowText.noBankHint, systemImage: "building.columns.fill", tone: .accent)
                                .accessibilityIdentifier("earnings.noBank")
                        }
                        bankCard
                        if !earnings.recent.isEmpty {
                            SectionHeading(text: "Начисления")
                                .padding(.top, 8)
                            ForEach(earnings.recent) { payout in
                                PayoutRow(payout: payout)
                            }
                        }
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
            .navigationTitle("Заработок")
            .task { await model.load() }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Готово") { bankFocused = false }
                }
            }
        }
        .noticeBanner($model.notice)
    }

    private func summary(_ earnings: Earnings) -> some View {
        ReceiptCard {
            ReceiptTitle(text: "Заработок")
            LeaderRow("Выплачено всего", value: Format.money(earnings.paid), systemImage: "checkmark.circle")
            LeaderRow("За этот месяц", value: Format.money(earnings.month), systemImage: "calendar")
            LeaderRow("Смен завершено", value: "\(earnings.completed)", systemImage: "flag.checkered")
            if let guaranteed = earnings.guaranteed, guaranteed > 0 {
                LeaderRow(EscrowText.guaranteed, value: Format.money(guaranteed), systemImage: "checkmark.shield")
                    .accessibilityIdentifier("earnings.guaranteed")
            }
            DoubleRule()
            ReceiptTotal(label: "К выплате", value: Format.money(earnings.pending))
            Text("СБП · на номер \(Format.phone(earnings.payoutPhone))\(earnings.payoutBank.map { ", \($0)" } ?? ""). Номер карты не нужен.")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("earnings.summary")
    }

    private var bankCard: some View {
        @Bindable var model = model
        return PaperCard {
            FormField(label: "Банк для СБП", hint: "Например, Сбербанк, РНКБ или Т-Банк. Можно оставить пустым.",
                      error: model.bankIssue) {
                TextField("Название банка", text: $model.bankDraft)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .focused($bankFocused)
                    .onSubmit { Task { await model.saveBank() } }
                    .accessibilityIdentifier("earnings.bank")
            }
            AsyncButton {
                bankFocused = false
                await model.saveBank()
            } label: {
                Text("Сохранить банк")
            }
            .buttonStyle(.smena(.ink, compact: true))
            .disabled(model.bankDraft == (model.earnings?.payoutBank ?? ""))
        }
    }
}

/// Строка начисления: смена, дата, сумма, статус.
private struct PayoutRow: View {
    let payout: Payout

    var body: some View {
        PaperCard {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(payout.shift.title)
                        .font(.smena(.headline))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Format.dateTime(payout.shift.startsAt))
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(Format.money(payout.amount))
                        .font(.smena(.bodyBold))
                    StatusBadge(title: payout.status == .paid ? "Выплачено" : "Ждёт выплаты",
                                tone: payout.status == .paid ? .positive : .accent)
                }
            }
            if payout.status == .pending, let error = payout.error {
                Label("Выплата не прошла: \(error).", systemImage: "exclamationmark.triangle.fill")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
