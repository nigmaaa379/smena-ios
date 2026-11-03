import SmenaKit
import SwiftUI

@main
struct SmenaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        Theme.configureAppearance()
    }

    private var app: AppModel { delegate.app }

    /// `-SmenaDark` — тёмная тема для скриншотов UI-тестов.
    private static var forcedColorScheme: ColorScheme? {
        ProcessInfo.processInfo.arguments.contains("-SmenaDark") ? .dark : nil
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(PushRegistration(delegate: delegate))
                .modifier(CrashReporting())
                .environment(app)
                .environment(\.locale, Locale(identifier: "ru_RU"))
                .preferredColorScheme(Self.forcedColorScheme)
                // Возврат из браузера после Яндекс ID или VK ID, если система открыла ссылку не в окне входа.
                .onOpenURL { url in
                    Task { await app.handleAuthRedirect(url) }
                }
        }
    }
}

/// Пуши: разрешение спрашиваем после входа, токен отправляем на сервер.
private struct PushRegistration: ViewModifier {
    let delegate: AppDelegate
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.task(id: app.phase == .ready) {
            guard app.phase == .ready else { return }
            await delegate.requestPushIfNeeded()
            await app.registerPush()
        }
    }
}

/// Отчёты о падениях из MetricKit: отправляем при запуске, после входа (с токеном) и при возвращении в приложение.
private struct CrashReporting: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.task(id: "\(scenePhase == .active)-\(app.phase == .ready)") {
            guard scenePhase == .active else { return }
            await app.sendCrashReports(CrashReporter.shared.queue)
        }
    }
}
