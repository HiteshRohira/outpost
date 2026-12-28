import Foundation
import SwiftUI

// MARK: - Games

struct GamePlayer: Codable, Hashable {
    var username: String
    var rating: Int?
    /// chess.com result code ("win", "resigned", "agreed", …) or "" when unknown.
    var result: String
}

enum GameResult: String, Codable {
    case win, loss, draw, unknown

    var letter: String {
        switch self {
        case .win: "W"
        case .loss: "L"
        case .draw: "D"
        case .unknown: "–"
        }
    }

    var color: Color {
        switch self {
        case .win: Theme.success
        case .loss: Theme.failure
        case .draw, .unknown: Theme.quiet
        }
    }

    var word: String {
        switch self {
        case .win: "Win"
        case .loss: "Loss"
        case .draw: "Draw"
        case .unknown: "Game"
        }
    }
}

struct ChessGame: Codable, Hashable, Identifiable {
    enum Source: String, Codable { case chesscom, pasted, sparring }

    let id: String
    var url: String?
    var pgn: String
    var endTime: Date
    var timeClass: String
    var white: GamePlayer
    var black: GamePlayer
    var userColor: PieceColor
    /// False when the user's side was guessed (pasted PGN with unknown names).
    var userColorKnown: Bool
    var source: Source
    var analysis: GameAnalysis?
    /// Set for sparring games played as part of an opening course.
    var course: String? = nil
    var courseLevel: Int? = nil
    /// Set when the game was picked up from an earlier position: the first half-move played this time.
    var fromPly: Int? = nil
    /// Set when you asked for a hint or took a move back during an opening round.
    var helped: Bool? = nil

    /// An opening round: the first twelve moves of a game, usually without a result.
    var isRound: Bool { course != nil && fromPly == nil && (result == .unknown || (parsed?.moves.count ?? 0) <= OpeningDebrief.roundPly) }

    var user: GamePlayer { userColor == .white ? white : black }
    var opponent: GamePlayer { userColor == .white ? black : white }

    var result: GameResult {
        let me = user.result.lowercased(), them = opponent.result.lowercased()
        if me == "win" { return .win }
        if them == "win" { return .loss }
        if me.isEmpty && them.isEmpty { return .unknown }
        let draws: Set<String> = ["agreed", "repetition", "stalemate", "insufficient", "50move", "timevsinsufficient", "draw"]
        if draws.contains(me) || draws.contains(them) { return .draw }
        return .unknown
    }

    var timeClassLabel: String {
        switch timeClass {
        case "bullet": "Bullet"
        case "blitz": "Blitz"
        case "rapid": "Rapid"
        case "daily": "Daily"
        case "classical": "Classical"
        case "": "Imported"
        default: timeClass.capitalized
        }
    }

    var timeClassSymbol: String {
        switch timeClass {
        case "bullet": "bolt.fill"
        case "blitz": "flame.fill"
        case "rapid": "timer"
        case "daily": "sun.max.fill"
        default: "doc.text"
        }
    }

    /// About how strong you are, on the Lichess scale Maia and the opening data use.
    var lichessElo: Int {
        if source == .sparring { return opponent.rating ?? user.rating ?? 1400 } // partners are picked to match you
        return user.rating.map(SparringLevel.lichess(fromChessCom:)) ?? 1400
    }

    /// The parsed PGN, remembered so screens that redraw often don't parse the same game again.
    var parsed: PGNGame? { ParsedPGNCache.game(for: pgn) }

    var userAccuracy: Double? { accuracy(of: userColor) }

    /// In a game played on from an earlier position, only the moves made this time count.
    /// Nil before analysis, and for a side that made no moves.
    func accuracy(of side: PieceColor) -> Double? {
        guard let a = analysis else { return nil }
        guard let from = fromPly, from > 0 else { return side == .white ? a.whiteAccuracy : a.blackAccuracy }
        // These games always start from move one, so White has the even half-moves.
        let list = a.accuracies.enumerated().filter { $0.offset >= from && ($0.offset % 2 == 0) == (side == .white) }.map(\.element)
        return list.isEmpty ? nil : list.reduce(0, +) / Double(list.count)
    }

