import MapKit
import SmenaKit
import SwiftUI

/// Смена целиком: чек с условиями, карта, запись одной кнопкой.
struct ShiftDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(TabRouter.self) private var router
    @State private var model: ShiftDetailModel
    private let preview: Shift
    private let rules: Rules
    private let onBooked: (Booking) -> Void

    init(api: any SmenaAPI, shift: Shift, role: Role?, rules: Rules,
         tax: @escaping @MainActor () -> TaxInfo? = { nil },
         onTaxRequired: @escaping @MainActor () async -> Void = {},
         onBooked: @escaping (Booking) -> Void) {
        preview = shift
        self.rules = rules
        self.onBooked = onBooked
        _model = State(initialValue: ShiftDetailModel(api: api, shiftId: shift.id, preview: shift, role: role,
                                                      rules: rules, tax: tax, onTaxRequired: onTaxRequired))
    }

    private var shift: Shift { model.shift ?? preview }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ShiftReceipt(shift: shift, now: app.now())
                if !shift.description.isEmpty {
                    PaperCard {
                        Text("О работе")
                            .font(.smena(.section))
                            .textCase(.uppercase)
                            .tracking(1)
                            .accessibilityAddTraits(.isHeader)
                        Text(shift.description)
                            .font(.smena(.body))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ShiftMapCard(shift: shift)
                InfoNote(text: "Бесплатная отмена — не позже чем за \(Format.count(rules.freeCancelHours, "час", "часа", "часов")) до начала. Приход отмечается на месте: геопозиция в радиусе \(rules.checkinRadiusM)\(Format.nbsp)м или код от работодателя.")
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.onGround)
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 12)
        }
        .refreshable { await model.load() }
        .groundBackground()
        .navigationTitle("Смена")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { actionBar }
        // Внизу закреплена кнопка записи — таб-бар здесь не нужен: больше места кнопке на крупном шрифте,
        // и iOS не перекрашивает таб-бар в светлый материал края прокрутки.
        .toolbar(.hidden, for: .tabBar)
        .noticeBanner($model.notice)
        .task { await model.load() }
    }

    @ViewBuilder
    private var actionBar: some View {
        if let bookability = model.bookability {
            VStack(spacing: 8) {
                switch bookability {
                case .available:
                    AsyncButton {
                        if let booking = await model.book() {
                            onBooked(booking)
                            router.bookingsVersion += 1
                        }
                    } label: {
                        Text("Записаться · \(Format.money(shift.pay))")
                    }
                    .buttonStyle(.smena(.pink))
                    .accessibilityIdentifier("shift.book")
                case .alreadyBooked(let record):
                    HStack(spacing: 12) {
                        StatusBadge(record.status)
                        Spacer(minLength: 0)
                        Button("Мои смены") { router.selection = .bookings }
                            .buttonStyle(.smena(.paper, compact: true))
                            .fixedSize()
                            .accessibilityIdentifier("shift.openBookings")
                    }
                default:
                    if let message = bookability.message {
                        Label(message, systemImage: "info.circle.fill")
                            .font(.smena(.callout))
                            .foregroundStyle(Theme.onGround)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("shift.unavailable")
                    }
                    if case .taxRequired = bookability {
                        Button("Подтвердить статус в профиле") { router.selection = .profile }
                            .buttonStyle(.smena(.paper))
                            .accessibilityIdentifier("shift.taxProfile")
                    }
                    if case .overlaps = bookability {
                        Button("Открыть «Мои смены»") { router.selection = .bookings }
                            .buttonStyle(.smena(.paper))
                            .accessibilityIdentifier("shift.overlapBookings")
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 12)
            .background {
                Theme.ground
                    .overlay(alignment: .top) { Theme.onGround.opacity(0.25).frame(height: 1) }
                    .ignoresSafeArea()
            }
        }
    }
}

/// Чек смены: дата, время, часы, места, компания и итог.
struct ShiftReceipt: View {
    let shift: Shift
    let now: Date
    var showsCode = false

    var body: some View {
        ReceiptCard {
            ReceiptTitle(text: "Смена №\(shift.id)")
            HStack(alignment: .top, spacing: 12) {
                CategoryIcon(code: shift.category, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(shift.title)
                        .font(.smena(.headline))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(shift.categoryTitle) · \(shift.city)")
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            ShiftBadges(shift: shift)
            DashedDivider()
            LeaderRow("Дата", value: Format.day(shift.startsAt, now: now), systemImage: "calendar")
            LeaderRow("Время", value: "\(Format.time(shift.startsAt))–\(Format.time(shift.endsAt))", systemImage: "clock")
            LeaderRow("Длительность", value: Format.hours(shift.hours), systemImage: "hourglass")
            LeaderRow("В час", value: Format.money(shift.hourlyPay), systemImage: "speedometer")
            LeaderRow("Свободно мест", value: "\(shift.freeSlots) из\(Format.nbsp)\(shift.slots)", systemImage: "person.2")
            if let employer = shift.employer {
                LeaderRow("Компания", value: employer.name, systemImage: "building.2")
                LeaderRow("Рейтинг", value: Format.rating(employer.rating, count: employer.ratingCount),
                          systemImage: "star")
            }
            if showsCode, let code = shift.checkinCode {
                LeaderRow(label: "Код прихода", systemImage: "number") {
                    Text(code).marked()
                }
            }
            DoubleRule()
            ReceiptTotal(label: "Оплата за смену", value: Format.money(shift.pay))
            if shift.isFunded {
                GuaranteedBadge()
                Text(EscrowText.guaranteedHint)
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Время московское · выплата по СБП после подтверждения смены")
                .font(.smena(.caption))
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Адрес на карте и кнопка маршрута (Apple Карты или Яндекс Карты).
struct ShiftMapCard: View {
    let shift: Shift
    @Environment(\.openURL) private var openURL

    private var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: shift.lat, longitude: shift.lon)
    }

    var body: some View {
        PaperCard {
            Text("Адрес")
                .font(.smena(.section))
                .textCase(.uppercase)
                .tracking(1)
                .accessibilityAddTraits(.isHeader)
            Text("\(shift.city), \(shift.address)")
                .font(.smena(.body))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 900,
                                                            longitudinalMeters: 900)),
                interactionModes: []) {
                Marker(shift.title, systemImage: CategoryStyle.symbol(for: shift.category), coordinate: coordinate)
                    .tint(Theme.pink)
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel("Карта: \(shift.address)")
            Menu {
                Button("Apple Карты") { open(appleMaps) }
                Button("Яндекс Карты") { open(yandexMaps) }
            } label: {
                Label("Маршрут", systemImage: "arrow.triangle.turn.up.right.diamond")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.smena(.outline))
            .accessibilityIdentifier("shift.route")
        }
    }

    private var appleMaps: URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "daddr", value: "\(shift.lat),\(shift.lon)"),
                                  URLQueryItem(name: "q", value: shift.title)]
        return components?.url
    }

    private var yandexMaps: URL? {
        var components = URLComponents(string: "https://yandex.ru/maps/")
        components?.queryItems = [URLQueryItem(name: "rtext", value: "~\(shift.lat),\(shift.lon)"),
                                  URLQueryItem(name: "rtt", value: "auto")]
        return components?.url
    }

    private func open(_ url: URL?) {
        if let url { openURL(url) }
    }
}
