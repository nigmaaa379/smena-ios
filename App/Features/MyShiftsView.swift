import SmenaKit
import SwiftUI

/// «Мои смены» исполнителя: ближайшая смена чеком, отметки прихода и ухода, отмена, оценка, история.
struct MyShiftsView: View {
    @Environment(AppModel.self) private var app
    @Environment(TabRouter.self) private var router
    @State private var model: MyBookingsModel
    @State private var location = LocationProvider()
    @State private var codeTarget: Booking?
    @State private var rateTarget: Booking?
    @State private var cancelTarget: Booking?
    @State private var showCancel = false
    @State private var checkOutTarget: Booking?
    @State private var showCheckOut = false
    @State private var disputeTarget: Booking?

    init(api: any SmenaAPI, onProfileChange: @escaping @MainActor () async -> Void) {
        _model = State(initialValue: MyBookingsModel(api: api, onProfileChange: onProfileChange))
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    content
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 24)
            }
            .refreshable { await model.load() }
            .groundBackground()
            .navigationTitle("Мои смены")
            .task(id: router.bookingsVersion) { await model.load() }
        }
        .noticeBanner($model.notice)
        .sheet(item: $codeTarget) { booking in
            CheckInCodeSheet(booking: booking) { code in
                await model.checkIn(booking, proof: .code(code))
            }
        }
        .sheet(item: $rateTarget) { booking in
            RateSheet(title: "Оценка компании",
                      subtitle: "Как прошла смена «\(booking.shift.title)» у\(Format.nbsp)\(booking.shift.employer?.name ?? "работодателя")?") { score in
                await model.rate(booking, score: score)
            }
        }
        .sheet(item: $disputeTarget) { booking in
            DisputeSheet(subtitle: "Спор по смене «\(booking.shift.title)». Поддержка изучит отметки прихода и ухода и свяжется с вами и компанией.",
                         reasons: app.meta?.reasons.worker ?? [],
                         rules: app.meta?.escrowRules ?? EscrowRules()) { reason, comment in
                await model.openDispute(booking, reason: reason, comment: comment)
            }
        }
        .confirmationDialog("Отменить запись?", isPresented: $showCancel, titleVisibility: .visible,
                            presenting: cancelTarget) { booking in
            Button("Отменить запись", role: .destructive) {
                Task { _ = await model.cancel(booking) }
            }
            Button("Не отменять", role: .cancel) {}
        } message: { booking in
            Text(cancelMessage(booking))
        }
        .confirmationDialog("Завершить смену?", isPresented: $showCheckOut, titleVisibility: .visible,
                            presenting: checkOutTarget) { booking in
            Button("Да, я ушёл") { Task { await model.checkOut(booking) } }
            Button("Ещё работаю", role: .cancel) {}
        } message: { _ in
            Text("Компания подтвердит смену, после этого начислим оплату. Если она молчит \(Format.count(app.rules.autoConfirmAfterH, "час", "часа", "часов")), смена подтвердится автоматически.")
        }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasLoaded {
            LoadingState()
        } else if let error = model.errorMessage, model.active.isEmpty, model.history.isEmpty {
            ErrorState(message: error) { await model.load() }
        } else {
            if model.active.isEmpty {
                StateMessage(systemImage: "calendar.badge.plus", title: "Нет записей",
                             message: "Выберите смену в ленте и запишитесь одной кнопкой.") {
                    Button("Найти смену") { router.selection = .feed }
                        .buttonStyle(.smena(.paper))
                        .frame(maxWidth: 260)
                }
            } else {
                TimelineView(.everyMinute) { context in
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(model.active) { booking in
                            ticket(booking, now: context.date)
                        }
                    }
                }
            }
            if !model.history.isEmpty {
                SectionHeading(text: "История")
                    .padding(.top, 8)
                ForEach(model.history) { booking in
                    HistoryRow(booking: booking, canRate: model.actions(for: booking).canRate, now: app.now(),
                               rate: { rateTarget = booking },
                               dispute: { disputeTarget = booking })
                }
            }
        }
    }

    private func ticket(_ booking: Booking, now: Date) -> some View {
        BookingTicket(booking: booking, actions: model.actions(for: booking), rules: app.rules, now: now,
                      isBusy: model.busyId == booking.id,
                      isNext: booking.id == model.next?.id,
                      checkInHere: { await checkInHere(booking) },
                      enterCode: { codeTarget = booking },
                      checkOut: {
                          checkOutTarget = booking
                          showCheckOut = true
                      },
                      cancel: {
                          cancelTarget = booking
                          showCancel = true
                      },
                      rate: { rateTarget = booking },
                      openDispute: { disputeTarget = booking })
    }

    private func checkInHere(_ booking: Booking) async {
        do {
            let coordinate = try await location.currentCoordinate()
            await model.checkIn(booking, proof: .location(lat: coordinate.latitude, lon: coordinate.longitude))
        } catch {
            model.notice = Notice(error.localizedDescription, style: .error)
        }
    }

    private func cancelMessage(_ booking: Booking) -> String {
        let rules = app.rules
        guard model.actions(for: booking).cancelIsLate else {
            return "До начала больше \(Format.count(rules.freeCancelHours, "часа", "часов", "часов")) — отмена бесплатная."
        }
        let strikes = (app.profile?.strikes ?? 0) + 1
        return "До начала меньше \(Format.count(rules.freeCancelHours, "часа", "часов", "часов")) — будет штраф (\(strikes) из \(rules.maxStrikes)). При \(rules.maxStrikes) штрафах аккаунт блокируется."
    }
}

