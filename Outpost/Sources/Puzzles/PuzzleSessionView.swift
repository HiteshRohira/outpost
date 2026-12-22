import SwiftUI

/// Where a session's puzzles come from.
enum SessionSource {
    /// Adaptive practice on one unit; each puzzle is picked after the previous result.
    case practice(Unit, count: Int)
    /// A fixed list (daily mix, reviews, personal puzzles).
    case list([MixItem], title: String)
    /// 3-puzzle probe; all clean → level 3.
    case testOut(Unit)

    static let mixTitle = "Daily mix"
    /// The moves you just got wrong. Ends without a summary, straight back to the game.
    static let fixTitle = "Fix"
}

struct SessionResult: Identifiable {
    let id = UUID()
    let puzzle: Puzzle
    let context: PuzzleContext
    let score: SolveScore
    let outcome: ResultOutcome
}

struct PuzzleSessionView: View {
    let source: SessionSource
    var onClose: () -> Void
    /// Opens what comes next. Without it the summary only offers Done.
    var onNext: ((LearnFlow) -> Void)? = nil

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @State private var items: [MixItem] = []
    @State private var index = 0
    @State private var controller: PuzzleController?
    @State private var results: [SessionResult] = []
    @State private var lastOutcome: ResultOutcome?
    @State private var showSummary = false
    @State private var startRating: Double = 0
    @State private var startLevels: [String: Int] = [:]
    @State private var empty = false

    private var total: Int {
        switch source {
        case .practice(_, let count): count
        case .list(let items, _): items.count
        case .testOut: 3
        }
    }

    var body: some View {
        ZStack {
            Theme.page.ignoresSafeArea()
            if showSummary {
                SessionSummaryView(source: source, results: results, startRating: startRating,
                                   startLevels: startLevels, onDone: onClose, onMore: keepGoing, onNext: onNext)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if empty {
                EmptyStateView(symbol: "checkmark.seal", title: "Nothing here right now",
                               message: "Check back later.", actionTitle: "Close", action: onClose)
            } else if let controller, index < items.count {
                PuzzleScreen(controller: controller, item: items[index], position: index, total: total,
                             outcome: lastOutcome, onNext: next, onClose: close)
                    .id(ObjectIdentifier(controller))
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
            } else {
                ProgressView()
            }
        }
        .onAppear(perform: setup)
    }

    private func setup() {
        guard items.isEmpty, !empty else { return }
        startRating = store.state.rating
        startLevels = Dictionary(uniqueKeysWithValues: Curriculum.units.map { ($0.id, store.progress($0).level) })
        switch source {
        case .practice(let unit, _):
            if let p = store.nextPracticePuzzle(for: unit) { items = [MixItem(puzzle: p, context: .practice(unit.id))] }
        case .list(let list, _):
            items = list
        case .testOut(let unit):
            items = store.testOutPuzzles(for: unit).map { MixItem(puzzle: $0, context: .testOut(unit.id)) }
        }
        if items.isEmpty { empty = true } else { load(0) }
    }

    private func questions(for item: MixItem) -> [String] {
        let unit = item.context.unitId.flatMap { Curriculum.unit($0) } ?? item.puzzle.unit
        if item.context.themeHidden {
            return ["What checks, captures and threats do you have?", unit?.questions.first ?? "Which enemy piece is weakest?"]
        }
        return unit?.questions ?? ["What checks, captures and threats do you have?", "Which enemy piece is least defended?"]
    }

    private func load(_ i: Int) {
        let item = items[i]
        let brief = item.context.isFromUserGame ? games.brief(for: item.puzzle) : nil
        let c = PuzzleController(puzzle: item.puzzle, questions: brief?.hints ?? questions(for: item),
                                 acceptsEngineEquivalents: item.context.isFromUserGame, lead: brief?.lead, playout: brief?.playout ?? [])
        c.onFinished = { score in
            let outcome = store.record(item.puzzle, context: item.context, score: score)
            if case .list(_, let title) = source, title == SessionSource.mixTitle { store.noteMixProgress() }
            results.append(SessionResult(puzzle: item.puzzle, context: item.context, score: score, outcome: outcome))
            withAnimation(.spring(duration: 0.35)) { lastOutcome = outcome }
        }
        lastOutcome = nil
        controller = c
    }

    private func next() {
        // Only from a solved puzzle: a second tap mid-transition lands on the next, unsolved one.
        guard let c = controller, c.phase == .solved else { return }
        Haptics.tap()
        let nextIndex = index + 1
        if nextIndex >= total {
            finishSession()
            return
        }
        // One miss already decides a test-out, so don't make them finish it.
        if case .testOut = source, results.last?.score != .clean { finishSession(); return }
        if case .practice(let unit, _) = source {
            let exclude = Set(items.map(\.puzzle.id))
            if let p = store.nextPracticePuzzle(for: unit, exclude: exclude) {
                items.append(MixItem(puzzle: p, context: .practice(unit.id)))
            } else { finishSession(); return }
        }
        guard nextIndex < items.count else { finishSession(); return }
        withAnimation(.smooth(duration: 0.35)) {
            index = nextIndex
            load(nextIndex)
        }
    }

    private func finishSession() {
        switch source {
        case .practice where results.count >= 5: store.markPlan(.learn)
        case .list(_, SessionSource.mixTitle) where results.count == total: store.markPlan(.fresh)
        default: break
        }
        if case .list(_, SessionSource.fixTitle) = source { onClose(); return }
        if case .testOut(let unit) = source {
            store.applyTestOut(unit, allClean: results.count == 3 && results.allSatisfy { $0.score == .clean })
        }
        withAnimation(.smooth(duration: 0.35)) { showSummary = true }
    }

    private func close() {
        controller?.cancel()
        if results.isEmpty { onClose() } else { finishSession() }
    }

    private func keepGoing() {
        guard case .practice(let unit, _) = source else { onClose(); return }
        results = []
        items = []
        index = 0
        startRating = store.state.rating
        startLevels = Dictionary(uniqueKeysWithValues: Curriculum.units.map { ($0.id, store.progress($0).level) })
        if let p = store.nextPracticePuzzle(for: unit) {
            items = [MixItem(puzzle: p, context: .practice(unit.id))]
            load(0)
            withAnimation(.smooth) { showSummary = false }
        } else { onClose() }
    }
}

// MARK: - One puzzle on screen

/// Whose move it is above the board, the question or the explanation below it.
struct PuzzleScreen: View {
    @ObservedObject var controller: PuzzleController
    let item: MixItem
    let position: Int
    let total: Int
    let outcome: ResultOutcome?
    var showTopBar = true
    /// What to do here, when there's more to say than whose move it is.
    var task: String?
    /// Small text opposite the side to move. Says where the puzzle is from unless something else is given.
    var corner: String?
    var nextTitle: String?
    var onNext: () -> Void
    var onClose: () -> Void

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var difficulty: Difficulty = .medium

