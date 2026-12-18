import SwiftUI

/// Runs a single puzzle on a board: setup move, step-checked solution, hint ladder.
@MainActor
final class PuzzleController: ObservableObject {
    enum Phase: Equatable { case setup, solving, opponent, solved }

    let puzzle: Puzzle
    let board: BoardModel
    let questions: [String]
    let guided: Bool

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

    var score: SolveScore {
        if wrongCount > 0 { return .failed }
        if usedHint { return .assisted }
        return .clean
    }

    var canHint: Bool { phase == .solving && !reverting && hintLevel < 4 }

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

    init(puzzle: Puzzle, questions: [String], guided: Bool = false, showCoordinates: Bool = true) {
        self.puzzle = puzzle
        self.questions = questions
        self.guided = guided
        self.ply = puzzle.firstSolverPly
        let start = Position(fen: puzzle.fen) ?? .start
        board = BoardModel(position: start, orientation: puzzle.solverColor)
        board.interactive = false
        board.userColor = puzzle.solverColor
        board.onUserMove = { [weak self] m in self?.userMoved(m) }
        hintLevel = baseHint
    }

    /// Stops pending animations/timers (screen closed or moved on).
    func cancel() {
        work?.cancel()
        work = nil
        onFinished = nil
        board.interactive = false
    }

    func start() {
        guard !started, phase == .setup else { return }
        started = true
        if puzzle.hasSetupMove, let first = puzzle.moves.first, let m = Move(uci: first) {
            work = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(550))
                guard let self, !Task.isCancelled else { return }
                self.board.play(m, animated: true)
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled else { return }
                self.phase = .solving
                self.board.interactive = true
            }
        } else {
            phase = .solving
            board.interactive = true
        }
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
        guard phase == .solving, !reverting else { return }
        let before = board.previousPosition ?? board.position
        clearHintMarks()
        if isAccepted(m, before: before) {
            feedback = .correct
            ply += 1
            if ply >= puzzle.moves.count || board.position.isCheckmate {
                finish()
                return
            }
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
        } else {
            wrongCount += 1
            feedback = .wrong
            reverting = true
            board.interactive = false
            Haptics.failure()
            work = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(330))
                guard let self, !Task.isCancelled else { return }
                self.board.shake()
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
    }

    private func finish() {
        phase = .solved
        board.interactive = false
        feedback = .solved
        clearHintMarks()
        Haptics.success()
        onFinished?(score)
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
        guard phase == .solving, !reverting else { return }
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

