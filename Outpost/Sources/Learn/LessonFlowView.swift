import SwiftUI

enum MoveDescriber {
    static func sideName(_ c: PieceColor) -> String { c == .white ? "White" : "Black" }

    /// One short sentence describing what a move does.
    static func describe(_ m: Move, in pos: Position) -> String {
        let san = pos.san(m)
        let next = pos.applying(m)
        let captured = pos.capturedPiece(m)
        if next.isCheckmate { return "\(san) is checkmate." }
        if let promo = m.promotion { return "\(san) promotes to a \(promo.name)." }
        if next.isInCheck, let c = captured { return "\(san) takes the \(c.kind.name) with check." }
        if next.isInCheck {
            let targets = forkTargets(m, in: pos)
            if targets.count >= 2 { return "\(san) is check and also hits the \(targets.filter { $0 != .king }.map(\.name).first ?? "piece")." }
            return "\(san) is check. The king must answer it."
        }
        if let c = captured { return "\(san) takes the \(c.kind.name)." }
        let targets = forkTargets(m, in: pos)
        if targets.count >= 2 { return "\(san) attacks the \(targets[0].name) and the \(targets[1].name) at once." }
        return "\(san) is a quiet move. The threat comes next."
    }

    /// Why a puzzle's answer works: what the first move does and, in longer ones, what it leads to.
    static func explain(_ p: Puzzle) -> String {
        guard var pos = p.startPosition, let first = Move(uci: p.moves[p.firstSolverPly]) else { return "" }
        let opening = describe(first, in: pos)
        guard p.solverMoveCount > 1 else { return opening }
        for uci in p.moves[p.firstSolverPly..<(p.moves.count - 1)] {
            guard let m = Move(uci: uci) else { return opening }
            pos = pos.applying(m)
        }
        guard let last = Move(uci: p.moves[p.moves.count - 1]) else { return opening }
        return opening + " It ends with: " + describe(last, in: pos)
    }

    /// Enemy pieces the moved piece attacks after the move, most valuable first.
    static func forkTargets(_ m: Move, in pos: Position) -> [PieceKind] {
        let next = pos.applying(m)
        guard let mover = next[m.to] else { return [] }
        return next.attackedSquares(from: m.to)
            .compactMap { next[$0] }
            .filter { $0.color != mover.color && ($0.kind == .king || $0.kind.value >= 3) }
            .map(\.kind)
            .sorted { ($0 == .king ? 100 : $0.value) > ($1 == .king ? 100 : $1.value) }
    }
}

struct LessonFlowView: View {
    let unit: Unit
    var onFinish: (_ startPractice: Bool) -> Void

    @EnvironmentObject private var store: Store
    @State private var step = 0
    @State private var guidedControllers: [PuzzleController] = []
    @State private var lastAdvance = Date.distantPast
    // Picked once, so re-renders never reshuffle the lesson.
    @State private var examples: [Puzzle]
    @State private var workedPuzzle: Puzzle?
    @State private var guidedPuzzles: [Puzzle]

    private enum Step: Hashable { case card(Int), worked, guided(Int), done }

    init(unit: Unit, onFinish: @escaping (_ startPractice: Bool) -> Void) {
        self.unit = unit
        self.onFinish = onFinish
        let ex = PuzzleBank.shared.easiest(for: unit, count: 8, maxSolverMoves: 2)
        let pool = Array(ex.dropFirst(min(2, ex.count)))
        let worked = pool.first { $0.solverMoveCount == 2 } ?? pool.first ?? ex.first
        let used = Set(Array(ex.prefix(2)).map(\.id) + [worked?.id].compactMap { $0 })
        _examples = State(initialValue: ex)
        _workedPuzzle = State(initialValue: worked)
        _guidedPuzzles = State(initialValue: Array(ex.filter { !used.contains($0.id) }.prefix(2)))
    }

    private var steps: [Step] {
        var s: [Step] = unit.cards.indices.map { .card($0) }
        if workedPuzzle != nil { s.append(.worked) }
        s += guidedPuzzles.indices.map { .guided($0) }
        s.append(.done)
        return s
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CloseButton { onFinish(false) }
                ProgressCapsule(value: Double(step + 1), total: Double(steps.count))
            }
            .padding(.leading, 12)
            .padding(.trailing, 16)
            .padding(.top, 4)

