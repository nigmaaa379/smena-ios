import SmenaKit
import SwiftUI
import UIKit
import UserNotifications

/// Пуш-уведомления: разрешение, токен APNs → сервер, показ пуша поверх открытого приложения.
/// Владеет `AppModel`, чтобы токен из системного колбэка сразу попадал в модель.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private(set) lazy var app: AppModel = AppEnvironment.makeAppModel()
    private var requested = false

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        CrashReporter.shared.install()
        return true
    }

    /// Спросить разрешение и получить токен — после входа, один раз за запуск. Без возможности Push Notifications
    /// в подписи (`SMENA_PUSH = NO`) и в UI-тестах не спрашиваем: системный диалог там не нужен.
    func requestPushIfNeeded() async {
        guard AppEnvironment.pushEnabled, !AppEnvironment.isUITesting, !requested else { return }
        requested = true
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = PushToken.hex(deviceToken)
        Task { await app.receivedPushToken(token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Нет возможности Push в профиле подписи или симулятор без APNs — приложение работает без пушей.
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
        Task { @MainActor in await self.app.pushReceived() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        completionHandler()
        Task { @MainActor in await self.app.pushReceived() }
    }
}
