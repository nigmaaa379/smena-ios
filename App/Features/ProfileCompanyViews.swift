import SmenaKit
import SwiftUI

/// Статус самозанятого или ИП: без него смены не взять. Здесь же — «Мой налог» и повторная проверка.
struct TaxCard: View {
    let tax: TaxInfo
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var editINN = false
    @State private var inn = ""

    var body: some View {
        PaperCard {
            ProfileSectionTitle(text: "Статус самозанятого")
            LeaderRow(label: "Статус", systemImage: "checkmark.seal") { statusText }
            if let ogrnip = tax.ogrnip, !ogrnip.isEmpty {
                LeaderRow("ОГРНИП", value: ogrnip, systemImage: "doc.text")
            }
            if let checkedAt = tax.checkedAt {
                LeaderRow("Проверено", value: Format.dateTime(checkedAt), systemImage: "clock")
            }
            if !tax.message.isEmpty {
                InfoNote(text: tax.message, systemImage: tax.canBook ? "checkmark.circle.fill" : "info.circle.fill",
                         tone: tax.canBook ? .positive : (tax.status == .notRegistered ? .negative : .neutral))
            }
            if !tax.canBook { actions }
        }
        .accessibilityIdentifier("profile.tax")
    }

    @ViewBuilder
    private var statusText: some View {
        switch tax.status {
        case .confirmed: Text(tax.formTitle ?? "Подтверждён").font(.smena(.bodyBold)).marked()
        case .notRegistered: Text("Не найден в ФНС").font(.smena(.bodyBold)).foregroundStyle(Theme.negative)
        case .pending: Text("Проверяем").font(.smena(.bodyBold))
        case .error: Text("ФНС не ответила").font(.smena(.bodyBold))
        }
    }

    @ViewBuilder
    private var actions: some View {
        if tax.status == .notRegistered, let link = tax.myTaxLink {
            Button {
                openURL(link)
            } label: {
                Label("Открыть «Мой налог»", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.smena(.pink))
        }
        if editINN {
            FormField(label: "ИНН", hint: "12 цифр — как в «Мой налог»") {
                TextField("123456789012", text: $inn)
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier("profile.tax.inn")
            }
        }
        AsyncButton {
            let value = inn.trimmingCharacters(in: .whitespaces)
            if await app.checkTax(inn: editINN && !value.isEmpty ? value : nil) {
                editINN = false
                inn = ""
            }
        } label: {
            Label("Проверить снова", systemImage: "arrow.clockwise")
        }
        .buttonStyle(.smena(.outline))
        .accessibilityIdentifier("profile.tax.recheck")
        if !editINN, tax.status == .notRegistered {
            Button("Исправить ИНН") { editINN = true }
                .buttonStyle(.smena(.ghost, compact: true))
        }
    }
}

/// Реквизиты компании: что попадёт в договор и акты; изменить — в листе с той же формой, что при регистрации.
struct CompanyCard: View {
    let company: Company?
    @State private var editing = false

    var body: some View {
        PaperCard {
            ProfileSectionTitle(text: "Реквизиты")
            if let company {
                Text(company.fullName)
                    .font(.smena(.bodyBold))
                    .fixedSize(horizontal: false, vertical: true)
                LeaderRow("ИНН", value: company.inn, systemImage: "doc.text")
                if !company.isIndividual, !company.kpp.isEmpty { LeaderRow("КПП", value: company.kpp) }
                LeaderRow(company.isIndividual ? "ОГРНИП" : "ОГРН", value: company.ogrn)
                LeaderRow("Подписант", value: company.signatoryName, systemImage: "person")
                LeaderRow("Основание",
                          value: company.signatoryBasisTitle.isEmpty ? company.signatoryBasis : company.signatoryBasisTitle)
                LeaderRow("Банк", value: company.bankName, systemImage: "building.columns")
                LeaderRow("Р/с", value: Requisites.formatAccount(company.account))
                LeaderRow("Почта", value: company.docEmail, systemImage: "envelope")
                InfoNote(text: company.fromRegistry ? "Сверено с ЕГРЮЛ/ЕГРИП."
                                                    : "Введено вручную — сверит администратор при проверке.",
                         systemImage: company.fromRegistry ? "checkmark.seal.fill" : "info.circle.fill",
                         tone: company.fromRegistry ? .positive : .neutral)
                Button("Изменить реквизиты") { editing = true }
                    .buttonStyle(.smena(.outline, compact: true))
                    .accessibilityIdentifier("profile.company.edit")
            } else {
                InfoNote(text: "Реквизиты не заполнены — без них компанию не проверить и договор с исполнителями не заключить.",
                         systemImage: "exclamationmark.triangle.fill", tone: .negative)
                Button("Заполнить реквизиты") { editing = true }
                    .buttonStyle(.smena(.pink))
                    .accessibilityIdentifier("profile.company.edit")
            }
        }
        .sheet(isPresented: $editing) { CompanySheet(company: company) }
    }
}

/// Лист редактирования реквизитов (`PUT /me/company`).
private struct CompanySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let company: Company?
    @State private var model: CompanyFormModel?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let model {
                    VStack(alignment: .leading, spacing: 16) {
                        CompanyFieldsView(model: model)
                        if let error = model.errorMessage {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.smena(.callout))
                                .foregroundStyle(Theme.negative)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        AsyncButton {
                            if let me = await model.save() {
                                app.update(me)
                                app.notice = Notice("Реквизиты сохранены.")
                                dismiss()
                            }
                        } label: {
                            Text("Сохранить")
                        }
                        .buttonStyle(.smena(.ink))
                        .accessibilityIdentifier("company.save")
                    }
                    .padding(Theme.gutter)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .foregroundStyle(Theme.ink)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Реквизиты")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
        .onAppear {
            guard model == nil else { return }
            model = CompanyFormModel(api: app.api, meta: app.meta?.companyMeta ?? CompanyMeta(), saved: company,
                                     signatoryPrefill: app.profile?.fullName ?? "")
        }
    }
}

/// Заголовок карточки профиля.
struct ProfileSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.smena(.section))
            .textCase(.uppercase)
            .tracking(1)
            .accessibilityAddTraits(.isHeader)
    }
}
