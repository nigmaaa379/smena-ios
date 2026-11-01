import Foundation

/// Иконка категории смены — имя SF Symbol (без эмодзи в интерфейсе).
public enum CategoryStyle {
    public static func symbol(for code: String) -> String {
        switch code {
        case "warehouse": "shippingbox"
        case "hospitality": "bed.double"
        case "food": "fork.knife"
        case "cleaning": "bubbles.and.sparkles"
        case "retail": "cart"
        case "agro": "leaf"
        case "construction": "hammer"
        case "promo": "megaphone"
        case "delivery": "bicycle"
        default: "briefcase"
        }
    }
}