/// Чек записи: условия, этапы смены и действия, доступные прямо сейчас.
private struct BookingTicket: View {
    let booking: Booking
    let actions: BookingActions
    let rules: Rules
    let now: Date
    let isBusy: Bool
    let isNext: Bool
    let checkInHere: @MainActor () async -> Void
    let enterCode: () -> Void
    let checkOut: () -> Void
    let cancel: () -> Void
    let rate: () -> Void
    let openDispute: () -> Void

    private var shift: Shift { booking.shift }
    private var record: BookingRecord { booking.record }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isNext, record.status == .booked {
                MetaLine(text: "Ближайшая смена · начало \(Format.countdown(to: shift.startsAt, now: now))")
            }
            ReceiptCard {
                ReceiptTitle(text: "Запись №\(record.id)")
                HStack(alignment: .top, spacing: 12) {
                    CategoryIcon(code: shift.category)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(shift.title)
                            .font(.smena(.headline))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(shift.employer?.name ?? shift.categoryTitle)
                            .font(.smena(.caption))
                            .foregroundStyle(Theme.inkSoft)
                    }
                    Spacer(minLength: 0)
                    StatusBadge(record.status)
                }
                LeaderRow(Format.shiftWhen(start: shift.startsAt, end: shift.endsAt, now: now),
                          value: Format.hours(shift.hours), systemImage: "clock")
                Label(shift.address, systemImage: "mappin.and.ellipse")
                    .font(.smena(.caption))
                    .fixedSize(horizontal: false, vertical: true)
                DashedDivider()
                TickRow(title: "Запись", value: Format.dateTime(record.createdAt), done: true)
                TickRow(title: "Я на месте", value: record.checkinAt.map(Format.time), done: record.checkinAt != nil)
                TickRow(title: "Смена завершена", value: record.checkoutAt.map(Format.time),
                        done: record.checkoutAt != nil)
                TickRow(title: "Подтверждено", value: record.status == .completed ? "да" : nil,
                        done: record.status == .completed)
                DoubleRule()
                ReceiptTotal(label: record.status == .completed ? "Начислено" : "К выплате",
                             value: Format.money(shift.pay))
                if let escrow = record.escrow {
                    EscrowRow(escrow: escrow, hint: escrow.workerHint(now: now))
                }
                if let dispute = record.dispute {
                    DisputeNote(dispute: dispute, pay: shift.pay)
                }
                actionArea
                    .disabled(isBusy)
                    .padding(.top, 4)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var cancelHint: String {
        actions.cancelIsLate
            ? "Бесплатная отмена закончилась — будет штраф."
            : "Бесплатная отмена до \(Format.dateTime(record.freeCancelUntil))."
    }

