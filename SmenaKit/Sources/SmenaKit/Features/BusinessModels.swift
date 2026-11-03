import Foundation
import Observation

/// Тарифы компании: текущая подписка, сравнение и переход с предпросмотром списания с баланса.
@Observable @MainActor
public final class TariffsModel {
    public private(set) var state: TariffsState?
    public private(set) var errorMessage: String?
    public var notice: Notice?
    /// Тариф, на который компания переходит (лист подтверждения), и сколько спишется.
    public private(set) var pending: Tariff?
    public private(set) var preview: TariffPreview?
    /// Точек на тарифе с оплатой за точку.
    public private(set) var points = 1
    public private(set) var isSaving = false

    private let api: any SmenaAPI
    private let onChanged: @MainActor () async -> Void

    /// - Parameter onChanged: после смены тарифа — обновить профиль (ставки в форме смены).
    public init(api: any SmenaAPI, onChanged: @escaping @MainActor () async -> Void = {}) {
        self.api = api
        self.onChanged = onChanged
    }

    public func load() async {
        errorMessage = nil
        guard let loaded = await attempt({ try await api.tariffs() }, onError: { errorMessage = $0.userMessage }) else { return }
        state = loaded
        points = max(loaded.current.points, 1)
    }

    public func isCurrent(_ tariff: Tariff) -> Bool { state?.current.tariff == tariff.code }

    /// Открыть подтверждение перехода: сервер считает доплату с зачётом остатка периода.
    public func choose(_ tariff: Tariff) async {
        let count = tariff.perPoint ? min(max(points, 1), max(tariff.maxPoints, 1)) : 1
        guard let result = await attempt({ try await api.previewTariff(code: tariff.code, points: count) },
                                         onError: { notice = .error($0) }) else { return }
        points = count
        pending = tariff
        preview = result
    }

    public func changePoints(_ value: Int) async {
        guard let tariff = pending else { return }
        points = min(max(value, 1), max(tariff.maxPoints, 1))
        let count = points
        if let result = await attempt({ try await api.previewTariff(code: tariff.code, points: count) },
                                      onError: { notice = .error($0) }) {
            preview = result
        }
    }

    public func dismiss() {
        pending = nil
        preview = nil
    }

    /// Перейти на выбранный тариф. `true` — подключён (лист можно закрыть).
    @discardableResult
    public func confirm() async -> Bool {
        guard let tariff = pending, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        let count = tariff.perPoint ? points : 1
        guard let result = await attempt({ try await api.changeTariff(code: tariff.code, points: count) },
                                         onError: { notice = .error($0) }) else { return false }
        state = result
        dismiss()
        notice = Notice(BusinessText.changed(result))
        await onChanged()
        return true
    }

    /// Переключатель автопродления с карты компании (основной карты из кошелька).
    public func setAutopay(_ enabled: Bool) async {
        guard !isSaving, state?.autopay.isActive != enabled else { return }
        isSaving = true
        defer { isSaving = false }
        guard let result = await attempt({ try await api.setAutopay(enabled: enabled, methodId: nil) },
                                         onError: { notice = .error($0) }) else { return }
        state = result
        notice = Notice(BusinessText.autopayChanged(result.autopay))
    }
}

/// Своя команда компании: код приглашения, состав, перевод в штат.
@Observable @MainActor
public final class TeamModel {
    public private(set) var team: Team?
    public private(set) var errorMessage: String?
    public var notice: Notice?
    /// Исполнитель, над которым идёт действие.
    public private(set) var busyId: Int64?

    private let api: any SmenaAPI
    private let onChanged: @MainActor () async -> Void

    public init(api: any SmenaAPI, onChanged: @escaping @MainActor () async -> Void = {}) {
        self.api = api
        self.onChanged = onChanged
    }

    public func load() async {
        errorMessage = nil
        guard let loaded = await attempt({ try await api.team() }, onError: { errorMessage = $0.userMessage }) else { return }
        team = loaded
    }

    public func regenerateCode() async {
        guard let loaded = await attempt({ try await api.regenerateTeamCode() }, onError: { notice = .error($0) }) else { return }
        team = loaded
        notice = Notice("Новый код: \(loaded.code). Старый больше не работает.")
    }

