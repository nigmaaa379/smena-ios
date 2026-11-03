import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// HTTP-клиент API бота (`/api/v1`). Токен хранится в `TokenStore`.
/// Истёкший access-токен продлевается refresh-токеном (одно продление на все параллельные запросы);
/// если продлить нельзя — сессия очищается и вызывается `onUnauthorized`.
public final class SmenaClient: SmenaAPI {
    private let baseURL: URL
    private let transport: HTTPTransport
    private let tokens: TokenStore
    private let onUnauthorized: @Sendable () async -> Void
    private let now: @Sendable () -> Date
    private let refreshGate = RefreshGate()

    public init(baseURL: URL, transport: HTTPTransport = URLSessionTransport(), tokens: TokenStore,
                now: @escaping @Sendable () -> Date = Date.init,
                onUnauthorized: @escaping @Sendable () async -> Void = {}) {
        self.baseURL = baseURL
        self.transport = transport
        self.tokens = tokens
        self.now = now
        self.onUnauthorized = onUnauthorized
    }

    // MARK: Вход

    public func startLogin() async throws -> LoginStart {
        try await send(.post, "/auth/logins", authorized: false)
    }

    public func pollLogin(id: String, secret: String, code: String?) async throws -> LoginPoll {
        var body = ["secret": secret]
        if let code { body["code"] = code }
        let response = try await raw(.post, "/auth/logins/\(Self.segment(id))/session", body: body, authorized: false)
        if response.status == 202 { return .pending }
        if let identity = linkedIdentity(response) { return .linked(identity) }
        let token: SessionToken = try decode(response)
        await tokens.save(token)
        return .approved(token)
    }

    public func startOtp(channel: OtpChannel, destination: String) async throws -> OtpChallenge {
        try await send(.post, "/auth/otp", body: ["channel": channel.rawValue, "destination": destination],
                       authorized: false)
    }

    public func verifyOtp(id: String, code: String) async throws -> SessionToken {
        let token: SessionToken = try await send(.post, "/auth/otp/\(Self.segment(id))/session", body: ["code": code],
                                                 authorized: false)
        await tokens.save(token)
        return token
    }

    public func startOAuth(_ method: AuthMethod) async throws -> OAuthStart {
        try await send(.post, "/auth/oauth/\(Self.segment(method.rawValue))", authorized: false)
    }

    public func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws -> SessionToken {
        let token: SessionToken = try await send(.post, "/auth/apple",
                                                 body: AppleBody(identityToken: identityToken, nonce: nonce, fullName: fullName),
                                                 authorized: false)
        await tokens.save(token)
        return token
    }

    /// Без запроса к серверу: access-токен действует или его можно продлить.
    public func hasSession() async -> Bool {
        guard let token = await tokens.load() else { return false }
        if token.isValid(at: now()) || token.canRefresh(at: now()) { return true }
        await tokens.clear()
        return false
    }

    /// Выход всегда завершается локально; отзыв токена на сервере — по возможности.
    public func logout() async {
        if await hasSession() {
            _ = try? await raw(.delete, "/auth/session", query: [], body: Optional<NoBody>.none,
                               authorized: true, reportsUnauthorized: false)
        }
        await tokens.clear()
    }

    // MARK: Способы входа

    public func linkTelegram() async throws -> LoginStart { try await send(.post, "/me/identities/telegram") }

    public func linkOAuth(_ method: AuthMethod) async throws -> OAuthStart {
        try await send(.post, "/me/identities/oauth/\(Self.segment(method.rawValue))")
    }

    public func linkOtp(channel: OtpChannel, destination: String) async throws -> OtpChallenge {
        try await send(.post, "/me/identities/otp", body: ["channel": channel.rawValue, "destination": destination])
    }

    public func confirmLinkOtp(id: String, code: String) async throws -> Identity {
        let response = try await raw(.post, "/me/identities/otp/\(Self.segment(id))", body: ["code": code])
        let linked: LinkedPayload = try decode(response)
        return linked.identity
    }

