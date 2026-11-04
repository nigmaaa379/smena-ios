import SmenaKit
import SwiftUI

/// На каком фоне лежит элемент: синий «корпус» или бумага карточки/листа.
/// Подсказки и сообщения сами выбирают цвет текста, чтобы не было тёмного текста на синем.
enum Surface: Sendable {
    case ground, paper
}

private struct SurfaceKey: EnvironmentKey {
    static let defaultValue = Surface.paper
}

extension EnvironmentValues {
    var surface: Surface {
        get { self[SurfaceKey.self] }
        set { self[SurfaceKey.self] = newValue }
    }
}

/// Фон экранов — синий «корпус» лендинга. Шапка компактная, в цвет фона: заголовок брендовым капсом
/// и двойная «чековая» линия под ним (крупный заголовок iOS 26 оставлял пустую синюю полосу).
struct GroundBackground: ViewModifier {
    var title: String?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .environment(\.surface, .ground)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .top, spacing: 0) {
                if title != nil { HeaderRule() }
            }
            .groundFill()
            .navigationBarTitleDisplayMode(.inline)
            .modifier(BrandBarTitle(title: title))
            .toolbarBackground(barColor, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }

    /// Цвет панели фиксируется для текущей темы: из-за `.toolbarColorScheme(.dark)` динамический синий
    /// брал тёмный вариант, и над экраном висела полоса темнее фона.
    private var barColor: Color {
        let style: UIUserInterfaceStyle = scheme == .dark ? .dark : .light
        return Color(uiColor: Palette.ground.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)))
    }
}

/// Заголовок в панели навигации: КАПС шрифтом лендинга вместо системного.
/// `navigationTitle` остаётся — по нему работают кнопка «Назад», VoiceOver и UI-тесты.
private struct BrandBarTitle: ViewModifier {
    let title: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let title {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                content
                    .navigationTitle(title)
                    .toolbar {
                        ToolbarItem(placement: .principal) { BarTitle(text: title) }
                            .sharedBackgroundVisibility(.hidden)
                    }
            } else {
                content
                    .navigationTitle(title)
                    .toolbar { ToolbarItem(placement: .principal) { BarTitle(text: title) } }
            }
            #else
            content
                .navigationTitle(title)
                .toolbar { ToolbarItem(placement: .principal) { BarTitle(text: title) } }
            #endif
        } else {
            content
        }
    }
}

struct BarTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.custom(SmenaFace.condensedHeavy.rawValue, size: 20, relativeTo: .headline))
            .textCase(.uppercase)
            .tracking(0.4)
            .foregroundStyle(Theme.onGround)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Двойная линия под шапкой: отделяет её от прокручиваемого содержимого, как обрез чека.
struct HeaderRule: View {
    var body: some View {
        VStack(spacing: 2) {
            Rectangle().frame(height: 1.5)
            Rectangle().frame(height: 1.5)
        }
        .foregroundStyle(Theme.onGround.opacity(0.45))
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(Theme.ground)
        .accessibilityHidden(true)
    }
}

extension View {
    func groundBackground() -> some View { modifier(GroundBackground()) }

    /// Синий экран с брендовой шапкой.
    func groundBackground(title: String) -> some View { modifier(GroundBackground(title: title)) }

    /// Синий фон без навигации (вход, регистрация, заставки).
    func groundFill() -> some View {
        environment(\.surface, .ground).background(Theme.ground.ignoresSafeArea())
    }

    /// Бумажный фон листа: текст и подсказки внутри — тёмные.
    func paperFill() -> some View {
        environment(\.surface, .paper).background(Theme.paper.ignoresSafeArea())
    }

    /// Синяя полоса под статус-баром: на экранах без навигационной панели прокручиваемый текст
    /// не заезжает под часы и индикаторы.
    func statusBarScrim() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            Color.clear
                .frame(height: 0)
                .background(Theme.ground, ignoresSafeAreaEdges: .top)
        }
    }
}

/// Заголовок раздела в стиле лендинга: КРУПНЫЙ КАПС ═══════
struct SectionHeading: View {
    let text: String
    var color: Color = Theme.onGround

