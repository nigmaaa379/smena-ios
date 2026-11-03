import SmenaKit
import SwiftUI

/// Профиль: данные анкеты, город и уведомления, способы входа, выход и удаление аккаунта.
struct ProfileView: View {
    @Environment(AppModel.self) private var app
    @State private var city = ""
    @State private var notifyNew = false
    @State private var showDelete = false
    @State private var showServer = false
    @State private var showTelegramLink = false
    @State private var unlinkTarget: Identity?
    @State private var showUnlink = false
    @State private var showDocuments = false
    @State private var showOffer = false
    @State private var showSupport = false
    @State private var showTariffs = false
    @State private var showTeam = false
    @State private var showWorkerTeams = false
    @State private var instantPayouts = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let profile = app.profile {
                        if app.isDemo {
                            InfoNote(text: "Демо-режим: данные выдуманные и не уходят на сервер.",
                                     systemImage: "theatermasks.fill", tone: .accent)
                        }
                        ProfileReceipt(profile: profile, telegramId: app.me?.telegramId)
                        if profile.isWorker, let tax = profile.tax { TaxCard(tax: tax) }
                        if profile.isEmployer { CompanyCard(company: profile.company) }
                        documentsCard(profile)
                        supportCard
                        if app.meta?.pricingInfo.enabled == true {
                            if profile.isEmployer {
                                BusinessCard(sub: profile.tariff, openTariffs: { showTariffs = true }, openTeam: { showTeam = true })
                            } else if profile.isWorker {
                                LevelEntryCard(level: profile.level) { showWorkerTeams = true }
                            }
                        }
                        settings(profile)
                        loginMethods
                        account
                        legal
                        about
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 24)
            }
            .groundBackground()
            .navigationTitle("Профиль")
            .onAppear { syncFromProfile() }
            .onChange(of: app.profile) { syncFromProfile() }
            .navigationDestination(isPresented: $showDocuments) {
                DocumentsView(api: app.api, apiBase: AppEnvironment.serverURL) { await app.refreshMe() }
            }
            .navigationDestination(isPresented: $showSupport) {
                SupportView(api: app.api) { await app.refreshMe() }
            }
            .navigationDestination(isPresented: $showTariffs) {
                TariffsView(api: app.api) { await app.refreshMe() }
            }
            .navigationDestination(isPresented: $showTeam) {
                TeamView(api: app.api) { await app.refreshMe() }
            }
            .navigationDestination(isPresented: $showWorkerTeams) {
                WorkerTeamsView(api: app.api) { await app.refreshMe() }
            }
        }
        .confirmationDialog("Удалить аккаунт?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Удалить аккаунт и данные", role: .destructive) {
                Task { _ = await app.deleteAccount() }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Анкета, телефон и ИНН будут удалены. Активные записи отменятся. Это нельзя отменить.")
        }
        .confirmationDialog("Отвязать способ входа?", isPresented: $showUnlink, titleVisibility: .visible,
                            presenting: unlinkTarget) { identity in
            Button("Отвязать \(identity.displayTitle)", role: .destructive) {
                Task { await app.unlink(identity) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { identity in
            Text("Войти через \(identity.displayTitle)\(identity.display.isEmpty ? "" : " (\(identity.display))") больше не получится. Аккаунт и данные останутся.")
        }
        .sheet(isPresented: $showServer) { ServerSettingsSheet() }
        .sheet(isPresented: $showTelegramLink) { TelegramLinkSheet(api: app.api) }
        .sheet(isPresented: $showOffer) {
            if let offer = app.me?.offer { OfferSheet(offer: offer) }
        }
    }

    /// Оферта, договоры и акты: статус оферты, сколько актов ждут подписи, переход к списку.
    private func documentsCard(_ profile: Profile) -> some View {
        PaperCard {
            sectionTitle("Документы")
            if let offer = app.me?.offer {
                if offer.needsAcceptance {
                    InfoNote(text: DocumentText.offerWhy, systemImage: "doc.text", tone: .accent)
                    Button {
                        showOffer = true
                    } label: {
                        Label("Принять оферту", systemImage: "checkmark.seal")
                    }
                    .buttonStyle(.smena(.pink, compact: true))
                    .accessibilityIdentifier("profile.acceptOffer")
                } else if offer.accepted {
                    LeaderRow(label: "Оферта", systemImage: "checkmark.seal") {
                        Text(offer.acceptedAt.map { "Принята \(Format.dayMonth($0))" } ?? "Принята").marked()
                    }
                }
            }
            if let awaiting = app.me?.documentsAwaiting, awaiting > 0 {
                LeaderRow("Ждут подписи", value: Format.count(awaiting, "акт", "акта", "актов"), systemImage: "hourglass")
                    .accessibilityIdentifier("profile.documentsAwaiting")
            }
            Text("Договоры и акты по сменам\(profile.isEmployer ? ", счета на пополнение" : "") — в PDF.")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showDocuments = true
            } label: {
                Label("Все документы", systemImage: "folder")
            }
            .buttonStyle(.smena(.outline, compact: true))
            .accessibilityIdentifier("profile.documents")
        }
    }

    /// Поддержка: обращения и ответы (ответ приходит пушем и в Telegram).
    private var supportCard: some View {
        PaperCard {
            sectionTitle("Поддержка")
            if let unread = app.me?.supportUnread, unread > 0 {
                LeaderRow(label: "Новые ответы", systemImage: "bubble.left.fill") {
                    Text(Format.count(unread, "ответ", "ответа", "ответов")).marked()
                }
                .accessibilityIdentifier("profile.supportUnread")
            }
            Text("Вопрос по оплате, смене или документам — напишите, ответ придёт уведомлением.")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showSupport = true
            } label: {
                Label("Написать в поддержку", systemImage: "bubble.left.and.bubble.right")
            }
            .buttonStyle(.smena(.outline, compact: true))
            .accessibilityIdentifier("profile.support")
        }
    }

    /// Нет Telegram — бот не сможет присылать уведомления (только у нового сервера с несколькими способами входа).
    private var lacksTelegram: Bool {
        guard let me = app.me, me.userId != nil else { return false }
        return me.telegramId == nil
    }

    /// Способы, которые можно добавить: включены на сервере и ещё не привязаны.
    private var addableMethods: [AuthMethod] {
        guard let me = app.me else { return [] }
        return app.authMethods.filter { !me.hasIdentity($0) }
    }

    @ViewBuilder
    private var loginMethods: some View {
        let identities = app.me?.loginMethods ?? []
        if !identities.isEmpty || !addableMethods.isEmpty {
            PaperCard {
                sectionTitle("Способы входа")
                ForEach(identities) { identity in
                    HStack(spacing: 12) {
                        Image(systemName: identity.method?.systemImage ?? "key.fill")
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(identity.displayTitle)
                                .font(.smena(.callout))
                            if !identity.display.isEmpty {
                                Text(identity.display)
                                    .font(.smena(.caption))
                                    .foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 8)
                        if identity.removable && identities.count > 1 {
                            Button {
                                unlinkTarget = identity
                                showUnlink = true
                            } label: {
                                Image(systemName: "xmark.circle")
                                    .font(.system(size: 20, weight: .semibold))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .foregroundStyle(Theme.inkSoft)
                            .accessibilityLabel("Отвязать \(identity.displayTitle)")
                            .accessibilityIdentifier("profile.unlink.\(identity.provider)")
                        }
                    }
                    .frame(minHeight: 44)
                }
                if !addableMethods.isEmpty {
                    Text("Добавьте запасной способ — войдёте, даже если потеряете доступ к одному из них.")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    AuthMethodsPanel(methods: addableMethods, linking: true, primary: .outline, secondary: .outline) {
                        showTelegramLink = true
                    }
                }
            }
        }
    }

    private func syncFromProfile() {
        guard let profile = app.profile else { return }
        city = profile.city
        notifyNew = profile.notifyNew
        instantPayouts = profile.instantPayouts ?? false
    }

    private func settings(_ profile: Profile) -> some View {
        PaperCard {
            sectionTitle("Настройки")
            if let meta = app.meta {
                FormField(label: profile.isWorker ? "Город для смен" : "Город компании") {
                    CityPicker(meta: meta, selection: $city)
                }
                .onChange(of: city) {
                    guard city != profile.city, !city.isEmpty else { return }
                    Task {
                        if !(await app.updateProfile(ProfileUpdate(city: city))) { syncFromProfile() }
                    }
                }
            }
            if profile.isWorker {
                Toggle(isOn: $notifyNew) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Новые смены в моём городе")
                            .font(.smena(.callout))
                        Text(lacksTelegram ? "Привяжите Telegram ниже — сообщения присылает бот"
                                           : "Бот пришлёт сообщение в Telegram")
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                .tint(Theme.pink)
                .frame(minHeight: 44)
                .onChange(of: notifyNew) {
                    guard notifyNew != profile.notifyNew else { return }
                    Task {
                        if !(await app.updateProfile(ProfileUpdate(notifyNew: notifyNew))) { syncFromProfile() }
                    }
                }
                if let pricing = app.meta?.pricingInfo, pricing.enabled, pricing.payoutDelayH > 0 {
                    Toggle(isOn: $instantPayouts) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Мгновенные выплаты")
                                .font(.smena(.callout))
                            Text(profile.level?.instantFree == true
                                 ? "Деньги сразу после подтверждения смены — для «Надёжных» бесплатно"
                                 : "Деньги сразу после подтверждения смены за \(BusinessText.percent(pricing.extras.instantPayoutPct)); "
                                    + "без этого — через \(pricing.payoutDelayH)\(Format.nbsp)ч")
                                .font(.smena(.caption))
                                .foregroundStyle(Theme.inkSoft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(Theme.pink)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("profile.instantPayouts")
                    .onChange(of: instantPayouts) {
                        guard instantPayouts != (profile.instantPayouts ?? false) else { return }
                        Task {
                            if !(await app.updateProfile(ProfileUpdate(instantPayouts: instantPayouts))) { syncFromProfile() }
                        }
                    }
                }
            }
        }
    }

    private var account: some View {
        PaperCard {
            sectionTitle("Аккаунт")
            AsyncButton {
                await app.signOut()
            } label: {
                Label(app.isDemo ? "Выйти из демо" : "Выйти", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .buttonStyle(.smena(.outline))
            .accessibilityIdentifier("profile.signOut")
            if !app.isDemo {
                Button {
                    showServer = true
                } label: {
                    Label("Сервер: \(AppEnvironment.serverURL.host ?? "—")", systemImage: "server.rack")
                }
                .buttonStyle(.smena(.outline, compact: true))
            }
            Button(role: .destructive) {
                showDelete = true
            } label: {
                Label("Удалить аккаунт", systemImage: "trash")
            }
            .buttonStyle(.smena(.danger, compact: true))
            .accessibilityIdentifier("profile.delete")
        }
    }

    /// Документы на сайте сервера: те же ссылки указаны в карточке App Store.
    private var legal: some View {
        PaperCard {
            sectionTitle("Правовая информация")
            Link(destination: AppEnvironment.serverURL.appending(path: "legal/privacy")) {
                Label("Политика конфиденциальности", systemImage: "doc.text")
            }
            .buttonStyle(.smena(.outline, compact: true))
            .accessibilityIdentifier("profile.privacy")
            Link(destination: AppEnvironment.serverURL.appending(path: "legal/terms")) {
                Label("Пользовательское соглашение", systemImage: "doc.text")
            }
            .buttonStyle(.smena(.outline, compact: true))
            .accessibilityIdentifier("profile.terms")
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("НаСмену \(AppEnvironment.appVersion)")
            Text("Шрифт Martian Mono — SIL Open Font License 1.1")
        }
        .font(.smena(.caption))
        .foregroundStyle(Theme.onGroundDim)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.smena(.section))
            .textCase(.uppercase)
            .tracking(1)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Анкета чеком: имя, телефон, город, ИНН, рейтинг, штрафы или статус проверки.
private struct ProfileReceipt: View {
    let profile: Profile
    let telegramId: Int64?

    var body: some View {
        ReceiptCard {
            ReceiptTitle(text: profile.isWorker ? "Исполнитель" : "Компания")
            VStack(alignment: .leading, spacing: 3) {
                Text(profile.displayName)
                    .font(.smena(.title))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if profile.isEmployer {
                    Text("Контакт: \(profile.fullName)")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            DashedDivider()
            LeaderRow("Телефон", value: Format.phone(profile.phone), systemImage: "phone")
            LeaderRow("Город", value: profile.city, systemImage: "mappin.and.ellipse")
            LeaderRow("ИНН", value: profile.innMasked, systemImage: "doc.text")
            LeaderRow("Рейтинг", value: Format.rating(profile.rating, count: profile.ratingCount), systemImage: "star")
            if let telegramId {
                LeaderRow("Telegram ID", value: String(telegramId), systemImage: "paperplane")
            }
            DoubleRule()
            if profile.isWorker {
                LeaderRow(label: "Штрафы", systemImage: "exclamationmark.triangle") {
                    Text("\(profile.strikes) из \(profile.maxStrikes)")
                        .foregroundStyle(profile.strikes > 0 ? Theme.negative : Theme.ink)
                }
            } else {
                LeaderRow(label: "Проверка компании", systemImage: "checkmark.seal") {
                    if profile.verified {
                        Text("Пройдена").marked()
                    } else {
                        Text("На проверке")
                    }
                }
            }
            if profile.blocked {
                InfoNote(text: "Аккаунт заблокирован. Напишите в поддержку бота, чтобы разобраться.",
                         systemImage: "lock.fill", tone: .negative)
            }
        }
    }
}
