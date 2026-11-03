import SwiftUI

/// Кнопки лендинга: 54 pt, скругление 10, жирный моноширинный капс.
struct SmenaButtonStyle: ButtonStyle {
    enum Kind {
        /// Чёрная — главное действие на бумаге.
        case ink
        /// Светлая — главное действие на синем фоне.
        case paper
        /// Прозрачная с рамкой — второстепенное действие на синем фоне.
        case ghost
        /// Прозрачная с чернильной рамкой — второстепенное действие на бумаге.
        case outline
        /// Розовая — акцент (отметиться, записаться).
        case pink
        /// Опасное действие (отмена, удаление).
        case danger
    }

    var kind: Kind = .ink
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, kind: kind, compact: compact)
    }

    private struct StyledButton: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.smena(compact ? .chip : .button))
                .textCase(.uppercase)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .foregroundStyle(foreground)
                .tint(foreground)
                .padding(.horizontal, compact ? 14 : 20)
                .padding(.vertical, 8)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 44 : 54)
                .background(background, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                        .strokeBorder(border, lineWidth: 2)
                }
                .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .opacity(isEnabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
        }

        private var pressed: Bool { configuration.isPressed }

        private var foreground: Color {
            switch kind {
            case .ink: Theme.paper
            case .paper: Color(hex: 0x17181C)
            case .ghost: pressed ? Color(hex: 0x17181C) : Theme.onGround
            case .outline: Theme.ink
            case .pink: Theme.markerInk
            case .danger: Theme.negative
            }
        }

        private var background: Color {
            switch kind {
            case .ink: pressed ? Theme.ink.opacity(0.85) : Theme.ink
            case .paper: pressed ? .white : Theme.onGround
            case .ghost: pressed ? Theme.onGround : .clear
            case .outline: pressed ? Theme.ink.opacity(0.08) : .clear
            case .pink: pressed ? Theme.pinkSoft : Theme.pink
            case .danger: pressed ? Theme.negative.opacity(0.1) : .clear
            }
        }

        private var border: Color {
            switch kind {
            case .ink: background
            case .paper: background
            case .ghost: pressed ? Theme.onGround : Theme.onGround.opacity(0.72)
            case .outline: Theme.ink
            case .pink: background
            case .danger: Theme.negative
            }
        }
    }
}

extension ButtonStyle where Self == SmenaButtonStyle {
    static func smena(_ kind: SmenaButtonStyle.Kind = .ink, compact: Bool = false) -> SmenaButtonStyle {
        SmenaButtonStyle(kind: kind, compact: compact)
    }
}

/// Чип фильтра: 44 pt, рамка; выбранный — залит бумагой.
struct ChipButtonStyle: ButtonStyle {
    var isSelected: Bool
    /// На синем фоне (`true`) или на бумаге.
    var onGround = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.smena(.chip))
            .tracking(0.5)
            .textCase(.uppercase)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(background(pressed: configuration.isPressed),
                        in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    private var foreground: Color {
        if onGround { return isSelected ? Color(hex: 0x17181C) : Theme.onGround }
        return isSelected ? Theme.paper : Theme.ink
    }

    private func background(pressed: Bool) -> Color {
        if onGround { return isSelected ? Theme.onGround : (pressed ? Theme.onGround.opacity(0.18) : .clear) }
        return isSelected ? Theme.ink : (pressed ? Theme.ink.opacity(0.08) : .clear)
    }

    private var borderColor: Color {
        if onGround { return isSelected ? Theme.onGround : Theme.onGround.opacity(0.6) }
        return isSelected ? Theme.ink : Theme.ink.opacity(0.5)
    }
}

/// Кнопка с асинхронным действием: пока идёт запрос, показывает индикатор и не нажимается повторно.
struct AsyncButton<Label: View>: View {
    var role: ButtonRole?
    let action: @MainActor () async -> Void
    @ViewBuilder var label: Label
    @State private var isRunning = false

    init(role: ButtonRole? = nil, action: @escaping @MainActor () async -> Void, @ViewBuilder label: () -> Label) {
        self.role = role
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(role: role) {
            guard !isRunning else { return }
            isRunning = true
            Task { @MainActor in
                await action()
                isRunning = false
            }
        } label: {
            ZStack {
                label.opacity(isRunning ? 0 : 1)
                if isRunning {
                    ProgressView()
                        .accessibilityLabel("Загрузка")
                }
            }
        }
        .disabled(isRunning)
    }
}

extension AsyncButton where Label == Text {
    init(_ title: String, role: ButtonRole? = nil, action: @escaping @MainActor () async -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}
