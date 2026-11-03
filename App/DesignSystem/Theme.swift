import SwiftUI
import UIKit

/// Палитра лендинга «НаСмену»: синий фон-«касса», термобумага, чернила и розовый маркер.
/// Тёмная тема — те же роли цветов с приглушённым фоном.
enum Palette {
    static var ground: UIColor { UIColor(light: 0x2443E3, dark: 0x16258A) }
    static var paper: UIColor { UIColor(light: 0xF5F6F3, dark: 0x25272D) }
    static var ink: UIColor { UIColor(light: 0x17181C, dark: 0xECEDE9) }
    static var inkSoft: UIColor { UIColor(light: 0x50545C, dark: 0xA9ADB5) }
    static var onGround: UIColor { UIColor(hex: 0xF5F6F3) }
    static var pink: UIColor { UIColor(hex: 0xFF4F8B) }
    static var housing: UIColor { UIColor(hex: 0x222429) }
    static var onHousing: UIColor { UIColor(hex: 0xE9EAE6) }
}

enum Theme {
    static let ground = Color(uiColor: Palette.ground)
    static let paper = Color(uiColor: Palette.paper)
    static let ink = Color(uiColor: Palette.ink)
    static let inkSoft = Color(uiColor: Palette.inkSoft)
    static let onGround = Color(uiColor: Palette.onGround)
    static let onGroundDim = Color(uiColor: Palette.onGround).opacity(0.82)
    static let pink = Color(uiColor: Palette.pink)
    static let pinkSoft = Color(hex: 0xFFB3CC)
    /// Текст на розовом маркере — всегда тёмный (контраст 5,7:1).
    static let markerInk = Color(hex: 0x17181C)
    static let housing = Color(uiColor: Palette.housing)
    static let housingHi = Color(hex: 0x383B43)
    static let onHousing = Color(uiColor: Palette.onHousing)
    static let positive = Color(uiColor: UIColor(light: 0x1B7F45, dark: 0x5BD08A))
    static let negative = Color(uiColor: UIColor(light: 0xC2263A, dark: 0xFF7A86))
    static let rule = Color(uiColor: Palette.ink).opacity(0.32)

    /// Отступ от краёв экрана и шаг сетки.
    static let gutter: CGFloat = 18
    static let tooth: CGFloat = 8
    static let radius: CGFloat = 10

    /// Навигация и таб-бар в стиле лендинга: синий заголовок, тёмный «корпус кассы» снизу.
    @MainActor
    static func configureAppearance() {
        let title = UIFont.smena(.condensedHeavy, size: 17, style: .headline)
        let large = UIFont.smena(.condensedHeavy, size: 32, style: .largeTitle)
        let button = UIFont.smena(.bold, size: 15, style: .body)

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = Palette.ground
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: Palette.onGround, .font: title]
        nav.largeTitleTextAttributes = [.foregroundColor: Palette.onGround, .font: large]
        let barButton = UIBarButtonItemAppearance()
        barButton.normal.titleTextAttributes = [.foregroundColor: Palette.onGround, .font: button]
        nav.buttonAppearance = barButton
        nav.backButtonAppearance = barButton
        let navBar = UINavigationBar.appearance()
        navBar.standardAppearance = nav
        navBar.scrollEdgeAppearance = nav
        navBar.compactAppearance = nav
        navBar.tintColor = Palette.onGround

        let tabFont = UIFont.smena(.bold, size: 10, style: .caption2)
        let item = UITabBarItemAppearance()
        let idle = Palette.onHousing.withAlphaComponent(0.62)
        item.normal.iconColor = idle
        item.normal.titleTextAttributes = [.foregroundColor: idle, .font: tabFont]
        item.selected.iconColor = Palette.pink
        item.selected.titleTextAttributes = [.foregroundColor: Palette.pink, .font: tabFont]
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = Palette.housing
        tab.stackedLayoutAppearance = item
        tab.inlineLayoutAppearance = item
        tab.compactInlineLayoutAppearance = item
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        UISegmentedControl.appearance().selectedSegmentTintColor = Palette.ink
        UISegmentedControl.appearance().setTitleTextAttributes(
            [.foregroundColor: Palette.paper, .font: UIFont.smena(.bold, size: 13, style: .footnote)], for: .selected)
        UISegmentedControl.appearance().setTitleTextAttributes(
            [.foregroundColor: Palette.ink, .font: UIFont.smena(.bold, size: 13, style: .footnote)], for: .normal)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    convenience init(light: UInt32, dark: UInt32) {
        self.init { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex))
    }
}

// MARK: - Шрифт Smena Mono (Martian Mono, OFL) — статические начертания из вариативного шрифта лендинга

enum SmenaFace: String {
    case regular = "SmenaMono-Regular"
    case bold = "SmenaMono-Bold"
    case light = "SmenaMono-Light"
    case heavy = "SmenaMono-Heavy"
    case condensedHeavy = "SmenaMono-CondensedHeavy"
}

extension UIFont {
    /// Шрифт с поддержкой Dynamic Type; если файл шрифта не подключён — системный моноширинный.
    static func smena(_ face: SmenaFace, size: CGFloat, style: UIFont.TextStyle) -> UIFont {
        let base = UIFont(name: face.rawValue, size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: face == .regular || face == .light ? .regular : .heavy)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
    }
}

/// Типографическая шкала приложения. Все размеры масштабируются с Dynamic Type.
enum TextRole {
    case display, title, headline, section, total, number, body, bodyBold, callout, caption, captionBold, button, chip
    case brandHeavy, brandLight
}

extension Font {
    static func smena(_ role: TextRole) -> Font {
        switch role {
        case .display: .custom(SmenaFace.condensedHeavy.rawValue, size: 34, relativeTo: .largeTitle)
        case .title: .custom(SmenaFace.condensedHeavy.rawValue, size: 24, relativeTo: .title2)
        case .headline: .custom(SmenaFace.bold.rawValue, size: 16, relativeTo: .headline)
        case .section: .custom(SmenaFace.condensedHeavy.rawValue, size: 14, relativeTo: .subheadline)
        case .total: .custom(SmenaFace.condensedHeavy.rawValue, size: 28, relativeTo: .title)
        case .number: .custom(SmenaFace.condensedHeavy.rawValue, size: 44, relativeTo: .largeTitle)
        case .body: .custom(SmenaFace.regular.rawValue, size: 15, relativeTo: .body)
        case .bodyBold: .custom(SmenaFace.bold.rawValue, size: 15, relativeTo: .body)
        case .callout: .custom(SmenaFace.regular.rawValue, size: 13.5, relativeTo: .callout)
        case .caption: .custom(SmenaFace.regular.rawValue, size: 12.5, relativeTo: .caption)
        case .captionBold: .custom(SmenaFace.bold.rawValue, size: 12.5, relativeTo: .caption)
        case .button: .custom(SmenaFace.bold.rawValue, size: 15, relativeTo: .headline)
        case .chip: .custom(SmenaFace.bold.rawValue, size: 12.5, relativeTo: .footnote)
        case .brandHeavy: .custom(SmenaFace.heavy.rawValue, size: 19, relativeTo: .title3)
        case .brandLight: .custom(SmenaFace.light.rawValue, size: 19, relativeTo: .title3)
        }
    }
}
