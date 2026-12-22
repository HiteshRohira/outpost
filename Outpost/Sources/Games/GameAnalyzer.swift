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
                                        fromPly: game.fromPly ?? 0, level: level) { [weak self] p in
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
    /// `gate` is awaited before each position, so background work can step aside.
    static func analyze(moves: [Move], positions: [Position], userColor: PieceColor, fromPly: Int = 0,
                        level: AnalysisLevel = .balanced,
                        gate: (@MainActor () async -> Void)? = nil,
                        progress: @MainActor (Double) -> Void) async -> GameAnalysis? {
        await analyze(moves: moves, positions: positions, userColor: userColor, fromPly: fromPly,
                      depth: level.depth, maxMillis: level.maxMillisPerMove, gate: gate, progress: progress)
    }

    static func analyze(moves: [Move], positions: [Position], userColor: PieceColor, fromPly: Int = 0,
                        depth: Int = GameAnalyzer.depth,
                        maxMillis: Int = AnalysisLevel.balanced.maxMillisPerMove,
                        gate: (@MainActor () async -> Void)? = nil,
                        progress: @MainActor (Double) -> Void) async -> GameAnalysis? {
        let engine = StockfishService.shared
        let n = positions.count
        var evals = [Eval](repeating: .level, count: n)
        var best = [String?](repeating: nil, count: n)
        var lines = [[String]](repeating: [], count: n)
        let extraSteps = 3.0 // budget for the multipv pass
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

        let graded = WinMath.grade(moves: moves, positions: positions, evals: evals, best: best)

        // Key moments: the user's worst mistakes and blunders.
        var candidates: [(ply: Int, drop: Double)] = []
        for (i, cls) in graded.classes.enumerated() where i >= fromPly && cls.isError && positions[i].turn == userColor && best[i] != nil {
            let drop = evals[i].win(for: userColor) - evals[i + 1].win(for: userColor)
            candidates.append((i, drop))
        }
        let picked = candidates.sorted { $0.drop > $1.drop }.prefix(maxKeyMoments).map(\.ply).sorted()

        let multipvMillis = min(12_000, Int(Double(maxMillis) * 1.4))
        var moments: [KeyMoment] = []
        for (k, ply) in picked.enumerated() {
            if Task.isCancelled { return nil }
            let pos = positions[ply]
            guard let bestUCI = best[ply], let bestMove = Move(uci: bestUCI) else { continue }
            let mover = pos.turn
            // Other first moves within ~50 cp are also accepted in the puzzle.
            let multi = await engine.analyse(pos, depth: depth, multipv: 3, maxMillis: multipvMillis)
            if Task.isCancelled { return nil }
            let alts = alternatives(in: multi, position: pos, best: bestUCI, played: moves[ply].uci,
                                    bestEval: multi.first?.eval ?? evals[ply])
            let detected = MotifDetector.detect(position: pos, best: bestMove, mateIn: evals[ply].mate(for: mover),
                                                winAfterBest: evals[ply].win(for: mover))
            let reply = best[ply + 1].flatMap { Move(uci: $0) }
            let refutation = MotifDetector.refutation(after: moves[ply], in: pos, reply: reply,
                                                      replyMateIn: evals[ply + 1].mate(for: mover.opposite))
            moments.append(KeyMoment(ply: ply, played: moves[ply].uci, best: bestUCI,
                                     line: lines[ply].isEmpty ? [bestUCI] : lines[ply],
                                     kind: graded.classes[ply], motif: detected.motif,
                                     why: detected.motif == .generic && refutation != nil
                                        ? "\(pos.san(bestMove)) stops their threat." : detected.why,
                                     refutation: refutation, alternatives: alts))
            progress((Double(n) + extraSteps * Double(k + 1) / Double(max(1, picked.count))) / total)
        }
        progress(1)

        return GameAnalysis(depth: depth, evals: evals, best: best, classes: graded.classes,
                            accuracies: graded.accuracies, whiteAccuracy: graded.white,
                            blackAccuracy: graded.black, keyMoments: moments)
    }
}