    /// The mistakes the report talks about, in order. The analysis only looks for them among the moves made this time, so in a
    /// game picked up from an earlier position the ones that were already on the board are added here.
    /// Those have no lesson: practice gets them from the game they were first played in.
    var moments: [KeyMoment] {
        guard let a = analysis, let pgn = parsed, a.fits(moves: pgn.moves) else { return [] }
        let known = Set(a.keyMoments.map(\.ply))
        let drop = { (ply: Int) in a.evals[ply].win(for: userColor) - a.evals[ply + 1].win(for: userColor) }
        let missing = a.classes.indices
            .filter { a.classes[$0].isError && pgn.positions[$0].turn == userColor && !known.contains($0) }
            .sorted { drop($0) > drop($1) }
            .compactMap { ply -> KeyMoment? in
                let pos = pgn.positions[ply]
                guard let uci = a.best[ply], let best = Move(uci: uci), pos.isLegal(best) else { return nil }
                let found = MotifDetector.detect(position: pos, best: best, mateIn: a.evals[ply].mate(for: userColor),
                                                 winAfterBest: a.evals[ply].win(for: userColor))
                return KeyMoment(ply: ply, played: pgn.moves[ply].uci, best: uci, line: [uci], kind: a.classes[ply], motif: found.motif,
                                 why: found.why, refutation: nil, alternatives: [])
            }
        return (a.keyMoments + missing.prefix(max(0, GameAnalyzer.maxKeyMoments - a.keyMoments.count))).sorted { $0.ply < $1.ply }
    }
}

/// Keeps recently parsed games in memory, including the ones that failed to parse.
private enum ParsedPGNCache {
    private final class Box { let game: PGNGame?; init(_ g: PGNGame?) { game = g } }
    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 200
        return c
    }()

    static func game(for pgn: String) -> PGNGame? {
        let key = pgn as NSString
        if let hit = cache.object(forKey: key) { return hit.game }
        let parsed = PGNGame.parse(pgn)
        cache.setObject(Box(parsed), forKey: key)
        return parsed
    }
}

// MARK: - Phases

enum GamePhase: String, Codable, CaseIterable, Identifiable, Hashable {
    case opening
    case middlegame
    case endgame

    var id: String { rawValue }

    var title: String {
        switch self {
        case .opening: "Opening"
        case .middlegame: "Middlegame"
        case .endgame: "Endgame"
        }
    }

    var symbol: String {
        switch self {
        case .opening: "book"
        case .middlegame: "bolt.shield"
        case .endgame: "flag.checkered"
        }
    }
}

struct PhaseStats: Hashable {
    var moveCount: Int = 0
    var accuracySum: Double = 0
    var mistakes: Int = 0
    var blunders: Int = 0

    var accuracy: Double { moveCount > 0 ? accuracySum / Double(moveCount) : 0 }
    var errors: Int { mistakes + blunders }
}

// MARK: - Analysis

/// Evaluation from White's point of view.
struct Eval: Codable, Hashable {
    var cp: Int = 0
    /// Moves to mate, positive = White mates.
    var mate: Int?
    /// Set only for a final checkmate position.
    var winner: PieceColor?

    static let level = Eval()

    /// White's winning chances, 0…100.
    var whiteWin: Double {
        if let winner { return winner == .white ? 100 : 0 }
        if let mate { return mate > 0 ? 100 : 0 }
        return WinMath.winPercent(cp: Double(cp))
    }

    func win(for color: PieceColor) -> Double { color == .white ? whiteWin : 100 - whiteWin }

    /// Mate distance for `color` (positive when `color` mates).
    func mate(for color: PieceColor) -> Int? {
        guard let mate else { return nil }
        return color == .white ? mate : -mate
    }

