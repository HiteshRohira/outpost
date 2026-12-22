import Foundation

/// What a position from your game teaches. Only moments that have one become puzzles; the rest stay notes in the report.
struct MomentLesson: Codable, Hashable {
    enum Kind: String, Codable {
        /// There was a short forced mate.
        case mate
        /// Something could be won.
        case win
        /// The other side had a threat you could see, and one move stopped it.
        case defend
        /// One natural move held things together, and everything else was much worse.
        case only
    }

    let kind: Kind
    /// Half-moves of the engine's line until the point of it is on the board.
    let payoff: Int
    /// What you win, or what they threaten to: "a knight", "material".
    var prize: String? = nil
    /// The move they were threatening.
    var threat: String? = nil
}

/// Decides which mistakes make fair puzzles. It asks three things, because no single number answers them all:
///
/// 1. Did it matter? A real loss of winning chances, or of a big advantage.
/// 2. Is there a point? A mate, something to win, a threat to stop, or one move that clearly beats the rest.
/// 3. Would someone like you find it? Maia knows how often people at your level play each move. An engine always has a
///    best move, but often it's one that nobody would play for reasons they could explain.
///
/// The numbers were chosen by running them over 100 Lichess games of 1300-1550 players. About three in four mistakes have
/// no clear point, however the loss is measured.
enum PuzzleChoice {
    /// Pawns of advantage lost that matter even when you're still winning. Beyond ten, one advantage is like another.
    static let bigLoss = 3.0
    static let topAdvantage = 10.0
    /// Below this the game was already gone.
    static let hopeless = 30.0
    /// Above this you're still doing well, so only a missed win is worth coming back to.
    static let stillFine = 70.0
    /// The point has to show within this many half-moves (three of your own).
    static let horizon = 5
    /// How much worse every other move must be when you're stopping a threat, and when nothing but that sets the move apart.
    static let clearGap = 10.0, onlyGap = 15.0
    /// How many players a little stronger than you must find the move. Checks and captures are easier to look for than quiet moves.
    static let forcingFindable = 0.1, quietFindable = 0.2
    static let stretch = 200

    struct Evidence {
        let position: Position
        let played: Move
        /// The best few moves, best first.
        let lines: [EngineLine]
        /// Best play after the move you made.
        let after: EngineLine
        /// What the other side would do if you could pass. Nil in check, where that makes no sense.
        let threat: EngineLine?
        /// How likely people are to play each move here. Nil when the model isn't there to ask.
        let human: [Move: Double]?
    }

    /// Pawns of advantage given up. Going from +20 to +10 counts as nothing.
    static func pawnsLost(from before: Eval, to after: Eval, for side: PieceColor) -> Double {
        func pawns(_ e: Eval) -> Double { max(-topAdvantage, min(topAdvantage, Double(side == .white ? e.cp : -e.cp) / 100)) }
        return pawns(before) - pawns(after)
    }

    static func lesson(_ e: Evidence) -> MomentLesson? {
        let p = e.position, side = p.turn
        guard let top = e.lines.first, let best = top.move.flatMap({ Move(uci: $0) }), best != e.played else { return nil }
        let before = top.eval.win(for: side), after = e.after.eval.win(for: side)
        let forcing = p.isCapture(best) || best.promotion != nil || p.applying(best).isInCheck
        guard before >= hopeless, e.human.map({ ($0[best] ?? 0) >= (forcing ? forcingFindable : quietFindable) }) ?? true else { return nil }
        let isMistake = before - after >= WinMath.mistakeDrop

        // A missed win counts even if you were still winning afterwards.
        if isMistake || pawnsLost(from: top.eval, to: e.after.eval, for: side) >= bigLoss {
            if let n = top.eval.mate(for: side), n > 0, n <= 3 { return MomentLesson(kind: .mate, payoff: 2 * n - 1) }
            if let won = LineReader.payoff(of: top.pv, from: p, for: side, within: horizon) {
                return MomentLesson(kind: .win, payoff: won.ply, prize: won.prize)
            }
        }
        // With a single legal move there's nothing to find, and with one line for several moves nothing to compare.
        guard isMistake, after < stillFine, e.lines.count > 1 else { return nil }
        let gap = before - e.lines[1].eval.win(for: side)
        if gap >= clearGap, let line = e.threat, let uci = line.move, let first = Move(uci: uci) {
            let passed = p.passing
            if passed.isCapture(first) || first.promotion != nil || passed.applying(first).isInCheck,
               let loss = danger(in: line, from: passed, to: side),
               danger(in: e.after, from: p.applying(e.played), to: side, base: LineReader.balance(p, for: side.opposite)) != nil {
                return MomentLesson(kind: .defend, payoff: 1, prize: loss.prize, threat: uci)
            }
        }
        // Without Maia there's no telling a natural move from an odd one here.
        return gap >= onlyGap && e.human != nil ? MomentLesson(kind: .only, payoff: 1) : nil
    }

