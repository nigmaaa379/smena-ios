import Foundation
import Observation

/// Панель администратора: статистика, проверка компаний, выплаты, блокировки.
@Observable @MainActor
public final class AdminModel {
    public private(set) var stats: AdminStats?
    public private(set) var employers: [AdminUser] = []
    public private(set) var payouts = PendingPayouts(items: [], count: 0, total: 0)
    /// Открытые споры: деньги по записи заморожены до решения.
    public private(set) var disputes: [AdminDispute] = []
    /// Счета на пополнение баланса, которые ждут поступления денег.
    public private(set) var topups: [Topup] = []
    /// Сколько обращений в поддержку ждут ответа.
    public private(set) var supportOpen = 0
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public private(set) var busyIds: Set<String> = []
    public var userIdDraft = ""
    public var notice: Notice?

    private let api: any SmenaAPI

    public init(api: any SmenaAPI) {
        self.api = api
    }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let loaded = await attempt({
            async let stats = api.adminStats()
            async let employers = api.pendingEmployers()
            async let payouts = api.pendingPayouts()
            async let disputes = api.adminDisputes(scope: .open)
            return try await (stats, employers, payouts, disputes)
        }, onError: { errorMessage = $0.userMessage })
        guard let (stats, employers, payouts, disputes) = loaded else { return }
        self.stats = stats
        self.employers = employers
        self.payouts = payouts
        self.disputes = disputes.items
        // Пополнение по счёту может быть выключено на сервере — панель грузится и без него.
        topups = (try? await api.adminTopups()) ?? []
        // Старый сервер без поддержки — карточка просто покажет ноль.
        supportOpen = (try? await api.adminSupport(status: .open))?.open ?? 0
    }

    /// Зачислить пополнение: деньги по счёту пришли на номинальный счёт (сверено с выпиской).
    @discardableResult
    public func confirmTopup(_ topup: Topup, bankRef: String) async -> Bool {
        let ref = bankRef.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let paid = await perform("topup-\(topup.id)", { try await self.api.confirmTopup(id: topup.id, bankRef: ref) }) else {
            return false
        }
        topups.removeAll { $0.id == topup.id }
        notice = Notice("Счёт \(paid.number): \(Format.money(paid.amount)) зачислено на баланс компании.")
        return true
    }

    /// Решение спора: сколько из оплаты смены получает исполнитель, остальное вернётся работодателю.
    @discardableResult
    public func resolve(_ dispute: AdminDispute, workerAmount: Int, comment: String) async -> Bool {
        guard let resolved = await perform("dispute-\(dispute.id)", {
            try await self.api.resolveDispute(id: dispute.id, workerAmount: workerAmount, comment: comment)
        }) else { return false }
        disputes.removeAll { $0.id == dispute.id }
        notice = Notice(resolved.dispute.summary(pay: resolved.shift.pay) + ".")
        await refreshStats()
        if let fresh = try? await api.pendingPayouts() { payouts = fresh }
        return true
    }

    public func verify(_ user: AdminUser) async {
        guard await perform("employer-\(user.id)", { try await self.api.verifyEmployer(id: user.id) }) != nil else { return }
        employers.removeAll { $0.id == user.id }
        notice = Notice("Компания «\(user.companyName ?? user.fullName)» проверена.")
        await refreshStats()
    }

    public func reject(_ user: AdminUser) async {
        guard await perform("employer-\(user.id)", { try await self.api.rejectEmployer(id: user.id) }) != nil else { return }
        employers.removeAll { $0.id == user.id }
        notice = Notice("Заявка отклонена.", style: .info)
        await refreshStats()
    }

    public func markPaid(_ payout: AdminPayout) async {
        guard await perform("payout-\(payout.id)", { try await self.api.markPayoutPaid(id: payout.id) }) != nil else { return }
        let remaining = payouts.items.filter { $0.id != payout.id }
        payouts = PendingPayouts(items: remaining, count: remaining.count, total: remaining.reduce(0) { $0 + $1.amount })
        notice = Notice("Выплата \(Format.money(payout.amount)) отмечена.")
        await refreshStats()
    }

    /// Блокировка по Telegram ID из поля ввода.
    public func setBlocked(_ blocked: Bool) async {
        // Посторонние символы — ошибка ввода, а не повод «подчистить» ID и заблокировать не того пользователя.
        let raw = userIdDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.allSatisfy({ $0.isASCII && $0.isNumber }), let id = Int64(raw), id > 0 else {
            notice = Notice("Введите Telegram ID пользователя (только цифры).", style: .error)
            return
        }
        guard let user = await perform("user-\(id)", { try await self.api.setBlocked(userId: id, blocked: blocked) }) else {
            return
        }
        userIdDraft = ""
        notice = Notice("\(user.companyName ?? user.fullName): \(blocked ? "заблокирован" : "разблокирован").")
        await refreshStats()
    }

    public func isBusy(_ key: String) -> Bool { busyIds.contains(key) }

    private func refreshStats() async {
        if let fresh = try? await api.adminStats() { stats = fresh }
    }

    private func perform<T: Sendable>(_ key: String, _ operation: () async throws -> T) async -> T? {
        guard !busyIds.contains(key) else { return nil }
        busyIds.insert(key)
        defer { busyIds.remove(key) }
        return await attempt(operation, onError: { notice = .error($0) })
    }
}