            ZStack {
                content(steps[step])
                    .id(step)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
            }
            .frame(maxHeight: .infinity)
        }
        .page()
        // Stop pending reply / wrong-move timers so nothing fires after the lesson closes.
        .onDisappear { guidedControllers.forEach { $0.cancel() } }
        .onAppear {
            // Pick up where a lesson was left. Replays start from the top.
            if step == 0, let saved = store.state.lessonSteps[unit.id], steps.indices.contains(saved), steps[saved] != .done { step = saved }
            if guidedControllers.isEmpty {
                guidedControllers = guidedPuzzles.map { PuzzleController(puzzle: $0, questions: unit.questions, guided: true) }
            }
        }
    }

    private func advance() {
        // Ignore a second tap while the slide transition is still running.
        guard Date().timeIntervalSince(lastAdvance) > 0.5 else { return }
        lastAdvance = Date()
        Haptics.tap()
        if step + 1 < steps.count {
            if steps[step + 1] == .done {
                store.completeLesson(unit)
                // These were just shown with their answers; practice should start with fresh ones.
                store.markSeen(examples.prefix(unit.cards.count) + [workedPuzzle].compactMap { $0 })
            }
            else { store.saveLessonStep(step + 1, for: unit) }
            withAnimation(.smooth(duration: 0.35)) { step += 1 }
        }
    }

    @ViewBuilder private func content(_ s: Step) -> some View {
        switch s {
        case .card(let i):
            ConceptCardView(card: unit.cards[i], example: i < examples.count ? examples[i] : nil, onNext: advance)
        case .worked:
            if let p = workedPuzzle {
                WorkedExampleView(puzzle: p, keyIdea: unit.keyIdea, onNext: advance)
            }
        case .guided(let i):
            if i < guidedControllers.count {
                PuzzleScreen(controller: guidedControllers[i],
                             item: MixItem(id: guidedControllers[i].puzzle.id, puzzle: guidedControllers[i].puzzle, context: .guided(unit.id)),
                             position: i, total: guidedControllers.count, outcome: nil,
                             showTopBar: false, corner: "Your turn", nextTitle: "Continue",
                             onNext: advance, onClose: { onFinish(false) })
                .onAppear {
                    guidedControllers[i].onFinished = { score in
                        store.record(guidedControllers[i].puzzle, context: .guided(unit.id), score: score)
                    }
                }
            }
        case .done:
            LessonDoneView(unit: unit, onPractice: { onFinish(true) }, onLater: { onFinish(false) })
        }
    }
}

/// A page of a lesson you read: a title, text and a board, and one button that stays at the bottom.
struct LessonTextPage<Content: View>: View {
    let title: String
    let button: String
    var onNext: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(title).font(.text(.title2, .semibold)).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    content
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button(button, action: onNext).buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
    }
}

/// A page of a lesson you play on. Laid out like a puzzle, so the board keeps its size and place from one step to the next.
struct LessonBoardPage<Corner: View, Below: View, Buttons: View>: View {
    let title: String
    @ObservedObject var board: BoardModel
    var showCoordinates = true
    @ViewBuilder var corner: Corner
    @ViewBuilder var below: Below
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                corner
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            BoardView(model: board, showCoordinates: showCoordinates)
                .padding(.trailing, 8).padding(.leading, showCoordinates ? 2 : 8)
                .layoutPriority(1)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { below }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            buttons
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
    }
}

struct ConceptCardView: View {
    let card: LessonCard
    let example: Puzzle?
    var onNext: () -> Void

    var body: some View {
        LessonTextPage(title: card.title, button: "Continue", onNext: onNext) {
            Text(card.body)
                .font(.text(.body))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let example, let pos = example.startPosition, let m = Move(uci: example.moves[example.firstSolverPly]) {
                MiniBoard(position: pos, orientation: example.solverColor,
                          lastMove: example.hasSetupMove ? Move(uci: example.moves[0]) : nil,
                          arrows: [BoardArrow(from: m.from, to: m.to, color: Theme.hint)])
                    .frame(maxWidth: 430)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, -8)
                    .padding(.top, 4)
                Text(MoveDescriber.describe(m, in: pos)).font(.subheadline).foregroundStyle(Theme.quiet)
            }
        }
    }
}

struct WorkedExampleView: View {
    let puzzle: Puzzle
    let keyIdea: String
    var onNext: () -> Void

    struct Frame {
        let position: Position
        let lastMove: Move?
        let arrow: Move?
        let caption: String
    }

