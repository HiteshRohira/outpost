import Foundation

enum WinMath {
    /// Lichess win% model: 50 + 50·(2/(1+e^(−0.00368208·cp)) − 1).
    static func winPercent(cp: Double) -> Double {
        let c = max(-1500, min(1500, cp))
        return 50 + 50 * (2 / (1 + exp(-0.00368208 * c)) - 1)
    }

    /// Move accuracy from the mover's win% drop.
    static func accuracy(winDrop: Double) -> Double {
        let a = 103.1668 * exp(-0.04354 * max(0, winDrop)) - 3.1669
        return min(100, max(0, a))
    }

    static func classify(winDrop: Double) -> MoveClass {
        if winDrop >= 30 { return .blunder }
        if winDrop >= 20 { return .mistake }
        if winDrop >= 10 { return .inaccuracy }
        return .good
    }

    static func mean(_ xs: [Double]) -> Double {
        xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count)
    }

    /// Per-move classes and accuracies from position evals (count = moves + 1).
    static func grade(moves: [Move], positions: [Position], evals: [Eval], best: [String?])
        -> (classes: [MoveClass], accuracies: [Double], white: Double, black: Double) {
        var classes: [MoveClass] = []
        var accs: [Double] = []
        var w: [Double] = [], b: [Double] = []
        for (i, m) in moves.enumerated() where i + 1 < evals.count {
            let mover = positions[i].turn
            let before = evals[i].win(for: mover)
            let after = evals[i + 1].win(for: mover)
            let drop = max(0, before - after)
            let isBest = best[i] == m.uci
            let cls: MoveClass = isBest ? .best : classify(winDrop: drop)
            let acc = isBest ? 100 : accuracy(winDrop: drop)
            classes.append(cls)
            accs.append(acc)
            if mover == .white { w.append(acc) } else { b.append(acc) }
        }
        return (classes, accs, mean(w), mean(b))
    }
}

// MARK: - Motifs

enum MotifDetector {
    struct Result: Equatable {
        let motif: Motif
        let why: String
    }

    /// Piece value for comparisons; `PieceKind.king.value` is 0, which would make a king
    /// "cheaper" than everything it attacks.
    static func worth(_ kind: PieceKind) -> Int { kind == .king ? 1000 : kind.value }

    static func isValuableTarget(_ target: Piece, on sq: Square, attackerValue: Int, in pos: Position) -> Bool {
        if target.kind == .king { return true }
        if target.kind.value > attackerValue { return true }
        let undefended = pos.attackers(of: sq, by: target.color).isEmpty
        return undefended && target.kind != .pawn
    }

    /// `mateIn`: mate distance for the side to move from the engine (positive = it mates).
    static func detect(position p: Position, best m: Move, mateIn: Int?, winAfterBest: Double) -> Result {
        let san = p.san(m)
        let us = p.turn, them = us.opposite
        let next = p.applying(m)

        if next.isCheckmate || mateIn == 1 {
            return Result(motif: .mateIn1, why: "\(san) is checkmate.")
        }
        if let n = mateIn, n > 0 {
            if n == 2 { return Result(motif: .mateIn2, why: "\(san) forces mate in 2.") }
            return Result(motif: .mate, why: "\(san) starts a mate in \(n).")
        }

        // Wins an undefended piece.
        if let captured = p.capturedPiece(m), captured.kind != .king,
           next.attackers(of: m.to, by: them).isEmpty {
            return Result(motif: .hangingPiece, why: "\(san) wins a free \(captured.kind.name).")
        }

        // Fork: the moved piece hits 2+ valuable or undefended targets.
        if let mover = next[m.to] {
            let targets = next.attackedSquares(from: m.to).compactMap { s -> (Square, Piece)? in
                guard let t = next[s], t.color == them,
                      isValuableTarget(t, on: s, attackerValue: worth(mover.kind), in: next) else { return nil }
                return (s, t)
            }
            if targets.count >= 2 {
                let names = targets.sorted { rank($0.1) > rank($1.1) }.prefix(2).map { $0.1.kind.name }
                return Result(motif: .fork, why: "\(san) attacks the \(names[0]) and \(names[1]) at once.")
            }
        }

        // Discovered attack: another slider gains a valuable target.
        for s in Square.all where s != m.to {
            guard let slider = next[s], slider.color == us,
                  [.bishop, .rook, .queen].contains(slider.kind) else { continue }
            let before = Set(p.attackedSquares(from: s))
            for t in next.attackedSquares(from: s) where !before.contains(t) {
                guard let target = next[t], target.color == them,
                      isValuableTarget(target, on: t, attackerValue: worth(slider.kind), in: next) else { continue }
                // The line must run through the square the moved piece left.
                guard onLine(from: s, to: t, through: m.from) else { continue }
                return Result(motif: .discoveredAttack, why: "\(san) uncovers an attack on the \(target.kind.name).")
            }
        }

        if let captured = p.capturedPiece(m), let mover = p[m.from], captured.kind.value > worth(mover.kind) {
            return Result(motif: .generic, why: "\(san) wins material.")
        }
        if winAfterBest >= 65 { return Result(motif: .generic, why: "\(san) kept your advantage.") }
        if winAfterBest >= 35 { return Result(motif: .generic, why: "\(san) kept the game level.") }
        return Result(motif: .generic, why: "\(san) was the best defense.")
    }

    private static func rank(_ p: Piece) -> Int { worth(p.kind) }

