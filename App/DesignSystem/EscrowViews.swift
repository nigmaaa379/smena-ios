import SmenaKit
import SwiftUI

// Безопасная сделка: бейдж «Оплата гарантирована», статус денег по записи, спор.

/// Бейдж «Оплата гарантирована» — работодатель внёс оплату заранее.
struct GuaranteedBadge: View {
    var body: some View {
        Label(EscrowText.guaranteed, systemImage: "checkmark.shield.fill")
            .font(.smena(.captionBold))
            .foregroundStyle(Theme.positive)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.positive, lineWidth: 1.5)
            }
            .fixedSize()
            .accessibilityIdentifier("escrow.guaranteed")
    }
}

/// Деньги по записи: статус и пояснение для исполнителя или работодателя.
struct EscrowRow: View {
    let escrow: BookingEscrow
    let hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LeaderRow(label: Format.money(escrow.amount), systemImage: "checkmark.shield") {
                StatusBadge(title: escrow.status.title, tone: escrow.status.tone)
            }
            if let hint {
                Text(hint)
                    .font(.smena(.caption))
                    .foregroundStyle(escrow.payoutError == nil ? Theme.inkSoft : Theme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("escrow.row")
    }
}

/// Спор по записи: причина, комментарий, решение.
struct DisputeNote: View {
    let dispute: Dispute
    var pay: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(dispute.summary(pay: pay), systemImage: dispute.isOpen ? "exclamationmark.bubble.fill" : "checkmark.bubble.fill")
                .font(.smena(.captionBold))
                .foregroundStyle(dispute.isOpen ? Theme.negative : Theme.ink)
            Text("\(dispute.openedBy.title): «\(dispute.comment)»")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .lineLimit(4)
            if let comment = dispute.resolutionComment, !comment.isEmpty {
                Text("Поддержка: \(comment)")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dispute.note")
    }
}

/// Лист открытия спора: причина из списка и комментарий.
struct DisputeSheet: View {
    let subtitle: String
    let reasons: [DisputeReason]
    let rules: EscrowRules
    let submit: @MainActor (String, String) async -> Bool
    @State private var draft = DisputeDraft()
    @State private var showIssue = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(subtitle)
                        .font(.smena(.body))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Причина")
                            .font(.smena(.captionBold))
                            .textCase(.uppercase)
                            .tracking(0.4)
                            .foregroundStyle(Theme.inkSoft)
                        ForEach(reasons) { reason in
                            Button {
                                draft.reason = reason.code
                                Haptics.selection()
                            } label: {
                                Label(reason.title, systemImage: draft.reason == reason.code ? "largecircle.fill.circle" : "circle")
                                    .font(.smena(.body))
                                    .foregroundStyle(Theme.ink)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(draft.reason == reason.code ? .isSelected : [])
                        }
                    }
                    FormField(label: "Что произошло",
                              hint: "\(draft.comment.count) из \(rules.commentMax) · поддержка свяжется с обеими сторонами",
                              error: showIssue ? draft.issue(rules: rules) : nil) {
                        TextField("Опишите ситуацию", text: $draft.comment, axis: .vertical)
                            .lineLimit(4...8)
                            .padding(.vertical, 10)
                            .accessibilityIdentifier("dispute.comment")
                    }
                    InfoNote(text: "До решения поддержки оплата по смене заморожена — её не получит ни одна сторона.",
                             systemImage: "lock.fill")
                    AsyncButton {
                        showIssue = true
                        guard draft.issue(rules: rules) == nil, let reason = draft.reason else { return }
                        if await submit(reason, draft.comment) { dismiss() }
                    } label: {
                        Text("Открыть спор")
                    }
                    .buttonStyle(.smena(.danger))
                    .accessibilityIdentifier("dispute.submit")
                }
                .padding(Theme.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Спор по смене")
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
