import SmenaKit
import SwiftUI

enum MainTab: Hashable {
    case feed, bookings, wallet, employerShifts, admin, profile
}

/// Переключение вкладок из глубины экранов (например, «Открыть мои смены» после записи).
@Observable @MainActor
final class TabRouter {
    var selection: MainTab
    /// Сигнал вкладке «Мои смены» обновиться (после записи или отмены в другой вкладке).
    var bookingsVersion = 0

    init(selection: MainTab) {
        self.selection = selection
    }
}

/// Вкладки: исполнитель — смены, мои смены; компания — свои смены; у обоих — кошелёк; админ — панель.
struct MainTabsView: View {
    @Environment(AppModel.self) private var app
    @State private var router: TabRouter
    let me: Me
    let profile: Profile

    init(me: Me, profile: Profile) {
        self.me = me
        self.profile = profile
        _router = State(initialValue: TabRouter(selection: profile.isWorker ? .feed : .employerShifts))
    }

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.selection) {
            if profile.isWorker {
                FeedView(api: app.api, city: profile.city)
                    .tabItem { Label("Смены", systemImage: "list.bullet.rectangle.portrait") }
                    .tag(MainTab.feed)
                MyShiftsView(api: app.api) { await app.refreshMe() }
                    .tabItem { Label("Мои смены", systemImage: "checklist") }
                    .tag(MainTab.bookings)
            } else {
                EmployerShiftsView(api: app.api)
                    .tabItem { Label("Мои смены", systemImage: "calendar") }
                    .tag(MainTab.employerShifts)
            }
            WalletView(api: app.api, apiBase: AppEnvironment.serverURL)
                .tabItem { Label("Кошелёк", systemImage: "wallet.pass") }
                .tag(MainTab.wallet)
            if me.isAdmin {
                AdminView(api: app.api)
                    .tabItem { Label("Админ", systemImage: "shield.lefthalf.filled") }
                    .tag(MainTab.admin)
            }
            ProfileView()
                .tabItem { Label("Профиль", systemImage: "person.crop.circle") }
                .tag(MainTab.profile)
        }
        .tint(Theme.pink)
        .environment(router)
        // Сервер требует принять оферту: лист появляется сам, «Позже» откладывает его до следующего запуска.
        .sheet(isPresented: Binding(get: { app.offerPrompt }, set: { if !$0 { app.offerPostponed = true } })) {
            if let offer = app.me?.offer { OfferSheet(offer: offer) }
        }
    }
}
