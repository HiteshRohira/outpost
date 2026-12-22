import Foundation

/// An opening to learn by playing it over and over against stronger and stronger partners.
struct OpeningCourse: Identifiable, Hashable {
    let id: String
    let name: String
    let side: PieceColor
    let symbol: String
    let tagline: String
    let ideas: [String]
    /// A typical line, both sides, in SAN.
    let mainLine: [String]
    /// The partner's first moves, so the opening can happen at all.
    let partnerStart: [String]
    /// Your moves that make up the setup, in the order they usually matter.
    let setup: [String]
    /// All of these must be played for a game to count as this opening.
    let defining: Set<String>
    /// Playing any of these early makes it a different opening.
    var excluded: Set<String> = []
    /// Names the opening goes by in `OpeningBook`.
    let bookNames: [String]

    static let all: [OpeningCourse] = [
        OpeningCourse(
            id: "london", name: "London System", side: .white, symbol: "square.stack.3d.up",
            tagline: "The same solid setup against almost anything Black does.",
            ideas: [
                "Start with the d-pawn, then bring the bishop to f4 before a pawn on e3 shuts it in.",
                "Pawns on d4, e3 and c3 form a wall that is hard to break.",
                "Knights go to f3 and d2, the other bishop to d3. Castle, then put a knight on e5 or push e4.",
            ],
            mainLine: ["d4", "d5", "Bf4", "Nf6", "e3", "c5", "c3", "Nc6", "Nd2", "e6", "Ngf3", "Bd6", "Bg3", "O-O", "Bd3"],
            partnerStart: [],
            setup: ["d2d4", "c1f4", "e2e3", "g1f3", "c2c3", "b1d2", "f1d3", "f4g3", "e1g1"],
            defining: ["d2d4", "c1f4"], excluded: ["c2c4"], bookNames: ["London"]),
        OpeningCourse(
            id: "carokann", name: "Caro-Kann", side: .black, symbol: "shield.lefthalf.filled",
            tagline: "A sturdy answer to 1. e4 that rarely gets you into early trouble.",
            ideas: [
                "The c-pawn steps to c6 so your d-pawn can take the center with support.",
                "Get the light bishop out to f5 or g4 before you play e6.",
                "Then develop with e6, Nd7 and Ngf6, and hit back at White's center with c5.",
            ],
            mainLine: ["e4", "c6", "d4", "d5", "Nc3", "dxe4", "Nxe4", "Bf5", "Ng3", "Bg6", "h4", "h6", "Nf3", "Nd7"],
            partnerStart: ["e2e4"],
            setup: ["c7c6", "d7d5", "d5e4", "c8f5", "f5g6", "e7e6", "b8d7", "g8f6", "c6c5"],
            defining: ["c7c6", "d7d5"], bookNames: ["Caro-Kann"]),
    ]

    static func course(_ id: String?) -> OpeningCourse? { all.first { $0.id == id } }

    /// True if you played the moves that make this opening within your first `within` moves.
    func isPlayed(in moves: [Move], within: Int = 5) -> Bool {
        let own = side == .white ? 0 : 1
        let mine = moves.enumerated().filter { $0.offset % 2 == own }.prefix(within).map(\.element.uci)
        let theirs = moves.enumerated().filter { $0.offset % 2 != own }.prefix(partnerStart.count).map(\.element.uci)
        return defining.isSubset(of: mine) && excluded.isDisjoint(with: mine) && theirs == partnerStart
    }

    /// The next move that makes this opening what it is, or nil once they are all played.
    private func nextDefining(after mine: [String]) -> String? {
        setup.first { defining.contains($0) && !mine.contains($0) }
    }

    /// True if you were heading for this opening until the partner's moves made it a bad idea.
    /// After 1. d4 e5 the right move is dxe5, not Bf4, and that shouldn't count against you.
    func wasRuledOut(in moves: [Move], positions: [Position], within: Int = 5, data: OpeningData? = .shared) -> Bool {
        var mine: [String] = []
        for ply in moves.indices where positions[ply].turn == side {
            guard mine.count < within, let next = nextDefining(after: mine) else { return false }
            if let entry = data?.entry(for: positions[ply]), !isPlayable(next, in: entry) { return true }
            // It was there to be played. Anything else is your choice, even a move that belongs to the setup:
            // after 2. e3 the bishop can't get to f4 any more, and that isn't the partner's doing.
            guard moves[ply].uci == next else { return false }
            mine.append(next)
        }
        return false
    }

    /// The move that makes the opening is fine even when something else is a little better, as long as you
    /// don't end up worse. After 1. d4 g6, Bf4 isn't the best move, but it is still a good London.
    private func isPlayable(_ uci: String, in entry: OpeningData.Entry) -> Bool {
        entry.replies.contains { $0.move.uci == uci && ($0.drop <= Self.soundDrop || $0.drop < OpeningPartner.mistakeDrop && entry.win - $0.drop >= OpeningDebrief.goodWin) }
    }

