import Foundation

/// Runs Stockfish over a game and turns the evals into a `GameAnalysis`.
@MainActor
final class GameAnalyzer: ObservableObject {
    enum Phase: Equatable { case idle, running, failed, done }

    @Published private(set) var progress: Double = 0
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var estimatedRemainingSeconds: Double?
    @Published private(set) var activeLevel: AnalysisLevel = .balanced

    nonisolated static let depth = 12
    nonisolated static let maxKeyMoments = 5
    /// Mistakes looked at again. A few more than are shown, since some turn out to teach nothing.
    nonisolated static let maxChecked = 7

    /// Analyzes `game`. Returns nil if cancelled or the engine failed.
    /// Bumped per run, so a cancelled run that unwinds late can't overwrite a newer run's state.
    private var runId = 0

    func run(game: ChessGame, level: AnalysisLevel = .balanced, benchmarkMsPerMove: Double? = nil) async -> GameAnalysis? {
        runId += 1
        let myRun = runId
        guard let pgn = game.parsed, !pgn.moves.isEmpty else { phase = .failed; return nil }
        activeLevel = level
        phase = .running
        progress = 0
        let initialEstimate = level.estimatedSeconds(plies: pgn.moves.count, benchmarkMsPerMove: benchmarkMsPerMove)
        estimatedRemainingSeconds = initialEstimate
        let startedAt = ContinuousClock.now

        let result = await Self.analyze(moves: pgn.moves, positions: pgn.positions, userColor: game.userColor,
                                        fromPly: game.fromPly ?? 0, elo: game.lichessElo, level: level) { [weak self] p in
            guard let self, self.runId == myRun else { return }
            self.progress = p
            let elapsed = startedAt.duration(to: .now)
            let elapsedSec = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            if p >= 0.06, elapsedSec >= 0.5 {
                let measuredRem = elapsedSec * max(0, 1.0 - p) / p
                let priorRem = initialEstimate * max(0, 1.0 - p)
                let weight = min(1.0, p / 0.25)
                self.estimatedRemainingSeconds = weight * measuredRem + (1.0 - weight) * priorRem
            } else {
                self.estimatedRemainingSeconds = initialEstimate * max(0, 1.0 - p)
            }
        }
        guard myRun == runId else { return nil }
        estimatedRemainingSeconds = nil
        if Task.isCancelled { phase = .idle; return nil }
        phase = result == nil ? .failed : .done
        return result
    }

    /// Other first moves that are about as good as the best one. For forced mates, only moves
    /// that mate as fast (mate in 1: moves that actually mate), since mates all score ±10000 cp.
    nonisolated static func alternatives(in lines: [EngineLine], position pos: Position, best: String,
                                         played: String, bestEval: Eval) -> [String] {
        let mover = pos.turn
        let sign = mover == .white ? 1 : -1
        let bestMate = bestEval.mate(for: mover).flatMap { $0 > 0 ? $0 : nil }
        return lines.compactMap { line -> String? in
            guard let mv = line.move, mv != best, mv != played, let m = Move(uci: mv), pos.isLegal(m) else { return nil }
            if let bestMate {
                if bestMate == 1 { return pos.applying(m).isCheckmate ? mv : nil }
                guard let altMate = line.eval.mate(for: mover), altMate > 0, altMate <= bestMate else { return nil }
                return mv
            }
            if line.eval.mate != nil { return nil }
            return abs(line.eval.cp * sign - bestEval.cp * sign) <= 50 ? mv : nil
        }
    }

