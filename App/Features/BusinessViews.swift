import SmenaKit
import SwiftUI
import UIKit

// MARK: - Тарифы

/// Тариф компании: текущий, сравнение «Старт / Бизнес / Сеть», переход с предпросмотром списания.
struct TariffsView: View {
    @State private var model: TariffsModel

    init(api: any SmenaAPI, onChanged: @escaping @MainActor () async -> Void) {
        _model = State(initialValue: TariffsModel(api: api, onChanged: onChanged))
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 24)
        }
        .refreshable { await model.load() }
        .groundBackground()
        .navigationTitle("Тариф")
        .task { if model.state == nil { await model.load() } }
        .noticeBanner($model.notice)
        .sheet(item: Binding(get: { model.pending }, set: { if $0 == nil { model.dismiss() } })) { tariff in
            TariffSheet(model: model, tariff: tariff)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let data = model.state {
            CurrentTariffCard(sub: data.current, balance: data.balance, vatPct: data.vatPct, autopay: data.autopay)
            if !data.enabled {
                InfoNote(text: "Тарифы пока не подключены: действует единая комиссия сервиса.")
            } else if data.autopay.available {
                AutopayToggle(model: model, autopay: data.autopay)
            }
            SectionHeading(text: "Тарифы")
                .padding(.top, 6)
            ForEach(data.tariffs) { tariff in
                TariffCard(tariff: tariff, current: model.isCurrent(tariff), enabled: data.enabled,
                           freeHireHours: data.freeHireHours) {
                    await model.choose(tariff)
                }
            }
            InfoNote(text: "Цены без НДС \(BusinessText.percent(data.vatPct)). Тариф оплачивается с баланса компании на "
                + "\(Format.count(data.periodDays, "день", "дня", "дней")). Первые \(data.newPairShifts) смены исполнителя "
                + "у вас — по ставке новой пары, дальше — по ставке своей команды. Перевод в штат бесплатный после "
                + "\(data.freeHireHours)\(Format.nbsp)ч совместной работы. Опции: «Срочно» — \(Format.money(data.extras.urgentFee)), "
                + "страховка — \(Format.money(data.extras.insuranceFee)) за человека.",
                systemImage: "rublesign.circle")
        } else if let error = model.errorMessage {
            ErrorState(message: error) { await model.load() }
        } else {
            LoadingState()
        }
    }
}

private struct CurrentTariffCard: View {
    let sub: Subscription
    let balance: Int
    let vatPct: Double
    let autopay: Autopay