    /// What `side` is about to lose in this line. `prize` is nil when it's the king.
    static func danger(in line: EngineLine, from p: Position, to side: PieceColor, base: Int? = nil) -> (prize: String?, ply: Int)? {
        if let n = line.eval.mate(for: side.opposite), n > 0, n <= 3 { return (nil, 2 * n - 1) }
        return LineReader.payoff(of: line.pv, from: p, for: side.opposite, within: horizon, base: base).map { ($0.prize, $0.ply) }
    }
}

extension Position {
    /// The same position with the other side to move.
    var passing: Position {
        var p = self
        p.turn = turn.opposite
        p.enPassant = nil
        return p
    }
}

/// Reads what an engine line comes down to.
enum LineReader {
    struct Payoff: Equatable {
        /// Half-moves until it's yours to keep.
        let ply: Int
        let gain: Int
        let captured: PieceKind?
        /// "a knight", or "material" when it's a trade that comes out ahead.
        var prize: String {
            guard let captured, captured != .pawn, gain >= captured.value else { return "material" }
            return "a \(captured.name)"
        }
    }

    static func balance(_ p: Position, for side: PieceColor) -> Int {
        p.board.reduce(0) { sum, piece in
            guard let piece else { return sum }
            return sum + (piece.color == side ? piece.kind.value : -piece.kind.value)
        }
    }

    /// When `side` comes out at least two points ahead in this line and stays there. Trades still going on don't count.
    /// `base` is the balance to compare with, normally the one at the start of the line.
    static func payoff(of line: [String], from start: Position, for side: PieceColor, within horizon: Int, base: Int? = nil) -> Payoff? {
        let base = base ?? balance(start, for: side)
        var p = start, last: Move?
        var biggest: PieceKind?
        var found: Payoff?
        /// When the count first got there. It's only believed once things settle, which can be a little later.
        var reached: Int?
        var settled = false, unsettled: Payoff?
        let moves = line.prefix(horizon + 4).compactMap { Move(uci: $0) }
        for ply in 0...moves.count {
            let next = ply < moves.count && p.isLegal(moves[ply]) ? moves[ply] : nil
            // In the middle of a trade or a check the count means nothing yet.
            let busy: Bool = if p.isInCheck { true }
                else if let next { p.isCapture(next) || next.promotion != nil }
                else { last.map { p.isAttacked($0.to, by: p.turn) } ?? false }
            let gain = balance(p, for: side) - base
            if ply > 0, gain >= 2, reached == nil, ply <= horizon { reached = ply }
            // Some lines are captures to the very end. On your own turn nothing is waiting to be taken back, so that count will do.
            if ply > 0, p.turn == side { unsettled = gain >= 2 ? reached.map { Payoff(ply: $0, gain: gain, captured: biggest) } : nil }
            if ply > 0, !busy {
                settled = true
                if gain < 2 { found = nil; reached = nil }
                else if found == nil, let reached { found = Payoff(ply: ply <= horizon ? ply : reached, gain: gain, captured: biggest) }
            }
            guard let next else { break }
            if p.turn == side, let c = p.capturedPiece(next)?.kind, c.value > (biggest?.value ?? 0) { biggest = c }
            p = p.applying(next)
            last = next
        }
        return settled ? found : unsettled
    }

    /// Why a move doesn't work, and whether their answer is worth showing on the board. `best` is how you'd stand after the right move.
    static func refusal(_ m: Move, in p: Position, answer: EngineLine, best: Eval? = nil) -> (text: String, showsReply: Bool) {
        if let concrete = refutation(m, in: p, answer: answer) { return (concrete, true) }
        let san = p.san(m), next = p.applying(m)
        guard let reply = answer.move.flatMap({ Move(uci: $0) }), next.isLegal(reply) else { return ("Not that one.", false) }
        if let best, best.win(for: p.turn) - answer.eval.win(for: p.turn) < WinMath.mistakeDrop {
            return ("\(san) is playable, but there's something clearly better.", false)
        }
        return ("After \(san), \(next.san(reply)) is a strong answer.", true)
    }

    /// What a move runs into, when it can be named: a mate, or something lost.
    static func refutation(_ m: Move, in p: Position, answer: EngineLine) -> String? {
        let san = p.san(m), next = p.applying(m), them = next.turn, horizon = PuzzleChoice.horizon
        guard let reply = answer.move.flatMap({ Move(uci: $0) }), next.isLegal(reply) else { return nil }
        let replySAN = next.san(reply)
        if let n = answer.eval.mate(for: them), n > 0 {
            return n == 1 ? "After \(san), \(replySAN) is mate." : "After \(san), \(replySAN) leads to mate in \(n)."
        }
        guard let won = payoff(of: answer.pv, from: next, for: them, within: horizon) else { return nil }
        guard let taken = p.capturedPiece(m)?.kind else { return "After \(san), \(replySAN) wins \(won.prize)." }
        let ahead = payoff(of: answer.pv, from: next, for: them, within: horizon, base: balance(p, for: them)) != nil
        return "\(san) takes a \(taken.name), but \(replySAN) wins \(won.prize)\(ahead ? "" : " back")."
    }
}

/// The moves that led to a position, so a puzzle doesn't start out of nowhere.
struct LeadIn: Equatable {
    let start: Position
    /// Up to, but not including, the last move before the puzzle, which every puzzle already plays.
    let moves: [Move]

