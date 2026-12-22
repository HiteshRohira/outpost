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
    let excluded: Set<String>
    /// How many of your first moves decide which opening it is.
    let within: Int
    /// Winning chances that count as coming out in good shape. Some openings give White a little more from the start.
    let goodWin: Double

    init(id: String, name: String, side: PieceColor, symbol: String, tagline: String, ideas: [String], mainLine: String,
         partnerStart: [String] = [], setup: [String], defining: Set<String>, excluded: Set<String> = [], within: Int = 5,
         goodWin: Double = OpeningDebrief.goodWin) {
        self.id = id
        self.name = name
        self.side = side
        self.symbol = symbol
        self.tagline = tagline
        self.ideas = ideas
        self.mainLine = mainLine.split(separator: " ").map(String.init)
        self.partnerStart = partnerStart
        self.setup = setup
        self.defining = defining
        self.excluded = excluded
        self.within = within
        self.goodWin = goodWin
    }

    /// True if you played the moves that make this opening within your first `within` moves.
    func isPlayed(in moves: [Move]) -> Bool {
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
    func wasRuledOut(in moves: [Move], positions: [Position], data: OpeningData? = .shared) -> Bool {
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
        entry.replies.contains { $0.move.uci == uci && ($0.drop <= Self.soundDrop || $0.drop < OpeningPartner.mistakeDrop && entry.win - $0.drop >= goodWin) }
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
        let sound = entry.replies.filter { $0.drop <= Self.soundDrop && !(excluded.contains($0.move.uci) && position.fullmoveNumber <= within) }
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
    /// You had a hint or took a move back. Missing in older saves.
    var helped: Bool? = nil

    /// What the game adds towards the next level: a round you played with help is worth half.
    var credit: Double { goodOpening ? (helped == true ? 0.5 : 1) : 0 }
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

    var credit: Double { recent.reduce(0) { $0 + $1.credit } }
    var points: Double { recent.reduce(0) { $0 + $1.points } }

    /// Adds a finished, analyzed game. Returns true if it moved you up a level.
    @discardableResult
    mutating func add(_ g: CourseGame) -> Bool {
        guard counted.insert(g.gameId).inserted else { return false }
        gamesPlayed += 1
        recent.append(g)
        if recent.count > Self.window { recent.removeFirst(recent.count - Self.window) }
        guard recent.count == Self.window, credit >= Double(Self.goodNeeded), points >= Self.pointsNeeded else { return false }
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

    @MainActor private static var memo: (key: [String], suggestions: [PieceColor: CourseSuggestion])?
    /// The course moves are looked for in your first five, so there's no need to read further.
    private static let pliesRead = 10

    /// One opening to start with for each color. Suggests what already shows up in your games, since that's
    /// the only evidence of what suits you. Remembered until the games change: the Learn tab asks on every redraw.
    @MainActor
    static func make(for side: PieceColor, from games: [ChessGame]) -> CourseSuggestion {
        let recent = Array(games.lazy.filter { $0.userColorKnown && $0.source != .sparring }.prefix(50))
        let key = recent.map { "\($0.id) \($0.userColor.rawValue)" }
        if memo?.key != key {
            memo = (key, [.white: work(out: recent, side: .white), .black: work(out: recent, side: .black)])
        }
        return memo!.suggestions[side]!
    }

    private static func work(out games: [ChessGame], side: PieceColor) -> CourseSuggestion {
        var played: [String: Int] = [:]
        var queenPawn = 0, total = 0
        for g in games where g.userColor == side {
            guard let pgn = PGNGame.parse(g.pgn, maxPlies: pliesRead), pgn.startPosition == .start, let first = pgn.moves.first else { continue }
            total += 1
            if first.uci == "d2d4" { queenPawn += 1 }
            for c in OpeningCourse.all where c.side == side && c.isPlayed(in: pgn.moves) { played[c.id, default: 0] += 1 }
        }
        let options = OpeningCourse.all.filter { $0.side == side }
        if let most = options.compactMap({ played[$0.id] }).max(), most >= 2,
           // On a tie, the first in the list: it's the simpler one.
           let c = options.first(where: { played[$0.id] == most }) {
            return CourseSuggestion(course: c, reason: "You've already played it in \(most) of your recent games.")
        }
        let first = options[0]
        if side == .white, total >= 4, queenPawn * 2 >= total {
            return CourseSuggestion(course: first, reason: "You usually start with 1. d4, and this is an easy way to follow it up.")
        }
        return CourseSuggestion(course: first, reason: "A good first opening: \(first.tagline.prefix(1).lowercased() + first.tagline.dropFirst())")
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
    /// A round stops after twelve, so the last judged moves have had an answer.
    static let roundPly = 24
    /// At least this share of winning chances counts as coming out in good shape, unless the opening says otherwise.
    static let goodWin = 45.0
    static let slipDrop = 10.0

    let playedOpening: Bool
    /// The share of winning chances this opening asks for.
    let goodWin: Double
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

    var isGood: Bool { (playedOpening || ruledOut) && !endedEarly && win >= goodWin }

    /// `fromPly`: where you took over, if the game started from a position rather than move one.
    init?(course: OpeningCourse, moves: [Move], positions: [Position], analysis a: GameAnalysis, userColor: PieceColor, won: Bool,
          fromPly: Int = 0) {
        // Picked up after the opening: there is nothing to say about it.
        guard a.fits(moves: moves), positions.count == moves.count + 1, !moves.isEmpty, fromPly < Self.endPly else { return nil }
        isReplay = fromPly > 0
        let end = min(Self.endPly, moves.count)
        playedOpening = course.isPlayed(in: moves)
        goodWin = course.goodWin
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
