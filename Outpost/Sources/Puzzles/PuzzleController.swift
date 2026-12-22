import SwiftUI

/// Runs a single puzzle on a board: setup move, step-checked solution, hint ladder.
@MainActor
final class PuzzleController: ObservableObject {
    /// `setup` plays the moves that led here.
    enum Phase: Equatable { case setup, solving, opponent, solved }

    let puzzle: Puzzle
    let board: BoardModel
    let questions: [String]
    let guided: Bool
    /// Puzzles from the user's own games list only Stockfish's top move, so on the final move any
    /// other move Stockfish rates about as good is accepted too.
    let acceptsEngineEquivalents: Bool

    @Published private(set) var phase: Phase = .setup
    @Published private(set) var hintLevel = 0          // 0 none, 1 broad, 2 narrow, 3 piece, 4 move
    @Published private(set) var wrongCount = 0
    @Published private(set) var feedback: Feedback?
    @Published private(set) var ply: Int

    var onFinished: ((SolveScore) -> Void)?

    enum Feedback: Equatable {
        case wrong
        case correct
        case solved
    }

    /// True once the learner asked for help (the guided lesson's opening prompt doesn't count).
    @Published private(set) var usedHint = false
    /// A wrong move is being shown and taken back.
    @Published private(set) var reverting = false
    /// Stockfish is checking a move that isn't the listed one.
    @Published private(set) var checking = false
    /// Set when the puzzle was solved with a different, equally good move: the listed (engine) move.
    @Published private(set) var engineChoice: Move?
    /// Why the move just tried doesn't work.
    @Published private(set) var refusal: String?
    /// The last move played while leading up to the puzzle, like "9… e6".
    @Published private(set) var leadMove: String?

    let lead: LeadIn?
    /// Shown on the board after solving: the rest of the line, up to the point of it.
    private let playout: [Move]
    private let first: Position
    /// Where you start thinking: after everything that led here.
    private let solving: Position
    private let setupMove: Move?

    /// Largest win-chance drop (percentage points) for a move to count as just as good as the best.
    /// About 50 centipawns in a level position; a 10-point drop is graded an inaccuracy.
    nonisolated static let equivalentWinDrop: Double = 5

    var score: SolveScore {
        if wrongCount > 0 { return .failed }
        if usedHint { return .assisted }
        return .clean
    }

    var canHint: Bool { phase == .solving && !reverting && !checking && hintLevel < 4 }

    var solverColor: PieceColor { puzzle.solverColor }

    /// The current coach prompt, if any.
    var coachText: String? {
        switch hintLevel {
        case 1: return questions.first
        case 2: return questions.count > 1 ? questions[1] : questions.first
        case 3: return "Look at this piece."
        case 4: return "Play the arrow."
        default: return nil
        }
    }

    private var baseHint: Int { guided && !questions.isEmpty ? 1 : 0 }
    private var started = false
    private var work: Task<Void, Never>?
    /// Stockfish's eval of the solving position, started early so checking a move is quick.
    private var bestEval: Task<Eval?, Never>?

    init(puzzle: Puzzle, questions: [String], guided: Bool = false, showCoordinates: Bool = true,
         acceptsEngineEquivalents: Bool = false, lead: LeadIn? = nil, playout: [Move] = []) {
        self.puzzle = puzzle
        self.questions = questions
        self.guided = guided
        self.acceptsEngineEquivalents = acceptsEngineEquivalents
        self.ply = puzzle.firstSolverPly
        self.lead = lead
        self.playout = playout
        let base = Position(fen: puzzle.fen) ?? .start
        first = lead?.start ?? base
        setupMove = puzzle.hasSetupMove ? puzzle.moves.first.flatMap { Move(uci: $0) } : nil
        solving = setupMove.map { base.applying($0) } ?? base
        board = BoardModel(position: first, orientation: puzzle.solverColor)
        board.interactive = false
        board.userColor = puzzle.solverColor
        board.onUserMove = { [weak self] m in self?.userMoved(m) }
        board.userMoveOutcomeSounds = false
        hintLevel = baseHint
    }

