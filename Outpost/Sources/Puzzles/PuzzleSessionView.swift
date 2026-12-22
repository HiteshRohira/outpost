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
            Color(.systemGroupedBackground).ignoresSafeArea()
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
        if case .openingPractice = item.context {
            return [
                "Which move best develops a piece, secures your king, or fights for the center?",
                "Look at your opponent's last move: what threat or weakness does it leave?"
            ]
        }
        let unit = item.context.unitId.flatMap { Curriculum.unit($0) } ?? item.puzzle.unit
        if item.context.themeHidden || item.context == .personal {
            return ["What checks, captures and threats do you have?", unit?.questions.first ?? "Which enemy piece is weakest?"]
        }
        return unit?.questions ?? ["What checks, captures and threats do you have?", "Which enemy piece is least defended?"]
    }

    private func load(_ i: Int) {
        let item = items[i]
        let c = PuzzleController(puzzle: item.puzzle, questions: questions(for: item),
                                 acceptsEngineEquivalents: item.context.isFromUserGame)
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

struct PuzzleScreen: View {
    @ObservedObject var controller: PuzzleController
    let item: MixItem
    let position: Int
    let total: Int
    let outcome: ResultOutcome?
    var showTopBar = true
    var nextTitle: String?
    var onNext: () -> Void
    var onClose: () -> Void

    @EnvironmentObject private var store: Store
    @State private var difficulty: Difficulty = .medium

    var body: some View {
        VStack(spacing: 0) {
            if showTopBar {
                topBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
            promptRow
                .padding(.horizontal, 16)
                .frame(minHeight: 74)
            BoardView(model: controller.board, showCoordinates: store.state.settings.showCoordinates)
                .padding(.horizontal, 6)
            Spacer(minLength: 12)
            bottomArea
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
        .onAppear {
            difficulty = store.difficulty(of: item.puzzle, context: item.context)
            controller.start()
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            ProgressCapsule(value: Double(position + (controller.phase == .solved ? 1 : 0)), total: Double(max(total, 1)))
            if !item.context.isFromUserGame {
                Chip(text: difficulty.rawValue, color: difficulty.color)
            }
        }
    }

    private var isGuided: Bool { if case .guided = item.context { return true }; return false }
    private var isOpeningPractice: Bool { if case .openingPractice = item.context { return true }; return false }

    private var sideText: String { controller.solverColor == .white ? "White to move" : "Black to move" }

    private var statusText: String {
        if controller.checking { return "Checking…" }
        guard controller.phase == .solved else { return sideText }
        if controller.board.position.isCheckmate { return "Checkmate" }
        return controller.engineChoice != nil ? "Also good" : "Solved"
    }

    @ViewBuilder private var promptRow: some View {
        HStack(alignment: .center, spacing: 10) {
            if let coach = controller.coachText, controller.phase != .solved {
                CoachBubble(text: coach)
                    .transition(.asymmetric(insertion: .scale(scale: 0.9, anchor: .leading).combined(with: .opacity), removal: .opacity))
                    .id(controller.hintLevel)
            } else {
                HStack(spacing: 8) {
                    Circle()
                        .fill(controller.solverColor == .white ? Color.white : Color.black)
                        .overlay(Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1))
                        .frame(width: 14, height: 14)
                    Text(statusText)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(controller.phase == .solved ? Theme.success : .primary)
                        .contentTransition(.opacity)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if controller.checking {
                        ProgressView().controlSize(.small)
                    } else if controller.phase == .solved, controller.engineChoice != nil {
                        Text("· Arrow: Stockfish's pick")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !item.context.themeHidden, controller.phase != .solved, let u = item.context.unitId.flatMap({ Curriculum.unit($0) }) ?? item.puzzle.unit, !isGuided {
                        Text("· \(u.title)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if item.context == .personal {
                        Label("Your game", systemImage: "person.crop.circle").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    } else if case .openingPractice(let openingName) = item.context, controller.phase != .solved {
                        Text("· \(openingName)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .transition(.opacity)
            }
        }
        .animation(.spring(duration: 0.3), value: controller.hintLevel)
        .animation(.spring(duration: 0.3), value: controller.phase)
    }

    @ViewBuilder private var bottomArea: some View {
        VStack(spacing: 12) {
            if controller.phase == .solved {
                SolvedCard(score: controller.score, outcome: outcome, counts: !isGuided && !isOpeningPractice, revealUnit: item.context.themeHidden ? (item.context.unitId.flatMap { Curriculum.unit($0) } ?? item.puzzle.unit) : nil)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                Button(nextTitle ?? (position + 1 >= total ? "Finish" : "Next"), action: onNext)
                    .buttonStyle(PrimaryButtonStyle())
                    .transition(.opacity)
            } else {
                HStack(spacing: 10) {
                    if controller.feedback == .wrong {
                        Label("Not that. Try again.", systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.failure)
                            .transition(.opacity)
                    } else if controller.feedback == .correct {
                        Label("Good. Keep going.", systemImage: "checkmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.success)
                            .transition(.opacity)
                    }
                    Spacer()
                }
                .frame(height: 22)
                if controller.hintLevel < 4 {
                HStack(spacing: 10) {
                    Button { controller.advanceHint() } label: {
                        Label(hintTitle, systemImage: "lightbulb")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(!controller.canHint)
                    if controller.hintLevel >= 1, controller.hintLevel < 3 {
                        Button("Just tell me") { controller.showMove() }
                            .disabled(!controller.canHint)
                            .buttonStyle(SecondaryButtonStyle())
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .transition(.opacity)
                } else {
                    Color.clear.frame(height: 50)
                }
            }
        }
        .frame(minHeight: 130, alignment: .bottom)
        .animation(.spring(duration: 0.35), value: controller.phase)
        .animation(.easeInOut(duration: 0.2), value: controller.feedback)
        .animation(.spring(duration: 0.3), value: controller.hintLevel)
    }

    private var hintTitle: String {
        switch controller.hintLevel {
        case 0: "Hint"
        case 1, 2: "Narrow it down"
        case 3: "Show move"
        default: "Hint used"
        }
    }
}

struct SolvedCard: View {
    let score: SolveScore
    let outcome: ResultOutcome?
    var counts = true
    var revealUnit: Unit?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: score == .clean ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: 34))
                .foregroundStyle(score == .clean ? Theme.success : Theme.warning)
                .symbolEffect(.bounce, value: score == .clean)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let revealUnit {
                    Text(revealUnit.title).font(.subheadline).foregroundStyle(.secondary)
                } else if score != .clean && counts {
                    Text("It'll come back for review.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let d = outcome?.ratingDelta, abs(d) >= 0.5 {
                Text(String(format: "%+d", Int(d.rounded())))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(d >= 0 ? Theme.success : Theme.failure)
            }
        }
        .card()
    }

    private var title: String {
        switch score {
        case .clean: "Solved"
        case .assisted: "Solved with a hint"
        case .failed: "Solved after a miss"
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
    @State private var appeared = false

    private var clean: Int { results.filter { $0.score == .clean }.count }

    private var changedUnits: [(Unit, Int, Int)] {
        Curriculum.units.compactMap { u in
            let before = startLevels[u.id] ?? 0
            let after = store.progress(u).level
            return before != after ? (u, before, after) : nil
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            ZStack {
                Circle().stroke(Color(.tertiarySystemFill), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: appeared ? CGFloat(clean) / CGFloat(max(results.count, 1)) : 0)
                    .stroke(Theme.success, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    Text("\(clean)/\(results.count)").font(.system(size: 40, weight: .bold, design: .rounded))
                    Text("clean").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(width: 170, height: 170)

            Text(headline).font(.title2.bold()).multilineTextAlignment(.center)

            VStack(spacing: 10) {
                let delta = store.state.rating - startRating
                if abs(delta) >= 1, results.contains(where: { !$0.context.isFromUserGame }) {
                    statRow(symbol: "chart.line.uptrend.xyaxis", text: "Puzzle rating", value: "\(Int(store.state.rating.rounded()))", detail: String(format: "%+d", Int(delta.rounded())), good: delta >= 0)
                }
                ForEach(changedUnits, id: \.0.id) { u, before, after in
                    HStack {
                        Image(systemName: u.symbol).frame(width: 26).foregroundStyle(Theme.accent)
                        Text(u.title).font(.subheadline.weight(.medium))
                        Spacer()
                        LevelDots(level: after, size: 8)
                        Text(after > before ? Curriculum.levelNames[after] : "Weak spot")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(after > before ? Theme.accent : Theme.warning)
                    }
                    .card()
                }
                if case .testOut(let u) = source {
                    let passed = store.progress(u).level >= 3
                    Text(passed ? "Tested out. Next unit unlocked." : (clean < results.count ? "Testing out takes 3 first-try solves, so it ends at the first miss." : "Testing out takes 3 first-try solves."))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 16)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 12)

            Spacer()
            VStack(spacing: 10) {
                if let onNext, let next = store.nextStep(after: source) {
                    Button(next.title) { onNext(next.flow) }.buttonStyle(PrimaryButtonStyle())
                    Button("Done", action: onDone).buttonStyle(SecondaryButtonStyle())
                } else if case .practice(let u, _) = source {
                    if let left = Mastery.towardSolid(store.progress(u)) {
                        Text(left).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button("Keep going", action: onMore).buttonStyle(PrimaryButtonStyle())
                    Button("Done", action: onDone).buttonStyle(SecondaryButtonStyle())
                } else {
                    Button("Done", action: onDone).buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .onAppear {
            withAnimation(.spring(duration: 0.9).delay(0.15)) { appeared = true }
            if changedUnits.contains(where: { $0.2 > $0.1 }) { Haptics.success() }
        }
    }

    private var headline: String {
        let r = Double(clean) / Double(max(results.count, 1))
        if results.isEmpty { return "Session ended" }
        if case .testOut(let u) = source, store.progress(u).level < 3 { return "Not yet" }
        if r >= 0.9 { return "Sharp work" }
        if r >= 0.7 { return "Solid session" }
        return "Good practice"
    }

    private func statRow(symbol: String, text: String, value: String, detail: String, good: Bool) -> some View {
        HStack {
            Image(systemName: symbol).frame(width: 26).foregroundStyle(Theme.accent)
            Text(text).font(.subheadline.weight(.medium))
            Spacer()
            Text(value).font(.headline.monospacedDigit())
            Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(good ? Theme.success : Theme.failure)
        }
        .card()
    }
}
