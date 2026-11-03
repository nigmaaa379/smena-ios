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
    /// Оплатить смену: на странице оплаты (`checkout`, повторный вызов возвращает ту же ссылку), сохранённой картой
    /// (`card`, нужен `methodId`) или с баланса компании (`balance`). 409 — уже оплачена или не хватает денег.
    func startFunding(shiftId: Int, source: FundingSource, methodId: Int?) async throws -> FundingState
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

    // Кошелёк
    /// Исполнитель — выплаты и способы выплат; компания — баланс, карты и счета.
    func wallet() async throws -> Wallet
    func walletTransactions(offset: Int, limit: Int) async throws -> Page<WalletTransaction>
    /// Банки — участники СБП для выплат по номеру телефона.
    func sbpBanks() async throws -> [String]
    func addSbpPayout(phone: String, bank: String) async throws -> PaymentMethod
    /// Карта для выплат: страница ввода карты на сервере API (`url`); в демо карта сохраняется сразу.
    func startPayoutCard() async throws -> CardLink
    /// Привязать карту компании: подтверждение на странице платёжного партнёра (`confirmationUrl`).
    func startCardBinding() async throws -> PaymentMethod
    func setDefaultMethod(id: Int) async throws -> PaymentMethod
    func removeMethod(id: Int) async throws
    /// Выставить счёт на пополнение баланса компании.
    func createTopup(amount: Int) async throws -> Topup
    func cancelTopup(id: Int) async throws -> Topup

    // Тарифы и своя команда (компания)
    /// Тарифы, текущая подписка и баланс, из которого она оплачивается.
    func tariffs() async throws -> TariffsState
    /// Сколько спишется с баланса при переходе на тариф (с НДС, с зачётом остатка периода).
    func previewTariff(code: String, points: Int) async throws -> TariffPreview
    /// Перейти на тариф: платный — сразу со списанием с баланса, «Старт» — со следующего периода.
    func changeTariff(code: String, points: Int) async throws -> TariffsState
    /// Автопродление с карты компании: если на балансе не хватит, тариф продлится с карты (`method_id` или основной).
    func setAutopay(enabled: Bool, methodId: Int?) async throws -> TariffsState
    /// Цена смены с опциями до публикации.
    func quoteShift(_ draft: ShiftDraft) async throws -> ShiftQuote
    func team() async throws -> Team
    /// Новый код приглашения: старый перестаёт работать.
    func regenerateTeamCode() async throws -> Team
    func removeTeamMember(workerId: Int64) async throws -> Team
    /// Предложить перейти в штат: плата списывается с баланса и вернётся при отказе.
    func offerHire(workerId: Int64, message: String) async throws -> HireOffer
    func cancelHireOffer(id: Int) async throws -> HireOffer

    // Команды и уровень (исполнитель)
    func myTeams() async throws -> [WorkerTeam]
    func joinTeam(code: String) async throws -> TeamJoin
    func leaveTeam(employerId: Int64) async throws -> [WorkerTeam]
    func hireOffers() async throws -> [HireOffer]
    func decideHireOffer(id: Int, accept: Bool) async throws -> HireOffer
    func myLevel() async throws -> WorkerLevel
    /// «Получить сейчас»: выплата уходит сразу, удержание 1 % («Надёжным» — бесплатно).
    func instantPayout(id: Int) async throws -> Payout

    // Документы
    /// Документы пользователя: `kind == nil` — все виды.
    func documents(kind: DocumentKind?, offset: Int, limit: Int) async throws -> DocumentList
    func document(id: Int) async throws -> SmenaDocument
    /// Подписать акт простой электронной подписью.
    func signDocument(id: Int) async throws -> SmenaDocument
    /// Короткоживущая ссылка на PDF для браузера.
    func documentLink(id: Int) async throws -> DocumentLink
    /// Принять оферту редакции `version` (из `me.offer`).
    func acceptOffer(version: String) async throws -> OfferAcceptance

    // Уведомления и поддержка
    /// Токен APNs этого устройства (hex): сервер шлёт на него пуши аккаунта.
    func registerDevice(token: String, environment: PushEnvironment, appVersion: String) async throws -> PushDevice
    /// Выход или отключение уведомлений: пуши аккаунта на токен больше не идут.
    func unregisterDevice(token: String) async throws
    /// Отчёт о падении или зависании (MetricKit). Принимается и без входа; с сессией — с токеном.
    func reportCrash(_ report: CrashReport) async throws -> CrashAck
    /// Обращения пользователя, новые сверху.
    func supportTickets(offset: Int, limit: Int) async throws -> SupportTickets
    /// Обращение с перепиской; открытие отмечает ответ поддержки прочитанным.
    func supportTicket(id: Int) async throws -> SupportTicket
    func createSupportTicket(topic: String, message: String, subject: String, bookingId: Int?) async throws -> SupportTicket
    /// Сообщение в обращение; закрытое обращение открывается снова.
    func replySupport(id: Int, message: String) async throws -> SupportTicket
    func closeSupportTicket(id: Int) async throws -> SupportTicket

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
    /// Счета на пополнение баланса компаний.
    func adminTopups(status: TopupStatus) async throws -> [Topup]
    /// Зачислить пополнение: деньги пришли на номинальный счёт; `bankRef` — номер платёжного поручения.
    func confirmTopup(id: Int, bankRef: String) async throws -> Topup
    /// Обращения в поддержку: `status == nil` — все.
    func adminSupport(status: SupportStatus?) async throws -> AdminSupportList
    func adminSupportTicket(id: Int) async throws -> AdminSupportTicket
    /// Ответ поддержки: придёт пользователю пушем и в Telegram.
    func adminReplySupport(id: Int, message: String) async throws -> AdminSupportTicket
    func adminCloseSupport(id: Int) async throws -> AdminSupportTicket
}

extension SmenaAPI {
    /// Оплата на странице платёжного партнёра.
    public func startFunding(shiftId: Int) async throws -> FundingState {
        try await startFunding(shiftId: shiftId, source: .checkout, methodId: nil)
    }

    public func adminTopups() async throws -> [Topup] { try await adminTopups(status: .awaiting) }

    public func supportTickets() async throws -> SupportTickets { try await supportTickets(offset: 0, limit: 50) }

    public func createSupportTicket(topic: String, message: String) async throws -> SupportTicket {
        try await createSupportTicket(topic: topic, message: message, subject: "", bookingId: nil)
    }

    /// Опрос входа через бота (без кода).
    public func pollLogin(id: String, secret: String) async throws -> LoginPoll {
        try await pollLogin(id: id, secret: secret, code: nil)
    }
}