    public func linkApple(identityToken: String, nonce: String, fullName: String?) async throws -> Identity {
        let response = try await raw(.post, "/me/identities/apple",
                                     body: AppleBody(identityToken: identityToken, nonce: nonce, fullName: fullName))
        let linked: LinkedPayload = try decode(response)
        return linked.identity
    }

    public func unlinkIdentity(id: Int64) async throws {
        _ = try await raw(.delete, "/me/identities/\(id)")
    }

    private struct AppleBody: Encodable {
        let identityToken: String
        let nonce: String
        let fullName: String?
    }

    private struct LinkedPayload: Decodable {
        let status: String
        let identity: Identity
    }

    private func linkedIdentity(_ response: HTTPResponse) -> Identity? {
        guard let envelope = try? SmenaJSON.decoder().decode(DataEnvelope<LinkedPayload>.self, from: response.body),
              envelope.data.status == "linked" else { return nil }
        return envelope.data.identity
    }

    // MARK: Профиль

    public func meta() async throws -> Meta { try await send(.get, "/meta", authorized: false) }
    public func me() async throws -> Me { try await send(.get, "/me") }

    public func registerWorker(_ registration: WorkerRegistration) async throws -> Me {
        try await send(.post, "/me/registration", body: registration)
    }

    public func registerEmployer(_ registration: EmployerRegistration) async throws -> Me {
        try await send(.post, "/me/registration", body: registration)
    }

    public func updateProfile(_ update: ProfileUpdate) async throws -> Me {
        try await send(.patch, "/me", body: update)
    }

    public func checkTaxStatus(inn: String?) async throws -> Me {
        try await send(.post, "/me/tax-check", body: TaxCheckRequest(inn: inn))
    }

    public func company() async throws -> Company {
        try await send(.get, "/me/company")
    }

    public func updateCompany(_ requisites: CompanyRequisites) async throws -> Me {
        try await send(.put, "/me/company", body: requisites)
    }

    public func lookupCompany(inn: String) async throws -> CompanyLookup {
        try await send(.get, "/lookup/company", query: [URLQueryItem(name: "inn", value: inn)])
    }

    public func lookupBank(bik: String) async throws -> BankLookup {
        try await send(.get, "/lookup/bank", query: [URLQueryItem(name: "bik", value: bik)])
    }

    public func deleteAccount() async throws {
        _ = try await raw(.delete, "/me")
        await tokens.clear()
    }

    // MARK: Смены

