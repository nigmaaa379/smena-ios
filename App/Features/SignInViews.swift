import AuthenticationServices
import CryptoKit
import Security
import SmenaKit
import SwiftUI

extension AuthMethod {
    var systemImage: String {
        switch self {
        case .telegram: "paperplane.fill"
        case .email: "envelope.fill"
        case .phone: "phone.fill"
        case .yandex, .vk: "key.fill"
        case .apple: "apple.logo"
        }
    }

    var signInLabel: String {
        switch self {
        case .telegram: "Войти через Telegram"
        case .email: "Войти по почте"
        case .phone: "Войти по номеру телефона"
        case .yandex: "Войти через Яндекс ID"
        case .vk: "Войти через VK ID"
        case .apple: "Войти через Apple"
        }
    }

    /// «Войти через …»: почту, телефон, Яндекс ID.
    var accusativeTitle: String {
        switch self {
        case .email: "почту"
        case .phone: "телефон"
        default: title
        }
    }

    var linkLabel: String {
        switch self {
        case .email: "Добавить почту"
        case .phone: "Добавить телефон"
        default: "Привязать \(title)"
        }
    }
}

/// Кнопки способов входа (или привязки к текущему аккаунту): код по почте и SMS — в листе,
/// Яндекс ID и VK ID — в системном окне браузера, Apple — системной кнопкой.
struct AuthMethodsPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    let methods: [AuthMethod]
    let linking: Bool
    let primary: SmenaButtonStyle.Kind
    let secondary: SmenaButtonStyle.Kind
    /// Telegram: вход или привязка через бота — у экрана своя логика.
    let telegram: @MainActor () async -> Void
    @State private var otpChannel: OtpChannel?

    init(methods: [AuthMethod], linking: Bool = false, primary: SmenaButtonStyle.Kind = .paper,
         secondary: SmenaButtonStyle.Kind = .ghost, telegram: @escaping @MainActor () async -> Void) {
        self.methods = methods
        self.linking = linking
        self.primary = primary
        self.secondary = secondary
        self.telegram = telegram
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(buttonMethods.enumerated()), id: \.element) { index, method in
                AsyncButton {
                    await run(method)
                } label: {
                    Label(linking ? method.linkLabel : method.signInLabel, systemImage: method.systemImage)
                }
                .buttonStyle(.smena(index == 0 ? primary : secondary))
                .accessibilityIdentifier("\(linking ? "link" : "login").\(method.rawValue)")
            }
            if methods.contains(.apple) {
                AppleSignInButton(linking: linking, onGround: primary == .paper)
            }
        }
        .sheet(item: $otpChannel) { channel in
            OtpSheet(api: app.api, channel: channel, linking: linking)
        }
    }

    private var buttonMethods: [AuthMethod] { methods.filter { $0 != .apple } }

    private func run(_ method: AuthMethod) async {
        if method == .telegram {
            await telegram()
        } else if let channel = method.otpChannel {
            otpChannel = channel
        } else if method.isOAuth {
            await runOAuth(method)
        }
    }

    /// Страница провайдера в системном окне: возврат `nasmenu://auth?…` приходит сюда же.
    /// Окно без общих cookie Safari — чужая сессия Яндекса или VK не подставится незаметно.
    private func runOAuth(_ method: AuthMethod) async {
        guard let start = await app.beginOAuth(method, linking: linking) else { return }
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: start.authorizeUrl, callbackURLScheme: AuthRedirect.scheme, preferredBrowserSession: .ephemeral)
            await app.handleAuthRedirect(callback)
        } catch {
            app.cancelOAuth()
            if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                app.notice = Notice("Не удалось открыть страницу входа \(method.title). Попробуйте ещё раз.", style: .error)
            }
        }
    }
}

