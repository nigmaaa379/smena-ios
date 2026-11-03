import Foundation
import Observation

/// Кошелёк: у исполнителя — выплаты и способы выплат (СБП, карта), у компании — баланс, карты для оплаты смен
/// и пополнение по счёту. Страницы ввода карты экран открывает в браузере (`externalURL`).
@Observable @MainActor
public final class WalletModel {
    public static let firstPage = 20
    public static let page = 50

    public private(set) var wallet: Wallet?
    /// История: первая страница из `GET /wallet`, дальше — по кнопке «Показать ещё».
    public private(set) var transactions: [WalletTransaction] = []
    public private(set) var hasMore = false
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public var notice: Notice?
    /// Способ, над которым идёт действие (сделать основным, удалить).
    public private(set) var busyMethodId: Int?
    /// Страница ввода или подтверждения карты — экран открывает её и сбрасывает.
    public var externalURL: URL?
    /// Ждём, пока карту подтвердят в браузере: после возврата в приложение обновляем кошелёк.
    public private(set) var awaitingCard = false

    // Форма СБП
    public private(set) var banks: [String] = []
    public var sbp = SbpDraft()
    public private(set) var sbpIssues: [String: String] = [:]

    // Пополнение по счёту
    public var topupText = ""
    public private(set) var topupIssue: String?
    /// Открытый счёт с реквизитами (после выставления или по нажатию в списке).
    public var openedTopup: Topup?

    /// Исполнитель: выплаты, которые можно забрать сразу («Получить сейчас»), не дожидаясь обычного срока.
    public private(set) var instantPayouts: [Payout] = []
    /// Выплата, которую забирают сейчас.
    public private(set) var takingId: Int?

    private let api: any SmenaAPI
    private let apiBase: URL
    private let debugLinks: Bool

    /// - Parameters:
    ///   - apiBase: адрес API — страница ввода карты для выплат должна быть на нём.
    ///   - debugLinks: отладочная сборка: тестовый платёжный провайдер и сервер в локальной сети.
    public init(api: any SmenaAPI, apiBase: URL, debugLinks: Bool = SafeLinks.allowsTestPaymentHosts) {
        self.api = api
        self.apiBase = apiBase
        self.debugLinks = debugLinks
    }

