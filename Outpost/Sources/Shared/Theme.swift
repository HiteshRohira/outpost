import SwiftUI

/// The look: a chess notebook. Paper, ink, thin ruled lines, and one red pencil for slips.
enum Theme {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { ui($0.userInterfaceStyle == .dark ? dark : light) })
    }
    private static func ui(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    // Page
    static let page = pair(0xF7F3EA, 0x16191E)
    /// Slightly raised paper, for lists and things that lie on top of the page.
    static let sheet = pair(0xFDFBF5, 0x1E2228)
    static let ink = pair(0x1D2A3A, 0xECE7DC)
    static let pencil = pair(0x5D6672, 0xA5A7AE)
    static let rule = pair(0xD9CFBA, 0x343A43)
    /// Unfilled parts of bars, rings and dots.
    static let track = pair(0xE7DFCD, 0x2A2F37)

    // Ink colors
    static let accent = pair(0x1F4E79, 0x8DBBE4)
    /// Text and symbols on top of `accent`.
    static let onAccent = pair(0xFBF8F0, 0x10202F)
    static let accentSoft = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? ui(0x8DBBE4).withAlphaComponent(0.16) : ui(0x1F4E79).withAlphaComponent(0.09)
    })
    static let success = accent
    static let failure = pair(0xA63A1E, 0xF0906F)
    static let warning = pair(0x93600F, 0xE3B45E)
    static let gold = pair(0xB1821F, 0xE3B45E)

    // On the board, which stays light-colored in dark mode, so these don't change.
    static let paperLight = pair(0xEFE6D2, 0xDDD3BE)
    static let paperDark = pair(0xC2A97E, 0xAD946B)
    static let selected = Color(red: 0.12, green: 0.31, blue: 0.47).opacity(0.38)
    /// The move to play.
    static let hint = Color(red: 0.122, green: 0.306, blue: 0.475)
    /// The move that went wrong.
    static let slip = Color(red: 0.651, green: 0.227, blue: 0.118)

    static let cardRadius: CGFloat = 8
    static let buttonRadius: CGFloat = 6

    static func levelColor(_ level: Int) -> Color {
        switch level {
        case 0: .secondary.opacity(0.35)
        case 1, 2: pencil
        case 3: accent
        default: gold
        }
    }
}

extension Theme {
    /// Paper behind the bars, and titles in the notebook's own hand.
    @MainActor static func styleBars() {
        func serif(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont {
            let size = UIFont.preferredFont(forTextStyle: style).pointSize
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            return UIFontMetrics(forTextStyle: style).scaledFont(for: base.fontDescriptor.withDesign(.serif)
                .map { UIFont(descriptor: $0, size: UIFontDescriptor.preferredFontDescriptor(withTextStyle: style, compatibleWith: .init(preferredContentSizeCategory: .large)).pointSize) } ?? base)
        }
        let title: [NSAttributedString.Key: Any] = [.font: serif(.headline, .semibold), .foregroundColor: UIColor(ink)]
        let large: [NSAttributedString.Key: Any] = [.font: serif(.largeTitle, .semibold), .foregroundColor: UIColor(ink)]
        let bar = UINavigationBar.appearance()
        // From iOS 26 the system blends the bar into the page by itself; a background there hides the large title.
        if #available(iOS 26, *) {
            bar.titleTextAttributes = title
            bar.largeTitleTextAttributes = large
            return
        }
        let edge = UINavigationBarAppearance(), scrolled = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        scrolled.configureWithOpaqueBackground()
        scrolled.backgroundColor = UIColor(page)
        scrolled.shadowColor = UIColor(rule)
        for look in [edge, scrolled] {
            look.titleTextAttributes = title
            look.largeTitleTextAttributes = large
        }
        bar.standardAppearance = scrolled
        bar.compactAppearance = scrolled
        bar.scrollEdgeAppearance = edge
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(page)
        tab.shadowColor = UIColor(rule)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

extension Font {
    /// Sentences, titles and notes.
    static func note(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font { .system(style, design: .serif, weight: weight) }
    /// Chess moves.
    static func move(_ style: Font.TextStyle, _ weight: Font.Weight = .medium) -> Font { .system(style, design: .monospaced, weight: weight) }
}

struct RuleLine: View {
    var body: some View { Rectangle().fill(Theme.rule).frame(height: 1).accessibilityHidden(true) }
}

/// A block on the page: a ruled line above it, not a box around it.
struct RuledBlock: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { RuleLine() }
    }
}

extension View {
    func card() -> some View { modifier(RuledBlock()) }
    /// Paper behind a whole screen.
    func paper() -> some View { background(Theme.page.ignoresSafeArea()) }
    /// Paper behind a settings list.
    func paperList() -> some View { scrollContentBackground(.hidden).background(Theme.page.ignoresSafeArea()) }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    func makeBody(configuration: Configuration) -> some View {
        NotebookButton(configuration: configuration, fill: color, text: Theme.onAccent, border: .clear)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        NotebookButton(configuration: configuration, fill: .clear, text: Theme.accent, border: Theme.accent.opacity(0.45))
    }
}

/// Fades out when it can't be pressed, so a dead button never looks alive.
private struct NotebookButton: View {
    let configuration: ButtonStyle.Configuration
    let fill: Color
    let text: Color
    let border: Color
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 12)
            .foregroundStyle(isEnabled ? text : Theme.pencil.opacity(0.7))
            .background(isEnabled ? fill : (fill == .clear ? .clear : Theme.track), in: shape)
            .overlay(shape.strokeBorder(isEnabled ? border : (border == .clear ? .clear : Theme.rule), lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A small button inside a row.
struct SmallButtonStyle: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View { Small(configuration: configuration, filled: filled) }

    private struct Small: View {
        let configuration: ButtonStyle.Configuration
        let filled: Bool
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
            configuration.label
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(!isEnabled ? Theme.pencil.opacity(0.7) : filled ? Theme.onAccent : Theme.accent)
                .background(filled ? (isEnabled ? Theme.accent : Theme.track) : .clear, in: shape)
                .overlay(shape.strokeBorder(filled ? .clear : Theme.accent.opacity(isEnabled ? 0.45 : 0.15), lineWidth: 1))
                .opacity(configuration.isPressed ? 0.75 : 1)
        }
    }
}

/// A quiet text button under the main ones.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 36)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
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
                    .fill(i <= level ? Theme.levelColor(level) : Theme.track)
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
