import SmenaKit
import SwiftUI

/// Вход через Telegram-бота: приложение получает ссылку, пользователь подтверждает вход в боте.
struct LoginView: View {
    @Environment(AppModel.self) private var app
    @State private var model: LoginModel
    @State private var showServer = false
    @State private var showDemo = false

    init(app: AppModel) {
        _model = State(initialValue: LoginModel(api: app.api) { await app.didSignIn() })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                topBar
                hero
                ExampleTicket()
                    .padding(.vertical, 6)
                loginPanel
                Text("Для исполнителей бесплатно. Нужен только Telegram.")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.onGroundDim)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 32)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .statusBarScrim()
        .background(Theme.ground.ignoresSafeArea())
        .demoRolePicker(isPresented: $showDemo)
        .sheet(isPresented: $showServer) { ServerSettingsSheet() }
        .onDisappear { model.cancel() }
    }

    private var topBar: some View {
        HStack {
            Wordmark()
            Spacer()
            Button {
                showServer = true
            } label: {
                Image(systemName: "server.rack")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.onGround)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Адрес сервера")
            .accessibilityIdentifier("login.server")
        }
        .padding(.top, 8)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            MetaLine(text: "Сменная подработка · \(citiesLine)")
            Text("Смены рядом с\(Format.nbsp)домом. Оплата по\(Format.nbsp)СБП.")
                .font(.smena(.display))
                .textCase(.uppercase)
                .tracking(-0.6)
                .foregroundStyle(Theme.onGround)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Склады, кафе, магазины, отели, стройка и сезонные работы. Записались, вышли на\(Format.nbsp)смену, получили деньги.")
                .font(.smena(.body))
                .foregroundStyle(Theme.onGroundDim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var citiesLine: String {
        guard let count = app.meta?.cities.count, count > 0 else { return "Крым, ДНР и ЛНР" }
        return Format.count(count, "город", "города", "городов") + " Крыма, ДНР и ЛНР"
    }

    @ViewBuilder
    private var loginPanel: some View {
        if case .waiting(let start) = model.state {
            WaitingTicket(start: start, botUsername: app.meta?.botUsername,
                          open: { open(start) }, cancel: { model.cancel() })
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.smena(.callout))
                        .foregroundStyle(Theme.onGround)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.onGround.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                AsyncButton {
                    if let start = await model.start() { open(start) }
                } label: {
                    Label("Войти через Telegram", systemImage: "paperplane.fill")
                }
                .buttonStyle(.smena(.paper))
                .accessibilityIdentifier("login.telegram")
                Button("Посмотреть демо") { showDemo = true }
                    .buttonStyle(.smena(.ghost))
                    .accessibilityIdentifier("login.demo")
            }
        }
    }

    private var problem: String? {
        switch model.state {
        case .denied: "Вход отклонён в боте. Если это были не вы — ничего делать не нужно."
        case .expired: "Время на подтверждение вышло. Нажмите «Войти» ещё раз."
        case .failed(let message): message
        default: nil
        }
    }

    /// Открыть бота в приложении Telegram, а если его нет — в браузере. Открываются только ссылки Telegram.
    private func open(_ start: LoginStart) {
        let links: [URL] = [start.appLink, start.deepLink].filter { SafeLinks.isTelegramLink($0) }
        Task {
            for link in links {
                if await UIApplication.shared.open(link) { return }
            }
        }
    }
}

/// Ожидание подтверждения в боте — чек с обратным отсчётом.
private struct WaitingTicket: View {
    let start: LoginStart
    let botUsername: String?
    let open: () -> Void
    let cancel: () -> Void

    var body: some View {
        ReceiptCard {
            ReceiptTitle(text: "Вход через Telegram")
            Text("Откройте бота\(botUsername.map { " @\($0)" } ?? "") и нажмите «Подтвердить вход». Приложение войдёт само.")
                .font(.smena(.body))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                ProgressView()
                    .tint(Theme.ink)
                Text("Ждём подтверждения…")
                    .font(.smena(.callout))
                    .foregroundStyle(Theme.inkSoft)
            }
            .accessibilityElement(children: .combine)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                LeaderRow("Ссылка действует", value: Format.countdown(to: start.expiresAt, now: context.date),
                          systemImage: "timer")
            }
            DoubleRule()
            Button(action: open) {
                Label("Открыть Telegram", systemImage: "paperplane.fill")
            }
            .buttonStyle(.smena(.ink))
            .accessibilityIdentifier("login.openTelegram")
            Button("Отмена", action: cancel)
                .buttonStyle(.smena(.outline))
        }
    }
}

/// Пример смены с лендинга: чек с этапами и суммой к выплате.
private struct ExampleTicket: View {
    var body: some View {
        ReceiptCard {
            ReceiptTitle(text: "Пример смены")
            VStack(alignment: .leading, spacing: 3) {
                Text("Сборщик заказов · склад")
                    .font(.smena(.headline))
                Text("Симферополь, ул.\(Format.nbsp)Киевская, 1")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
            }
            LeaderRow("Вт 02.06 · 09:00–17:00", value: "8\(Format.nbsp)ч")
            DashedDivider()
            TickRow(title: "Запись", value: "18:40", done: true)
            TickRow(title: "Я на месте · 128\(Format.nbsp)м", value: "08:52", done: true)
            TickRow(title: "Смена завершена", value: "17:04", done: true)
            TickRow(title: "Подтверждено", value: "17:10", done: true)
            DoubleRule()
            ReceiptTotal(label: "К выплате", value: Format.money(2500))
            Text("СБП · на номер из профиля, банк выбираете сами")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
        }
        .rotationEffect(.degrees(-1.2))
        .padding(.horizontal, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Пример смены")
    }
}
