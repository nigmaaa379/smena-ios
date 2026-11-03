import Foundation
import Observation

/// Вход или привязка по коду из письма или SMS: адрес → код → сессия (или новый способ входа аккаунта).
/// Повторная отправка — не раньше, чем разрешил сервер.
@Observable @MainActor
public final class OtpModel {
    public enum Outcome: Equatable, Sendable {
        case signedIn
        case linked(Identity)
    }

    public var destination: String
    /// Код из письма или SMS; поле ввода пишет сюда, `updateCode` оставляет только цифры.
    public var code = ""
    public private(set) var challenge: OtpChallenge?
    public private(set) var resendAt: Date?
    public private(set) var error: String?
    public private(set) var isBusy = false

    public let channel: OtpChannel
    /// `true` — привязать адрес к текущему аккаунту, а не войти.
    public let linking: Bool
    private let api: any SmenaAPI
    private let now: @Sendable () -> Date

    public init(api: any SmenaAPI, channel: OtpChannel, linking: Bool = false, destination: String = "",
                now: @escaping @Sendable () -> Date = Date.init) {
        self.api = api
        self.channel = channel
        self.linking = linking
        self.destination = destination
        self.now = now
    }

    public var codeLength: Int { challenge?.codeLength ?? 6 }
    public var isPhone: Bool { channel == .phone }

    public func secondsUntilResend(at date: Date? = nil) -> Int {
        guard let resendAt else { return 0 }
        return max(0, Int((resendAt.timeIntervalSince(date ?? now())).rounded(.up)))
    }

    public func editDestination() {
        challenge = nil
        code = ""
        error = nil
    }

    public func updateCode(_ value: String) {
        code = String(value.filter { $0.isASCII && $0.isNumber }.prefix(codeLength))
        error = nil
    }

    public func clearError() {
        error = nil
    }

    /// Отправить код. Возвращает `true`, если код ушёл.
    @discardableResult
    public func send() async -> Bool {
        guard !isBusy else { return false }
        error = nil
        var issues: [String: String] = [:]
        let value: String?
        switch channel {
        case .phone: value = Validation.phone(destination).value(collectingInto: &issues)
        case .email: value = Validation.email(destination).value(collectingInto: &issues)
        }
        guard let value else {
            error = issues.values.first ?? "Проверьте адрес."
            return false
        }
        isBusy = true
        defer { isBusy = false }
        let api = self.api
        let channel = self.channel
        let linking = self.linking
        guard let sent = await attempt({ () async throws -> OtpChallenge in
            if linking { return try await api.linkOtp(channel: channel, destination: value) }
            return try await api.startOtp(channel: channel, destination: value)
        }, onError: { failure in
            error = (failure as? APIError)?.fieldErrors.values.first ?? failure.userMessage
        }) else { return false }
        challenge = sent
        code = ""
        resendAt = now().addingTimeInterval(TimeInterval(sent.resendAfterS))
        return true
    }

    @discardableResult
    public func resend() async -> Bool {
        guard secondsUntilResend() == 0 else { return false }
        return await send()
    }

    /// Проверить код. При успехе — итог входа или привязки, при ошибке — текст в `error`.
    public func verify() async -> Outcome? {
        guard let current = challenge, !isBusy else { return nil }
        guard code.count == current.codeLength else {
            error = "Введите код из \(current.codeLength) цифр."
            return nil
        }
        isBusy = true
        defer { isBusy = false }
        let api = self.api
        let linking = self.linking
        let code = self.code
        return await attempt({ () async throws -> Outcome in
            if linking {
                return .linked(try await api.confirmLinkOtp(id: current.id, code: code))
            }
            _ = try await api.verifyOtp(id: current.id, code: code)
            return .signedIn
        }, onError: { failure in
            error = failure.userMessage
            // Код сгорел или попытки кончились — нужен новый; разрешаем запросить сразу.
            if let code = (failure as? APIError)?.code, code == "otp_expired" || code == "not_found" {
                self.code = ""
                resendAt = nil
            }
        })
    }
}
