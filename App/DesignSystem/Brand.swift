import SwiftUI

/// Знак «чек с галочкой» из логотипа лендинга (viewBox 24×24).
struct ReceiptLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let origin = CGPoint(x: rect.midX - 12 * scale, y: rect.midY - 12 * scale)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        var path = Path()
        path.move(to: point(7, 2))
        path.addLine(to: point(17, 2))
        path.addArc(tangent1End: point(20, 2), tangent2End: point(20, 5), radius: 3 * scale)
        path.addLine(to: point(20, 21.5))
        let teeth: [(CGFloat, CGFloat)] = [(18, 20), (16, 21.5), (14, 20), (12, 21.5), (10, 20), (8, 21.5), (6, 20), (4, 21.5)]
        for tooth in teeth {
            path.addLine(to: point(tooth.0, tooth.1))
        }
        path.addArc(tangent1End: point(4, 2), tangent2End: point(7, 2), radius: 3 * scale)
        path.closeSubpath()
        return path
    }
}

struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let origin = CGPoint(x: rect.midX - 12 * scale, y: rect.midY - 12 * scale)
        var path = Path()
        path.move(to: CGPoint(x: origin.x + 8.3 * scale, y: origin.y + 11.3 * scale))
        path.addLine(to: CGPoint(x: origin.x + 10.9 * scale, y: origin.y + 13.9 * scale))
        path.addLine(to: CGPoint(x: origin.x + 15.8 * scale, y: origin.y + 8.7 * scale))
        return path
    }
}

struct LogoMark: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            ReceiptLogoShape().fill(Theme.pink)
            CheckShape().stroke(Theme.markerInk, style: StrokeStyle(lineWidth: 2.5 * size / 24, lineCap: .round,
                                                                    lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Логотип «насмену»: «на» тонким, «смену» жирным.
struct Wordmark: View {
    var color: Color = Theme.onGround

    var body: some View {
        HStack(spacing: 9) {
            LogoMark()
            (Text("на").font(.smena(.brandLight)) + Text("смену").font(.smena(.brandHeavy)))
                .tracking(-0.6)
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("НаСмену")
    }
}