    /// Whether the partner should hold back a planned mistake, so that it happens in this opening and not before it.
    func isStillComing(after moves: [Move]) -> Bool {
        moves.count < 8 && !isPlayed(in: moves)
    }

    /// Moves giving up no more than this (in winning chances) are fine to play.
    static let soundDrop = 4.0

    /// A sound move that keeps to the setup, or simply a good one when the setup doesn't fit.
    func recommendedMove(in position: Position, data: OpeningData? = .shared) -> Move? {
        guard position.turn == side, let entry = data?.entry(for: position) else { return nil }
        let sound = entry.replies.filter { $0.drop <= Self.soundDrop && !(excluded.contains($0.move.uci) && position.fullmoveNumber <= 5) }
        // The moves that define the opening come first; after that, whichever part of the setup strong players choose here.
        if let next = setup.first(where: { defining.contains($0) && isPlayable($0, in: entry) }) { return Move(uci: next) }
        let strong = { (r: OpeningData.Reply) in r.shares.suffix(2).reduce(0, +) - r.drop / 50 }
        let ours = sound.filter { setup.contains($0.move.uci) && strong($0) > 0 }
        return (ours.max { strong($0) < strong($1) } ?? sound.max { strong($0) < strong($1) } ?? entry.replies.min { $0.drop < $1.drop })?.move
    }
}

// MARK: - Progress

struct CourseGame: Codable, Hashable {
    let gameId: String
    let date: Date
    let goodOpening: Bool
    /// 1 win, 0.5 draw, 0 loss.
    let points: Double
}

struct CourseProgress: Codable, Hashable {
    var level = 1
    /// The partner's rating band (see `SparringLevel`).
    var band: Int
    /// Games at this level, newest last, at most `window`.
    var recent: [CourseGame] = []
    var gamesPlayed = 0
    /// Games already counted, so analyzing one again never counts it twice.
    var counted: Set<String> = []

    init(band: Int) { self.band = band }

    /// Forgiving, so a field added later never costs anyone their level.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        band = try c.decode(Int.self, forKey: .band)
        level = (try? c.decode(Int.self, forKey: .level)) ?? 1
        recent = (try? c.decode([CourseGame].self, forKey: .recent)) ?? []
        gamesPlayed = (try? c.decode(Int.self, forKey: .gamesPlayed)) ?? recent.count
        counted = (try? c.decode(Set<String>.self, forKey: .counted)) ?? Set(recent.map(\.gameId))
    }

    static let window = 5
    static let goodNeeded = 4
    static let pointsNeeded = 2.5

    var goodCount: Int { recent.filter(\.goodOpening).count }
    var points: Double { recent.reduce(0) { $0 + $1.points } }

    /// Adds a finished, analyzed game. Returns true if it moved you up a level.
    @discardableResult
    mutating func add(_ g: CourseGame) -> Bool {
        guard counted.insert(g.gameId).inserted else { return false }
        gamesPlayed += 1
        recent.append(g)
        if recent.count > Self.window { recent.removeFirst(recent.count - Self.window) }
        guard recent.count == Self.window, goodCount >= Self.goodNeeded, points >= Self.pointsNeeded else { return false }
        level += 1
        band = min(SparringLevel.bands.last!, band + 100)
        recent = []
        return true
    }

    /// Early levels are full of mistakes to punish; later ones bring stronger replies.
    static func styleWeights(level: Int) -> [(OpeningPartner.Style, Double)] {
        switch level {
        case ...1: [(.mistake, 0.45), (.common, 0.45), (.strong, 0.10)]
        case 2: [(.mistake, 0.35), (.common, 0.40), (.strong, 0.25)]
        case 3: [(.mistake, 0.25), (.common, 0.40), (.strong, 0.35)]
        default: [(.mistake, 0.15), (.common, 0.40), (.strong, 0.45)]
        }
    }

    static func rollStyle(level: Int, roll: Double = .random(in: 0..<1)) -> OpeningPartner.Style {
        var r = roll
        for (style, weight) in styleWeights(level: level) {
            r -= weight
            if r < 0 { return style }
        }
        return .common
    }
}

// MARK: - Which one to suggest

struct CourseSuggestion: Equatable {
    let course: OpeningCourse
    let reason: String

    @MainActor private static var memo: (key: [String], suggestion: CourseSuggestion)?
    /// The course moves are looked for in your first five, so there's no need to read further.
    private static let pliesRead = 10

