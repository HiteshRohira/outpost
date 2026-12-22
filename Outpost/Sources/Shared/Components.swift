import SwiftUI

struct ProgressCapsule: View {
    let value: Double
    let total: Double
    var color: Color = Theme.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                Capsule().fill(color)
                    .frame(width: max(8, geo.size.width * min(1, value / max(total, 1))))
                    .animation(.spring(duration: 0.45), value: value)
            }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel("\(Int(value)) of \(Int(total))")
    }
}

struct Chip: View {
    let text: String
    var color: Color = Theme.accent
    var body: some View {
        Text(text)
            .font(.caption.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct CoachBubble: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "questionmark.bubble.fill")
                .font(.title3)
                .foregroundStyle(Theme.hint)
            Text(text)
                .font(.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.hint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Theme.accent)
                .padding(.bottom, 4)
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(maxWidth: 240)
                    .padding(.top, 6)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String?
    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 4)
    }
}

/// Round icon used for units.
struct UnitIcon: View {
    let unit: Unit
    let state: UnitState
    var size: CGFloat = 52
    var level = 0

    var body: some View {
        ZStack {
            Circle()
                .fill(fill)
            if state == .next {
                Circle().stroke(Theme.accent.opacity(0.35), lineWidth: 5).padding(-6)
            }
            Image(systemName: state == .locked ? "lock.fill" : unit.symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(foreground)
        }
        .frame(width: size, height: size)
    }

    private var fill: Color {
        switch state {
        case .locked: Color(.tertiarySystemFill)
        case .next: Theme.accent
        case .done: level >= 4 ? Theme.gold.opacity(0.9) : Theme.accent.opacity(0.85)
        case .available: Theme.accentSoft
        }
    }

    private var foreground: Color {
        switch state {
        case .locked: .secondary
        case .available: Theme.accent
        default: .white
        }
    }
}

/// Stat tiles side by side, or stacked when the text size is too large to fit three across.
struct TileRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: () -> Content

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout { content() }
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var symbol: String?
    var tint: Color = Theme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).foregroundStyle(tint).font(.subheadline) }
                Text(value).font(.title3.bold().monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
            }
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// A tappable row card with icon, title, subtitle and chevron.
struct RowCard<Trailing: View>: View {
    let symbol: String
    var tint: Color = Theme.accent
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .card()
        .contentShape(Rectangle())
    }
}

extension RowCard where Trailing == AnyView {
    init(symbol: String, tint: Color = Theme.accent, title: String, subtitle: String? = nil) {
        self.symbol = symbol
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.trailing = { AnyView(Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)) }
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