    var body: some View {
        HStack(spacing: 12) {
            Text(text)
                .font(.smena(.title))
                .textCase(.uppercase)
                .tracking(-0.4)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 3) {
                Rectangle().frame(height: 2)
                Rectangle().frame(height: 2)
            }
            .frame(minWidth: 24, maxHeight: 7)
            .accessibilityHidden(true)
        }
        .foregroundStyle(color)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Мелкая строка-метка над заголовком: «Сменная подработка · 20 городов».
struct MetaLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.smena(.caption))
            .foregroundStyle(Theme.onGroundDim)
    }
}

/// Бейдж статуса записи.
struct StatusBadge: View {
    let title: String
    let tone: StatusTone

    var body: some View {
        Text(title)
            .font(.smena(.captionBold))
            .textCase(.uppercase)
            .tracking(0.4)
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(background, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(border, lineWidth: 1.5)
            }
            .fixedSize()
    }

    private var foreground: Color {
        switch tone {
        case .accent: Theme.markerInk
        case .positive: Theme.positive
        case .neutral: Theme.inkSoft
        case .negative: Theme.negative
        }
    }

    private var background: Color { tone == .accent ? Theme.pink : .clear }

    private var border: Color {
        switch tone {
        case .accent: Theme.pink
        case .positive: Theme.positive
        case .neutral: Theme.inkSoft.opacity(0.6)
        case .negative: Theme.negative
        }
    }
}

extension StatusBadge {
    init(_ status: BookingStatus, roster: Bool = false) {
        self.init(title: roster ? status.rosterTitle : status.title, tone: status.tone)
    }
}

/// Пустое состояние, ошибка или загрузка — на синем фоне.
struct StateMessage<Actions: View>: View {
    let systemImage: String
    let title: String
    var message: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Theme.pink)
                .accessibilityHidden(true)
            Text(title)
                .font(.smena(.title))
                .textCase(.uppercase)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.onGround)
            if let message {
                Text(message)
                    .font(.smena(.body))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.onGroundDim)
            }
            actions
                .padding(.top, 4)
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 28)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }
}

extension StateMessage where Actions == EmptyView {
    init(systemImage: String, title: String, message: String? = nil) {
        self.init(systemImage: systemImage, title: title, message: message) { EmptyView() }
    }
}

/// Ошибка загрузки с кнопкой «Повторить».
struct ErrorState: View {
    let message: String
    let retry: @MainActor () async -> Void

    var body: some View {
        StateMessage(systemImage: "wifi.exclamationmark", title: "Не загрузилось", message: message) {
            AsyncButton("Повторить", action: retry)
                .buttonStyle(.smena(.paper))
                .frame(maxWidth: 260)
        }
    }
}

struct LoadingState: View {
    var text = "Загружаем…"

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .tint(Theme.onGround)
            Text(text)
                .font(.smena(.caption))
                .foregroundStyle(Theme.onGroundDim)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
        .accessibilityElement(children: .combine)
    }
}