    var label: String {
        if let winner { return winner == .white ? "1-0" : "0-1" }
        if let mate { return mate > 0 ? "M\(mate)" : "-M\(-mate)" }
        let v = Double(cp) / 100
        if abs(v) < 0.05 { return "0.0" }
        return String(format: "%+.1f", v)
    }
}

enum MoveClass: String, Codable {
    case best, good, inaccuracy, mistake, blunder

    var color: Color {
        switch self {
        case .best: Theme.success
        case .good: Theme.quiet
        case .inaccuracy: Theme.warning
        case .mistake, .blunder: Theme.failure
        }
    }

    var label: String {
        switch self {
        case .best: "Best"
        case .good: "Good"
        case .inaccuracy: "Inaccuracy"
        case .mistake: "Mistake"
        case .blunder: "Blunder"
        }
    }

    var symbol: String? {
        switch self {
        case .inaccuracy: "?!"
        case .mistake: "?"
        case .blunder: "??"
        default: nil
        }
    }

    var isError: Bool { self == .mistake || self == .blunder }
}

enum Motif: String, Codable {
    case mateIn1, mateIn2, mate, hangingPiece, fork, discoveredAttack, generic

    /// Lichess theme that maps to a curriculum unit.
    var theme: String? {
        switch self {
        case .mateIn1: "mateIn1"
        case .mateIn2, .mate: "mateIn2"
        case .hangingPiece: "hangingPiece"
        case .fork: "fork"
        case .discoveredAttack: "discoveredAttack"
        case .generic: nil
        }
    }

    var unit: Unit? { theme.flatMap { Curriculum.unit(forTheme: $0) } }

    var label: String {
        switch self {
        case .mateIn1: "Mate in 1"
        case .mateIn2: "Mate in 2"
        case .mate: "Forced mate"
        case .hangingPiece: "Free piece"
        case .fork: "Fork"
        case .discoveredAttack: "Discovered attack"
        case .generic: "Better move"
        }
    }
}

struct KeyMoment: Codable, Hashable, Identifiable {
    var id: Int { ply }
    /// Index of the user's move; `positions[ply]` is the position before it.
    let ply: Int
    let played: String
    let best: String
    /// Engine line from the position before the user's move, starting with `best`.
    let line: [String]
    let kind: MoveClass
    let motif: Motif
    let why: String
    var refutation: String?
    var alternatives: [String]
    /// What it teaches. Nil when it wouldn't make a fair puzzle (see `PuzzleChoice`).
    var lesson: MomentLesson? = nil
    /// Best play after the move you made, starting with their answer. Nil in games read before this was kept.
    var reply: [String]? = nil

    /// What the better move is really after, when that only shows a move later: "After Bxc6, dxc5 hits the bishop on d6, with the queen right
    /// behind it, and wins material." What exactly is won depends on their answer, so it names the idea and not a prize.
    func point(in p: Position) -> String? {
        guard !why.contains(" wins "), !why.contains("mate"),
              let won = LineReader.payoff(of: line, from: p, for: p.turn, within: 7) else { return nil }
        let moves = line.compactMap { Move(uci: $0) }, key = LineReader.setup(of: won, in: moves, from: p, for: p.turn)
        let sans = LineReader.sans(of: moves, from: p)
        guard key >= 2, sans.indices.contains(key) else { return nil }
        let hits = MoveStory.hits(moves[key], in: moves.prefix(key).reduce(p) { $0.applying($1) }).map { "\($0), and " } ?? ""
        return key == 2 ? "After \(sans[1]), \(sans[2]) \(hits)wins material." : "It leads to \(sans[key]), which \(hits)wins material."
    }
}

struct GameAnalysis: Codable, Hashable {
    /// 2: moments say whether they make a fair puzzle.
    static let currentVersion = 2

