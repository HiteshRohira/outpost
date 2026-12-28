import SwiftUI

/// How much time each side gets.
struct TimeControl: Codable, Hashable, Identifiable {
    let minutes: Int
    /// Seconds added after each move.
    var increment = 0

    /// What's stored in settings, and in the PGN: "600" or "900+10". "0" is a game without a clock.
    var id: String { "\(minutes * 60)" + (increment > 0 ? "+\(increment)" : "") }
    var label: String { increment > 0 ? "\(minutes) + \(increment)" : "\(minutes) min" }
    var sentence: String { "\(minutes) minutes each" + (increment > 0 ? ", plus \(increment) seconds a move" : "") }

    static let all = [TimeControl(minutes: 3), TimeControl(minutes: 5), TimeControl(minutes: 10), TimeControl(minutes: 15, increment: 10)]
    static let usual = "600", none = "0"
}

/// Two countdowns, of which at most one runs.
struct GameClock: Codable, Equatable {
    let control: TimeControl
    private var white: Double
    private var black: Double
    /// Whose time is running, and since when. Not kept when the game is saved: time only passes while you're there.
    private(set) var running: PieceColor?
    private var since = Date.distantPast

    private enum CodingKeys: String, CodingKey { case control, white, black }

    init(_ control: TimeControl) {
        self.control = control
        white = Double(control.minutes * 60)
        black = white
    }

    func left(_ side: PieceColor, at now: Date = .now) -> Double {
        let kept = side == .white ? white : black
        return max(0, running == side ? kept - max(0, now.timeIntervalSince(since)) : kept)
    }

    mutating func run(_ side: PieceColor, at now: Date = .now) {
        pause(at: now)
        running = side
        since = now
    }

    mutating func pause(at now: Date = .now) {
        guard let side = running else { return }
        set(side, left(side, at: now))
        running = nil
    }

    /// `side` has moved. The extra seconds only come once the clocks are going.
    mutating func moved(_ side: PieceColor, at now: Date = .now) {
        guard running == side else { return }
        pause(at: now)
        set(side, left(side, at: now) + Double(control.increment))
    }

    private mutating func set(_ side: PieceColor, _ value: Double) {
        if side == .white { white = value } else { black = value }
    }

    /// "9:59", and tenths when it gets close: "0:08.4".
    static func text(_ seconds: Double) -> String {
        if seconds < 10 {
            let tenths = Int((seconds * 10).rounded(.up))
            if tenths < 100 { return "0:0\(tenths / 10).\(tenths % 10)" }
        }
        let s = Int(seconds.rounded(.up))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// One side's time. The one that's running stands out, and turns red near the end.
struct ClockLabel: View {
    let clock: GameClock
    let side: PieceColor

    var body: some View {
        let runs = clock.running == side
        TimelineView(.periodic(from: .now, by: runs ? 0.1 : 60)) { context in
            // The first tick can carry a time from before the clock changed hands.
            let left = clock.left(side, at: max(context.date, .now))
            Text(GameClock.text(left))
                .font(.number(.title3, runs ? .semibold : .medium))
                .foregroundStyle(left < 20 ? Theme.failure : runs ? Theme.ink : Theme.quiet)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(runs ? (left < 20 ? Theme.failure.opacity(0.14) : Theme.accentSoft) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityLabel("\(Int(left) / 60) minutes \(Int(left) % 60) seconds left")
        }
    }
}
