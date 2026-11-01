import SmenaKit
import SwiftUI

/// Адрес своего сервера API бота (по умолчанию — из настроек сборки).
struct ServerSettingsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var address = AppEnvironment.serverURL.absoluteString
    @State private var issue: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    FormField(label: "Адрес API", hint: "Сервер бота НаСмену, например https://api.nasmenu.ru", error: issue) {
                        TextField("https://", text: $address)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($focused)
                            .onSubmit { Task { await save() } }
                            .accessibilityIdentifier("server.address")
                    }
                    .onChange(of: address) { issue = nil }
                    Text("Нужен HTTPS. HTTP разрешён только в локальной сети — для разработки, когда бот запущен на компьютере рядом.")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    AsyncButton("Подключиться") { await save() }
                        .buttonStyle(.smena(.ink))
                    if AppEnvironment.hasCustomServer {
                        AsyncButton("Вернуть адрес по умолчанию") { await reset() }
                            .buttonStyle(.smena(.outline))
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Сервер")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }

    private func save() async {
        switch ServerAddress.parse(address) {
        case .success(let url):
            AppEnvironment.saveServer(url)
            dismiss()
            await app.switchServer(to: AppEnvironment.makeClient(url))
        case .failure(let failure):
            issue = failure.message
        }
    }

    private func reset() async {
        AppEnvironment.saveServer(nil)
        dismiss()
        await app.switchServer(to: AppEnvironment.makeClient(AppEnvironment.serverURL))
    }
}