/// Плашка уведомления сверху экрана. Исчезает сама через 4 с, озвучивается VoiceOver.
struct NoticeBanner: ViewModifier {
    @Binding var notice: Notice?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let notice {
                    banner(notice)
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 8)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .task(id: notice.id) { @MainActor in
                            AccessibilityNotification.Announcement(notice.text).post()
                            Haptics.notify(notice.style)
                            try? await Task.sleep(for: .seconds(4))
                            if self.notice?.id == notice.id { self.notice = nil }
                        }
                }
            }
            .animation(reduceMotion ? .none : .spring(duration: 0.4), value: notice)
    }

    private func banner(_ notice: Notice) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon(notice.style))
                .font(.smena(.bodyBold))
                .foregroundStyle(iconColor(notice.style))
                .accessibilityHidden(true)
            Text(notice.text)
                .font(.smena(.callout))
                .foregroundStyle(Theme.onHousing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                self.notice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.smena(.captionBold))
                    .foregroundStyle(Theme.onHousing.opacity(0.7))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Закрыть уведомление")
            .padding(.vertical, -12)
            .padding(.trailing, -10)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.housing, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .strokeBorder(iconColor(notice.style).opacity(0.7), lineWidth: 1.5)
        }
        .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notice")
    }

    private func icon(_ style: Notice.Style) -> String {
        switch style {
        case .success: "checkmark.circle.fill"
        case .info: "info.circle.fill"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    private func iconColor(_ style: Notice.Style) -> Color {
        switch style {
        case .success: Color(hex: 0x5BD08A)
        case .info: Theme.pinkSoft
        case .error: Theme.pink
        }
    }
}

extension View {
    func noticeBanner(_ notice: Binding<Notice?>) -> some View {
        modifier(NoticeBanner(notice: notice))
    }
}

/// Поле формы: видимая подпись, поле, подсказка или ошибка под полем.
struct FormField<Field: View>: View {
    let label: String
    var hint: String?
    var error: String?
    @ViewBuilder var field: Field

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.smena(.captionBold))
                .textCase(.uppercase)
                .tracking(0.4)
                .foregroundStyle(Theme.inkSoft)
            field
                .font(.smena(.body))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 48)
                .background(Theme.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(error == nil ? Theme.ink.opacity(0.35) : Theme.negative, lineWidth: 1.5)
                }
            if let error {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let hint {
                Text(hint)
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Иконка категории в квадрате.
struct CategoryIcon: View {
    let code: String
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: CategoryStyle.symbol(for: code))
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .frame(width: size, height: size)
            .background(Theme.pinkSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Звёзды рейтинга для выбора оценки 1–5 (кнопки 44 pt).
struct RatingPicker: View {
    @Binding var score: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { value in
                Button {
                    score = value
                    Haptics.selection()
                } label: {
                    Image(systemName: value <= score ? "star.fill" : "star")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(value <= score ? Theme.pink : Theme.inkSoft)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Format.count(value, "звезда", "звезды", "звёзд"))
                .accessibilityAddTraits(value == score ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Оценка")
    }
}

/// Выбор города: меню, сгруппированное по регионам.
struct CityPicker: View {
    let meta: Meta
    @Binding var selection: String
    var onGround = false

    var body: some View {
        Menu {
            Picker("Город", selection: $selection) {
                ForEach(meta.regions) { region in
                    Section(region.name) {
                        ForEach(region.cities) { city in
                            Text(city.name).tag(city.name)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                if onGround {
                    Image(systemName: "mappin.and.ellipse")
                        .accessibilityHidden(true)
                }
                Text(selection.isEmpty ? "Выберите город" : selection)
                    .font(.smena(onGround ? .chip : .body))
                    .lineLimit(1)
                if !onGround { Spacer(minLength: 0) }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(onGround ? Theme.onGround : Theme.ink)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Город")
        .accessibilityValue(selection)
    }
}

/// Плашка-предупреждение на бумаге или на синем фоне.
struct InfoNote: View {
    let text: String
    var systemImage = "info.circle.fill"
    var tone: StatusTone = .neutral
    @Environment(\.surface) private var surface

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(iconColor)
        }
        .font(.smena(.callout))
        .foregroundStyle(textColor)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// На синем — светлый текст на полупрозрачной подложке; на бумаге — чернила. Розовая подсказка — всегда тёмный текст.
    private var onGround: Bool { surface == .ground && tone != .accent }

    private var textColor: Color {
        if tone == .accent { return Theme.markerInk }
        return onGround ? Theme.onGround : Theme.ink
    }

    private var iconColor: Color {
        if onGround { return tone == .neutral ? Theme.onGroundDim : Theme.onGround }
        switch tone {
        case .accent: return Theme.markerInk
        case .positive: return Theme.positive
        case .neutral: return Theme.inkSoft
        case .negative: return Theme.negative
        }
    }

    private var background: Color {
        if tone == .accent { return Theme.pinkSoft }
        return onGround ? Theme.onGround.opacity(0.14) : Theme.ink.opacity(0.06)
    }
}

/// Лист с оценкой 1–5 (работодателя или исполнителя).
struct RateSheet: View {
    let title: String
    let subtitle: String
    let submit: @MainActor (Int) async -> Void
    @State private var score = 5
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text(subtitle)
                    .font(.smena(.body))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                RatingPicker(score: $score)
                    .frame(maxWidth: .infinity)
                AsyncButton {
                    await submit(score)
                    dismiss()
                } label: {
                    Text("Оценить на \(score) из 5")
                }
                .buttonStyle(.smena(.ink))
                .accessibilityIdentifier("rate.submit")
                Spacer(minLength: 0)
            }
            .padding(Theme.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .paperFill()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Ссылка для звонка: `tel:+79781234567`.
enum Dial {
    static func url(_ phone: String) -> URL? {
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        return digits.isEmpty ? nil : URL(string: "tel:\(digits)")
    }
}
