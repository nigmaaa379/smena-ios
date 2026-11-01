import Foundation
import Observation

/// Заработок исполнителя и банк для выплат по СБП.
@Observable @MainActor
public final class EarningsModel {
    public private(set) var earnings: Earnings?
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public var bankDraft = ""
    public private(set) var bankIssue: String?
    public private(set) var isSavingBank = false
    public var notice: Notice?

    private let api: any SmenaAPI
    private let onProfileChange: @MainActor (Me) -> Void

    public init(api: any SmenaAPI, onProfileChange: @escaping @MainActor (Me) -> Void = { _ in }) {
        self.api = api
        self.onProfileChange = onProfileChange
    }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        if let loaded = await attempt({ try await api.earnings() }, onError: { errorMessage = $0.userMessage }) {
            earnings = loaded
            if bankDraft.isEmpty { bankDraft = loaded.payoutBank ?? "" }
        }
    }

    /// Сохраняет название банка. Пустая строка — убрать банк.
    @discardableResult
    public func saveBank() async -> Bool {
        bankIssue = nil
        let trimmed = bankDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        var value = ""
        if !trimmed.isEmpty {
            switch Validation.bankName(trimmed) {
            case .success(let clean): value = clean
            case .failure(let issue):
                bankIssue = issue.message
                return false
            }
        }
        isSavingBank = true
        defer { isSavingBank = false }
        guard let me = await attempt({ try await api.updateProfile(ProfileUpdate(payoutBank: value)) }, onError: { error in
            bankIssue = (error as? APIError)?.fieldErrors["payout_bank"] ?? error.userMessage
        }) else { return false }
        onProfileChange(me)
        bankDraft = me.profile?.payoutBank ?? ""
        earnings?.payoutBank = me.profile?.payoutBank
        // Задержанные выплаты по оплаченным сменам уходят, как только указан банк.
        if !value.isEmpty, earnings?.recent.contains(where: { $0.error != nil }) == true,
           let fresh = await attempt({ try await api.earnings() }, onError: { _ in }) {
            earnings = fresh
        }
        notice = Notice(value.isEmpty ? "Банк для выплат удалён." : "Банк для выплат сохранён.")
        return true
    }
}