    /// Stops pending animations/timers (screen closed or moved on).
    func cancel() {
        work?.cancel()
        work = nil
        bestEval?.cancel()
        bestEval = nil
        onFinished = nil
        board.interactive = false
    }

    func start() {
        guard !started, phase == .setup else { return }
        started = true
        if acceptsEngineEquivalents {
            let pos = solving
            bestEval = Task {
                await StockfishService.shared.analyse(pos, depth: Self.checkDepth, maxMillis: Self.checkMillis).first?.eval
            }
        }
        playLead()
    }

    /// Deep enough to agree with the closer look that chose the puzzle.
    private nonisolated static let checkDepth = 16, checkMillis = 3_000

    private func playLead() {
        let moves = (lead?.moves ?? []) + (setupMove.map { [$0] } ?? [])
        guard !moves.isEmpty else { beginSolving(); return }
        work = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(550))
            for (i, m) in moves.enumerated() {
                guard let self, !Task.isCancelled else { return }
                if self.lead != nil { self.leadMove = self.board.position.numbered(m) }
                self.board.play(m, animated: true)
                // The last one is what you're answering, so it gets a moment to land.
                try? await Task.sleep(for: .milliseconds(i == moves.count - 1 ? 260 : 480))
            }
            guard let self, !Task.isCancelled else { return }
            self.beginSolving()
        }
    }

    private func beginSolving() {
        leadMove = nil
        phase = .solving
        board.interactive = true
        reapplyHintMarks()
    }

    /// Straight to the puzzle.
    func skipLead() {
        guard phase == .setup, started else { return }
        work?.cancel()
        board.setPosition(solving, lastMove: setupMove)
        beginSolving()
    }

    var canReplay: Bool { lead != nil && phase == .solving && !reverting && !checking && ply == puzzle.firstSolverPly }

    /// Shows how it got here once more.
    func replayLead() {
        guard canReplay else { return }
        phase = .setup
        board.interactive = false
        board.setPosition(first)
        playLead()
    }

    private var expected: Move? {
        guard ply < puzzle.moves.count else { return nil }
        return Move(uci: puzzle.moves[ply])
    }

    private var isLastSolverMove: Bool { ply >= puzzle.moves.count - 1 }

    private func isAccepted(_ m: Move, before: Position) -> Bool {
        if let e = expected, e == m { return true }
        // Promotion to queen vs listed; accept same from/to with queen if listed queen.
        if ply == puzzle.firstSolverPly, puzzle.alternatives.contains(m.uci) { return true }
        // Any mate on the final move is fine.
        if isLastSolverMove, before.applying(m).isCheckmate { return true }
        return false
    }

    private func userMoved(_ m: Move) {
        guard phase == .solving, !reverting, !checking else { return }
        let before = board.previousPosition ?? board.position
        clearHintMarks()
        refusal = nil
        if isAccepted(m, before: before) {
            accept()
        } else if ply == puzzle.firstSolverPly, let pending = bestEval {
            // Leave the move on the board while Stockfish weighs it against the best move.
            checking = true
            board.interactive = false
            work = Task { [weak self] in
                let best = await pending.value
                let after = before.applying(m)
                let answer = after.isCheckmate ? nil : await StockfishService.shared
                    .analyse(after, depth: Self.checkDepth, maxMillis: Self.checkMillis).first
                guard let self, !Task.isCancelled else { return }
                self.checking = false
                // Only a one-move puzzle can end with another move. A forced mate has to be played out.
                if let best, let answer, self.isLastSolverMove, best.win(for: before.turn) - answer.eval.win(for: before.turn) <= Self.equivalentWinDrop {
                    self.engineChoice = self.expected
                    self.accept()
                } else {
                    self.reject(answer.map { LineReader.refusal(m, in: before, answer: $0, best: best) }, reply: answer?.move)
                }
            }
        } else {
            reject()
        }
    }

    private func accept() {
        feedback = .correct
        ply += 1
        if ply >= puzzle.moves.count || board.position.isCheckmate {
            finish()
            return
        }
        Sounds.play(.correct, after: 0.14)
        // Opponent reply
        phase = .opponent
        board.interactive = false
        work = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            guard let self, !Task.isCancelled else { return }
            if let reply = Move(uci: self.puzzle.moves[self.ply]) { self.board.play(reply, animated: true) }
            self.ply += 1
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            if self.ply >= self.puzzle.moves.count { self.finish(); return }
            // Fresh rung for the next move: earlier hints don't leak into it.
            self.hintLevel = self.baseHint
            self.phase = .solving
            self.board.interactive = true
            if self.feedback == .correct { self.feedback = nil }
            self.reapplyHintMarks()
        }
    }

    /// `why` explains it. When their answer is worth seeing, it's played before both moves are taken back.
    private func reject(_ why: (text: String, showsReply: Bool)? = nil, reply: String? = nil) {
        wrongCount += 1
        feedback = .wrong
        reverting = true
        board.interactive = false
        Haptics.failure()
        Sounds.play(.wrong, after: 0.14)
        work = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(330))
            guard let self, !Task.isCancelled else { return }
            self.refusal = why?.text
            if let why, why.showsReply, let m = reply.flatMap({ Move(uci: $0) }), self.board.position.isLegal(m) {
                self.board.play(m, animated: true)
                try? await Task.sleep(for: .milliseconds(1_500))
                guard !Task.isCancelled else { return }
                self.board.undo(animated: true)
            } else {
                self.board.shake()
            }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self.board.undo(animated: true)
            self.reverting = false
            if self.guided || self.wrongCount >= 2 { self.advanceHint(auto: true) }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self.board.interactive = true
            self.reapplyHintMarks()
        }
    }

    private func finish() {
        phase = .solved
        board.interactive = false
        feedback = .solved
        clearHintMarks()
        // Solved another way: quietly show the move Stockfish preferred.
        if let e = engineChoice { board.arrows = [BoardArrow(from: e.from, to: e.to, color: Theme.hint)] }
        Haptics.success()
        Sounds.play(.solved, after: 0.22)
        onFinished?(score)
        if engineChoice == nil, !playout.isEmpty { showPlayout() }
    }

    /// The first move alone rarely shows why it wins, so the rest follows by itself.
    private func showPlayout() {
        work = Task { [weak self] in
            for m in self?.playout ?? [] {
                try? await Task.sleep(for: .milliseconds(900))
                guard let self, !Task.isCancelled, self.board.position.isLegal(m) else { return }
                self.board.play(m, animated: true)
            }
        }
    }

    // MARK: Hints

    /// Advance the hint ladder by one rung.
    func advanceHint(auto: Bool = false) {
        guard phase == .solving, !reverting || auto else { return }
        var next = hintLevel + 1
        if questions.isEmpty, next < 3 { next = 3 }
        guard next <= 4 else { return }
        hintLevel = next
        usedHint = true
        if !auto { Haptics.tap() }
        reapplyHintMarks()
    }

    /// "Just tell me": jump to showing the move.
    func showMove() {
        guard phase == .solving, !reverting, !checking else { return }
        hintLevel = 4
        usedHint = true
        reapplyHintMarks()
    }

    private func clearHintMarks() {
        board.pulseSquare = nil
        board.arrows = []
    }

    private func reapplyHintMarks() {
        guard phase == .solving, let e = expected else { clearHintMarks(); return }
        if hintLevel >= 4 {
            board.pulseSquare = nil
            board.arrows = [BoardArrow(from: e.from, to: e.to, color: Theme.hint)]
        } else if hintLevel == 3 {
            board.pulseSquare = e.from
            board.arrows = []
        } else {
            clearHintMarks()
        }
    }

    /// Replays the full solution from the start (after solving).
    func expectedMoveForDisplay() -> Move? { expected }
}