    @StateObject private var board = BoardModel()
    @State private var frames: [Frame] = []
    @State private var index = 0

    var body: some View {
        LessonBoardPage(title: "Worked example", board: board) {} below: {
            if index < frames.count {
                Text(frames[index].caption)
                    .font(.text(.title3))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(index)
                    .transition(.opacity)
            }
        } buttons: {
            HStack(spacing: 10) {
                Button { go(index - 1) } label: { Text(Image(systemName: "chevron.left")) }
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(width: 80)
                    .disabled(index == 0)
                    .accessibilityLabel("Back")
                Button(index + 1 >= frames.count ? "Got it" : "Next") {
                    if index + 1 >= frames.count { onNext() } else { go(index + 1) }
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .onAppear(perform: build)
    }

    private func build() {
        guard frames.isEmpty, var pos = Position(fen: puzzle.fen) else { return }
        var out: [Frame] = []
        var last: Move?
        if puzzle.hasSetupMove, let m = Move(uci: puzzle.moves[0]) {
            let san = pos.san(m)
            pos = pos.applying(m)
            last = m
            out.append(Frame(position: pos, lastMove: last, arrow: nil,
                             caption: "\(MoveDescriber.sideName(pos.turn.opposite)) just played \(san). \(MoveDescriber.sideName(pos.turn)) to move."))
        } else {
            out.append(Frame(position: pos, lastMove: nil, arrow: nil, caption: "\(MoveDescriber.sideName(pos.turn)) to move."))
        }
        let solver = pos.turn
        for i in puzzle.firstSolverPly..<puzzle.moves.count {
            guard let m = Move(uci: puzzle.moves[i]) else { break }
            if pos.turn == solver {
                out.append(Frame(position: pos, lastMove: last, arrow: m, caption: "Idea: " + MoveDescriber.describe(m, in: pos)))
                let san = pos.san(m)
                pos = pos.applying(m)
                last = m
                let isFinal = i == puzzle.moves.count - 1
                out.append(Frame(position: pos, lastMove: m, arrow: nil,
                                 caption: isFinal ? (pos.isCheckmate ? "\(san). Checkmate." : "\(san). \(keyIdea)") : "\(san)."))
            } else {
                let san = pos.san(m)
                pos = pos.applying(m)
                last = m
                out.append(Frame(position: pos, lastMove: m, arrow: nil, caption: "\(MoveDescriber.sideName(pos.turn.opposite)) replies \(san)."))
            }
        }
        frames = out
        board.orientation = solver
        board.interactive = false
        board.setPosition(out[0].position, lastMove: out[0].lastMove)
    }

    private func go(_ i: Int) {
        guard i >= 0, i < frames.count else { return }
        Haptics.tap()
        let f = frames[i]
        let forward = i == index + 1
        withAnimation(.easeInOut(duration: 0.2)) { index = i }
        if forward, f.lastMove != nil, f.lastMove != frames[i - 1].lastMove {
            board.transition(to: f.position, lastMove: f.lastMove)
        } else {
            board.setPosition(f.position, lastMove: f.lastMove)
        }
        board.arrows = f.arrow.map { [BoardArrow(from: $0.from, to: $0.to, color: Theme.hint)] } ?? []
    }
}

/// How a lesson ends: what you reached, and what to do with it.
struct LessonEndPage<Content: View, Buttons: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(title).font(.text(.largeTitle, .semibold)).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    content
                }
                .padding(.horizontal, 16)
                .padding(.top, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 6) { buttons }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
    }
}

struct LessonDoneView: View {
    let unit: Unit
    var onPractice: () -> Void
    var onLater: () -> Void
    @State private var shown = false

    var body: some View {
        LessonEndPage(title: "Lesson done") {
            Text("Now make it stick with practice.").font(.text(.title3)).foregroundStyle(Theme.quiet)
            HStack(spacing: 10) {
                Text(unit.title).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                LevelDots(level: shown ? 1 : 0, size: 8)
                Text("Introduced").font(.subheadline).foregroundStyle(Theme.quiet)
            }
            .row()
        } buttons: {
            Button("Start practice", action: onPractice).buttonStyle(PrimaryButtonStyle())
            Button("Later", action: onLater).buttonStyle(QuietButtonStyle())
        }
        .onAppear {
            Haptics.success()
            withAnimation(.easeOut(duration: 0.4).delay(0.1)) { shown = true }
        }
    }
}