    /// `fromPly`: where the user took over; earlier moves are graded but never become key moments.
    /// `elo`: about how strong the user is, on Lichess, to tell which moves they could be expected to find.
    /// `gate` is awaited before each position, so background work can step aside.
    static func analyze(moves: [Move], positions: [Position], userColor: PieceColor, fromPly: Int = 0, elo: Int = 1400,
                        level: AnalysisLevel = .balanced,
                        gate: (@MainActor () async -> Void)? = nil,
                        progress: @MainActor (Double) -> Void) async -> GameAnalysis? {
        let depth = level.depth, maxMillis = level.maxMillisPerMove
        let engine = StockfishService.shared
        let n = positions.count
        var evals = [Eval](repeating: .level, count: n)
        var best = [String?](repeating: nil, count: n)
        var lines = [[String]](repeating: [], count: n)
        let extraSteps = Double(min(maxChecked, max(1, n / 20))) * 3 // the closer look at key moments
        let total = Double(n) + extraSteps
        var misses = 0

        for i in 0..<n {
            await gate?()
            if Task.isCancelled { return nil }
            let pos = positions[i]
            if pos.isCheckmate {
                evals[i] = Eval(cp: pos.turn == .white ? -10_000 : 10_000, winner: pos.turn.opposite)
            } else if pos.legalMoves.isEmpty || pos.hasInsufficientMaterial {
                evals[i] = .level
            } else {
                var res = await engine.analyse(pos, depth: depth, maxMillis: maxMillis)
                if res.isEmpty, !Task.isCancelled { res = await engine.analyse(pos, depth: depth, maxMillis: maxMillis) }
                if let top = res.first {
                    evals[i] = top.eval
                    best[i] = top.move
                    lines[i] = top.pv
                } else {
                    // One missed position shouldn't sink the whole review: carry the previous eval
                    // (no best move, so it never becomes a key moment). Give up if many fail.
                    if Task.isCancelled { return nil }
                    misses += 1
                    Log.engine.error("No engine result at ply \(i) (miss \(misses))")
                    if misses > max(2, n / 10) { return nil }
                    evals[i] = i > 0 ? evals[i - 1] : .level
                }
            }
            progress(Double(i + 1) / total)
        }

        // Key moments: the user's worst mistakes and blunders.
        var graded = WinMath.grade(moves: moves, positions: positions, evals: evals, best: best)
        func drop(_ ply: Int) -> Double { evals[ply].win(for: userColor) - evals[ply + 1].win(for: userColor) }
        let picked = graded.classes.indices
            .filter {
                $0 >= fromPly && positions[$0].turn == userColor && best[$0] != nil && best[$0] != moves[$0].uci
                    && (graded.classes[$0].isError || PuzzleChoice.pawnsLost(from: evals[$0], to: evals[$0 + 1], for: userColor) >= PuzzleChoice.bigLoss)
            }
            .sorted { drop($0) > drop($1) }.prefix(maxChecked).sorted()

        // Look at each of them again, deeper: a puzzle with a wrong answer is worse than none.
        let checkDepth = level.checkDepth, checkMillis = level.checkMillis
        var checked: [(ply: Int, evidence: PuzzleChoice.Evidence)] = []
        for (k, ply) in picked.enumerated() {
            await gate?()
            if Task.isCancelled { return nil }
            let pos = positions[ply], next = positions[ply + 1]
            let multi = await engine.analyse(pos, depth: checkDepth, multipv: 3, maxMillis: checkMillis)
            var after = EngineLine(eval: evals[ply + 1], pv: lines[ply + 1], depth: depth, multipv: 1)
            if !next.legalMoves.isEmpty, let deeper = await engine.analyse(next, depth: checkDepth, maxMillis: checkMillis).first { after = deeper }
            let threat = pos.isInCheck ? nil : await engine.analyse(pos.passing, depth: depth, maxMillis: maxMillis).first
            if Task.isCancelled { return nil }
            progress((Double(n) + extraSteps * Double(k + 1) / Double(picked.count)) / total)
            guard let top = multi.first, let bestUCI = top.move else { continue }
            evals[ply] = top.eval
            best[ply] = bestUCI
            lines[ply] = top.pv
            evals[ply + 1] = after.eval
            if let reply = after.move { best[ply + 1] = reply; lines[ply + 1] = after.pv }
            let human = await MaiaEngine.shared.predict(pos, moverElo: elo + PuzzleChoice.stretch, opponentElo: elo + PuzzleChoice.stretch)
            checked.append((ply, PuzzleChoice.Evidence(position: pos, played: moves[ply], lines: multi, after: after, threat: threat,
                                                       human: human.map { Dictionary($0.moves.map { ($0.move, $0.probability) }, uniquingKeysWith: +) })))
        }
        graded = WinMath.grade(moves: moves, positions: positions, evals: evals, best: best)

        var moments: [KeyMoment] = []
        // On a closer look some weren't mistakes after all.
        for (ply, e) in checked {
            let pos = e.position, mover = pos.turn, top = e.lines[0]
            guard let bestUCI = top.move, let bestMove = Move(uci: bestUCI) else { continue }
            let alts = alternatives(in: e.lines, position: pos, best: bestUCI, played: moves[ply].uci, bestEval: top.eval)
            let detected = MotifDetector.detect(position: pos, best: bestMove, mateIn: top.eval.mate(for: mover), winAfterBest: top.eval.win(for: mover))
            let lesson = PuzzleChoice.lesson(e)
            guard lesson != nil || graded.classes[ply].isError else { continue }
            moments.append(KeyMoment(ply: ply, played: moves[ply].uci, best: bestUCI, line: top.pv, kind: graded.classes[ply], motif: detected.motif,
                                     why: detected.motif == .generic ? why(bestMove, e, lesson: lesson) ?? detected.why : detected.why,
                                     refutation: LineReader.refutation(e.played, in: pos, answer: e.after), alternatives: alts, lesson: lesson, reply: e.after.pv))
        }
        // The ones that teach something first, then the biggest.
        moments = moments.sorted { ($0.lesson != nil ? 1 : 0, drop($0.ply)) > ($1.lesson != nil ? 1 : 0, drop($1.ply)) }
            .prefix(maxKeyMoments).sorted { $0.ply < $1.ply }
        progress(1)

        return GameAnalysis(depth: depth, evals: evals, best: best, classes: graded.classes,
                            accuracies: graded.accuracies, whiteAccuracy: graded.white,
                            blackAccuracy: graded.black, keyMoments: moments)
    }

    /// What the best move does, when it's more than "better".
    private nonisolated static func why(_ best: Move, _ e: PuzzleChoice.Evidence, lesson: MomentLesson?) -> String? {
        let p = e.position, san = p.san(best)
        if lesson?.kind == .win, let prize = lesson?.prize { return "\(san) wins \(prize)." }
        guard let threat = e.threat, let first = threat.move.flatMap({ Move(uci: $0) }),
              let loss = PuzzleChoice.danger(in: threat, from: p.passing, to: p.turn),
              // It may allow the threat and have something bigger in mind.
              PuzzleChoice.danger(in: EngineLine(eval: e.lines[0].eval, pv: Array(e.lines[0].pv.dropFirst()), depth: 0, multipv: 1),
                                  from: p.applying(best), to: p.turn, base: LineReader.balance(p, for: p.turn.opposite)) == nil else { return nil }
        return "\(san) stops \(p.passing.san(first)), which \(loss.prize.map { "wins \($0)" } ?? "leads to mate")."
    }
}
