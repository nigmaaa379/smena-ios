import SmenaKit
import SwiftUI

/// Профиль: данные анкеты, город и уведомления, выход и удаление аккаунта.
struct ProfileView: View {
    @Environment(AppModel.self) private var app
    @State private var city = ""
    @State private var notifyNew = false
    @State private var showDelete = false
    @State private var showServer = false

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
                        settings(profile)
                        account
                        documents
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
        }
        .confirmationDialog("Удалить аккаунт?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Удалить аккаунт и данные", role: .destructive) {
                Task { _ = await app.deleteAccount() }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Анкета, телефон и ИНН будут удалены. Активные записи отменятся. Это нельзя отменить.")
        }
        .sheet(isPresented: $showServer) { ServerSettingsSheet() }
    }

    private func syncFromProfile() {
        guard let profile = app.profile else { return }
        city = profile.city
        notifyNew = profile.notifyNew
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
                        Text("Бот пришлёт сообщение в Telegram")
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
    private var documents: some View {
        PaperCard {
            sectionTitle("Документы")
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
