import Foundation
import SmenaKit

/// Сборка зависимостей приложения: адрес сервера, хранилище токена, демо-режим для UI-тестов.
enum AppEnvironment {
    private static let serverKey = "smena.serverURL"

    /// Адрес из настроек приложения или из Info.plist (`SMENA_API_BASE_URL` в xcconfig).
    /// Сохранённое значение проверяется заново: испорченное (или с HTTP на внешний хост) игнорируется.
    static var serverURL: URL {
        if let saved = UserDefaults.standard.string(forKey: serverKey), case .success(let url) = ServerAddress.parse(saved) {
            return url
        }
        if let bundled = Bundle.main.object(forInfoDictionaryKey: "SmenaAPIBaseURL") as? String,
           case .success(let url) = ServerAddress.parse(bundled) {
            return url
        }
        return URL(string: "http://localhost:8080")!
    }

    static var hasCustomServer: Bool { UserDefaults.standard.string(forKey: serverKey) != nil }

    static func saveServer(_ url: URL?) {
        if let url {
            UserDefaults.standard.set(url.absoluteString, forKey: serverKey)
        } else {
            UserDefaults.standard.removeObject(forKey: serverKey)
        }
    }

    /// `-SmenaDemo worker|employer|new` — запуск сразу в демо-режиме (UI-тесты и скриншоты).
    static var launchDemo: (enabled: Bool, role: Role?) {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-SmenaDemo"), index + 1 < arguments.count else { return (false, nil) }
        return (true, Role(rawValue: arguments[index + 1]))
    }

    /// Sign in with Apple включён в сборке (`SMENA_APPLE_SIGN_IN = YES` в xcconfig и возможность в профиле подписи).
    static var appleSignInEnabled: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "SmenaAppleSignIn") as? String)?.uppercased() == "YES"
    }

    /// Пуш-уведомления включены в сборке (`SMENA_PUSH = YES` в xcconfig и возможность Push Notifications в подписи).
    static var pushEnabled: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "SmenaPush") as? String)?.uppercased() == "YES"
    }

    /// Отладочная сборка: тестовый сервер может сам изображать страницу Яндекс ID / VK ID.
    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-SmenaUITests") }

    /// `-SmenaOfflineLogin` — экран входа без сервера (демо-API без сессии), для скриншотов.
    static var isOfflineLogin: Bool { ProcessInfo.processInfo.arguments.contains("-SmenaOfflineLogin") }

    /// `-SmenaOfferPending` — демо, где оферта ещё не принята (лист принятия, скриншоты).
    static var isOfferPending: Bool { ProcessInfo.processInfo.arguments.contains("-SmenaOfferPending") }

    /// Сигнал «сессия истекла» от клиента API к `AppModel` (общий для всех серверов).
    @MainActor static let relay = SessionRelay()

    @MainActor
    static func makeAppModel() -> AppModel {
        let latency: Duration = isUITesting ? .zero : .milliseconds(350)
        let live: any SmenaAPI = isOfflineLogin ? DemoAPI(latency: latency) : makeClient(serverURL)
        // Сборка для App Store без Sign in with Apple — только свой вход (почта, телефон): правило App Review 4.8.
        return AppModel(api: live, relay: relay, appleSignIn: appleSignInEnabled, socialNeedsApple: !isDebugBuild,
                        allowAnyOAuthHost: isDebugBuild,
                        pushEnvironment: isDebugBuild ? .sandbox : .production, appVersion: appVersion) { role in
            DemoAPI(registeredAs: role, latency: latency, offerAccepted: !isOfferPending)
        }
    }

    /// Клиент API: токен в Keychain отдельно для каждого сервера.
    @MainActor
    static func makeClient(_ url: URL) -> SmenaClient {
        let sessionRelay = Self.relay
        return SmenaClient(baseURL: url,
                           tokens: KeychainTokenStore(service: "ru.nasmenu.app.session.\(url.host ?? "local")"),
                           onUnauthorized: { await sessionRelay.fire() })
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
