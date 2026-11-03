import MapKit
import SmenaKit
import SwiftUI

/// Публикация смены: те же поля и ограничения, что в боте; ошибки — под полями.
struct ShiftFormView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: ShiftFormModel
    @State private var camera: MapCameraPosition
    @State private var payText: String
    @State private var location = LocationProvider()
    @State private var locationIssue: String?
    @FocusState private var focus: Field?
    private let onCreated: (Shift) -> Void

    private enum Field: Hashable { case title, address, pay, description }

    init(api: any SmenaAPI, meta: Meta, city: String, tariff: Subscription? = nil, onCreated: @escaping (Shift) -> Void) {
        let form = ShiftFormModel(api: api, meta: meta, city: city, tariff: tariff)
        _model = State(initialValue: form)
        _camera = State(initialValue: .region(Self.region(lat: form.lat, lon: form.lon)))
        _payText = State(initialValue: String(form.pay))
        self.onCreated = onCreated
    }

    private static func region(lat: Double, lon: Double) -> MKCoordinateRegion {
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                           latitudinalMeters: 2500, longitudinalMeters: 2500)
    }

    private var rules: Rules { model.meta.rules }
    private var hasEdits: Bool { !model.title.isEmpty || !model.address.isEmpty || !model.description.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    placeCard
                    timeCard
                    if model.tariffsEnabled { priceCard }
                    if let error = model.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.smena(.callout))
                            .foregroundStyle(Theme.onGround)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("form.error")
                    }
                    if model.needsPrepayment {
                        InfoNote(text: "Смену нужно оплатить заранее: \(Format.money(model.prepaymentTotal)) за "
                                 + "\(Format.count(model.slots, "место", "места", "мест"))"
                                 + (model.tariffsEnabled ? " и услуги сервиса" : "") + ". Деньги хранятся у платёжного партнёра "
                                 + "и уходят исполнителям по СБП только после смены. Неиспользованное вернём.",
                                 systemImage: "checkmark.shield.fill", tone: .accent)
                            .accessibilityIdentifier("form.prepayment")
                    }
                    AsyncButton {
                        focus = nil
                        if let shift = await model.submit() {
                            onCreated(shift)
                            dismiss()
                        }
                    } label: {
                        Text(model.needsPrepayment
                             ? "Создать и оплатить · \(Format.money(model.prepaymentTotal))"
                             : "Опубликовать · \(Format.money(model.pay))")
                    }
                    .buttonStyle(.smena(.paper))
                    .accessibilityIdentifier("form.submit")
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .groundBackground()
            .navigationTitle("Новая смена")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Готово") { focus = nil }
                }
            }
        }
        .interactiveDismissDisabled(hasEdits)
        .onChange(of: model.city) { moveCamera() }
        .onChange(of: model.startsAt) { old, new in
            model.endsAt = model.endsAt.addingTimeInterval(new.timeIntervalSince(old))
        }
        .onChange(of: payText) {
            model.pay = Int(payText.filter(\.isNumber).prefix(7)) ?? 0
        }
    }

    // MARK: Что и где

    private var placeCard: some View {
        @Bindable var model = model
        return ReceiptCard {
            ReceiptTitle(text: "Что и где")
            FormField(label: "Название", hint: "Например, «Сборщик заказов» или «Официант на банкет»",
                      error: model.issues["title"]) {
                TextField("Кем работать", text: $model.title)
                    .submitLabel(.next)
                    .focused($focus, equals: .title)
                    .onSubmit { focus = .address }
                    .accessibilityIdentifier("form.title")
            }
            FormField(label: "Вид работы", error: model.issues["category"]) {
                Menu {
                    Picker("Вид работы", selection: $model.category) {
                        ForEach(model.meta.categories) { category in
                            Label(category.title, systemImage: CategoryStyle.symbol(for: category.code))
                                .tag(category.code)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: CategoryStyle.symbol(for: model.category))
                            .accessibilityHidden(true)
                        Text(model.meta.category(model.category)?.title ?? "Выберите")
                            .font(.smena(.body))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.ink)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Вид работы")
                .accessibilityValue(model.meta.category(model.category)?.title ?? "")
            }
            FormField(label: "Город", error: model.issues["city"]) {
                CityPicker(meta: model.meta, selection: $model.city)
            }
            FormField(label: "Адрес", hint: "Улица, дом, вход — как найти место", error: model.issues["address"]) {
                TextField("ул. Киевская, 1", text: $model.address)
                    .textContentType(.fullStreetAddress)
                    .submitLabel(.done)
                    .focused($focus, equals: .address)
                    .accessibilityIdentifier("form.address")
            }
            mapPicker
        }
    }

    private var mapPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Точка на карте")
                .font(.smena(.captionBold))
                .textCase(.uppercase)
                .tracking(0.4)
                .foregroundStyle(Theme.inkSoft)
            MapReader { proxy in
                Map(position: $camera) {
                    Marker("Смена", systemImage: CategoryStyle.symbol(for: model.category),
                           coordinate: CLLocationCoordinate2D(latitude: model.lat, longitude: model.lon))
                        .tint(Theme.pink)
                }
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .onTapGesture { point in
                    guard let coordinate = proxy.convert(point, from: .local) else { return }
                    model.lat = coordinate.latitude
                    model.lon = coordinate.longitude
                    Haptics.selection()
                }
            }
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(model.issues["location"] == nil ? Theme.ink.opacity(0.35) : Theme.negative,
                                  lineWidth: 1.5)
            }
            .accessibilityLabel("Карта. Нажмите, чтобы поставить метку смены")
            if let issue = model.issues["location"] ?? locationIssue {
                Label(issue, systemImage: "exclamationmark.circle.fill")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Нажмите на карту у входа. По этой точке проверяется геопозиция при отметке прихода (радиус \(rules.checkinRadiusM)\(Format.nbsp)м).")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                AsyncButton {
                    await useMyLocation()
                } label: {
                    Label("Я здесь", systemImage: "location.fill")
                }
                .buttonStyle(.smena(.outline, compact: true))
                Button {
                    model.useCityCenter()
                    moveCamera()
                } label: {
                    Label("Центр города", systemImage: "scope")
                }
                .buttonStyle(.smena(.outline, compact: true))
            }
        }
    }

    // MARK: Время и оплата

    private var timeCard: some View {
        @Bindable var model = model
        let now = Date()
        let latest = now.addingTimeInterval(TimeInterval(rules.maxAheadDays) * 86_400)
        return ReceiptCard {
            ReceiptTitle(text: "Время и оплата")
            FormField(label: "Начало", hint: "Время московское", error: model.issues["starts_at"]) {
                DatePicker("Начало", selection: $model.startsAt, in: now...latest,
                           displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            FormField(label: "Окончание", error: model.issues["ends_at"]) {
                DatePicker("Окончание", selection: $model.endsAt, in: model.startsAt...,
                           displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            LeaderRow("Длительность", value: Format.hours(model.hours), systemImage: "hourglass")
            FormField(label: "Оплата за смену, ₽",
                      hint: "От \(Format.money(rules.minPay)) до \(Format.money(rules.maxPay))",
                      error: model.issues["pay"]) {
                TextField("2500", text: $payText)
                    .keyboardType(.numberPad)
                    .focused($focus, equals: .pay)
                    .accessibilityIdentifier("form.pay")
            }
            LeaderRow("В час", value: Format.money(model.hourlyPay), systemImage: "speedometer")
            FormField(label: "Мест", error: model.issues["slots"]) {
                Stepper(value: $model.slots, in: 1...max(1, rules.maxSlots)) {
                    Text(Format.count(model.slots, "человек", "человека", "человек"))
                        .font(.smena(.bodyBold))
                }
            }
            FormField(label: "Описание", hint: "Что делать, дресс-код, что взять с собой", error: model.issues["description"]) {
                TextField("Необязательно", text: $model.description, axis: .vertical)
                    .lineLimit(3...8)
                    .padding(.vertical, 10)
                    .focused($focus, equals: .description)
            }
        }
        .environment(\.timeZone, MoscowTime.timeZone)
        .tint(Theme.pink)
    }

    // MARK: Опции и цена

    /// Опции смены и расшифровка цены по тарифу компании — те же формулы, что на сервере.
    private var priceCard: some View {
        @Bindable var model = model
        let b = model.breakdown
        let rates = model.rates
        let extras = model.meta.pricingInfo.extras
        let tariffTitle = model.tariff?.title ?? model.meta.pricingInfo.tariff(nil)?.title ?? "Старт"
        return ReceiptCard {
            ReceiptTitle(text: "Опции и цена")
            OptionToggle(title: "Гарантия выхода",
                         hint: model.guaranteeIncluded ? "Входит в тариф «\(tariffTitle)»: замена или возврат денег"
                             : "+\(BusinessText.percent(rates.guaranteePct)) — найдём замену или вернём деньги за невыход",
                         isOn: Binding(get: { model.guarantee || model.guaranteeIncluded },
                                       set: { if !model.guaranteeIncluded { model.guarantee = $0 } }))
                .disabled(model.guaranteeIncluded)
                .accessibilityIdentifier("form.guarantee")
            OptionToggle(title: "Срочно", hint: "+\(Format.money(extras.urgentFee)) — наверх ленты и рассылка сразу",
                         isOn: $model.urgent)
                .accessibilityIdentifier("form.urgent")
            OptionToggle(title: "Страховка от несчастного случая",
                         hint: "\(Format.money(extras.insuranceFee)) за человека на смену", isOn: $model.insurance)
                .accessibilityIdentifier("form.insurance")
            OptionToggle(title: "Только своей команде",
                         hint: "Комиссия \(BusinessText.percent(rates.teamPct)) вместо \(BusinessText.percent(rates.newPct)); "
                             + "увидят только исполнители из команды",
                         isOn: $model.teamOnly)
                .accessibilityIdentifier("form.teamOnly")
            DashedDivider()
            LeaderRow("Выплаты исполнителям", value: Format.money(b.amount), systemImage: "person.2")
            LeaderRow("Комиссия \(BusinessText.percent(b.commissionPct))", value: Format.money(b.commission),
                      systemImage: "rublesign.circle")
            if b.guarantee > 0 { LeaderRow("Гарантия выхода", value: Format.money(b.guarantee), systemImage: "shield") }
            if b.urgent > 0 { LeaderRow("Срочно", value: Format.money(b.urgent), systemImage: "bolt") }
            if b.insurance > 0 { LeaderRow("Страховка", value: Format.money(b.insurance), systemImage: "cross.case") }
            if b.vat > 0 { LeaderRow("НДС \(BusinessText.percent(rates.vatPct)) на услуги", value: Format.money(b.vat)) }
            DoubleRule()
            ReceiptTotal(label: "Итого", value: Format.money(b.total))
            Text(model.teamOnly
                 ? "Тариф «\(tariffTitle)». Смену увидят и возьмут только исполнители вашей команды."
                 : "Тариф «\(tariffTitle)». В резерв — по ставке новой пары; за исполнителей из своей команды спишется "
                    + "\(BusinessText.percent(rates.teamPct)), разница вернётся после смены. Никто не вышел — услуги не оплачиваются.")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tint(Theme.pink)
        .accessibilityIdentifier("form.price")
    }

    private func moveCamera() {
        camera = .region(Self.region(lat: model.lat, lon: model.lon))
    }

    private func useMyLocation() async {
        locationIssue = nil
        do {
            let coordinate = try await location.currentCoordinate(verified: false)
            model.lat = coordinate.latitude
            model.lon = coordinate.longitude
            moveCamera()
        } catch {
            locationIssue = "Геопозиция недоступна. Поставьте метку на карте вручную."
        }
    }
}

/// Переключатель опции смены: название и цена под ним.
private struct OptionToggle: View {
    let title: String
    let hint: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.smena(.callout))
                Text(hint)
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 44)
    }
}
