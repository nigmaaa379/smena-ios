import SmenaKit
import SwiftUI

/// Лента открытых смен: город, категории, подгрузка страниц.
struct FeedView: View {
    @Environment(AppModel.self) private var app
    @State private var model: ShiftFeedModel
    @State private var city: String

    init(api: any SmenaAPI, city: String) {
        _model = State(initialValue: ShiftFeedModel(api: api, city: city))
        _city = State(initialValue: city)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    MetaLine(text: summary)
                        .padding(.top, 4)
                    categories
                    content
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 24)
            }
            .refreshable { await model.refresh() }
            .groundBackground()
            .navigationTitle("Смены")
            .toolbar {
                if let meta = app.meta {
                    ToolbarItem(placement: .topBarTrailing) {
                        CityPicker(meta: meta, selection: $city, onGround: true)
                            .accessibilityIdentifier("feed.city")
                    }
                }
            }
            .navigationDestination(for: Shift.self) { shift in
                ShiftDetailView(api: app.api, shift: shift, role: app.role, rules: app.rules,
                                tax: { app.profile?.tax }, onTaxRequired: { await app.refreshMe() }) { booking in
                    model.replace(booking.shift)
                }
            }
            .task {
                if !model.hasLoaded { await model.refresh() }
            }
            .onChange(of: city) {
                Task { await model.select(city: city) }
            }
        }
    }

    private var summary: String {
        guard model.hasLoaded else { return model.city }
        let count = Format.count(model.shifts.count, "смена", "смены", "смен")
        return "\(model.city) · \(model.hasMore ? "больше \(count)" : count)"
    }

    private var categories: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "Все", code: nil)
                ForEach(app.meta?.categories ?? []) { category in
                    chip(title: category.title, code: category.code)
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 4)
        }
        .padding(.horizontal, -Theme.gutter)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Вид работы")
    }

    private func chip(title: String, code: String?) -> some View {
        let selected = model.category == code
        return Button {
            Haptics.selection()
            Task { await model.select(category: code) }
        } label: {
            HStack(spacing: 6) {
                if let code {
                    Image(systemName: CategoryStyle.symbol(for: code))
                        .accessibilityHidden(true)
                }
                Text(title)
            }
        }
        .buttonStyle(ChipButtonStyle(isSelected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasLoaded || (model.isLoading && model.shifts.isEmpty) {
            LoadingState(text: "Ищем смены…")
        } else if let error = model.errorMessage, model.shifts.isEmpty {
            ErrorState(message: error) { await model.refresh() }
        } else if model.shifts.isEmpty {
            StateMessage(systemImage: "calendar.badge.clock", title: "Пока нет смен",
                         message: "В городе \(model.city) сейчас нет открытых смен\(model.category == nil ? "" : " этого вида"). Загляните позже или выберите другой город.") {
                if model.category != nil {
                    AsyncButton("Показать все") { await model.select(category: nil) }
                        .buttonStyle(.smena(.paper))
                        .frame(maxWidth: 260)
                }
            }
        } else {
            ForEach(model.shifts) { shift in
                NavigationLink(value: shift) {
                    ShiftCard(shift: shift, now: app.now())
                }
                .buttonStyle(CardButtonStyle())
                .accessibilityIdentifier("feed.shift")
                .task { await model.loadMoreIfNeeded(after: shift) }
            }
            if model.isLoadingMore {
                ProgressView()
                    .tint(Theme.onGround)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityLabel("Загружаем ещё")
            } else if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.onGround)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }
}

/// Нажатие на карточку — лёгкое затемнение (без анимации масштаба при «Уменьшении движения»).
struct CardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Карточка смены в ленте: вид работы, время, адрес, оплата, свободные места.
struct ShiftCard: View {
    let shift: Shift
    let now: Date

    var body: some View {
        PaperCard {
            HStack(alignment: .top, spacing: 12) {
                CategoryIcon(code: shift.category)
                VStack(alignment: .leading, spacing: 3) {
                    Text(shift.title)
                        .font(.smena(.headline))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(.smena(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if shift.isFunded {
                GuaranteedBadge()
            }
            ShiftBadges(shift: shift)
            LeaderRow(Format.shiftWhen(start: shift.startsAt, end: shift.endsAt, now: now),
                      value: Format.hours(shift.hours), systemImage: "clock")
            Label {
                Text(shift.address)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            } icon: {
                Image(systemName: "mappin.and.ellipse")
                    .foregroundStyle(Theme.inkSoft)
            }
            .font(.smena(.caption))
            DashedDivider()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    payText
                    hourlyText
                    Spacer(minLength: 8)
                    slotsText
                }
                VStack(alignment: .leading, spacing: 4) {
                    payText
                    hourlyText
                    slotsText
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Открыть подробности смены")
    }

    private var subtitle: String {
        guard let employer = shift.employer else { return shift.categoryTitle }
        return "\(employer.name) · ★\(Format.nbsp)\(Format.rating(employer.rating, count: employer.ratingCount))"
    }

    private var payText: some View {
        Text(Format.money(shift.pay))
            .font(.smena(.total))
            .marked()
    }

    private var hourlyText: some View {
        Text("\(Format.money(shift.hourlyPay))/ч")
            .font(.smena(.caption))
            .foregroundStyle(Theme.inkSoft)
    }

    private var slotsText: some View {
        Text(shift.freeSlots > 0 ? "Свободно \(shift.freeSlots) из\(Format.nbsp)\(shift.slots)" : "Мест нет")
            .font(.smena(.captionBold))
            .foregroundStyle(shift.freeSlots > 0 ? Theme.ink : Theme.negative)
    }
}
