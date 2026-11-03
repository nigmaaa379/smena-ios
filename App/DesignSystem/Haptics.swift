import SmenaKit
import UIKit

/// Тактильный отклик на итог действия.
@MainActor
enum Haptics {
    static func notify(_ style: Notice.Style) {
        let generator = UINotificationFeedbackGenerator()
        switch style {
        case .success: generator.notificationOccurred(.success)
        case .info: generator.notificationOccurred(.warning)
        case .error: generator.notificationOccurred(.error)
        }
    }

    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