    public func shifts(city: String?, category: String?, limit: Int, offset: Int) async throws -> Page<Shift> {
        var query = [URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "offset", value: String(offset))]
        if let city { query.append(URLQueryItem(name: "city", value: city)) }
        if let category { query.append(URLQueryItem(name: "category", value: category)) }
        let response = try await raw(.get, "/shifts", query: query)
        let envelope: ListEnvelope<Shift> = try decodeEnvelope(response)
        return Page(items: envelope.data, hasMore: envelope.meta?.hasMore ?? false, offset: envelope.meta?.offset ?? offset)
    }

    public func shift(id: Int) async throws -> ShiftDetail { try await send(.get, "/shifts/\(id)") }
    public func createShift(_ draft: ShiftDraft) async throws -> Shift { try await send(.post, "/shifts", body: draft) }
    public func cancelShift(id: Int) async throws -> ShiftCancellation { try await send(.post, "/shifts/\(id)/cancel") }

    public func myShifts(includePast: Bool) async throws -> [Shift] {
        try await send(.get, "/me/shifts", query: [URLQueryItem(name: "include_past", value: includePast ? "true" : "false")])
    }

    public func roster(shiftId: Int) async throws -> [RosterEntry] { try await send(.get, "/shifts/\(shiftId)/bookings") }

    // MARK: Безопасная сделка

    public func funding(shiftId: Int) async throws -> FundingState { try await send(.get, "/shifts/\(shiftId)/funding") }
    public func startFunding(shiftId: Int, source: FundingSource, methodId: Int?) async throws -> FundingState {
        // Без тела — как старые версии приложения: сервер понимает это как оплату на странице партнёра.
        if source == .checkout && methodId == nil { return try await send(.post, "/shifts/\(shiftId)/funding") }
        return try await send(.post, "/shifts/\(shiftId)/funding", body: FundingBody(source: source.rawValue, methodId: methodId))
    }

    private struct FundingBody: Encodable {
        let source: String
        let methodId: Int?
    }

    public func openDispute(bookingId: Int, reason: String, comment: String) async throws -> DisputeOpened {
        try await send(.post, "/bookings/\(bookingId)/dispute", body: ["reason": reason, "comment": comment])
    }

    // MARK: Записи

    public func book(shiftId: Int) async throws -> Booking { try await send(.post, "/shifts/\(shiftId)/bookings") }

    public func myBookings(scope: BookingScope, limit: Int) async throws -> [Booking] {
        try await send(.get, "/me/bookings", query: [URLQueryItem(name: "scope", value: scope.rawValue),
                                                     URLQueryItem(name: "limit", value: String(limit))])
    }

    public func cancelBooking(id: Int) async throws -> BookingCancellation {
        try await send(.post, "/bookings/\(id)/cancel")
    }

    public func checkIn(bookingId: Int, proof: CheckInProof) async throws -> Booking {
        switch proof {
        case let .location(lat, lon):
            return try await send(.post, "/bookings/\(bookingId)/check-in", body: ["lat": lat, "lon": lon])
        case let .code(code):
            return try await send(.post, "/bookings/\(bookingId)/check-in", body: ["code": code])
        }
    }

    public func checkOut(bookingId: Int) async throws -> Booking { try await send(.post, "/bookings/\(bookingId)/check-out") }
    public func confirm(bookingId: Int) async throws -> BookingRecord { try await send(.post, "/bookings/\(bookingId)/confirm") }
    public func markNoShow(bookingId: Int) async throws -> BookingRecord { try await send(.post, "/bookings/\(bookingId)/no-show") }

    public func rate(bookingId: Int, score: Int) async throws -> RatingResult {
        try await send(.post, "/bookings/\(bookingId)/ratings", body: ["score": score])
    }

    public func earnings() async throws -> Earnings { try await send(.get, "/me/earnings") }

    // MARK: Кошелёк

    public func wallet() async throws -> Wallet { try await send(.get, "/wallet") }

    public func walletTransactions(offset: Int, limit: Int) async throws -> Page<WalletTransaction> {
        let response = try await raw(.get, "/wallet/transactions", query: [URLQueryItem(name: "offset", value: String(offset)),
                                                                           URLQueryItem(name: "limit", value: String(limit))])
        let envelope: ListEnvelope<WalletTransaction> = try decodeEnvelope(response)
        return Page(items: envelope.data, hasMore: envelope.meta?.hasMore ?? false, offset: envelope.meta?.offset ?? offset)
    }

    public func sbpBanks() async throws -> [String] { try await send(.get, "/wallet/sbp-banks") }

    public func addSbpPayout(phone: String, bank: String) async throws -> PaymentMethod {
        try await send(.post, "/wallet/payout-methods/sbp", body: ["phone": phone, "bank": bank])
    }

    public func startPayoutCard() async throws -> CardLink { try await send(.post, "/wallet/payout-methods/card") }
    public func startCardBinding() async throws -> PaymentMethod { try await send(.post, "/wallet/cards") }
    public func setDefaultMethod(id: Int) async throws -> PaymentMethod { try await send(.post, "/wallet/methods/\(id)/default") }

    public func removeMethod(id: Int) async throws {
        _ = try await raw(.delete, "/wallet/methods/\(id)")
    }

    public func createTopup(amount: Int) async throws -> Topup { try await send(.post, "/wallet/topups", body: ["amount": amount]) }
    public func cancelTopup(id: Int) async throws -> Topup { try await send(.delete, "/wallet/topups/\(id)") }

    // MARK: Тарифы и своя команда

    private struct TariffChoice: Encodable {
        let tariff: String
        let points: Int
    }

    private struct QuoteBody: Encodable {
        let pay: Int
        let slots: Int
        let guarantee: Bool
        let urgent: Bool
        let insurance: Bool
        let audience: String
    }

    public func tariffs() async throws -> TariffsState { try await send(.get, "/tariffs") }

    public func previewTariff(code: String, points: Int) async throws -> TariffPreview {
        try await send(.post, "/tariffs/preview", body: TariffChoice(tariff: code, points: max(points, 1)))
    }

    public func changeTariff(code: String, points: Int) async throws -> TariffsState {
        try await send(.post, "/tariff", body: TariffChoice(tariff: code, points: max(points, 1)))
    }

    private struct AutopayBody: Encodable {
        let enabled: Bool
        let methodId: Int?
    }

    public func setAutopay(enabled: Bool, methodId: Int?) async throws -> TariffsState {
        try await send(.post, "/tariffs/autopay", body: AutopayBody(enabled: enabled, methodId: methodId))
    }

    public func quoteShift(_ draft: ShiftDraft) async throws -> ShiftQuote {
        try await send(.post, "/shifts/quote", body: QuoteBody(pay: draft.pay, slots: draft.slots, guarantee: draft.guarantee,
                                                               urgent: draft.urgent, insurance: draft.insurance,
                                                               audience: draft.audience))
    }

    public func team() async throws -> Team { try await send(.get, "/team") }
    public func regenerateTeamCode() async throws -> Team { try await send(.post, "/team/code") }
    public func removeTeamMember(workerId: Int64) async throws -> Team { try await send(.delete, "/team/\(workerId)") }

    public func offerHire(workerId: Int64, message: String) async throws -> HireOffer {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await send(.post, "/team/\(workerId)/hire", body: text.isEmpty ? [:] : ["message": text])
    }

    public func cancelHireOffer(id: Int) async throws -> HireOffer { try await send(.post, "/hire-offers/\(id)/cancel") }

    public func myTeams() async throws -> [WorkerTeam] { try await send(.get, "/teams") }

    public func joinTeam(code: String) async throws -> TeamJoin {
        try await send(.post, "/teams/join", body: ["code": code.trimmingCharacters(in: .whitespacesAndNewlines)])
    }

    public func leaveTeam(employerId: Int64) async throws -> [WorkerTeam] { try await send(.delete, "/teams/\(employerId)") }
    public func hireOffers() async throws -> [HireOffer] { try await send(.get, "/hire-offers") }

    public func decideHireOffer(id: Int, accept: Bool) async throws -> HireOffer {
        try await send(.post, "/hire-offers/\(id)/\(accept ? "accept" : "decline")")
    }

    public func myLevel() async throws -> WorkerLevel { try await send(.get, "/me/level") }
    public func instantPayout(id: Int) async throws -> Payout { try await send(.post, "/payouts/\(id)/instant") }

    // MARK: Документы

    public func documents(kind: DocumentKind?, offset: Int, limit: Int) async throws -> DocumentList {
        var query: [URLQueryItem] = []
        if let kind { query.append(URLQueryItem(name: "kind", value: kind.rawValue)) }
        query.append(URLQueryItem(name: "offset", value: String(offset)))
        query.append(URLQueryItem(name: "limit", value: String(limit)))
        let response = try await raw(.get, "/documents", query: query)
        let envelope: ListEnvelope<SmenaDocument> = try decodeEnvelope(response)
        return DocumentList(items: envelope.data, hasMore: envelope.meta?.hasMore ?? false, awaiting: envelope.meta?.awaiting ?? 0)
    }

    public func document(id: Int) async throws -> SmenaDocument { try await send(.get, "/documents/\(id)") }
    public func signDocument(id: Int) async throws -> SmenaDocument { try await send(.post, "/documents/\(id)/sign") }
    public func documentLink(id: Int) async throws -> DocumentLink { try await send(.post, "/documents/\(id)/link") }

    public func acceptOffer(version: String) async throws -> OfferAcceptance {
        try await send(.post, "/legal/offer/accept", body: ["version": version])
    }

    // MARK: Уведомления и поддержка

    private struct DeviceBody: Encodable {
        let platform: String
        let token: String
        let environment: String
        let appVersion: String?
    }

    public func registerDevice(token: String, environment: PushEnvironment, appVersion: String) async throws -> PushDevice {
        try await send(.post, "/devices", body: DeviceBody(platform: "ios", token: token, environment: environment.rawValue,
                                                         appVersion: appVersion.isEmpty ? nil : String(appVersion.prefix(40))))
    }

    public func unregisterDevice(token: String) async throws {
        _ = try await raw(.delete, "/devices/\(Self.segment(token))", query: [], body: Optional<NoBody>.none,
                          authorized: true, reportsUnauthorized: false)
    }

    private struct CrashBody: Encodable {
        let platform: String
        let kind: String
        let title: String
        let message: String
        let stack: String
        let appVersion: String
        let osVersion: String
        let device: String
    }

    /// Без действующей сессии отчёт уходит анонимно: сбой мог случиться и до входа.
    public func reportCrash(_ report: CrashReport) async throws -> CrashAck {
        let body = CrashBody(platform: report.platform, kind: report.kind.rawValue, title: report.title,
                             message: report.message, stack: report.stack, appVersion: report.appVersion,
                             osVersion: report.osVersion, device: report.device)
        let signedIn = await tokens.load()?.isValid(at: now()) == true
        return try decode(try await raw(.post, "/crashes", query: [], body: body, authorized: signedIn,
                                        reportsUnauthorized: false))
    }

    public func supportTickets(offset: Int, limit: Int) async throws -> SupportTickets {
        let response = try await raw(.get, "/support/tickets", query: [
            URLQueryItem(name: "offset", value: String(offset)), URLQueryItem(name: "limit", value: String(limit)),
        ])
        let envelope: ListEnvelope<SupportTicket> = try decodeEnvelope(response)
        return SupportTickets(items: envelope.data, hasMore: envelope.meta?.hasMore ?? false,
                              unread: envelope.meta?.unread ?? envelope.data.filter(\.isUnread).count)
    }

    public func supportTicket(id: Int) async throws -> SupportTicket { try await send(.get, "/support/tickets/\(id)") }

    private struct TicketBody: Encodable {
        let topic: String
        let message: String
        let subject: String?
        let bookingId: Int?
    }

    public func createSupportTicket(topic: String, message: String, subject: String, bookingId: Int?) async throws -> SupportTicket {
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await send(.post, "/support/tickets", body: TicketBody(topic: topic, message: message,
                                                                         subject: trimmed.isEmpty ? nil : trimmed, bookingId: bookingId))
    }

    public func replySupport(id: Int, message: String) async throws -> SupportTicket {
        try await send(.post, "/support/tickets/\(id)/messages", body: ["message": message])
    }

    public func closeSupportTicket(id: Int) async throws -> SupportTicket { try await send(.post, "/support/tickets/\(id)/close") }

    public func adminSupport(status: SupportStatus?) async throws -> AdminSupportList {
        let response = try await raw(.get, "/admin/support", query: [URLQueryItem(name: "status", value: status?.rawValue ?? "all")])
        let envelope: ListEnvelope<AdminSupportTicket> = try decodeEnvelope(response)
        return AdminSupportList(items: envelope.data, open: envelope.meta?.open ?? envelope.data.filter { $0.ticket.status == .open }.count)
    }

    public func adminSupportTicket(id: Int) async throws -> AdminSupportTicket { try await send(.get, "/admin/support/\(id)") }

    public func adminReplySupport(id: Int, message: String) async throws -> AdminSupportTicket {
        try await send(.post, "/admin/support/\(id)/reply", body: ["message": message])
    }

    public func adminCloseSupport(id: Int) async throws -> AdminSupportTicket { try await send(.post, "/admin/support/\(id)/close") }

    // MARK: Администратор

    public func adminStats() async throws -> AdminStats { try await send(.get, "/admin/stats") }

    public func pendingEmployers() async throws -> [AdminUser] {
        try await send(.get, "/admin/employers", query: [URLQueryItem(name: "status", value: "pending")])
    }

    public func verifyEmployer(id: Int64) async throws -> AdminUser { try await send(.post, "/admin/employers/\(id)/verify") }
    public func rejectEmployer(id: Int64) async throws -> AdminUser { try await send(.post, "/admin/employers/\(id)/reject") }

    public func setBlocked(userId: Int64, blocked: Bool) async throws -> AdminUser {
        try await send(.post, "/admin/users/\(userId)/\(blocked ? "block" : "unblock")")
    }

    public func pendingPayouts() async throws -> PendingPayouts {
        let response = try await raw(.get, "/admin/payouts", query: [URLQueryItem(name: "status", value: "pending")])
        let envelope: ListEnvelope<AdminPayout> = try decodeEnvelope(response)
        let total = envelope.meta?.total ?? envelope.data.reduce(0) { $0 + $1.amount }
        return PendingPayouts(items: envelope.data, count: envelope.meta?.count ?? envelope.data.count, total: total)
    }

    public func markPayoutPaid(id: Int) async throws -> AdminPayout { try await send(.post, "/admin/payouts/\(id)/mark-paid") }

    public func adminDisputes(scope: DisputeScope) async throws -> AdminDisputes {
        let response = try await raw(.get, "/admin/disputes", query: [URLQueryItem(name: "status", value: scope.rawValue)])
        let envelope: ListEnvelope<AdminDispute> = try decodeEnvelope(response)
        let open = envelope.meta?.open ?? envelope.data.filter { $0.dispute.status == .open }.count
        return AdminDisputes(items: envelope.data, open: open)
    }

    public func resolveDispute(id: Int, workerAmount: Int, comment: String) async throws -> AdminDispute {
        try await send(.post, "/admin/disputes/\(id)/resolve", body: DisputeResolve(workerAmount: workerAmount, comment: comment))
    }

    public func adminTopups(status: TopupStatus) async throws -> [Topup] {
        try await send(.get, "/admin/topups", query: [URLQueryItem(name: "status", value: status.rawValue)])
    }

    public func confirmTopup(id: Int, bankRef: String) async throws -> Topup {
        try await send(.post, "/admin/topups/\(id)/confirm", body: ["bank_ref": bankRef])
    }

    private struct DisputeResolve: Encodable {
        let workerAmount: Int
        let comment: String
    }

    // MARK: Транспорт

    enum Method: String {
        case get = "GET"
        case post = "POST"
        case patch = "PATCH"
        case put = "PUT"
        case delete = "DELETE"
    }

    private struct NoBody: Encodable {}

    private func send<T: Decodable>(_ method: Method, _ path: String, query: [URLQueryItem] = [],
                                    authorized: Bool = true) async throws -> T {
        try decode(try await raw(method, path, query: query, body: Optional<NoBody>.none, authorized: authorized))
    }

    private func send<T: Decodable, Body: Encodable>(_ method: Method, _ path: String, body: Body,
                                                     authorized: Bool = true) async throws -> T {
        try decode(try await raw(method, path, body: body, authorized: authorized))
    }

    private func raw(_ method: Method, _ path: String, query: [URLQueryItem] = [], authorized: Bool = true)
        async throws -> HTTPResponse {
        try await raw(method, path, query: query, body: Optional<NoBody>.none, authorized: authorized)
    }

    private func raw<Body: Encodable>(_ method: Method, _ path: String, query: [URLQueryItem] = [], body: Body?,
                                      authorized: Bool = true, reportsUnauthorized: Bool = true)
        async throws -> HTTPResponse {
        var request = URLRequest(url: try url(path, query: query))
        request.httpMethod = method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try SmenaJSON.encoder().encode(body)
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        guard authorized else {
            let response = try await perform(request)
            guard (200..<300).contains(response.status) else { throw Self.serverError(response) }
            return response
        }
        guard let token = try await currentToken() else {
            if reportsUnauthorized { await onUnauthorized() }
            throw APIError.server(status: 401, code: "unauthorized", message: "Войдите заново.", details: [])
        }
        request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
        var response = try await perform(request)
        if response.status == 401, let fresh = try await refreshed(token, force: true) {
            // Токен отозван или часы телефона отстают — продлеваем один раз и повторяем запрос.
            request.setValue("Bearer \(fresh.accessToken)", forHTTPHeaderField: "Authorization")
            response = try await perform(request)
        }
        guard (200..<300).contains(response.status) else {
            let error = Self.serverError(response)
            if error.isUnauthorized {
                await tokens.clear()
                if reportsUnauthorized { await onUnauthorized() }
            }
            throw error
        }
        return response
    }

    private func perform(_ request: URLRequest) async throws -> HTTPResponse {
        do {
            return try await transport.send(request)
        } catch let error as APIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw APIError.transport(String(describing: error))
        }
    }

    /// Действующий токен; истёкший продлевается. `nil` — сессии нет.
    private func currentToken() async throws -> SessionToken? {
        guard let token = await tokens.load() else { return nil }
        if token.isValid(at: now()) { return token }
        return try await refreshed(token, force: false)
    }

    /// Продление сессии. Параллельные запросы ждут одно продление: refresh-токен одноразовый,
    /// а повтор старого токена сервер считает кражей и отзывает сессию.
    /// Сетевая ошибка пробрасывается и не стирает сессию — продлить можно позже.
    private func refreshed(_ stale: SessionToken, force: Bool) async throws -> SessionToken? {
        try await refreshGate.run { [self] in
            guard let current = await tokens.load() else { return nil }
            // Пока ждали, другой запрос уже продлил сессию.
            if current.accessToken != stale.accessToken && current.isValid(at: now()) { return current }
            if !force && current.isValid(at: now()) { return current }
            guard let refreshToken = current.refreshToken, current.canRefresh(at: now()) else {
                await tokens.clear()
                return nil
            }
            return try await exchangeRefresh(refreshToken)
        }
    }

    private func exchangeRefresh(_ refreshToken: String) async throws -> SessionToken? {
        var request = URLRequest(url: try url("/auth/refresh", query: []))
        request.httpMethod = Method.post.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try SmenaJSON.encoder().encode(["refresh_token": refreshToken])
        let response = try await perform(request)
        if (200..<300).contains(response.status) {
            let token: SessionToken = try decode(response)
            await tokens.save(token)
            return token
        }
        if response.status == 401 {
            await tokens.clear()
            return nil
        }
        throw Self.serverError(response)
    }

    private func url(_ path: String, query: [URLQueryItem]) throws -> URL {
        let base = baseURL.absoluteString.hasSuffix("/") ? String(baseURL.absoluteString.dropLast()) : baseURL.absoluteString
        guard var components = URLComponents(string: base + "/api/v1" + path) else {
            throw APIError.transport("Некорректный адрес сервера")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIError.transport("Некорректный адрес сервера") }
        return url
    }

    /// Экранирует идентификатор для пути (ID входа приходит с сервера, но доверять ему вслепую не стоит).
    private static func segment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) ?? ""
    }

    private func decode<T: Decodable>(_ response: HTTPResponse) throws -> T {
        let envelope: DataEnvelope<T> = try decodeEnvelope(response)
        return envelope.data
    }

    private func decodeEnvelope<T: Decodable>(_ response: HTTPResponse) throws -> T {
        do {
            return try SmenaJSON.decoder().decode(T.self, from: response.body)
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    static func serverError(_ response: HTTPResponse) -> APIError {
        if let envelope = try? SmenaJSON.decoder().decode(ErrorEnvelope.self, from: response.body) {
            return .server(status: response.status, code: envelope.error.code, message: envelope.error.message,
                           details: envelope.error.details ?? [])
        }
        let message: String
        switch response.status {
        case 401: message = "Войдите заново."
        case 429: message = "Слишком много запросов. Подождите минуту."
        case 500...: message = "Сервер временно недоступен. Попробуйте позже."
        default: message = "Запрос не выполнен (код \(response.status))."
        }
        return .server(status: response.status, code: "http_\(response.status)", message: message, details: [])
    }
}

/// Одно продление сессии за раз: остальные запросы ждут его результат.
/// Задача не отменяется вместе с вызвавшим запросом — сервер уже мог выдать новую пару токенов.
actor RefreshGate {
    private var running: Task<SessionToken?, Error>?

    func run(_ operation: @escaping @Sendable () async throws -> SessionToken?) async throws -> SessionToken? {
        if let running { return try await running.value }
        let task = Task { try await operation() }
        running = task
        defer { running = nil }
        return try await task.value
    }
}