    var body: some View {
        ReceiptCard {
            ReceiptTitle(text: "Ваш тариф")
            LeaderRow("Тариф", value: BusinessText.current(sub), systemImage: "building.2")
            LeaderRow("Комиссия новой пары", value: BusinessText.percent(sub.newPct), systemImage: "person.2")
            LeaderRow("Своя команда", value: BusinessText.percent(sub.teamPct), systemImage: "star")
            LeaderRow("Гарантия выхода", value: sub.guaranteeIncluded ? "Включена" : "+\(BusinessText.percent(sub.guaranteePct))",
                      systemImage: "shield")
            if sub.price > 0 {
                LeaderRow("Стоимость", value: "\(Format.money(sub.priceWithVat)) с НДС", systemImage: "calendar")
            }
            DoubleRule()
            ReceiptTotal(label: "Баланс", value: Format.money(balance))
            if let next = sub.nextTitle, let until = sub.until {
                InfoNote(text: "С \(Format.dayMonth(until)) — тариф «\(next)». Передумали — подключите «\(sub.title)» снова.",
                         systemImage: "calendar")
            } else if let until = sub.until {
                Text(renewal(until))
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("tariffs.current")
    }

    private func renewal(_ until: Date) -> String {
        let source = autopay.isActive ? "с баланса, а если на нём не хватит — с карты" : "с баланса, если на нём хватит денег"
        return "Продлится \(Format.dayMonth(until)) \(source) (НДС \(BusinessText.percent(vatPct)))."
    }
}

/// Автопродление с карты: если на балансе не хватит, тариф продлится с основной карты компании.
private struct AutopayToggle: View {
    let model: TariffsModel
    let autopay: Autopay

    var body: some View {
        ReceiptCard {
            Toggle(isOn: Binding(get: { autopay.isActive }, set: { value in Task { await model.setAutopay(value) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Автопродление с карты")
                        .font(.smena(.callout))
                    Text(BusinessText.autopayHint(autopay))
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Theme.pink)
            .frame(minHeight: 44)
            .disabled(model.isSaving)
        }
        .accessibilityIdentifier("tariffs.autopay")
    }
}

private struct TariffCard: View {
    let tariff: Tariff
    let current: Bool
    let enabled: Bool
    let freeHireHours: Int
    let choose: @MainActor () async -> Void

    var body: some View {
        PaperCard {
            HStack(spacing: 8) {
                Text(tariff.title)
                    .font(.smena(.headline))
                Spacer(minLength: 8)
                if current { StatusBadge(title: "Подключён", tone: .positive) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(BusinessText.price(tariff))
                    .font(.smena(.total))
                    .marked()
                if !tariff.isFree {
                    Text("в месяц")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            if !tariff.audience.isEmpty {
                Text(tariff.audience)
                    .font(.smena(.captionBold))
                    .foregroundStyle(Theme.inkSoft)
            }
            DashedDivider()
            ForEach(BusinessText.terms(tariff, freeHireHours: freeHireHours), id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•")
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityHidden(true)
                    Text(line)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.smena(.callout))
            }
            if !current && enabled {
                AsyncButton {
                    await choose()
                } label: {
                    Text("Перейти на «\(tariff.title)»")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.smena(tariff.isFree ? .outline : .pink))
                .accessibilityIdentifier("tariffs.choose.\(tariff.code)")
            }
        }
    }
}

/// Подтверждение перехода: число точек, сколько спишется и сколько на балансе.
private struct TariffSheet: View {
    let model: TariffsModel
    let tariff: Tariff
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tariff.perPoint {
                        Stepper(value: Binding(get: { model.points },
                                               set: { value in Task { await model.changePoints(value) } }),
                                in: 1...max(1, tariff.maxPoints)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Format.count(model.points, "точка", "точки", "точек"))
                                    .font(.smena(.bodyBold))
                                Text("От 1 до \(tariff.maxPoints)")
                                    .font(.smena(.caption))
                                    .foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .accessibilityIdentifier("tariffs.points")
                    }
                    if let preview = model.preview {
                        LeaderRow("Спишется с баланса", value: Format.money(preview.charge), systemImage: "rublesign.circle")
                        LeaderRow("На балансе", value: Format.money(preview.balance), systemImage: "building.columns")
                        if tariff.isFree {
                            InfoNote(text: "«\(tariff.title)» бесплатный. Если оплачен другой тариф, он действует до конца периода, "
                                + "дальше — «\(tariff.title)».")
                        } else if preview.charge > preview.balance {
                            InfoNote(text: "Не хватает \(Format.money(preview.charge - preview.balance)). Пополните баланс по счёту в кошельке.",
                                     systemImage: "exclamationmark.triangle.fill", tone: .negative)
                        } else {
                            InfoNote(text: "Тариф подключится сразу на 30 дней; остаток оплаченного тарифа уже зачтён.",
                                     systemImage: "checkmark.circle.fill", tone: .positive)
                        }
                        AsyncButton {
                            // Подключили — модель сбрасывает `pending`, и лист закрывается сам.
                            await model.confirm()
                        } label: {
                            Text("Подключить «\(tariff.title)»")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.smena(.pink))
                        .disabled(!tariff.isFree && preview.charge > preview.balance)
                        .accessibilityIdentifier("tariffs.confirm")
                    } else {
                        LoadingState()
                    }
                }
                .padding(Theme.gutter)
            }
            .foregroundStyle(Theme.ink)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Тариф «\(tariff.title)»")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Своя команда (компания)

/// Своя команда: код приглашения, состав с прогрессом до ставки команды и перевод в штат.
struct TeamView: View {
    @State private var model: TeamModel
    @State private var removeTarget: TeamMember?
    @State private var hireTarget: TeamMember?
    @State private var confirmRegenerate = false

    init(api: any SmenaAPI, onChanged: @escaping @MainActor () async -> Void) {
        _model = State(initialValue: TeamModel(api: api, onChanged: onChanged))
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 24)
        }
        .refreshable { await model.load() }
        .groundBackground()
        .navigationTitle("Своя команда")
        .task { if model.team == nil { await model.load() } }
        .noticeBanner($model.notice)
        .confirmationDialog("Убрать из команды?", isPresented: Binding(get: { removeTarget != nil },
                                                                       set: { if !$0 { removeTarget = nil } }),
                            titleVisibility: .visible, presenting: removeTarget) { member in
            Button("Убрать \(member.worker.name)", role: .destructive) {
                Task { await model.remove(member) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Новые смены пойдут по ставке новой пары, смены «для своей команды» исполнитель больше не увидит.")
        }
        .confirmationDialog("Выпустить новый код?", isPresented: $confirmRegenerate, titleVisibility: .visible) {
            Button("Новый код") {
                Task { await model.regenerateCode() }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Старый код и ссылка перестанут работать. Те, кто уже в команде, останутся.")
        }
        .sheet(item: $hireTarget) { member in
            HireSheet(model: model, member: member)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let team = model.team {
            codeCard(team)
            SectionHeading(text: "В команде · \(team.members.filter { $0.status == .active }.count)")
                .padding(.top, 6)
            if team.members.isEmpty {
                InfoNote(text: "Пока никого. Отправьте код исполнителям, с которыми уже работаете, — их смены сразу пойдут по ставке команды.",
                         systemImage: "person.2")
            }
            ForEach(team.members) { member in
                MemberCard(member: member, teamPct: team.teamPct, newPct: team.newPct, busy: model.busyId == member.id,
                           hire: { hireTarget = member },
                           cancelOffer: { await model.cancelOffer(member) },
                           remove: { removeTarget = member })
            }
            InfoNote(text: BusinessText.hireWhy, systemImage: "doc.text")
        } else if let error = model.errorMessage {
            ErrorState(message: error) { await model.load() }
        } else {
            LoadingState()
        }
    }

    private func codeCard(_ team: Team) -> some View {
        ReceiptCard {
            ReceiptTitle(text: "Код команды")
            Text(team.code)
                .font(.smena(.total))
                .tracking(2)
                .marked()
                .textSelection(.enabled)
                .accessibilityIdentifier("team.code")
            Text(BusinessText.teamWhy)
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if let teamPct = team.teamPct, let newPct = team.newPct {
                LeaderRow("Ставка команды", value: BusinessText.percent(teamPct), systemImage: "star")
                LeaderRow("Новая пара", value: BusinessText.percent(newPct), systemImage: "person.2")
            }
            HStack(spacing: 10) {
                ShareLink(item: Self.inviteText(team)) {
                    Label("Поделиться", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.smena(.pink, compact: true))
                .accessibilityIdentifier("team.share")
                Button {
                    UIPasteboard.general.string = team.code
                    model.notice = Notice("Код скопирован.")
                } label: {
                    Label("Скопировать", systemImage: "doc.on.doc")
                }
                .buttonStyle(.smena(.outline, compact: true))
                .accessibilityIdentifier("team.copy")
            }
            Button {
                confirmRegenerate = true
            } label: {
                Label("Новый код", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.smena(.outline, compact: true))
            .accessibilityIdentifier("team.regenerate")
        }
    }

    static func inviteText(_ team: Team) -> String {
        "Вступайте в нашу команду в «НаСмену»: \(team.inviteUrl.isEmpty ? team.code : team.inviteUrl) (код \(team.code))"
    }
}

private struct MemberCard: View {
    let member: TeamMember
    let teamPct: Double?
    let newPct: Double?
    let busy: Bool
    let hire: () -> Void
    let cancelOffer: @MainActor () async -> Void
    let remove: () -> Void

    var body: some View {
        let worker = member.worker
        PaperCard {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(worker.name)
                        .font(.smena(.bodyBold))
                    Text("★\(Format.nbsp)\(Format.rating(worker.rating, count: worker.ratingCount ?? 0)) · \(BusinessText.source(member.source))")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if let level = BusinessText.level(worker.level) {
                    StatusBadge(title: level.title, tone: level.tone)
                }
            }
            LeaderRow("Смен у вас", value: "\(member.completed) · \(Format.hours(member.hours))", systemImage: "flag.checkered")
            LeaderRow("Ставка", value: BusinessText.memberRate(member, team: teamPct, new: newPct), systemImage: "rublesign.circle")
            if let phone = worker.phone, !phone.isEmpty {
                LeaderRow("Телефон", value: Format.phone(phone), systemImage: "phone")
            }
            if member.status == .hired {
                InfoNote(text: "Перешёл к вам в штат.", systemImage: "checkmark.circle.fill", tone: .positive)
            } else if let offer = member.offer, offer.status == .pending {
                InfoNote(text: "Предложение о переходе в штат ждёт ответа"
                    + (offer.fee > 0 ? " · \(Format.money(offer.fee)) в резерве" : "") + ".",
                    systemImage: "hourglass", tone: .accent)
                AsyncButton("Отозвать предложение") { await cancelOffer() }
                    .buttonStyle(.smena(.outline, compact: true))
                    .disabled(busy)
            } else {
                LeaderRow("Перевод в штат", value: BusinessText.hirePrice(member), systemImage: "building.2")
                HStack(spacing: 10) {
                    Button(action: hire) {
                        Label("Пригласить в штат", systemImage: "building.2")
                    }
                    .buttonStyle(.smena(.ink, compact: true))
                    .accessibilityIdentifier("team.hire.\(worker.id)")
                    Button(role: .destructive, action: remove) {
                        Label("Убрать", systemImage: "trash")
                    }
                    .buttonStyle(.smena(.danger, compact: true))
                }
                .disabled(busy)
            }
        }
    }
}

/// Предложение перейти в штат: плата, часы вместе и сообщение исполнителю.
private struct HireSheet: View {
    let model: TeamModel
    let member: TeamMember
    @State private var message = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(member.worker.name)
                        .font(.smena(.headline))
                    LeaderRow("Плата за перевод", value: member.hireFee == 0 ? "Бесплатно" : "\(Format.money(member.hireFee)) с НДС",
                              systemImage: "rublesign.circle")
                    LeaderRow("Часов вместе", value: Format.hours(member.hours), systemImage: "hourglass")
                    FormField(label: "Сообщение", hint: "Должность, график, зарплата — исполнитель увидит в приложении") {
                        TextField("Например, «Кладовщик, 5/2, от 65 000 ₽»", text: $message, axis: .vertical)
                            .lineLimit(3...6)
                            .padding(.vertical, 10)
                            .onChange(of: message) { if message.count > 500 { message = String(message.prefix(500)) } }
                            .accessibilityIdentifier("team.hire.message")
                    }
                    InfoNote(text: member.hireFee > 0
                        ? "Плата спишется с баланса сейчас и вернётся, если исполнитель откажется или вы отзовёте предложение."
                        : "Вы проработали вместе достаточно часов — перевод бесплатный.")
                    AsyncButton {
                        if await model.offerHire(member, message: message) { dismiss() }
                    } label: {
                        Text("Отправить предложение")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.smena(.pink))
                    .accessibilityIdentifier("team.hire.send")
                }
                .padding(Theme.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .foregroundStyle(Theme.ink)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Перевод в штат")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Исполнитель: уровень и команды

/// Уровень исполнителя, команды компаний, вступление по коду и предложения перейти в штат.
struct WorkerTeamsView: View {
    @State private var model: WorkerTeamsModel
    @State private var leaveTarget: WorkerTeam?
    @State private var acceptTarget: HireOffer?

    init(api: any SmenaAPI, onChanged: @escaping @MainActor () async -> Void) {
        _model = State(initialValue: WorkerTeamsModel(api: api, onChanged: onChanged))
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.load() }
        .groundBackground()
        .navigationTitle("Уровень и команды")
        .task { if !model.loaded { await model.load() } }
        .noticeBanner($model.notice)
        .confirmationDialog("Выйти из команды?", isPresented: Binding(get: { leaveTarget != nil },
                                                                      set: { if !$0 { leaveTarget = nil } }),
                            titleVisibility: .visible, presenting: leaveTarget) { team in
            Button("Выйти из «\(team.employer.name)»", role: .destructive) {
                Task { await model.leave(team) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Смены «для своей команды» этой компании пропадут из ленты.")
        }
        .confirmationDialog("Перейти в штат?", isPresented: Binding(get: { acceptTarget != nil },
                                                                    set: { if !$0 { acceptTarget = nil } }),
                            titleVisibility: .visible, presenting: acceptTarget) { offer in
            Button("Принять предложение «\(BusinessText.offerFrom(offer))»") {
                Task { await model.decide(offer, accept: true) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text(BusinessText.hireWhy)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.loaded {
            if let level = model.level { LevelCard(level: level) }
            if !model.pendingOffers.isEmpty {
                SectionHeading(text: "Приглашения в штат")
                    .padding(.top, 6)
                ForEach(model.pendingOffers) { offer in
                    OfferCard(offer: offer, accept: { acceptTarget = offer },
                              decline: { await model.decide(offer, accept: false) })
                }
            }
            SectionHeading(text: "Мои команды")
                .padding(.top, 6)
            if model.teams.isEmpty {
                InfoNote(text: BusinessText.workerTeamsWhy, systemImage: "person.2")
            }
            ForEach(model.teams) { team in
                TeamRow(team: team, busy: model.busyId == team.id) { leaveTarget = team }
            }
            JoinCard(model: model)
        } else if let error = model.errorMessage {
            ErrorState(message: error) { await model.load() }
        } else {
            LoadingState()
        }
    }
}

private struct LevelCard: View {
    let level: WorkerLevel

    var body: some View {
        ReceiptCard {
            ReceiptTitle(text: "Ваш уровень")
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(level.title)
                    .font(.smena(.total))
                    .marked()
                if let badge = BusinessText.level(level.code) {
                    StatusBadge(title: Format.count(level.completed, "смена", "смены", "смен"), tone: badge.tone)
                }
            }
            LeaderRow("Рейтинг", value: "★\(Format.nbsp)\(Format.rating(level.rating, count: level.ratingCount))", systemImage: "star")
            LeaderRow("Без невыходов 60 дней", value: level.clean ? "Да" : "Нет", systemImage: "checkmark.seal")
            DashedDivider()
            ForEach(level.perks, id: \.self) { perk in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.positive)
                        .accessibilityHidden(true)
                    Text(perk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.smena(.callout))
            }
            if !level.hint.isEmpty {
                Text(level.hint + ".")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("teams.level")
    }
}

private struct OfferCard: View {
    let offer: HireOffer
    let accept: () -> Void
    let decline: @MainActor () async -> Void

    var body: some View {
        PaperCard {
            HStack(spacing: 8) {
                Text(BusinessText.offerFrom(offer))
                    .font(.smena(.bodyBold))
                Spacer(minLength: 8)
                let status = BusinessText.hireStatus(offer.status)
                StatusBadge(title: status.title, tone: status.tone)
            }
            if !offer.message.isEmpty {
                Text("«\(offer.message)»")
                    .font(.smena(.callout))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Предложение от \(Format.dateTime(offer.createdAt)). Компания предлагает трудовой договор.")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(action: accept) {
                    Label("Принять", systemImage: "checkmark.circle")
                }
                .buttonStyle(.smena(.pink, compact: true))
                .accessibilityIdentifier("teams.offer.accept")
                AsyncButton("Отказаться") { await decline() }
                    .buttonStyle(.smena(.outline, compact: true))
                    .accessibilityIdentifier("teams.offer.decline")
            }
        }
    }
}

private struct TeamRow: View {
    let team: WorkerTeam
    let busy: Bool
    let leave: () -> Void

    var body: some View {
        PaperCard {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(team.employer.name)
                        .font(.smena(.bodyBold))
                    Text("★\(Format.nbsp)\(Format.rating(team.employer.rating, count: team.employer.ratingCount ?? 0)) · "
                        + BusinessText.workerSource(team.source))
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Выйти", role: .destructive, action: leave)
                    .buttonStyle(.smena(.danger, compact: true))
                    .disabled(busy)
            }
            LeaderRow("Смен у компании", value: "\(team.completed) · \(Format.hours(team.hours))", systemImage: "flag.checkered")
        }
    }
}

private struct JoinCard: View {
    @Bindable var model: WorkerTeamsModel

    var body: some View {
        PaperCard {
            Text("Вступить по коду")
                .font(.smena(.section))
                .textCase(.uppercase)
                .tracking(1)
                .accessibilityAddTraits(.isHeader)
            FormField(label: "Код команды", hint: "8 символов — компания пришлёт его или ссылку", error: model.codeIssue) {
                TextField("ABCD2345", text: $model.code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.join)
                    .onSubmit { Task { await model.join() } }
                    .onChange(of: model.code) {
                        let clean = String(model.code.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(16))
                        if clean != model.code { model.code = clean }
                    }
                    .accessibilityIdentifier("teams.code")
            }
            AsyncButton {
                await model.join()
            } label: {
                Label("Вступить", systemImage: "person.2")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.smena(.ink))
            .accessibilityIdentifier("teams.join")
        }
    }
}

// MARK: - Карточки для профиля

/// Профиль компании: тариф и своя команда.
struct BusinessCard: View {
    let sub: Subscription?
    let openTariffs: () -> Void
    let openTeam: () -> Void

    var body: some View {
        PaperCard {
            Text("Тариф и команда")
                .font(.smena(.section))
                .textCase(.uppercase)
                .tracking(1)
                .accessibilityAddTraits(.isHeader)
            if let sub {
                LeaderRow("Тариф", value: BusinessText.current(sub), systemImage: "building.2")
                LeaderRow("Комиссия", value: "\(BusinessText.percent(sub.newPct)) · команда \(BusinessText.percent(sub.teamPct))",
                          systemImage: "rublesign.circle")
            } else {
                Text("Сравните тарифы и пригласите своих исполнителей — их смены дешевле.")
                    .font(.smena(.callout))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(action: openTariffs) {
                    Label("Тарифы", systemImage: "rublesign.circle")
                }
                .buttonStyle(.smena(.pink, compact: true))
                .accessibilityIdentifier("profile.tariffs")
                Button(action: openTeam) {
                    Label("Своя команда", systemImage: "person.2")
                }
                .buttonStyle(.smena(.outline, compact: true))
                .accessibilityIdentifier("profile.team")
            }
        }
    }
}

/// Профиль исполнителя: уровень, команды и приглашения.
struct LevelEntryCard: View {
    let level: WorkerLevel?
    let open: () -> Void

    var body: some View {
        PaperCard {
            Text("Уровень и команды")
                .font(.smena(.section))
                .textCase(.uppercase)
                .tracking(1)
                .accessibilityAddTraits(.isHeader)
            if let level {
                LeaderRow("Уровень", value: level.title, systemImage: "star")
                if !level.hint.isEmpty {
                    Text(level.hint + ".")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button(action: open) {
                Label("Команды компаний", systemImage: "person.2")
            }
            .buttonStyle(.smena(.outline, compact: true))
            .accessibilityIdentifier("profile.teams")
        }
    }
}

/// Метки смены: только своей команде, срочно, гарантия выхода, страховка.
struct ShiftBadges: View {
    let shift: Shift

    var body: some View {
        let badges = BusinessText.badges(shift)
        if !badges.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { items(badges) }
                VStack(alignment: .leading, spacing: 4) { items(badges) }
            }
        }
    }

    private func items(_ badges: [(title: String, tone: StatusTone)]) -> some View {
        ForEach(badges.indices, id: \.self) { index in
            StatusBadge(title: badges[index].title, tone: badges[index].tone)
        }
    }
}