    @ViewBuilder
    private var actionArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch actions.checkIn {
            case .open(let closesAt):
                AsyncButton(action: checkInHere) {
                    Label("Я на месте", systemImage: "location.fill")
                }
                .buttonStyle(.smena(.pink))
                .accessibilityIdentifier("booking.checkIn")
                Button("Ввести код от работодателя", action: enterCode)
                    .buttonStyle(.smena(.outline))
                    .accessibilityIdentifier("booking.code")
                Text("Отметиться можно до \(Format.time(closesAt)) · в\(Format.nbsp)радиусе \(rules.checkinRadiusM)\(Format.nbsp)м от адреса")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            case .notYet(let opensAt):
                InfoNote(text: "Отметка «Я на месте» откроется в \(Format.time(opensAt)) — \(Format.countdown(to: opensAt, now: now)).",
                         systemImage: "clock.fill")
            case .expired:
                InfoNote(text: "Время отметки прихода вышло. Если вы на месте — позвоните работодателю.",
                         systemImage: "exclamationmark.triangle.fill", tone: .negative)
            case .unavailable:
                EmptyView()
            }
            if actions.canCheckOut {
                Button(action: checkOut) {
                    Label("Завершить смену", systemImage: "flag.checkered")
                }
                .buttonStyle(.smena(.ink))
                .accessibilityIdentifier("booking.checkOut")
            }
            if record.status == .checkedOut {
                InfoNote(text: "Ждём подтверждения компании. Если она молчит \(Format.count(rules.autoConfirmAfterH, "час", "часа", "часов")), смена подтвердится автоматически.",
                         systemImage: "hourglass")
            }
            if actions.canRate {
                Button(action: rate) {
                    Label("Оценить компанию", systemImage: "star")
                }
                .buttonStyle(.smena(.outline))
            }
            if record.isDisputable {
                Button(action: openDispute) {
                    Label("Открыть спор", systemImage: "exclamationmark.bubble")
                }
                .buttonStyle(.smena(.outline))
                .accessibilityIdentifier("booking.dispute")
            }
            if let opensAt = booking.contactsOpenAt, Dial.url(booking.employerPhone ?? "") == nil {
                Text("Телефон компании откроется \(Format.dateTime(opensAt)) — за 2 часа до начала.")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if let phone = booking.employerPhone, let url = Dial.url(phone) {
                    Link(destination: url) {
                        Label("Позвонить", systemImage: "phone.fill")
                    }
                    .buttonStyle(.smena(.outline, compact: true))
                    .accessibilityHint(Format.phone(phone))
                }
                if actions.canCancel {
                    Button(action: cancel) {
                        Label("Отменить", systemImage: "xmark")
                    }
                    .buttonStyle(.smena(.danger, compact: true))
                    .accessibilityIdentifier("booking.cancel")
                }
            }
            if actions.canCancel {
                Text(cancelHint)
                    .font(.smena(.caption))
                    .foregroundStyle(actions.cancelIsLate ? Theme.negative : Theme.inkSoft)
            }
        }
    }
}

/// Прошедшая или отменённая запись.
private struct HistoryRow: View {
    let booking: Booking
    let canRate: Bool
    let now: Date
    let rate: () -> Void
    let dispute: () -> Void

    var body: some View {
        PaperCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(booking.shift.title)
                        .font(.smena(.headline))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(Format.dateTime(booking.shift.startsAt)) · \(Format.money(booking.shift.pay))")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
                Spacer(minLength: 0)
                StatusBadge(booking.status)
            }
            if let escrow = booking.record.escrow, escrow.status != .returned {
                EscrowRow(escrow: escrow, hint: escrow.workerHint(now: now))
            }
            if let note = booking.record.dispute {
                DisputeNote(dispute: note, pay: booking.shift.pay)
            }
            if canRate {
                Button(action: rate) {
                    Label("Оценить компанию", systemImage: "star")
                }
                .buttonStyle(.smena(.outline, compact: true))
            }
            if booking.record.isDisputable {
                Button(action: dispute) {
                    Label("Открыть спор", systemImage: "exclamationmark.bubble")
                }
                .buttonStyle(.smena(.outline, compact: true))
                .accessibilityIdentifier("history.dispute")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Отметка прихода по коду, который показывает работодатель.
private struct CheckInCodeSheet: View {
    let booking: Booking
    let submit: @MainActor (String) async -> Bool
    @State private var code = ""
    @State private var issue: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("Код прихода есть у работодателя на месте смены «\(booking.shift.title)».")
                    .font(.smena(.body))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                FormField(label: "Код", error: issue) {
                    TextField("0000", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .font(.smena(.title))
                        .focused($focused)
                        .accessibilityIdentifier("checkin.code")
                }
                .onChange(of: code) { issue = nil }
                AsyncButton {
                    let digits = code.filter(\.isNumber)
                    guard (4...8).contains(digits.count) else {
                        issue = "Введите код из 4 цифр."
                        return
                    }
                    if await submit(digits) { dismiss() }
                } label: {
                    Text("Отметиться")
                }
                .buttonStyle(.smena(.ink))
                Spacer(minLength: 0)
            }
            .padding(Theme.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Код прихода")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear { focused = true }
    }
}
