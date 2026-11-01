import Foundation
import Observation

/// Панель администратора: статистика, проверка компаний, выплаты, блокировки.
@Observable @MainActor
public final class AdminModel {
    public private(set) var stats: AdminStats?
    public private(set) var employers: [AdminUser] = []
    public private(set) var payouts = PendingPayouts(items: [], count: 0, total: 0)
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
            return try await (stats, employers, payouts)
        }, onError: { errorMessage = $0.userMessage })
        guard let (stats, employers, payouts) = loaded else { return }
        self.stats = stats
        self.employers = employers
        self.payouts = payouts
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
        guard let id = Int64(userIdDraft.filter(\.isNumber)), id > 0 else {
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