/// Sign in with Apple: в запрос уходит SHA-256 от случайного nonce, на сервер — сам nonce.
struct AppleSignInButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    let linking: Bool
    let onGround: Bool
    @State private var nonce = ""

    init(linking: Bool, onGround: Bool = true) {
        self.linking = linking
        self.onGround = onGround
    }

    var body: some View {
        SignInWithAppleButton(linking ? .continue : .signIn) { request in
            let raw = AppleNonce.make()
            nonce = raw
            request.requestedScopes = linking ? [] : [.fullName, .email]
            request.nonce = AppleNonce.sha256(raw)
        } onCompletion: { result in
            handle(result)
        }
        .signInWithAppleButtonStyle(onGround || colorScheme == .dark ? .white : .black)
        .frame(height: 54)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .accessibilityIdentifier(linking ? "link.apple" : "login.apple")
    }

    private func handle(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            let raw = nonce
            nonce = ""
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken, let token = String(data: data, encoding: .utf8), !raw.isEmpty else {
                app.notice = Notice("Apple не вернул данные для входа. Попробуйте ещё раз.", style: .error)
                return
            }
            let name = credential.fullName.flatMap(Self.fullName)
            let linking = self.linking
            Task { await app.completeAppleSignIn(identityToken: token, nonce: raw, fullName: name, linking: linking) }
        case .failure(let error):
            nonce = ""
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            app.notice = Notice("Не удалось войти через Apple. Попробуйте ещё раз.", style: .error)
        }
    }

    /// «Фамилия Имя Отчество» — как в анкете. Apple отдаёт имя только при первом входе.
    static func fullName(_ parts: PersonNameComponents) -> String? {
        let value = [parts.familyName, parts.givenName, parts.middleName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return value.isEmpty ? nil : String(value.prefix(100))
    }
}

enum AppleNonce {
    /// Случайная строка base64url из 32 байт.
    static func make() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return UUID().uuidString + UUID().uuidString
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// SHA-256 в нижнем шестнадцатеричном виде — так сервер сверяет nonce в токене Apple.
    static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Вход или привязка по коду: адрес → код из письма или SMS.
struct OtpSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: OtpModel
    @FocusState private var focus: Field?

    private enum Field: Hashable { case destination, code }

