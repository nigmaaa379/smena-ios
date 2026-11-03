import SmenaKit
import SwiftUI

/// Корневой экран: запуск → вход → регистрация → вкладки.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var app = app
        content
            .noticeBanner($app.notice)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: app.phase)
            .task { await launch() }
    }

    @ViewBuilder
    private var content: some View {
        switch app.phase {
        case .launching:
            LaunchView()
        case .signedOut:
            LoginView(app: app)
        case .registration:
            if let meta = app.meta {
                RegistrationView(api: app.api, meta: meta, prefill: app.me?.prefill)
            } else {
                LaunchView()
            }
        case .ready:
            if let me = app.me, let profile = me.profile {
                MainTabsView(me: me, profile: profile)
                    .id(me.accountId)
            } else {
                LaunchView()
            }
        case .failed(let message):
            FailureView(message: message)
        }
    }

    private func launch() async {
        let demo = AppEnvironment.launchDemo
        if demo.enabled {
            await app.enterDemo(as: demo.role)
        } else {
            await app.start()
        }
    }
}

/// Заставка на время загрузки справочников и профиля.
struct LaunchView: View {
    var body: some View {
        VStack(spacing: 20) {
            Wordmark()
                .scaleEffect(1.4)
            ProgressView()
                .tint(Theme.onGround)
                .accessibilityLabel("Загрузка")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground.ignoresSafeArea())
    }
}

/// Сервер недоступен: повторить, сменить адрес или посмотреть демо.
struct FailureView: View {
    @Environment(AppModel.self) private var app
    let message: String
    @State private var showServer = false
    @State private var showDemo = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Wordmark()
                    .padding(.top, 24)
                ErrorState(message: message) { await app.retry() }
                VStack(spacing: 10) {
                    Button("Посмотреть демо") { showDemo = true }
                        .buttonStyle(.smena(.ghost))
                        .accessibilityIdentifier("failure.demo")
                    Button {
                        showServer = true
                    } label: {
                        Label("Адрес сервера", systemImage: "server.rack")
                    }
                    .buttonStyle(.smena(.ghost, compact: true))
                }
                .frame(maxWidth: 320)
                .padding(.horizontal, Theme.gutter)
            }
            .frame(maxWidth: .infinity)
        }
        .statusBarScrim()
        .background(Theme.ground.ignoresSafeArea())
        .demoRolePicker(isPresented: $showDemo)
        .sheet(isPresented: $showServer) { ServerSettingsSheet() }
    }
}

/// Выбор роли для демо-режима.
private struct DemoRolePicker: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.confirmationDialog("Демо-режим", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Как исполнитель") { Task { await app.enterDemo(as: .worker) } }
            Button("Как работодатель") { Task { await app.enterDemo(as: .employer) } }
            Button("С регистрации") { Task { await app.enterDemo(as: nil) } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Данные выдуманные и хранятся только на телефоне. Telegram и сервер не нужны.")
        }
    }
}

extension View {
    func demoRolePicker(isPresented: Binding<Bool>) -> some View {
        modifier(DemoRolePicker(isPresented: isPresented))
    }
}
