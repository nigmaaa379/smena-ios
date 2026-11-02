import SmenaKit
import SwiftUI

@main
struct SmenaApp: App {
    @State private var app: AppModel

    init() {
        Theme.configureAppearance()
        _app = State(initialValue: AppEnvironment.makeAppModel())
    }

    /// `-SmenaDark` — тёмная тема для скриншотов UI-тестов.
    private static var forcedColorScheme: ColorScheme? {
        ProcessInfo.processInfo.arguments.contains("-SmenaDark") ? .dark : nil
    }

    var body: some Scene {
        WindowGroup {
            RootView()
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