    static let usual = 4
    static let longest = 8

    /// The last two moves each, or everything when the game has just begun. It goes further back when that would start in the middle of a trade or a check,
    /// or when a piece that matters (`focus`) got to its square a little earlier.
    static func make(ply: Int, positions: [Position], moves: [Move], focus: [Square] = []) -> LeadIn? {
        guard ply >= 2, ply <= moves.count, positions.count > ply else { return nil }
        let earliest = max(0, ply - longest)
        var start = max(0, ply - usual)
        if ply <= longest { start = 0 }
        for s in focus {
            if let j = (earliest..<ply).last(where: { moves[$0].to == s }) { start = min(start, j) }
        }
        while start > earliest, positions[start].isInCheck || positions[start - 1].isCapture(moves[start - 1]) { start -= 1 }
        return LeadIn(start: positions[start], moves: Array(moves[start..<(ply - 1)]))
    }
}

/// What to say and show around a puzzle from one of your games.
struct PuzzleBrief {
    let goal: String
    let hints: [String]
    let lead: LeadIn?
    /// The rest of the line after your move, up to the point of it. Played out once you've solved it.
    var playout: [Move] = []
}

extension GamesStore {
    func brief(for puzzle: Puzzle) -> PuzzleBrief? {
        guard let (game, ply) = source(of: puzzle.id), let pgn = game.parsed, pgn.moves.indices.contains(ply) else { return nil }
        let positions = pgn.positions, p = positions[ply]
        guard p.fen == puzzle.startPosition?.fen else { return nil }
        let you = "You played \(p.san(pgn.moves[ply]))."
        let moment = moment(for: puzzle)
        var focus: [Square] = []
        if let best = moment.flatMap({ Move(uci: $0.best) }), p.isCapture(best) { focus.append(best.to) }
        let threat = moment?.lesson?.threat.flatMap { Move(uci: $0) }
        if let threat { focus += [threat.from, threat.to] }
        let lead = LeadIn.make(ply: ply, positions: positions, moves: pgn.moves, focus: focus)
        let them = p.turn.opposite.name
        switch moment?.lesson?.kind {
        case .mate:
            return PuzzleBrief(goal: "\(you) There was a forced mate. Find it.",
                               hints: ["Which checks do you have?", "After each check, where can the king still go?"], lead: lead)
        case .win:
            let prize = moment?.lesson?.prize ?? "material"
            let line = moment?.line.prefix(moment?.lesson?.payoff ?? 1).dropFirst().compactMap { Move(uci: $0) } ?? []
            return PuzzleBrief(goal: "\(you) There was something to win. What?",
                               hints: ["What checks, captures and threats do you have?", "There's a way to win \(prize)."], lead: lead, playout: line)
        case .defend:
            let named = threat.map { "\(them) threatens \(p.passing.san($0))." } ?? "\(them) has a threat."
            return PuzzleBrief(goal: "\(you) But \(them) had a threat. How do you stop it?",
                               hints: ["If \(them) could move now, what would they play?", named], lead: lead)
        case .only:
            return PuzzleBrief(goal: "\(you) Only one move really works here. Which?",
                               hints: ["What's under attack, yours and theirs?", "Try the checks and captures first, and look at their best answer to each."], lead: lead)
        case nil:
            let early = ply < OpeningDebrief.endPly
            // In opening practice what you played can be one of the right answers.
            let wasFine = puzzle.alternatives.contains(pgn.moves[ply].uci)
            return PuzzleBrief(goal: wasFine ? "What would you play here?" : "\(you) What was better?",
                               hints: early ? ["Which move develops a piece, keeps your king safe, or fights for the center?", "What did their last move change?"]
                                   : ["What checks, captures and threats do you have?", "Which enemy piece is weakest?"], lead: lead)
        }
    }

    /// The game and half-move behind a puzzle from one of your games. Ids are `game-<gameId>-<ply>`, or `open-…` for opening practice.
    private func source(of puzzleId: String) -> (game: ChessGame, ply: Int)? {
        guard puzzleId.hasPrefix("game-") || puzzleId.hasPrefix("open-"), let dash = puzzleId.lastIndex(of: "-"),
              let ply = Int(puzzleId[puzzleId.index(after: dash)...]) else { return nil }
        let from = puzzleId.index(puzzleId.startIndex, offsetBy: 5)
        guard from < dash else { return nil }
        return game(String(puzzleId[from..<dash])).map { ($0, ply) }
    }

    func game(ofPuzzle id: String) -> ChessGame? { source(of: id)?.game }

    /// The analyzed moment behind a puzzle, if the puzzle asks for its move. Opening puzzles can ask for a more usual one.
    func moment(for puzzle: Puzzle) -> KeyMoment? {
        guard let s = source(of: puzzle.id), puzzle.moves.indices.contains(puzzle.firstSolverPly) else { return nil }
        return s.game.analysis?.keyMoments.first { $0.ply == s.ply && $0.lesson != nil && $0.best == puzzle.moves[puzzle.firstSolverPly] }
    }
}