    init(api: any SmenaAPI, channel: OtpChannel, linking: Bool) {
        _model = State(initialValue: OtpModel(api: api, channel: channel, linking: linking))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let challenge = model.challenge {
                        codeStep(challenge)
                    } else {
                        destinationStep
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Готово") { focus = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { focus = .destination }
    }

    private var title: String {
        switch (model.linking, model.isPhone) {
        case (false, false): "Вход по почте"
        case (false, true): "Вход по телефону"
        case (true, false): "Новая почта"
        case (true, true): "Новый телефон"
        }
    }

    @ViewBuilder
    private var destinationStep: some View {
        @Bindable var model = model
        FormField(label: model.isPhone ? "Номер телефона" : "Почта",
                  hint: model.isPhone ? "Пришлём SMS с кодом" : "Пришлём письмо с кодом",
                  error: model.error) {
            TextField(model.isPhone ? "+7 978 123-45-67" : "name@yandex.ru", text: $model.destination)
                .keyboardType(model.isPhone ? UIKeyboardType.phonePad : UIKeyboardType.emailAddress)
                .textContentType(model.isPhone ? UITextContentType.telephoneNumber : UITextContentType.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .focused($focus, equals: .destination)
                .onSubmit { Task { await send() } }
                .accessibilityIdentifier("otp.destination")
        }
        .onChange(of: model.destination) { model.clearError() }
        AsyncButton("Получить код") { await send() }
            .buttonStyle(.smena(.ink))
            .accessibilityIdentifier("otp.send")
        if !model.linking {
            Text("Если аккаунта ещё нет, он появится после входа — останется заполнить анкету.")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func codeStep(_ challenge: OtpChallenge) -> some View {
        @Bindable var model = model
        Text(model.isPhone ? "Код отправлен в SMS на \(challenge.maskedDestination)"
                           : "Код отправлен на \(challenge.maskedDestination)")
            .font(.smena(.body))
            .fixedSize(horizontal: false, vertical: true)
        FormField(label: "Код", hint: "\(model.codeLength) цифр", error: model.error) {
            TextField(String(repeating: "•", count: model.codeLength), text: $model.code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .font(.smena(.title))
                .focused($focus, equals: .code)
                .accessibilityIdentifier("otp.code")
        }
        .onChange(of: model.code) {
            model.updateCode(model.code)
            if model.code.count == model.codeLength { Task { await verify() } }
        }
        AsyncButton("Подтвердить") { await verify() }
            .buttonStyle(.smena(.ink))
            .accessibilityIdentifier("otp.verify")
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let wait = model.secondsUntilResend(at: context.date)
            AsyncButton(wait > 0 ? "Отправить снова через \(wait) с" : "Отправить код снова") {
                if await model.resend() { focus = .code }
            }
            .buttonStyle(.smena(.outline, compact: true))
            .disabled(wait > 0)
        }
        Button(model.isPhone ? "Изменить номер" : "Изменить адрес") {
            model.editDestination()
            focus = .destination
        }
        .buttonStyle(.smena(.outline, compact: true))
    }

    private func send() async {
        if await model.send() { focus = .code }
    }

    private func verify() async {
        guard let outcome = await model.verify() else { return }
        focus = nil
        dismiss()
        switch outcome {
        case .signedIn: await app.didSignIn()
        case .linked(let identity): await app.didLink(identity)
        }
    }
}

/// Открыть бота в приложении Telegram, а если его нет — в браузере. Открываются только ссылки Telegram.
@MainActor
enum TelegramOpener {
    static func open(_ start: LoginStart) {
        let links: [URL] = [start.appLink, start.deepLink].filter { SafeLinks.isTelegramLink($0) }
        Task {
            for link in links {
                if await UIApplication.shared.open(link) { return }
            }
        }
    }
}

/// Ожидание подтверждения в боте — чек с обратным отсчётом.
struct WaitingTicket: View {
    let start: LoginStart
    let botUsername: String?
    var title = "Вход через Telegram"
    var action = "Подтвердить вход"
    let open: () -> Void
    let cancel: () -> Void

    var body: some View {
        ReceiptCard {
            ReceiptTitle(text: title)
            Text("Откройте бота\(botName) и нажмите «\(action)». Приложение продолжит само.")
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

    private var botName: String {
        guard let botUsername, !botUsername.isEmpty else { return "" }
        return " @\(botUsername)"
    }
}

/// Обмен кода после браузера или Apple — короткое ожидание.
struct FinishingTicket: View {
    var body: some View {
        ReceiptCard {
            ReceiptTitle(text: "Вход")
            HStack(spacing: 10) {
                ProgressView()
                    .tint(Theme.ink)
                Text("Завершаем вход…")
                    .font(.smena(.callout))
                    .foregroundStyle(Theme.inkSoft)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Привязка Telegram к открытому аккаунту: тот же бот, кнопка «Подтвердить».
struct TelegramLinkSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: LoginModel

    init(api: any SmenaAPI) {
        _model = State(initialValue: LoginModel(api: api, purpose: .link) {})
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch model.state {
                    case .waiting(let start):
                        WaitingTicket(start: start, botUsername: app.meta?.botUsername, title: "Привязка Telegram",
                                      action: "Подтвердить", open: { TelegramOpener.open(start) },
                                      cancel: { model.cancel(); dismiss() })
                    case .idle, .starting:
                        ProgressView()
                            .tint(Theme.onGround)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    case .denied, .expired, .failed:
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.smena(.callout))
                            .foregroundStyle(Theme.onGround)
                            .fixedSize(horizontal: false, vertical: true)
                        AsyncButton("Попробовать ещё раз") { await start() }
                            .buttonStyle(.smena(.paper))
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Telegram")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .task {
            model.onLinked = { identity in
                dismiss()
                await app.didLink(identity)
            }
            await start()
        }
        .onDisappear { model.cancel() }
    }

    private var problem: String {
        switch model.state {
        case .denied: "Привязка отклонена в боте."
        case .expired: "Время на подтверждение вышло."
        case .failed(let message): message
        default: ""
        }
    }

    private func start() async {
        if let start = await model.start() { TelegramOpener.open(start) }
    }
}