    public var hasPendingMethods: Bool { wallet?.methods.contains { $0.status == .pending } ?? false }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        guard let loaded = await attempt({ try await api.wallet() }, onError: { errorMessage = $0.userMessage }) else { return }
        apply(loaded)
        if loaded.isWorker { await loadInstant() }
    }

    /// Выплаты для «Получить сейчас»; старый сервер их не помечает — список останется пустым.
    private func loadInstant() async {
        guard let earnings = await attempt({ try await api.earnings() }, onError: { _ in }) else { return }
        instantPayouts = earnings.recent.filter(\.isInstantAvailable)
    }

    /// «Получить сейчас»: выплата уходит сразу, удержание — 1 % (у «Надёжных» — бесплатно).
    public func takeNow(_ payout: Payout) async {
        guard takingId == nil else { return }
        takingId = payout.id
        defer { takingId = nil }
        let id = payout.id
        guard let result = await attempt({ try await api.instantPayout(id: id) }, onError: { notice = .error($0) }) else { return }
        if result.status == .paid {
            let fee = result.instantFee ?? 0
            notice = Notice("Выплата отправлена: \(Format.money(result.netAmount))"
                + (fee > 0 ? " (удержано \(Format.money(fee)))." : "."))
        } else if let error = result.error, !error.isEmpty {
            notice = Notice(error, style: .error)
        } else {
            notice = Notice("Выплата уйдёт в ближайшие минуты.", style: .info)
        }
        await load()
    }

    private func apply(_ loaded: Wallet) {
        wallet = loaded
        transactions = loaded.transactions
        // Сервер отдаёт до 20 последних операций; полная история — постранично.
        hasMore = loaded.transactions.count >= Self.firstPage
        if let opened = openedTopup { openedTopup = loaded.topups.first { $0.id == opened.id } ?? opened }
    }

    public func loadMore() async {
        guard hasMore else { return }
        let offset = transactions.count
        guard let page = await attempt({ try await api.walletTransactions(offset: offset, limit: Self.page) },
                                       onError: { notice = .error($0) }) else { return }
        let known = Set(transactions.map(\.id))
        transactions += page.items.filter { !known.contains($0.id) }
        hasMore = page.hasMore
    }

    /// После возврата из браузера: карта подтверждена — обновить список.
    public func onResume() async {
        guard awaitingCard || hasPendingMethods else { return }
        awaitingCard = false
        await load()
    }

    // MARK: Исполнитель: способы выплат

    public func prepareSbp() async {
        sbpIssues = [:]
        guard banks.isEmpty else { return }
        if let loaded = await attempt({ try await api.sbpBanks() }, onError: { notice = .error($0) }) { banks = loaded }
    }

    /// Добавить номер для СБП. `true` — добавлен (лист можно закрыть).
    @discardableResult
    public func addSbp() async -> Bool {
        let issues = sbp.issues()
        sbpIssues = issues
        guard issues.isEmpty, let phone = sbp.normalizedPhone else { return false }
        let bank = sbp.bank
        guard let method = await attempt({ try await api.addSbpPayout(phone: phone, bank: bank) }, onError: { error in
            let fields = (error as? APIError)?.fieldErrors ?? [:]
            if fields.isEmpty {
                notice = .error(error)
            } else {
                sbpIssues = Dictionary(fields.map { (key, value) in (key.split(separator: ".").last.map(String.init) ?? key, value) },
                                       uniquingKeysWith: { first, _ in first })
            }
        }) else { return false }
        sbp = SbpDraft()
        notice = Notice("Добавлено: \(method.title). Выплаты придут по СБП на этот номер.")
        await load()
        return true
    }

    /// Карта для выплат: страница с виджетом платёжного партнёра на сервере API.
    public func addPayoutCard() async {
        guard let link = await attempt({ try await api.startPayoutCard() }, onError: { notice = .error($0) }) else { return }
        guard let raw = link.url else {
            notice = Notice("Карта сохранена: \(link.method.title).")
            await load()
            return
        }
        let url = URL(string: raw)
        guard let url, SafeLinks.isCardFormURL(url, apiBase: apiBase, allowHTTP: debugLinks) else {
            notice = Notice("Сервер вернул некорректную ссылку на страницу карты. Обратитесь в поддержку.", style: .error)
            return
        }
        awaitingCard = true
        externalURL = url
    }

    // MARK: Компания: карты и пополнение

    /// Привязать карту для оплаты смен: подтверждение на странице платёжного партнёра.
    public func addPaymentCard() async {
        guard let method = await attempt({ try await api.startCardBinding() }, onError: { notice = .error($0) }) else { return }
        if !openConfirmation(method) {
            notice = Notice("Карта сохранена: \(method.title).")
            await load()
        }
    }

    /// Продолжить подтверждение карты, если пользователь закрыл страницу.
    public func continueConfirmation(_ method: PaymentMethod) {
        if !openConfirmation(method) {
            notice = Notice("Ссылка на подтверждение устарела — удалите карту и добавьте снова.", style: .info)
        }
    }

    /// `false` — подтверждать нечего (карта уже активна или ссылки нет).
    private func openConfirmation(_ method: PaymentMethod) -> Bool {
        guard method.status == .pending, let raw = method.confirmationUrl else { return false }
        let url = URL(string: raw)
        guard SafeLinks.isPaymentURL(url, allowAnyHTTPSHost: debugLinks) else {
            notice = Notice("Сервер вернул некорректную ссылку на подтверждение карты. Обратитесь в поддержку.", style: .error)
            return true
        }
        awaitingCard = true
        externalURL = url
        return true
    }

    /// Выставить счёт на пополнение. `true` — счёт создан и открыт.
    @discardableResult
    public func createTopup() async -> Bool {
        let min = wallet?.topupMin ?? 1000
        let amount = WalletText.parseAmount(topupText)
        topupIssue = WalletText.topupIssue(amount, min: min)
        guard topupIssue == nil, let amount else { return false }
        guard let topup = await attempt({ try await api.createTopup(amount: amount) }, onError: { error in
            if let first = (error as? APIError)?.fieldErrors.values.first { topupIssue = first } else { notice = .error(error) }
        }) else { return false }
        topupText = ""
        openedTopup = topup
        await load()
        return true
    }

    /// Счёт в PDF: ссылка с сервера открывается в браузере.
    public func openInvoicePDF(_ topup: Topup) async {
        guard let id = topup.documentId else { return }
        guard let link = await attempt({ try await api.documentLink(id: id) }, onError: { notice = .error($0) }) else { return }
        guard let url = SafeLinks.documentURL(link.url, apiBase: apiBase, allowHTTP: debugLinks) else {
            notice = Notice("Сервер вернул некорректную ссылку на счёт. Обратитесь в поддержку.", style: .error)
            return
        }
        externalURL = url
    }

    public func cancelTopup(_ topup: Topup) async {
        guard topup.status == .awaiting else { return }
        guard let cancelled = await attempt({ try await api.cancelTopup(id: topup.id) }, onError: { notice = .error($0) }) else { return }
        openedTopup = nil
        notice = Notice("Счёт \(cancelled.number) отменён.", style: .info)
        await load()
    }

    // MARK: Общие действия со способами

    public func makeDefault(_ method: PaymentMethod) async {
        guard !method.isDefault, busyMethodId == nil else { return }
        busyMethodId = method.id
        defer { busyMethodId = nil }
        guard await attempt({ try await api.setDefaultMethod(id: method.id) }, onError: { notice = .error($0) }) != nil else { return }
        notice = Notice("Основной способ: \(method.title).")
        await load()
    }

    public func remove(_ method: PaymentMethod) async {
        guard busyMethodId == nil else { return }
        busyMethodId = method.id
        defer { busyMethodId = nil }
        guard await attempt({ try await api.removeMethod(id: method.id) }, onError: { notice = .error($0) }) != nil else { return }
        notice = Notice("Удалено: \(method.title).", style: .info)
        await load()
    }
}