    var body: some View {
        VStack(spacing: 0) {
            if showTopBar {
                HStack(spacing: 10) {
                    CloseButton(action: onClose)
                    ProgressCapsule(value: Double(position + (controller.phase == .solved ? 1 : 0)), total: Double(max(total, 1)))
                    Text("\(position + 1) / \(total)").font(.number(.subheadline)).foregroundStyle(Theme.quiet)
                        .accessibilityLabel("Puzzle \(position + 1) of \(total)")
                }
                // The close button is wider than its cross, which lines up with everything else at 16.
                .padding(.leading, 6)
                .padding(.trailing, 16)
                .padding(.top, 4)
            }
            sideRow
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
            BoardView(model: controller.board, showCoordinates: store.state.settings.showCoordinates)
                .padding(.trailing, 8).padding(.leading, store.state.settings.showCoordinates ? 2 : 8)
                .layoutPriority(1)
            ScrollView {
                margin
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            buttons
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .animation(.smooth(duration: 0.25), value: controller.phase)
        .animation(.smooth(duration: 0.25), value: controller.hintLevel)
        .animation(.easeInOut(duration: 0.2), value: controller.feedback)
        .onAppear {
            difficulty = store.difficulty(of: item.puzzle, context: item.context)
            controller.start()
        }
    }

    private var isGuided: Bool { if case .guided = item.context { return true }; return false }
    private var isOpeningPractice: Bool { if case .openingPractice = item.context { return true }; return false }
    private var unit: Unit? { item.context.unitId.flatMap { Curriculum.unit($0) } ?? item.puzzle.unit }

    // MARK: Above the board

    /// Stays put the whole time, so you can always check whose move it is.
    private var sideRow: some View {
        HStack(spacing: 10) {
            SideDot(color: controller.solverColor)
            Text(leadingUp ? "How it got here" : "\(controller.solverColor.name) to move").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                // One line, so the board never shifts.
                .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
            Spacer(minLength: 8)
            if controller.canReplay {
                Button { Haptics.tap(); controller.replayLead() } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
                .accessibilityLabel("Show how it got here again")
            }
            if let origin { Text(origin).font(.subheadline).foregroundStyle(Theme.quiet).lineLimit(1).minimumScaleFactor(0.5) }
        }
        .accessibilityElement(children: .contain)
    }

    private var leadingUp: Bool { controller.phase == .setup && controller.lead != nil }

    private var origin: String? {
        if let corner { return corner }
        switch item.context {
        case .personal: return "From your game"
        case .openingPractice(let name): return name
        case .practice, .testOut: return difficulty.rawValue
        default: return nil
        }
    }

    // MARK: Below the board

    @ViewBuilder private var margin: some View {
        VStack(alignment: .leading, spacing: 10) {
            if controller.phase == .solved {
                HStack(spacing: 10) {
                    RoundMark(kind: controller.score.mark, size: 18).accessibilityHidden(true)
                    Text(resultTitle).font(.text(.title3, .semibold))
                        .foregroundStyle(controller.score == .failed ? Theme.failure : Theme.success)
                    Spacer(minLength: 8)
                    if let d = outcome?.ratingDelta, abs(d) >= 0.5 {
                        Text(String(format: "%+d", Int(d.rounded()))).font(.number(.headline))
                            .foregroundStyle(d >= 0 ? Theme.success : Theme.failure)
                            .accessibilityLabel("Rating \(Int(d.rounded()))")
                    }
                }
                Text(why).font(.text(.body)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                if controller.score != .clean, !isGuided, !isOpeningPractice {
                    Text("It'll come back for another try.").font(.subheadline).foregroundStyle(Theme.quiet)
                }
            } else {
                if leadingUp {
                    Text(controller.leadMove ?? " ").font(.move(.title3)).foregroundStyle(Theme.ink)
                } else if controller.checking {
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.quiet)
                        Text("Checking that one…").font(.text(.title3)).foregroundStyle(Theme.quiet)
                    }
                } else if controller.feedback == .wrong {
                    Text(controller.refusal ?? "Not that one.").font(.text(.title3, .semibold)).foregroundStyle(Theme.failure)
                        .fixedSize(horizontal: false, vertical: true)
                } else if controller.feedback == .correct {
                    Text("Yes. And now?").font(.text(.title3, .semibold)).foregroundStyle(Theme.success)
                } else if controller.coachText == nil {
                    Text(task ?? question).font(.text(.title3, .semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                if !leadingUp, let coach = controller.coachText { CoachBubble(text: coach).id(controller.hintLevel) }
            }
        }
    }

    private var question: String {
        guard item.context.isFromUserGame else { return "Find the best move." }
        return games.brief(for: item.puzzle)?.goal ?? "What's the best move here?"
    }

    private var resultTitle: String {
        switch controller.score {
        case .clean: controller.engineChoice == nil ? "That's it." : "Just as good."
        case .assisted: "Solved with a hint."
        case .failed: "Solved after a miss."
        }
    }

    /// Why the answer works.
    private var why: String {
        var out: [String] = []
        if let e = controller.engineChoice, let p = item.puzzle.startPosition {
            out.append("Stockfish would play \(p.san(e)), but your move is about as strong.")
        }
        if let moment = games.moment(for: item.puzzle) {
            out.append(moment.why)
            if let r = moment.refutation { out.append(r) }
        } else if item.context == .personal || isOpeningPractice {
            if controller.engineChoice == nil, let p = item.puzzle.startPosition, let m = Move(uci: item.puzzle.moves[item.puzzle.firstSolverPly]) {
                out.append(item.puzzle.id.hasPrefix("open-") || games.game(ofPuzzle: item.puzzle.id)?.course != nil ? "\(p.san(m)) is sound, and what people usually play here." : "\(p.san(m)) was better.")
            }
        } else {
            out.append(MoveDescriber.explain(item.puzzle))
            if item.context.themeHidden || controller.score != .clean, let unit { out.append(item.context.themeHidden ? "The idea: \(unit.title.lowercased())." : unit.keyIdea) }
        }
        return out.joined(separator: " ")
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        if controller.phase == .solved {
            Button(nextTitle ?? (position + 1 >= total ? "Finish" : "Next"), action: onNext).buttonStyle(PrimaryButtonStyle())
        } else if leadingUp {
            Button("Skip to the puzzle") { controller.skipLead() }.buttonStyle(SecondaryButtonStyle())
        } else {
            HStack(spacing: 10) {
                Button { controller.advanceHint() } label: {
                    HStack(spacing: 8) {
                        // Small, so this button is as tall as the one next to it. Large text needs the room.
                        if !typeSize.isAccessibilitySize { Image(systemName: "lightbulb").imageScale(.small).accessibilityHidden(true) }
                        Text(hintTitle)
                    }
                }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(!controller.canHint)
                if controller.hintLevel >= 1, controller.hintLevel < 3 {
                    Button("Show the move") { controller.showMove() }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(!controller.canHint)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    private var hintTitle: String {
        switch controller.hintLevel {
        case 0: "Hint"
        case 1, 2: "Another hint"
        case 3: "Show the move"
        default: "Play the arrow"
        }
    }
}

private extension SolveScore {
    var mark: RoundMark.Kind {
        switch self {
        case .clean: .good
        case .assisted: .helped
        case .failed: .slip
        }
    }
}

// MARK: - Summary

struct SessionSummaryView: View {
    let source: SessionSource
    let results: [SessionResult]
    let startRating: Double
    let startLevels: [String: Int]
    var onDone: () -> Void
    var onMore: () -> Void
    var onNext: ((LearnFlow) -> Void)?

    @EnvironmentObject private var store: Store
    private var clean: Int { results.filter { $0.score == .clean }.count }

    private var changedUnits: [(Unit, Int, Int)] {
        Curriculum.units.compactMap { u in
            let before = startLevels[u.id] ?? 0
            let after = store.progress(u).level
            return before != after ? (u, before, after) : nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(headline).font(.text(.title, .semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                        if !results.isEmpty {
                            Text("\(clean) of \(results.count) right the first time.").font(.text(.body)).foregroundStyle(Theme.quiet)
                        }
                    }
                    .padding(.top, 48)
                    if !results.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 18, maximum: 18), spacing: 8)], alignment: .leading, spacing: 8) {
                            ForEach(results) { RoundMark(kind: $0.score.mark, size: 18) }
                        }
                        .accessibilityHidden(true)
                    }
                    if let left { Text(left).font(.text(.body)).foregroundStyle(Theme.ink) }
                    VStack(spacing: 0) {
                        let delta = store.state.rating - startRating
                        if abs(delta) >= 1, results.contains(where: { !$0.context.isFromUserGame }) {
                            statRow(text: "Puzzle rating", value: "\(Int(store.state.rating.rounded()))", detail: String(format: "%+d", Int(delta.rounded())), good: delta >= 0)
                        }
                        ForEach(changedUnits, id: \.0.id) { u, before, after in
                            HStack(spacing: 10) {
                                Text(u.title).font(.text(.body)).foregroundStyle(Theme.ink)
                                Spacer(minLength: 0)
                                LevelDots(level: after, size: 8)
                                Text(after > before ? Curriculum.levelNames[after] : "Slipped")
                                    .font(.subheadline)
                                    .foregroundStyle(after > before ? Theme.success : Theme.failure)
                            }
                            .row()
                        }
                    }
                    if case .testOut(let u) = source {
                        Text(store.progress(u).level >= 3 ? "That counts as knowing it. On to the next one."
                             : clean < results.count ? "Skipping a unit takes 3 first-try solves, so it ends at the first miss." : "Skipping a unit takes 3 first-try solves.")
                            .font(.subheadline).foregroundStyle(Theme.quiet)
                    }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 6) {
                if let onNext, let next = store.nextStep(after: source) {
                    Button("Done", action: onDone).buttonStyle(PrimaryButtonStyle())
                    Button(next.title) { onNext(next.flow) }.buttonStyle(QuietButtonStyle())
                } else if case .practice(let u, _) = source {
                    if let left = Mastery.towardSolid(store.progress(u)) {
                        Text(left + ".").font(.subheadline).foregroundStyle(Theme.quiet).padding(.bottom, 8)
                    }
                    Button("Keep going", action: onMore).buttonStyle(PrimaryButtonStyle())
                    Button("Done", action: onDone).buttonStyle(QuietButtonStyle())
                } else {
                    Button("Done", action: onDone).buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .onAppear { if changedUnits.contains(where: { $0.2 > $0.1 }) { Haptics.success() } }
    }

    private var total: Int {
        switch source {
        case .practice(_, let count): count
        case .list(let items, _): items.count
        case .testOut: 3
        }
    }

    private var isMix: Bool { if case .list(_, SessionSource.mixTitle) = source { return true }; return false }

    /// What's still open today, when you stopped partway through the mix.
    private var left: String? {
        let n = Store.mixGoal - store.mixDoneToday
        guard isMix, n > 0 else { return nil }
        return "\(n) left today. They'll be on Today when you want them."
    }

    private var headline: String {
        let r = Double(clean) / Double(max(results.count, 1))
        if case .testOut(let u) = source { return store.progress(u).level >= 3 ? "You know this" : "Not yet" }
        // Stopping early is fine, but it isn't something to cheer about.
        if results.count < total { return "Stopped at \(results.count) of \(total)" }
        if r >= 0.9 { return "Sharp work" }
        if r >= 0.7 { return "Solid session" }
        return "Good practice"
    }

    private func statRow(text: String, value: String, detail: String, good: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(text).font(.text(.body)).foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
            Text(verbatim: value).font(.number(.body, .semibold)).foregroundStyle(Theme.ink)
            Text(detail).font(.number(.subheadline)).foregroundStyle(good ? Theme.success : Theme.failure)
        }
        .row()
    }
}
