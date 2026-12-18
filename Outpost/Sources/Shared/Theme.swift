import SwiftUI

enum Theme {
    // Board
    static let lightSquare = Color(red: 0.933, green: 0.933, blue: 0.824)   // #EEEED2
    static let darkSquare = Color(red: 0.463, green: 0.588, blue: 0.337)    // #769656
    static let lastMoveLight = Color(red: 0.965, green: 0.965, blue: 0.412)
    static let lastMoveDark = Color(red: 0.733, green: 0.796, blue: 0.267)
    static let selected = Color(red: 0.97, green: 0.85, blue: 0.30).opacity(0.55)
    static let hint = Color(red: 0.25, green: 0.55, blue: 0.95)

    // App
    static let accent = Color(red: 0.36, green: 0.55, blue: 0.24)          // deep board green
    static let accentSoft = Color(UIColor { t in
        UIColor(red: 0.36, green: 0.55, blue: 0.24, alpha: t.userInterfaceStyle == .dark ? 0.26 : 0.14)
    })
    static let success = Color(red: 0.30, green: 0.66, blue: 0.33)
    static let failure = Color(red: 0.86, green: 0.31, blue: 0.27)
    static let warning = Color(red: 0.93, green: 0.62, blue: 0.18)
    static let gold = Color(red: 0.91, green: 0.72, blue: 0.25)

    static let cardRadius: CGFloat = 18

    static func levelColor(_ level: Int) -> Color {
        switch level {
        case 0: .secondary.opacity(0.35)
        case 1, 2: warning
        case 3: accent
        default: gold
        }
    }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .foregroundStyle(.white)
            .background(color.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .foregroundStyle(Theme.accent)
            .background(Theme.accentSoft.opacity(configuration.isPressed ? 1.6 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Five-dot mastery indicator (levels 0–5).
struct LevelDots: View {
    let level: Int
    var size: CGFloat = 7
    var body: some View {
        HStack(spacing: size * 0.5) {
            ForEach(1...5, id: \.self) { i in
                Circle()
                    .fill(i <= level ? Theme.levelColor(level) : Color.secondary.opacity(0.22))
                    .frame(width: size, height: size)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Level \(level) of 5")
    }
}

enum Haptics {
    static var enabled = true
    static func tap() { guard enabled else { return }; UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func move() { guard enabled else { return }; UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8) }
    static func capture() { guard enabled else { return }; UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { guard enabled else { return }; UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func failure() { guard enabled else { return }; UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func warning() { guard enabled else { return }; UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}