    /// True when `mid` lies strictly between `a` and `b` on a straight line.
    static func onLine(from a: Square, to b: Square, through mid: Square) -> Bool {
        let df = b.file - a.file, dr = b.rank - a.rank
        guard df == 0 || dr == 0 || abs(df) == abs(dr) else { return false }
        let sf = df.signum(), sr = dr.signum()
        var cur = a.offset(sf, sr)
        while let c = cur, c != b {
            if c == mid { return true }
            cur = c.offset(sf, sr)
        }
        return false
    }

    /// One line on what the opponent's best reply does, when it's a capture or mate.
    static func refutation(after userMove: Move, in p: Position, reply: Move?, replyMateIn: Int?) -> String? {
        let userSAN = p.san(userMove)
        let next = p.applying(userMove)
        guard let reply, next.isLegal(reply) else { return nil }
        let replySAN = next.san(reply)
        if next.applying(reply).isCheckmate || replyMateIn == 1 {
            return "After \(userSAN), \(replySAN) is mate."
        }
        if let n = replyMateIn, n > 0 {
            return "After \(userSAN), they mate in \(n)."
        }
        if let captured = next.capturedPiece(reply), captured.kind != .king {
            return "After \(userSAN), \(replySAN) takes your \(captured.kind.name)."
        }
        return nil
    }
}

// MARK: - Personal puzzles

enum PersonalPuzzle {
    static func make(from moment: KeyMoment, game: ChessGame, positions: [Position], moves: [Move], rating: Int) -> Puzzle? {
        let ply = moment.ply
        guard ply < positions.count else { return nil }
        let themes = moment.motif.theme.map { [$0] } ?? []
        // For forced mates up to 3, keep the whole line so the solver finishes the mate.
        var solution = [moment.best]
        var alternatives = moment.alternatives
        if [.mateIn2, .mate].contains(moment.motif) {
            let n = moment.line.count
            if n >= 3, n % 2 == 1, n <= 5, lineIsLegal(moment.line, from: positions[ply]) {
                solution = moment.line
                alternatives = []
            }
        }
        let id = "game-\(game.id)-\(ply)"
        if ply >= 1 {
            return Puzzle(id: id, fen: positions[ply - 1].fen, moves: [moves[ply - 1].uci] + solution,
                          rating: rating, themes: themes, hasSetupMove: true, alternatives: alternatives)
        }
        return Puzzle(id: id, fen: positions[ply].fen, moves: solution, rating: rating, themes: themes,
                      hasSetupMove: false, alternatives: alternatives)
    }

    static func lineIsLegal(_ line: [String], from start: Position) -> Bool {
        var p = start
        for u in line {
            guard let m = Move(uci: u), p.isLegal(m) else { return false }
            p = p.applying(m)
        }
        return p.isCheckmate
    }
}

// MARK: - Phase classification

enum PhaseAnalyzer {
    /// Non-pawn, non-king material points on the board for `color` (full army = 31).
    static func nonPawnMaterial(in position: Position, for color: PieceColor) -> Int {
        var total = 0
        for piece in position.board {
            guard let p = piece, p.color == color, p.kind != .pawn, p.kind != .king else { continue }
            total += p.kind.value
        }
        return total
    }

    /// Classifies ply `ply` (where `position` is the board before move `ply`) into Opening, Middlegame, or Endgame.
    static func phase(at ply: Int, position: Position, bookPlyCount: Int) -> GamePhase {
        let whiteMat = nonPawnMaterial(in: position, for: .white)
        let blackMat = nonPawnMaterial(in: position, for: .black)
        if whiteMat <= 13 && blackMat <= 13 {
            return .endgame
        }
        if ply < bookPlyCount || (ply < 20 && whiteMat >= 26 && blackMat >= 26) {
            return .opening
        }
        return .middlegame
    }

    /// Classifies every move in a game (count == `moveCount`).
    static func phases(positions: [Position], moveCount: Int, bookPlyCount: Int) -> [GamePhase] {
        let count = min(moveCount, positions.count)
        return (0..<count).map { ply in
            phase(at: ply, position: positions[ply], bookPlyCount: bookPlyCount)
        }
    }

    /// Computes Opening / Middlegame / Endgame accuracy and error counts for `userColor`
    /// directly from any `GameAnalysis`, including previously cached analyses.
    static func stats(moves: [Move], positions: [Position], analysis: GameAnalysis,
                      userColor: PieceColor, bookPlyCount: Int, fromPly: Int = 0) -> [GamePhase: PhaseStats] {
        var out: [GamePhase: PhaseStats] = [
            .opening: PhaseStats(),
            .middlegame: PhaseStats(),
            .endgame: PhaseStats(),
        ]
        let count = min(moves.count, min(analysis.classes.count, positions.count))
        for i in 0..<count {
            guard i >= fromPly, positions[i].turn == userColor else { continue }
            let ph = phase(at: i, position: positions[i], bookPlyCount: bookPlyCount)
            var s = out[ph] ?? PhaseStats()
            s.moveCount += 1
            let acc: Double
            if i < analysis.accuracies.count {
                acc = analysis.accuracies[i]
            } else if i + 1 < analysis.evals.count {
                let before = analysis.evals[i].win(for: userColor)
                let after = analysis.evals[i + 1].win(for: userColor)
                let isBest = (i < analysis.best.count ? analysis.best[i] : nil) == moves[i].uci
                acc = isBest ? 100 : WinMath.accuracy(winDrop: max(0, before - after))
            } else {
                acc = 100
            }
            s.accuracySum += acc
            switch analysis.classes[i] {
            case .mistake: s.mistakes += 1
            case .blunder: s.blunders += 1
            default: break
            }
            out[ph] = s
        }
        return out
    }
}
