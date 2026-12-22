import SwiftUI

struct ProgressCapsule: View {
    let value: Double
    let total: Double
    var color: Color = Theme.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(color)
                    .frame(width: max(8, geo.size.width * min(1, value / max(total, 1))))
                    .animation(.spring(duration: 0.45), value: value)
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("\(Int(value)) of \(Int(total))")
    }
}

struct Chip: View {
    let text: String
    var color: Color = Theme.accent
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// The dot that says which color you play. Both stay visible on light and dark pages.
struct SideDot: View {
    let color: PieceColor
    var size: CGFloat = 14
    var body: some View {
        Circle()
            .fill(color == .white ? Color(white: 0.98) : Color(white: 0.09))
            .overlay(Circle().strokeBorder(Theme.quiet, lineWidth: 1.2))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A round mark: filled when it went well, crossed when it didn't, half when you had help, empty when it's still to come.
struct RoundMark: View {
    enum Kind {
        case good, helped, slip, empty
        /// Picked from a list. Not a verdict, so it isn't green.
        case chosen
    }
    let kind: Kind
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            Circle().strokeBorder(kind == .slip ? Theme.failure : kind == .empty ? Theme.quiet.opacity(0.6) : kind == .chosen ? Theme.accent : Theme.success, lineWidth: 1.5)
            switch kind {
            case .good: Circle().fill(Theme.success)
            case .chosen: Circle().fill(Theme.accent)
            case .helped: Circle().trim(from: 0.25, to: 0.75).fill(Theme.success)
            case .slip:
                Image(systemName: "xmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Theme.failure)
            case .empty: EmptyView()
            }
        }
        .frame(width: size, height: size)
    }
}

/// The round button that closes a full-screen page.
struct CloseButton: View {
    var symbol = "xmark"
    var label = "Close"
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.quiet)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A question or a hint, marked with a bar.
struct CoachBubble: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Capsule().fill(Theme.accent).frame(width: 3)
            Text(text)
                .font(.text(.body))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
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
                .foregroundStyle(Theme.quiet)
                .padding(.bottom, 4)
            Text(title).font(.text(.title3, .semibold)).multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.quiet)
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
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.text(.title3, .semibold)).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let trailing { Text(trailing).font(.subheadline).foregroundStyle(Theme.quiet) }
        }
    }
}

/// Round icon used for units.
struct UnitIcon: View {
    let unit: Unit
    let state: UnitState
    var size: CGFloat = 52

    var body: some View {
        ZStack {
            Circle().fill(state == .next ? Theme.accent : Theme.page)
            Circle().strokeBorder(state == .available ? Theme.line : state == .done ? Theme.success : Theme.accent, lineWidth: 1.5)
            Image(systemName: state == .done ? "checkmark" : unit.symbol)
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(state == .next ? Theme.onAccent : state == .done ? Theme.success : Theme.quiet)
        }
        .frame(width: size, height: size)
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
    var tint: Color = Theme.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.number(.title2, .semibold)).foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(Theme.quiet)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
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
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.quiet).lineLimit(4)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .row()
        .contentShape(Rectangle())
    }
}

extension RowCard where Trailing == AnyView {
    init(symbol: String, tint: Color = Theme.accent, title: String, subtitle: String? = nil) {
        self.symbol = symbol
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.trailing = { AnyView(Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)) }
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
