import Foundation

/// A tactic puzzle. Lichess convention: `fen` is the position before the opponent's
/// setup move, `moves[0]` is that setup move, and the solution alternates after it.
/// Personal puzzles may have no setup move (`hasSetupMove == false`).
struct Puzzle: Codable, Hashable, Identifiable {
    let id: String
    let fen: String
    let moves: [String]
    let rating: Int
    let themes: [String]
    var hasSetupMove: Bool = true
    /// Extra first moves accepted as correct (personal puzzles from engine analysis).
    var alternatives: [String] = []

    /// Index of the first move the solver plays.
    var firstSolverPly: Int { hasSetupMove ? 1 : 0 }

    var solverColor: PieceColor {
        guard let p = Position(fen: fen) else { return .white }
        return hasSetupMove ? p.turn.opposite : p.turn
    }

    /// Number of moves the solver must find.
    var solverMoveCount: Int { (moves.count - firstSolverPly + 1) / 2 }

    /// Position the solver faces (after the setup move).
    var startPosition: Position? {
        guard var p = Position(fen: fen) else { return nil }
        if hasSetupMove, let first = moves.first, let m = Move(uci: first) { p = p.applying(m) }
        return p
    }

    var unit: Unit? {
        for t in themes { if let u = Curriculum.unit(forTheme: t) { return u } }
        return nil
    }
}

extension Puzzle {
    enum CodingKeys: String, CodingKey { case id, fen, moves, rating, themes, hasSetupMove, alternatives }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        fen = try c.decode(String.self, forKey: .fen)
        moves = try c.decode([String].self, forKey: .moves)
        rating = (try? c.decodeIfPresent(Int.self, forKey: .rating)) ?? 1000
        themes = (try? c.decodeIfPresent([String].self, forKey: .themes)) ?? []
        hasSetupMove = (try? c.decodeIfPresent(Bool.self, forKey: .hasSetupMove)) ?? true
        alternatives = (try? c.decodeIfPresent([String].self, forKey: .alternatives)) ?? []
        // A puzzle needs at least one move for the solver.
        guard moves.count > (hasSetupMove ? 1 : 0), Position(fen: fen) != nil else {
            throw DecodingError.dataCorruptedError(forKey: .moves, in: c, debugDescription: "Unplayable puzzle")
        }
    }
}

final class PuzzleBank {
    static let shared = PuzzleBank()

    private(set) var all: [Puzzle] = []
    private var byId: [String: Puzzle] = [:]
    private var byTheme: [String: [Puzzle]] = [:]
    private(set) var isLoaded = false

    private init() {}

    func load() {
        guard !isLoaded else { return }
        guard let url = Bundle.main.url(forResource: "puzzles", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[Any]] else { return }
        var out: [Puzzle] = []
        out.reserveCapacity(rows.count)
        for r in rows where r.count >= 5 {
            guard let id = r[0] as? String, let fen = r[1] as? String, let mv = r[2] as? String,
                  let rating = (r[3] as? NSNumber)?.intValue, let themes = r[4] as? String else { continue }
            out.append(Puzzle(id: id, fen: fen, moves: mv.split(separator: " ").map(String.init),
                              rating: rating, themes: themes.split(separator: " ").map(String.init)))
        }
        out.sort { $0.rating < $1.rating }
        all = out
        for p in out {
            byId[p.id] = p
            for t in p.themes { byTheme[t, default: []].append(p) }
        }
        isLoaded = true
    }

    func puzzle(id: String) -> Puzzle? { byId[id] }

    /// Puzzles for a unit, sorted by rating ascending, deduplicated.
    func puzzles(for unit: Unit) -> [Puzzle] {
        if unit.themes.count == 1 { return byTheme[unit.themes[0]] ?? [] }
        var seen = Set<String>()
        var out: [Puzzle] = []
        for t in unit.themes {
            for p in byTheme[t] ?? [] where seen.insert(p.id).inserted { out.append(p) }
        }
        return out.sorted { $0.rating < $1.rating }
    }

    /// Easiest puzzles of a unit, preferring short ones, for lessons and examples.
    /// Draws from the unit's primary theme so examples show the idea itself (e.g. "Longer
    /// mates" shows mate-in-3s, not kingsideAttack mate-in-1s). Non-mate units skip mating
    /// puzzles when enough easy ones remain.
    func easiest(for unit: Unit, count: Int, maxSolverMoves: Int = 2) -> [Puzzle] {
        var pool = unit.themes.first.flatMap { byTheme[$0] } ?? []
        if pool.count < count { pool = puzzles(for: unit) }
        func pick(_ p: [Puzzle]) -> [Puzzle] {
            let limit = max(maxSolverMoves, p.map(\.solverMoveCount).min() ?? 0)
            let short = p.filter { $0.solverMoveCount <= limit }
            return Array((short.isEmpty ? p : short).prefix(count))
        }
        if !unit.themes.contains(where: { $0.lowercased().contains("mate") }) {
            let noMate = pick(pool.filter { !$0.themes.contains("mate") })
            if noMate.count == count, let hardest = noMate.last, hardest.rating <= unit.startRating + 300 { return noMate }
        }
        return pick(pool)
    }

    /// Picks a puzzle near `target` rating from `pool`, avoiding `exclude`.
    func pick(from pool: [Puzzle], target: Int, exclude: Set<String>) -> Puzzle? {
        guard !pool.isEmpty else { return nil }
        for window in [60, 120, 220, 400, 800, 3000] {
            let candidates = pool.filter { abs($0.rating - target) <= window && !exclude.contains($0.id) }
            if !candidates.isEmpty { return candidates.randomElement() }
        }
        // Everything seen: allow repeats, nearest rating.
        return pool.min { abs($0.rating - target) < abs($1.rating - target) }
    }
}