    public func remove(_ member: TeamMember) async {
        guard busyId == nil else { return }
        busyId = member.worker.id
        defer { busyId = nil }
        let id = member.worker.id
        guard let loaded = await attempt({ try await api.removeTeamMember(workerId: id) }, onError: { notice = .error($0) }) else {
            return
        }
        team = loaded
        notice = Notice("\(member.worker.name) больше не в команде. Новые смены — по ставке новой пары.", style: .info)
    }

    /// Предложить перейти в штат. `true` — предложение отправлено.
    @discardableResult
    public func offerHire(_ member: TeamMember, message: String) async -> Bool {
        guard busyId == nil else { return false }
        busyId = member.worker.id
        defer { busyId = nil }
        let id = member.worker.id
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let offer = await attempt({ try await api.offerHire(workerId: id, message: text) },
                                        onError: { notice = .error($0) }) else { return false }
        notice = Notice(offer.fee > 0
            ? "Предложение отправлено. С баланса списано \(Format.money(offer.fee)) — вернём, если исполнитель откажется."
            : "Предложение отправлено исполнителю.")
        await load()
        await onChanged()
        return true
    }

    public func cancelOffer(_ member: TeamMember) async {
        guard busyId == nil, let offer = member.offer else { return }
        busyId = member.worker.id
        defer { busyId = nil }
        let id = offer.id
        guard await attempt({ try await api.cancelHireOffer(id: id) }, onError: { notice = .error($0) }) != nil else { return }
        notice = Notice("Предложение отозвано" + (offer.fee > 0 ? ", плата вернулась на баланс." : "."), style: .info)
        await load()
        await onChanged()
    }
}

/// Исполнитель: уровень, команды компаний, предложения перейти в штат.
@Observable @MainActor
public final class WorkerTeamsModel {
    public private(set) var level: WorkerLevel?
    public private(set) var teams: [WorkerTeam] = []
    public private(set) var offers: [HireOffer] = []
    public private(set) var loaded = false
    public private(set) var errorMessage: String?
    public var notice: Notice?
    public var code = ""
    public private(set) var codeIssue: String?
    public private(set) var busyId: Int64?
    public private(set) var isJoining = false

    private let api: any SmenaAPI
    private let onChanged: @MainActor () async -> Void

    public init(api: any SmenaAPI, onChanged: @escaping @MainActor () async -> Void = {}) {
        self.api = api
        self.onChanged = onChanged
    }

    public var pendingOffers: [HireOffer] { offers.filter { $0.status == .pending } }

    public func load() async {
        errorMessage = nil
        let api = self.api
        guard let result = await attempt({ () async throws -> (WorkerLevel, [WorkerTeam], [HireOffer]) in
            async let level = api.myLevel()
            async let teams = api.myTeams()
            async let offers = api.hireOffers()
            return try await (level, teams, offers)
        }, onError: { errorMessage = $0.userMessage }) else { return }
        level = result.0
        teams = result.1
        offers = result.2
        loaded = true
    }

    /// Вступить в команду по коду. `true` — вступили.
    @discardableResult
    public func join() async -> Bool {
        let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 4 else {
            codeIssue = "Введите код команды — его даёт компания."
            return false
        }
        guard !isJoining else { return false }
        codeIssue = nil
        isJoining = true
        defer { isJoining = false }
        guard let result = await attempt({ try await api.joinTeam(code: value) }, onError: { codeIssue = $0.userMessage }) else {
            return false
        }
        teams = result.teams
        code = ""
        notice = Notice("Вы в команде «\(result.employer.name)».")
        return true
    }

    public func leave(_ team: WorkerTeam) async {
        guard busyId == nil else { return }
        busyId = team.employer.id
        defer { busyId = nil }
        let id = team.employer.id
        guard let result = await attempt({ try await api.leaveTeam(employerId: id) }, onError: { notice = .error($0) }) else {
            return
        }
        teams = result
        notice = Notice("Вы вышли из команды «\(team.employer.name)».", style: .info)
    }

    public func decide(_ offer: HireOffer, accept: Bool) async {
        let id = offer.id
        guard let result = await attempt({ try await api.decideHireOffer(id: id, accept: accept) },
                                         onError: { notice = .error($0) }) else { return }
        if let index = offers.firstIndex(where: { $0.id == offer.id }) { offers[index] = result }
        notice = accept
            ? Notice("Вы приняли предложение «\(BusinessText.offerFrom(result))». Компания свяжется с вами.")
            : Notice("Вы отказались. Компания увидит ответ.", style: .info)
        if accept { await load() }
        await onChanged()
    }
}
