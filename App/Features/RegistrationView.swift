import SmenaKit
import SwiftUI

/// Регистрация исполнителя или компании — те же поля и проверки, что в боте.
struct RegistrationView: View {
    @Environment(AppModel.self) private var app
    @State private var model: RegistrationModel
    @State private var showConsent = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case fullName, company, contact, phone, inn }

    init(api: any SmenaAPI, meta: Meta, prefill: Prefill? = nil) {
        _model = State(initialValue: RegistrationModel(api: api, meta: meta, prefill: prefill))
    }

    var body: some View {
        NavigationStack {
            form
                .toolbar(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Готово") { focus = nil }
                    }
                }
        }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Wordmark()
                    Spacer()
                    AsyncButton("Выйти") { await app.signOut() }
                        .buttonStyle(.smena(.ghost, compact: true))
                        .fixedSize()
                }
                .padding(.top, 8)
                VStack(alignment: .leading, spacing: 10) {
                    MetaLine(text: app.isDemo ? "Демо-режим · данные не сохраняются" : "Один раз · 2 минуты")
                    SectionHeading(text: "Регистрация")
                }
                rolePicker
                ReceiptCard {
                    ReceiptTitle(text: model.role == .worker ? "Анкета исполнителя" : "Анкета компании")
                    if model.role == .worker { workerFields } else { employerFields }
                    commonFields
                    consentField
                }
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.smena(.callout))
                        .foregroundStyle(Theme.onGround)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("registration.error")
                }
                AsyncButton {
                    focus = nil
                    if let me = await model.submit() { app.didRegister(me) }
                } label: {
                    Text(model.role == .worker ? "Зарегистрироваться" : "Отправить на проверку")
                }
                .buttonStyle(.smena(.paper))
                .accessibilityIdentifier("registration.submit")
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 32)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .statusBarScrim()
        .background(Theme.ground.ignoresSafeArea())
        .sheet(isPresented: $showConsent) { ConsentSheet(text: model.meta.consentText) }
    }

    private var rolePicker: some View {
        HStack(spacing: 10) {
            roleButton(.worker, title: "Ищу смены", systemImage: "person.fill")
            roleButton(.employer, title: "Я компания", systemImage: "building.2.fill")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Кто вы")
    }

    private func roleButton(_ role: Role, title: String, systemImage: String) -> some View {
        Button {
            model.role = role
            Haptics.selection()
        } label: {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(ChipButtonStyle(isSelected: model.role == role))
        .accessibilityAddTraits(model.role == role ? .isSelected : [])
    }

    @ViewBuilder
    private var workerFields: some View {
        @Bindable var model = model
        FormField(label: "ФИО", hint: "Как в паспорте — для выплат и договора", error: model.issues["full_name"]) {
            TextField("Иванов Иван Иванович", text: $model.fullName)
                .textContentType(.name)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focus, equals: .fullName)
                .onSubmit { focus = .phone }
                .accessibilityIdentifier("registration.fullName")
        }
        .onChange(of: model.fullName) { model.clearIssue("full_name") }
        FormField(label: "Дата рождения", hint: "Брать смены можно с 18 лет", error: model.issues["birth_date"]) {
            DatePicker("Дата рождения", selection: $model.birthDate,
                       in: model.earliestBirthDate...model.latestBirthDate, displayedComponents: .date)
                .labelsHidden()
                .environment(\.timeZone, MoscowTime.timeZone)
                .tint(Theme.pink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: model.birthDate) { model.clearIssue("birth_date") }
    }

    @ViewBuilder
    private var employerFields: some View {
        @Bindable var model = model
        FormField(label: "Название компании", error: model.issues["company_name"]) {
            TextField("ООО «Южный склад»", text: $model.companyName)
                .textContentType(.organizationName)
                .submitLabel(.next)
                .focused($focus, equals: .company)
                .onSubmit { focus = .contact }
                .accessibilityIdentifier("registration.company")
        }
        .onChange(of: model.companyName) { model.clearIssue("company_name") }
        FormField(label: "Контактное лицо", error: model.issues["contact_name"]) {
            TextField("Имя и фамилия", text: $model.contactName)
                .textContentType(.name)
                .textInputAutocapitalization(.words)
                .submitLabel(.next)
                .focused($focus, equals: .contact)
                .onSubmit { focus = .phone }
        }
        .onChange(of: model.contactName) { model.clearIssue("contact_name") }
    }

    @ViewBuilder
    private var commonFields: some View {
        @Bindable var model = model
        FormField(label: "Телефон", hint: "Сюда придёт оплата по СБП", error: model.issues["phone"]) {
            TextField("+7 978 123-45-67", text: $model.phone)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .focused($focus, equals: .phone)
                .accessibilityIdentifier("registration.phone")
        }
        .onChange(of: model.phone) { model.clearIssue("phone") }
        FormField(label: "Город", error: model.issues["city"]) {
            CityPicker(meta: model.meta, selection: $model.city)
        }
        .onChange(of: model.city) { model.clearIssue("city") }
        FormField(label: "ИНН",
                  hint: model.role == .worker ? "12 цифр. Работаете как самозанятый" : "10 цифр для юрлица или 12 для ИП",
                  error: model.issues["inn"]) {
            TextField(model.role == .worker ? "123456789012" : "7707083893", text: $model.inn)
                .keyboardType(.numberPad)
                .focused($focus, equals: .inn)
                .accessibilityIdentifier("registration.inn")
        }
        .onChange(of: model.inn) { model.clearIssue("inn") }
    }

    private var consentField: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $model.consent) {
                Text("Согласен на обработку персональных данных")
                    .font(.smena(.callout))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tint(Theme.pink)
            .frame(minHeight: 44)
            .accessibilityIdentifier("registration.consent")
            .onChange(of: model.consent) { model.clearIssue("consent") }
            Button("Прочитать согласие") { showConsent = true }
                .font(.smena(.captionBold))
                .foregroundStyle(Theme.ink)
                .underline()
                .frame(minHeight: 44)
            if let issue = model.issues["consent"] {
                Label(issue, systemImage: "exclamationmark.circle.fill")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.negative)
            }
        }
    }
}

/// Полный текст согласия на обработку персональных данных.
private struct ConsentSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .font(.smena(.body))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .padding(Theme.gutter)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Согласие")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}
