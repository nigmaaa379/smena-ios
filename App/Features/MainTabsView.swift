import SmenaKit
import SwiftUI

enum MainTab: Hashable {
    case feed, bookings, earnings, employerShifts, admin, profile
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

/// Вкладки: исполнитель — смены, мои смены, заработок; компания — свои смены; админ — панель.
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
                EarningsView(api: app.api) { app.update($0) }
                    .tabItem { Label("Заработок", systemImage: "rublesign.circle") }
                    .tag(MainTab.earnings)
            } else {
                EmployerShiftsView(api: app.api)
                    .tabItem { Label("Мои смены", systemImage: "calendar") }
                    .tag(MainTab.employerShifts)
            }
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
    }
}
