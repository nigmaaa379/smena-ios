import SwiftUI

/// Лист термобумаги: зубчатый обрыв сверху и снизу, как у чека на лендинге.
struct ZigzagEdges: Shape {
    var tooth: CGFloat = Theme.tooth
    var top = true
    var bottom = true

    func path(in rect: CGRect) -> Path {
        let count = max(1, Int((rect.width / (tooth * 2.4)).rounded()))
        let step = rect.width / CGFloat(count)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + (top ? tooth : 0)))
        if top {
            for index in 0..<count {
                let x = rect.minX + CGFloat(index) * step
                path.addLine(to: CGPoint(x: x + step / 2, y: rect.minY))
                path.addLine(to: CGPoint(x: x + step, y: rect.minY + tooth))
            }
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - (bottom ? tooth : 0)))
        if bottom {
            for index in 0..<count {
                let x = rect.maxX - CGFloat(index) * step
                path.addLine(to: CGPoint(x: x - step / 2, y: rect.maxY))
                path.addLine(to: CGPoint(x: x - step, y: rect.maxY - tooth))
            }
        } else {
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

/// Карточка-чек: бумага с зубчатыми краями и мягкой тенью.
struct ReceiptCard<Content: View>: View {
    var top = true
    var bottom = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 18 + (top ? Theme.tooth : 0))
        .padding(.bottom, 18 + (bottom ? Theme.tooth : 0))
        .foregroundStyle(Theme.ink)
        .environment(\.surface, .paper)
        .background(Theme.paper, in: ZigzagEdges(top: top, bottom: bottom))
        .compositingGroup()
        .shadow(color: .black.opacity(0.22), radius: 18, y: 10)
    }
}

/// Обычная карточка списка — бумага со скруглением 6 pt.
struct PaperCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .foregroundStyle(Theme.ink)
        .environment(\.surface, .paper)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Заголовок чека с двойными линейками по бокам: ══ ПРИМЕР СМЕНЫ ══
struct ReceiptTitle: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            DoubleRule()
            Text(text)
                .font(.smena(.section))
                .tracking(1.4)
                .textCase(.uppercase)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .layoutPriority(1)
            DoubleRule()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Двойная линейка (как `.dbl` на лендинге).
struct DoubleRule: View {
    var color: Color = Theme.ink

    var body: some View {
        VStack(spacing: 2) {
            Rectangle().frame(height: 1.5)
            Rectangle().frame(height: 1.5)
        }
        .foregroundStyle(color)
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// Пунктир отреза чека.
struct DashedDivider: View {
    var color: Color = Theme.ink

    var body: some View {
        Line()
            .stroke(color.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .frame(height: 1.5)
            .accessibilityHidden(true)
    }
}

struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// Строка чека с точечной «направляющей»: «Оплата ........ 2 800 ₽».
/// При крупном шрифте строка переносится в две, чтобы ничего не обрезалось.
struct LeaderRow<Trailing: View>: View {
    let label: String
    var systemImage: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                labelView
                Line()
                    .stroke(Theme.rule, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 5]))
                    .frame(minWidth: 16, maxHeight: 2)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                trailing
                    .font(.smena(.bodyBold))
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                labelView
                trailing.font(.smena(.bodyBold))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var labelView: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.smena(.caption))
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityHidden(true)
            }
            Text(label)
                .font(.smena(.callout))
                .foregroundStyle(Theme.ink)
        }
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
    }
}

extension LeaderRow where Trailing == Text {
    init(_ label: String, value: String, systemImage: String? = nil) {
        self.label = label
        self.systemImage = systemImage
        trailing = Text(value)
    }
}

/// Розовый маркер под текстом — выделение главного числа (`.mark` на лендинге).
struct MarkerHighlight: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Theme.markerInk)
            .padding(.horizontal, 4)
            .background(alignment: .bottom) {
                GeometryReader { proxy in
                    Theme.pink
                        .frame(height: proxy.size.height * 0.64)
                        .offset(y: proxy.size.height * 0.24)
                }
            }
    }
}

extension View {
    func marked() -> some View { modifier(MarkerHighlight()) }
}

/// Строка-этап чека с галочкой: «☑ Я на месте ........ 08:52».
struct TickRow: View {
    let title: String
    var value: String?
    var done: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: done ? "checkmark.square.fill" : "square")
                .font(.smena(.callout))
                .foregroundStyle(done ? Theme.ink : Theme.inkSoft)
                .accessibilityHidden(true)
            Text(title)
                .font(.smena(.callout))
                .foregroundStyle(done ? Theme.ink : Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Line()
                .stroke(Theme.rule, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 5]))
                .frame(minWidth: 12, maxHeight: 2)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text(value ?? "—")
                .font(.smena(.bodyBold))
                .foregroundStyle(done ? Theme.ink : Theme.inkSoft)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        done ? "\(title): \(value ?? "выполнено")" : "\(title): ещё нет"
    }
}

/// Итог чека: «К выплате ......... 2 500 ₽» с розовым маркером.
struct ReceiptTotal: View {
    let label: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.smena(.section))
                    .textCase(.uppercase)
                    .tracking(1)
                Spacer(minLength: 12)
                Text(value)
                    .font(.smena(.total))
                    .marked()
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(.smena(.section))
                    .textCase(.uppercase)
                    .tracking(1)
                Text(value)
                    .font(.smena(.total))
                    .marked()
            }
        }
        .accessibilityElement(children: .combine)
    }
}
