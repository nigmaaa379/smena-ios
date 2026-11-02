import SmenaKit
import SwiftUI

/// Реквизиты компании: форма, ИНН с автозаполнением из ЕГРЮЛ/ЕГРИП, подписант и банк.
/// Используется в регистрации и в профиле.
struct CompanyFieldsView: View {
    @Bindable var model: CompanyFormModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            legalFormPicker
            innField
            lookupNotes
            registryFields
            signatoryFields
            bankFields
            field("Email для документов", key: "doc_email", text: $model.docEmail, prompt: "buh@company.ru",
                  hint: "Сюда пришлём договоры и акты", keyboard: .emailAddress, content: .emailAddress,
                  id: "company.docEmail")
        }
    }

    // MARK: Форма

    private var legalFormPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            caption("Форма")
            HStack(spacing: 8) {
                ForEach(model.meta.legalForms) { form in
                    Button {
                        model.selectForm(form.code)
                        Haptics.selection()
                    } label: {
                        Text(form.code == "ip" ? "ИП" : "Юрлицо")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ChipButtonStyle(isSelected: model.legalForm == form.code, onGround: false))
                    .disabled(model.innLocked)
                    .accessibilityLabel(form.title)
                    .accessibilityAddTraits(model.legalForm == form.code ? .isSelected : [])
                }
            }
            if let error = model.issues["company.legal_form"] { errorLine(error) }
        }
    }

    @ViewBuilder
    private var innField: some View {
        if model.innLocked {
            VStack(alignment: .leading, spacing: 4) {
                LeaderRow("ИНН", value: model.inn, systemImage: "lock.fill")
                Text("ИНН компании менять нельзя — по нему заключены договоры. Нужен другой — напишите в поддержку.")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            FormField(label: "ИНН",
                      hint: model.isIndividual ? "12 цифр ИНН предпринимателя" : "10 цифр ИНН организации",
                      error: model.issues["company.inn"]) {
                HStack {
                    TextField(model.isIndividual ? "500100732259" : "7707083893", text: $model.inn)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("company.inn")
                    if model.isLookingUp {
                        ProgressView().accessibilityLabel("Ищем в реестре")
                    } else if model.meta.lookupEnabled {
                        Button {
                            Task { await model.findByINN() }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Найти по ИНН")
                    }
                }
            }
            .onChange(of: model.inn) { model.clearIssue("inn") }
            .task(id: model.inn) {
                // Небольшая пауза: ищем, когда ИНН перестали набирать.
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, model.innReadyForLookup else { return }
                await model.findByINN()
            }
        }
    }

    @ViewBuilder
    private var lookupNotes: some View {
        if let warning = model.lookupWarning {
            InfoNote(text: warning, systemImage: "exclamationmark.octagon.fill", tone: .negative)
        }
        if let note = model.lookupNote {
            InfoNote(text: note, systemImage: "building.columns.fill")
        }
    }

    @ViewBuilder
    private var registryFields: some View {
        if !model.isIndividual {
            field("КПП", key: "kpp", text: $model.kpp, prompt: "773601001", keyboard: .numberPad)
        }
        field(model.isIndividual ? "ОГРНИП" : "ОГРН", key: "ogrn", text: $model.ogrn,
              prompt: model.isIndividual ? "15 цифр" : "13 цифр", keyboard: .numberPad)
        field("Полное наименование", key: "full_name", text: $model.fullName,
              prompt: model.isIndividual ? "Индивидуальный предприниматель Иванов Иван Иванович"
                                         : "Общество с ограниченной ответственностью «Южный склад»",
              hint: "Как в выписке — попадёт в договоры", content: .organizationName, multiline: true,
              id: "company.fullName")
        field("Краткое наименование", key: "short_name", text: $model.shortName,
              prompt: model.isIndividual ? "ИП Иванов И. И." : "ООО «Южный склад»", hint: "Видят исполнители")
        field(model.isIndividual ? "Адрес регистрации" : "Юридический адрес", key: "legal_address",
              text: $model.legalAddress, prompt: "г. Севастополь, ул. Ленина, д. 1", content: .fullStreetAddress,
              multiline: true)
    }

    @ViewBuilder
    private var signatoryFields: some View {
        field(model.isIndividual ? "Предприниматель" : "Кто подписывает договоры", key: "signatory_name",
              text: $model.signatoryName, prompt: "Иванов Иван Иванович", hint: "ФИО полностью", content: .name,
              words: true)
        if !model.isIndividual {
            field("Должность", key: "signatory_position", text: $model.signatoryPosition, prompt: "Генеральный директор")
        }
        if model.bases.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                caption("Действует на основании")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { basisChips }
                    VStack(alignment: .leading, spacing: 8) { basisChips }
                }
                if let error = model.issues["company.signatory_basis"] { errorLine(error) }
            }
        }
        if model.needsDoc {
            field("Доверенность", key: "signatory_doc", text: $model.signatoryDoc, prompt: "№ 12 от 01.02.2026",
                  hint: "Номер и дата доверенности")
        }
    }

    private var basisChips: some View {
        ForEach(model.bases) { basis in
            Button {
                model.selectBasis(basis.code)
                Haptics.selection()
            } label: {
                Text(basis.code == "egrip" ? "Запись в ЕГРИП" : basis.title)
            }
            .buttonStyle(ChipButtonStyle(isSelected: model.signatoryBasis == basis.code, onGround: false))
            .accessibilityLabel(basis.title)
            .accessibilityAddTraits(model.signatoryBasis == basis.code ? .isSelected : [])
        }
    }

    @ViewBuilder
    private var bankFields: some View {
        FormField(label: "БИК банка", hint: model.meta.lookupEnabled ? "Банк и корсчёт подставим сами" : nil,
                  error: model.issues["company.bik"]) {
            HStack {
                TextField("044525225", text: $model.bik)
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier("company.bik")
                if model.isLookingUpBank { ProgressView().accessibilityLabel("Ищем банк") }
            }
        }
        .onChange(of: model.bik) { model.clearIssue("bik") }
        .task(id: model.bik) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, model.bikReadyForLookup else { return }
            await model.findBank()
        }
        field("Банк", key: "bank_name", text: $model.bankName, prompt: "ПАО Сбербанк")
        field("Корреспондентский счёт", key: "corr_account", text: $model.corrAccount, prompt: "30101810400000000225",
              keyboard: .numberPad)
        field("Расчётный счёт", key: "account", text: $model.account, prompt: "40702810…", hint: "20 цифр",
              keyboard: .numberPad, id: "company.account")
    }

    // MARK: Помощники

    private func field(_ label: String, key: String, text: Binding<String>, prompt: String, hint: String? = nil,
                       keyboard: UIKeyboardType = .default, content: UITextContentType? = nil, words: Bool = false,
                       multiline: Bool = false, id: String? = nil) -> some View {
        FormField(label: label, hint: hint, error: model.issues["company.\(key)"]) {
            TextField(prompt, text: text, axis: multiline ? .vertical : .horizontal)
                .keyboardType(keyboard)
                .textContentType(content)
                .textInputAutocapitalization(keyboard == .emailAddress ? .never : (words ? .words : .sentences))
                .autocorrectionDisabled(keyboard != .default)
                .accessibilityIdentifier(id ?? "company.\(key)")
        }
        .onChange(of: text.wrappedValue) { model.clearIssue(key) }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.smena(.captionBold))
            .textCase(.uppercase)
            .tracking(0.4)
            .foregroundStyle(Theme.inkSoft)
    }

    private func errorLine(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle.fill")
            .font(.smena(.caption))
            .foregroundStyle(Theme.negative)
            .fixedSize(horizontal: false, vertical: true)
    }
}
