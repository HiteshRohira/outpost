import Foundation

/// An unfinished sparring game, as stored between launches.
struct SavedSparringGame: Codable, Equatable {
    var startedAt: Date
    var userColor: PieceColor
    var band: Int
    var userElo: Int
    /// Moves so far in UCI ("e2e4"), so the whole history (and the repetition rule) can be rebuilt.
    var moves: [String]
    /// Opening course this game belongs to, if any.
    var course: String? = nil
    var courseLevel: Int? = nil
    var style: OpeningPartner.Style? = nil
    /// The half-move where the partner made its planned mistake.
    var mistakePly: Int? = nil
    /// The partner's reply you asked to practice against.
    var reply: String? = nil
    var helped: Bool? = nil
    var clock: GameClock? = nil

    var moveNumber: Int { moves.count / 2 + 1 }

    var summary: String {
        (OpeningCourse.course(course).map { "\($0.name) · " } ?? "") + "Move \(moveNumber) · You play \(userColor == .white ? "White" : "Black") · Partner \(SparringLevel.label(band))"
            + (clock.map { " · \(GameClock.text($0.left(userColor))) left" } ?? "")
    }

    /// Replays the moves from the start. Nil if any of them doesn't fit.
    func replay() -> [Move]? {
        var position = Position.start
        var result: [Move] = []
        for uci in moves {
            guard let m = Move(uci: uci), position.isLegal(m) else { return nil }
            position = position.applying(m)
            result.append(m)
        }
        return result
    }
}

/// Holds the one unfinished sparring game. Written after every move, so quitting or a crash loses nothing.
@MainActor
final class SparringSave: ObservableObject {
    static let shared = SparringSave()

    @Published private(set) var current: SavedSparringGame?
    private static let key = "sparring.current"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        guard let data = defaults.data(forKey: Self.key) else { return }
        current = try? JSONDecoder().decode(SavedSparringGame.self, from: data)
        if current == nil { Log.sparring.error("Saved game couldn't be read") }
    }

    func store(_ game: SavedSparringGame) {
        current = game
        if let data = try? JSONEncoder().encode(game) { defaults.set(data, forKey: Self.key) }
    }

    /// Clears the game that started then, and leaves any newer one alone.
    func clear(startedAt: Date?) {
        if let startedAt, current?.startedAt == startedAt { clear() }
    }

    func clear() {
        current = nil
        defaults.removeObject(forKey: Self.key)
    }
}

extension ChessGame {
    /// A finished sparring game's id, so it can be matched with its unfinished copy.
    static func sparringId(startedAt: Date) -> String { "sparring-\(Int(startedAt.timeIntervalSince1970))" }
}
