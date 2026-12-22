import SwiftUI

/// The look: a quiet studio. Deep slate, one blue for things you can press, hairlines, and numbers in monospace.
/// Dark unless you ask for light. How to use it: docs/look.md.
enum Theme {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { ui($0.userInterfaceStyle == .dark ? dark : light) })
    }
    private static func ui(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    // Surfaces
    static let page = pair(0xF2F4F7, 0x0E1319)
    /// One step up from the page: grouped lists, fields, banners, panels.
    static let panel = pair(0xFFFFFF, 0x182029)
    static let ink = pair(0x111820, 0xECF1F7)
    /// Second-rank text and symbols.
    static let quiet = pair(0x5B6673, 0x8D9AA8)
    static let line = pair(0xDFE4EA, 0x273240)
    /// Unfilled parts of bars, rings and dots.
    static let track = pair(0xE1E6EC, 0x232D39)

    /// Things you can press, and where you are.
    static let accent = pair(0x244F75, 0x5E9ED6)
    /// Text and symbols on top of `accent`.
    static let onAccent = pair(0xFFFFFF, 0x0B1520)
    static let accentSoft = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? ui(0x5E9ED6).withAlphaComponent(0.16) : ui(0x244F75).withAlphaComponent(0.09)
    })

    // How it went
    static let success = pair(0x1F7A53, 0x4CC38A)
    static let failure = pair(0xC03030, 0xF06A6A)
    static let warning = pair(0x96590C, 0xF0A441)
    static let gold = pair(0x8A6414, 0xE0B44C)

    // On the board, which looks the same in light and dark, so these don't change.
    static let selected = Color(red: 0.14, green: 0.42, blue: 0.68).opacity(0.45)
    /// The move to play.
    static let hint = Color(red: 0.07, green: 0.31, blue: 0.54)
    /// The move that went wrong.
    static let slip = Color(red: 0.75, green: 0.16, blue: 0.16)
    static let star = Color(red: 0.88, green: 0.71, blue: 0.30)

    static let panelRadius: CGFloat = 12
    static let buttonRadius: CGFloat = 12
    static let boardRadius: CGFloat = 8

    static func levelColor(_ level: Int) -> Color {
        switch level {
        case 0: .secondary.opacity(0.35)
        case 1, 2: quiet
        case 3: accent
        default: gold
        }
    }
}

extension Theme {
    /// Set on the window, not with `preferredColorScheme`, which leaves a sheet that's already open as it was.
    @MainActor static func apply(light: Bool) {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = light ? .light : .dark }
        }
    }

    /// Bars that blend into the page.
    @MainActor static func styleBars() {
        // From iOS 26 the system does this by itself; a background there hides the large title.
        if #available(iOS 26, *) { return }
        let edge = UINavigationBarAppearance(), scrolled = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        scrolled.configureWithOpaqueBackground()
        scrolled.backgroundColor = UIColor(page)
        scrolled.shadowColor = UIColor(line)
        let bar = UINavigationBar.appearance()
        bar.standardAppearance = scrolled
        bar.compactAppearance = scrolled
        bar.scrollEdgeAppearance = edge
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(page)
        tab.shadowColor = UIColor(line)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

extension Font {
    /// Sentences, titles and labels.
    static func text(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font { .system(style, weight: weight) }
    /// Chess moves.
    static func move(_ style: Font.TextStyle, _ weight: Font.Weight = .medium) -> Font { .system(style, design: .monospaced, weight: weight) }
    /// Ratings, counts, scores and times.
    static func number(_ style: Font.TextStyle, _ weight: Font.Weight = .medium) -> Font { .system(style, design: .monospaced, weight: weight) }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1).accessibilityHidden(true) }
}

/// One line of a list on the bare page, closed off by a hairline below.
private struct Row: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Hairline() }
    }
}

/// A raised block, for the few things that stand apart from the page.
private struct Panel: ViewModifier {
    let padding: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: shape)
            .overlay(shape.strokeBorder(Theme.line, lineWidth: 0.5))
    }
}

extension View {
    func row() -> some View { modifier(Row()) }
    func panel(padding: CGFloat = 16) -> some View { modifier(Panel(padding: padding)) }
    /// The page color behind a whole screen.
    func page() -> some View { background(Theme.page.ignoresSafeArea()) }
    /// The page color behind a settings list.
    func pageList() -> some View { scrollContentBackground(.hidden).background(Theme.page.ignoresSafeArea()) }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    func makeBody(configuration: Configuration) -> some View {
        StudioButton(configuration: configuration, fill: color, text: Theme.onAccent, border: .clear)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StudioButton(configuration: configuration, fill: Theme.panel, text: Theme.accent, border: Theme.line)
    }
}

/// Fades out when it can't be pressed, so a dead button never looks alive.
private struct StudioButton: View {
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
            .foregroundStyle(isEnabled ? text : Theme.quiet.opacity(0.7))
            .background(isEnabled ? fill : Theme.track.opacity(0.6), in: shape)
            .overlay(shape.strokeBorder(isEnabled ? border : (border == .clear ? .clear : Theme.line), lineWidth: 1))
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
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            configuration.label
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(!isEnabled ? Theme.quiet.opacity(0.7) : filled ? Theme.onAccent : Theme.accent)
                .background(filled ? (isEnabled ? Theme.accent : Theme.track) : Theme.panel, in: shape)
                .overlay(shape.strokeBorder(filled ? .clear : Theme.line, lineWidth: 1))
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