    /// Suggests what already shows up in your games, since that's the only evidence of what suits you.
    /// Remembered until the games change: the Learn tab asks on every redraw.
    @MainActor
    static func make(from games: [ChessGame]) -> CourseSuggestion {
        let recent = Array(games.lazy.filter { $0.userColorKnown && $0.source != .sparring }.prefix(50))
        let key = recent.map { "\($0.id) \($0.userColor.rawValue)" }
        if let memo, memo.key == key { return memo.suggestion }
        let suggestion = work(out: recent)
        memo = (key, suggestion)
        return suggestion
    }

    private static func work(out games: [ChessGame]) -> CourseSuggestion {
        var played: [String: Int] = [:]
        var queenPawn = 0, white = 0
        for g in games {
            guard let pgn = PGNGame.parse(g.pgn, maxPlies: pliesRead), pgn.startPosition == .start, let first = pgn.moves.first else { continue }
            if g.userColor == .white { white += 1; if first.uci == "d2d4" { queenPawn += 1 } }
            for c in OpeningCourse.all where c.side == g.userColor && c.isPlayed(in: pgn.moves) { played[c.id, default: 0] += 1 }
        }
        if let c = OpeningCourse.all.max(by: { played[$0.id, default: 0] < played[$1.id, default: 0] }),
           let n = played[c.id], n >= 2 {
            return CourseSuggestion(course: c, reason: "You've already played it in \(n) of your recent games.")
        }
        let london = OpeningCourse.all[0]
        if white >= 4, queenPawn * 2 >= white {
            return CourseSuggestion(course: london, reason: "You usually start with 1. d4, and this is an easy way to follow it up.")
        }
        return CourseSuggestion(course: london, reason: "A good first opening: \(london.tagline.prefix(1).lowercased() + london.tagline.dropFirst())")
    }
}

// MARK: - What happened in the opening

/// Reads a finished game's analysis for how the opening went.
struct OpeningDebrief: Equatable {
    struct Moment: Equatable, Hashable {
        /// Half-move index of your move.
        let ply: Int
        let played: Move
        let best: Move
        /// True when the partner had just made a mistake and this move let it go.
        let missedChance: Bool
    }

    /// The opening is judged after ten moves each.
    static let endPly = 20
    /// At least this share of winning chances counts as coming out in good shape.
    static let goodWin = 45.0
    static let slipDrop = 10.0

    let playedOpening: Bool
    /// The partner's early moves made the opening a bad idea, so playing something else was right.
    let ruledOut: Bool
    /// Your winning chances when the opening ended, 0...100.
    let win: Double
    let moments: [Moment]
    /// Partner mistakes you made the most of.
    let punished: Int
    /// Played on from an earlier position. It never counts towards a level, and only the new moves are judged.
    let isReplay: Bool
    /// The game stopped before the opening was over, without you winning, so it proves nothing yet.
    let endedEarly: Bool

    var isGood: Bool { (playedOpening || ruledOut) && !endedEarly && win >= Self.goodWin }

    /// `fromPly`: where you took over, if the game started from a position rather than move one.
    init?(course: OpeningCourse, moves: [Move], positions: [Position], analysis a: GameAnalysis, userColor: PieceColor, won: Bool,
          fromPly: Int = 0) {
        // Picked up after the opening: there is nothing to say about it.
        guard a.fits(moves: moves), positions.count == moves.count + 1, !moves.isEmpty, fromPly < Self.endPly else { return nil }
        isReplay = fromPly > 0
        let end = min(Self.endPly, moves.count)
        playedOpening = course.isPlayed(in: moves)
        ruledOut = !playedOpening && course.wasRuledOut(in: moves, positions: positions)
        win = a.evals[end].win(for: userColor)
        endedEarly = moves.count < Self.endPly && !won
        var found: [Moment] = []
        var punished = 0
        for ply in fromPly..<max(fromPly, end) where positions[ply].turn == userColor {
            let gave = a.evals[ply].win(for: userColor) - a.evals[ply + 1].win(for: userColor)
            // `fromPly` is your first move, so a mistake just before it was already on the board.
            let gift = ply > 0 ? a.evals[ply].win(for: userColor) - a.evals[ply - 1].win(for: userColor) : 0
            let chance = gift >= OpeningPartner.mistakeDrop
            // Handing back half of a gift is a miss, even if you're still fine.
            // It has to be more than the puzzle forgives, or your own move would solve it.
            let missed = chance && gave >= gift / 2 && gave > PuzzleController.equivalentWinDrop
            if gave >= Self.slipDrop || missed, let uci = a.best[ply], let best = Move(uci: uci), best != moves[ply] {
                found.append(Moment(ply: ply, played: moves[ply], best: best, missedChance: chance))
            } else if chance, gave <= OpeningCourse.soundDrop { punished += 1 }
        }
        moments = found
        self.punished = punished
    }
}