    var version = GameAnalysis.currentVersion
    var depth: Int
    /// One per position (moves.count + 1), White's view.
    var evals: [Eval]
    /// Engine best move per position (nil at game end).
    var best: [String?]
    /// One per move.
    var classes: [MoveClass]
    var accuracies: [Double]
    var whiteAccuracy: Double
    var blackAccuracy: Double
    var keyMoments: [KeyMoment]
}

// MARK: - Tolerant decoding (old or partly corrupt files keep working)

extension GamePlayer {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        username = (try? c.decode(String.self, forKey: .username)) ?? "?"
        rating = try? c.decodeIfPresent(Int.self, forKey: .rating)
        result = (try? c.decode(String.self, forKey: .result)) ?? ""
    }
}

extension ChessGame {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        pgn = try c.decode(String.self, forKey: .pgn)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        endTime = (try? c.decode(Date.self, forKey: .endTime)) ?? .distantPast
        timeClass = (try? c.decode(String.self, forKey: .timeClass)) ?? ""
        white = (try? c.decode(GamePlayer.self, forKey: .white)) ?? GamePlayer(username: "White", rating: nil, result: "")
        black = (try? c.decode(GamePlayer.self, forKey: .black)) ?? GamePlayer(username: "Black", rating: nil, result: "")
        userColor = (try? c.decode(PieceColor.self, forKey: .userColor)) ?? .white
        userColorKnown = (try? c.decode(Bool.self, forKey: .userColorKnown)) ?? false
        source = (try? c.decode(Source.self, forKey: .source)) ?? .pasted
        // A bad cached analysis just means analyzing again.
        analysis = try? c.decodeIfPresent(GameAnalysis.self, forKey: .analysis)
        course = try? c.decodeIfPresent(String.self, forKey: .course)
        courseLevel = try? c.decodeIfPresent(Int.self, forKey: .courseLevel)
        fromPly = try? c.decodeIfPresent(Int.self, forKey: .fromPly)
        helped = try? c.decodeIfPresent(Bool.self, forKey: .helped)
    }
}

extension KeyMoment {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ply = try c.decode(Int.self, forKey: .ply)
        played = try c.decode(String.self, forKey: .played)
        best = try c.decode(String.self, forKey: .best)
        line = (try? c.decode([String].self, forKey: .line)) ?? [best]
        kind = (try? c.decode(MoveClass.self, forKey: .kind)) ?? .mistake
        motif = (try? c.decode(Motif.self, forKey: .motif)) ?? .generic
        why = (try? c.decode(String.self, forKey: .why)) ?? ""
        refutation = try? c.decodeIfPresent(String.self, forKey: .refutation)
        alternatives = (try? c.decode([String].self, forKey: .alternatives)) ?? []
        lesson = try? c.decodeIfPresent(MomentLesson.self, forKey: .lesson)
        reply = try? c.decodeIfPresent([String].self, forKey: .reply)
    }
}

extension GameAnalysis {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 0
        depth = (try? c.decode(Int.self, forKey: .depth)) ?? 0
        evals = try c.decode([Eval].self, forKey: .evals)
        best = (try? c.decode([String?].self, forKey: .best)) ?? []
        classes = (try? c.decode([MoveClass].self, forKey: .classes)) ?? []
        accuracies = (try? c.decode([Double].self, forKey: .accuracies)) ?? []
        whiteAccuracy = (try? c.decode(Double.self, forKey: .whiteAccuracy)) ?? 0
        blackAccuracy = (try? c.decode(Double.self, forKey: .blackAccuracy)) ?? 0
        keyMoments = (try? c.decode([Lossy<KeyMoment>].self, forKey: .keyMoments))?.compactMap(\.value) ?? []
    }

    /// True when this cached analysis matches the game's moves.
    func fits(moves: [Move]) -> Bool {
        guard version == GameAnalysis.currentVersion,
              evals.count == moves.count + 1, best.count == moves.count + 1,
              classes.count == moves.count else { return false }
        return keyMoments.allSatisfy { $0.ply >= 0 && $0.ply < moves.count && moves[$0.ply].uci == $0.played }
    }
}
