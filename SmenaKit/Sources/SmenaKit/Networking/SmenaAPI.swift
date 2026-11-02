import Foundation

public enum BookingScope: String, Sendable {
    case active
    case all
}

/// Все операции сервиса «На смену». Реализации: `SmenaClient` (HTTP) и `DemoAPI` (демо-режим, превью, тесты).
public protocol SmenaAPI: Sendable {
    // Вход
    func startLogin() async throws -> LoginStart
    /// Опрос входа: `.pending`, пока пользователь не подтвердил вход в боте.
    /// `code` — одноразовый код из возврата `nasmenu://auth` (Яндекс ID, VK ID).
    /// `.linked` — это была привязка способа к текущему аккаунту.
    func pollLogin(id: String, secret: String, code: String?) async throws -> LoginPoll
    /// Отправить код на почту или телефон.
    func startOtp(channel: OtpChannel, destination: String) async throws -> OtpChallenge
    /// Войти по коду из письма или SMS.
    func verifyOtp(id: String, code: String) async throws -> SessionToken
    /// Начать вход через Яндекс ID или VK ID: страница провайдера для браузера.
    func startOAuth(_ method: AuthMethod) async throws -> OAuthStart
    /// Sign in with Apple: токен от системы и исходный nonce (на сервере сверяется его SHA-256).
    func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws -> SessionToken
    /// Сессия есть, если access-токен действует или его можно продлить.
    func hasSession() async -> Bool
    /// Завершает сессию локально и, если получится, отзывает токен на сервере.
    func logout() async

    // Профиль
    func meta() async throws -> Meta
    func me() async throws -> Me
    func registerWorker(_ registration: WorkerRegistration) async throws -> Me
    func registerEmployer(_ registration: EmployerRegistration) async throws -> Me
    func updateProfile(_ update: ProfileUpdate) async throws -> Me
    func deleteAccount() async throws

    // Налоговый статус и реквизиты
    /// Проверить статус самозанятого снова; `inn` — исправленный ИНН, пока статус не подтверждён.
    func checkTaxStatus(inn: String?) async throws -> Me
    /// Реквизиты своей компании; 404 — ещё не заполнены.
    func company() async throws -> Company
    /// Заполнить или обновить реквизиты (ИНН после заполнения не меняется).
    func updateCompany(_ requisites: CompanyRequisites) async throws -> Me
    /// Автозаполнение по ИНН из ЕГРЮЛ/ЕГРИП; 503 `lookup_unavailable` — справочник не подключён.
    func lookupCompany(inn: String) async throws -> CompanyLookup
    func lookupBank(bik: String) async throws -> BankLookup

    // Способы входа аккаунта
    func linkTelegram() async throws -> LoginStart
    func linkOAuth(_ method: AuthMethod) async throws -> OAuthStart
    func linkOtp(channel: OtpChannel, destination: String) async throws -> OtpChallenge
    func confirmLinkOtp(id: String, code: String) async throws -> Identity
    func linkApple(identityToken: String, nonce: String, fullName: String?) async throws -> Identity
    func unlinkIdentity(id: Int64) async throws

    // Смены
    func shifts(city: String?, category: String?, limit: Int, offset: Int) async throws -> Page<Shift>
    func shift(id: Int) async throws -> ShiftDetail
    func createShift(_ draft: ShiftDraft) async throws -> Shift
    func cancelShift(id: Int) async throws -> ShiftCancellation
    func myShifts(includePast: Bool) async throws -> [Shift]
    func roster(shiftId: Int) async throws -> [RosterEntry]

    // Безопасная сделка
    /// Статус предоплаты смены (только владелец).
    func funding(shiftId: Int) async throws -> FundingState
    /// Создаёт платёж или возвращает уже созданный — с `confirmationUrl` для оплаты.
    func startFunding(shiftId: Int) async throws -> FundingState
    /// Открывает спор по записи: оплата замораживается до решения поддержки.
    func openDispute(bookingId: Int, reason: String, comment: String) async throws -> DisputeOpened

    // Записи
    func book(shiftId: Int) async throws -> Booking
    func myBookings(scope: BookingScope, limit: Int) async throws -> [Booking]
    func cancelBooking(id: Int) async throws -> BookingCancellation
    func checkIn(bookingId: Int, proof: CheckInProof) async throws -> Booking
    func checkOut(bookingId: Int) async throws -> Booking
    func confirm(bookingId: Int) async throws -> BookingRecord
    func markNoShow(bookingId: Int) async throws -> BookingRecord
    func rate(bookingId: Int, score: Int) async throws -> RatingResult
    func earnings() async throws -> Earnings

    // Администратор
    func adminStats() async throws -> AdminStats
    func pendingEmployers() async throws -> [AdminUser]
    func verifyEmployer(id: Int64) async throws -> AdminUser
    func rejectEmployer(id: Int64) async throws -> AdminUser
    func setBlocked(userId: Int64, blocked: Bool) async throws -> AdminUser
    func pendingPayouts() async throws -> PendingPayouts
    func markPayoutPaid(id: Int) async throws -> AdminPayout
    func adminDisputes(scope: DisputeScope) async throws -> AdminDisputes
    /// Решает спор: `workerAmount` уходит исполнителю, остаток возвращается работодателю.
    func resolveDispute(id: Int, workerAmount: Int, comment: String) async throws -> AdminDispute
}

extension SmenaAPI {
    /// Опрос входа через бота (без кода).
    public func pollLogin(id: String, secret: String) async throws -> LoginPoll {
        try await pollLogin(id: id, secret: secret, code: nil)
    }
}
