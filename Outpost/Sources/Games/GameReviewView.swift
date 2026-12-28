import SwiftUI
import Charts

/// Parsed game data, computed once per review.
struct ParsedGame {
    let moves: [Move]
    let positions: [Position]
    let sans: [String]
    let opening: OpeningMatch?

    init?(_ game: ChessGame) {
        guard let pgn = game.parsed, !pgn.moves.isEmpty else { return nil }
        moves = pgn.moves
        positions = pgn.positions
        sans = zip(pgn.positions, pgn.moves).map { $0.san($1) }
        opening = OpeningBook.detect(pgn: pgn)
    }

    func moveLabel(_ i: Int) -> String {
        let p = positions[i]
        return "\(p.fullmoveNumber)\(p.turn == .white ? "." : "…") \(sans[i])"
    }
}

/// One game. It asks you about your worst moves first, then shows the report: the board, the moves, and notes.
struct GameReviewView: View {
    let gameId: String

    @EnvironmentObject private var games: GamesStore
    @EnvironmentObject private var store: Store
    @StateObject private var board = BoardModel()
    @StateObject private var analyzer = GameAnalyzer()
    @State private var parsed: ParsedGame?
    @State private var ply = 0
    @State private var flow: LearnFlow?
    @State private var showNumbers = false
    @State private var invalid = false
    @State private var retry = 0
    /// Analyzing again. The old analysis stays on screen until the new one is ready.
    @State private var redoing = false
    @State private var playOn: SparringGameConfig?
    @State private var exploring: Exploration?
    /// The mistakes you're asked about before the report. Empty when there's nothing to ask, or it's done.
    @State private var questions: [Puzzle] = []
    @State private var questionIndex = 0
    @State private var controller: PuzzleController?
    @State private var opened = false

    private var game: ChessGame? { games.game(gameId) }
    /// Cached analysis, only if it matches this game's moves (else it's redone).
    private var analysis: GameAnalysis? {
        guard let a = game?.analysis, let p = parsed, a.fits(moves: p.moves) else { return nil }
        return a
    }
    /// A pasted game with names we don't know: the review can't tell your mistakes from theirs yet.
    private var needsSide: Bool { game.map { !$0.userColorKnown && $0.analysis == nil } ?? false }

    var body: some View {
        Group {
            if let game, let parsed {
                if needsSide { SideQuestion(game: game, final: parsed.positions.last ?? .start) { games.setUserColor($0, for: gameId); orient() } }
                else if let controller, questions.indices.contains(questionIndex) { asking(controller, game: game, parsed: parsed) }
                else { report(game: game, parsed: parsed) }
            } else if invalid {
                EmptyStateView(symbol: "exclamationmark.triangle", title: "Can't read this game", message: "The moves didn't parse.")
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .page()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .toolbar(.hidden, for: .tabBar) // room for the notes and their buttons
        .task(id: gameId) { setUp() }
        .task(id: analysisKey) { await analyzeIfNeeded() }
        .fullScreenCover(item: $flow) { f in LearnFlowView(flow: f, onClose: { flow = nil }, onChange: { flow = $0 }) }
        .fullScreenCover(item: $playOn) { SparringGameView(config: $0) }
        .fullScreenCover(item: $exploring) { LineExplorerView($0) }
        .task(id: "\(analysisKey)-\(controller == nil)") { await fillReplies() }
        .sensoryFeedback(.selection, trigger: ply) { _, _ in Haptics.enabled }
        .onChange(of: ply) { old, new in sync(from: old, to: new) }
        // Side switched or "Analyze again": drop the old arrows and grade marks right away.
        // Also redraws when the batch finishes this game while it's open.
        .onChange(of: analysis == nil) { _, _ in openAnalysis(); decorate() }
        .onDisappear { if playOn == nil, flow == nil { controller?.cancel() } }
    }

    private var title: String {
        guard let game else { return "Game" }
        if game.isRound, let c = OpeningCourse.course(game.course) { return c.name }
        if ["White", "Black", "?", ""].contains(game.opponent.username) { return "Imported game" }
        return game.source == .sparring ? "Free game" : game.opponent.username
    }

    private var analysisKey: String {
        "\(gameId)-\(game?.userColor.rawValue ?? "")-\(analysis == nil)-\(retry)-\(batchOnThisGame != nil)-\(redoing)-\(games.soloProgress[gameId] != nil)-\(needsSide)-\(parsed != nil)"
    }

    /// Batch analysis currently working on this game: show its progress instead of starting a second run.
    private var batchOnThisGame: GamesStore.BatchProgress? {
        guard let b = games.batchProgress, b.currentGameId == gameId else { return nil }
        return b
    }

    // MARK: Asking first

    private func asking(_ controller: PuzzleController, game: ChessGame, parsed: ParsedGame) -> some View {
        let puzzle = questions[questionIndex]
        let move = puzzle.startPosition?.fullmoveNumber ?? 1
        return PuzzleScreen(controller: controller, item: MixItem(id: puzzle.id, puzzle: puzzle, context: .personal),
                            position: questionIndex, total: questions.count, outcome: nil, showTopBar: false,
                            task: games.brief(for: puzzle).map { "Move \(move). \($0.goal)" },
                            corner: "\(questionIndex + 1) / \(questions.count)",
                            nextTitle: questionIndex + 1 < questions.count ? "Next one" : "See the whole game",
                            onNext: nextQuestion, onClose: {})
            .id(puzzle.id)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button("Skip to the report") { endQuestions() }.buttonStyle(QuietButtonStyle()).padding(.bottom, 4)
            }
    }

    private func ask(_ i: Int) {
        let p = questions[i]
        let brief = games.brief(for: p)
        let c = PuzzleController(puzzle: p, questions: brief?.hints ?? ["What checks, captures and threats do you have?"],
                                 acceptsEngineEquivalents: true, lead: brief?.lead, playout: brief?.playout ?? [])
        c.onFinished = { score in
            // A miss is worth seeing again. Positions already saved move along in their own schedule.
            if score != .clean { store.addPersonal(p, gameId: gameId) }
            if store.hasPersonal(p.id) { store.record(p, context: .personal, score: score) }
        }
        questionIndex = i
        controller = c
    }

    private func nextQuestion() {
        Haptics.tap()
        withAnimation(.smooth(duration: 0.3)) {
            if questionIndex + 1 < questions.count { ask(questionIndex + 1) } else { endQuestions() }
        }
    }

    private func endQuestions() {
        controller?.cancel()
        store.state.askedGames.insert(gameId)
        let worst = questions.first.flatMap(AutoPractice.ply(of:))
        withAnimation(.smooth(duration: 0.3)) {
            controller = nil
            questions = []
        }
        if let worst { go(worst) }
    }

    /// Once the analysis is there: ask about the worst moves the first time, and open on the worst one after that.
    private func openAnalysis() {
        guard !opened, let g = game, analysis != nil else { return }
        opened = true
        let found = AutoPractice.puzzles(from: g, rating: Int((store.state.rating / 50).rounded() * 50))
        if !store.state.askedGames.contains(gameId), !found.isEmpty {
            questions = found
            withAnimation(.smooth(duration: 0.3)) { ask(0) }
        } else if ply == 0, let worst = found.first.flatMap(AutoPractice.ply(of:)) {
            go(worst)
        }
    }

    // MARK: The report

    private func report(game: ChessGame, parsed: ParsedGame) -> some View {
        VStack(spacing: 0) {
            BoardView(model: board, showCoordinates: store.state.settings.showCoordinates)
                .padding(.trailing, 8).padding(.leading, store.state.settings.showCoordinates ? 2 : 8)
                .layoutPriority(1)
            HStack(spacing: 0) {
                stepButton("chevron.left", label: "Previous move", enabled: ply > 0) { go(ply - 1) }
                MoveRibbon(sans: parsed.sans, classes: analysis?.classes, userColor: game.userColor, first: parsed.positions[0], ply: $ply)
                stepButton("chevron.right", label: "Next move", enabled: ply < parsed.moves.count) { go(ply + 1) }
            }
            .background(alignment: .bottom) { Hairline() }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(summary(game)).font(.subheadline).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if parsed.positions[ply].outcome == nil {
                            Button("Try moves") { exploring = Exploration(position: parsed.positions[ply], game: game, elo: Int(store.state.rating)) }
                                .buttonStyle(SmallButtonStyle())
                                .accessibilityHint("Move the pieces from this position and see the best answers")
                        }
                    }
                    if let a = analysis {
                        if redoing { ownAnalysisStatus }
                        if let course = OpeningCourse.course(game.course),
                           let debrief = OpeningDebrief(course: course, moves: parsed.moves, positions: parsed.positions, analysis: a,
                                                        userColor: game.userColor, won: game.result == .win, fromPly: game.fromPly ?? 0) {
                            OpeningVerdict(course: course, debrief: debrief, positions: parsed.positions, helped: game.helped == true, onJump: { go($0) })
                        }
                        notes(game: game, parsed: parsed)
                        numbers(game: game, parsed: parsed, analysis: a)
                    } else {
                        analysisStatus
                    }
                }
                .padding(16)
                .animation(.smooth(duration: 0.35), value: analysis != nil)
            }
        }
    }

    private func summary(_ g: ChessGame) -> String {
        var parts = [g.userColor.name]
        if g.result != .unknown { parts.append(g.result.word.lowercased()) }
        if g.source != .sparring {
            parts.append(g.timeClassLabel.lowercased())
            if let r = g.opponent.rating { parts.append("against \(String(r))") }
        } else { parts.append("partner \(g.opponent.username.replacingOccurrences(of: "Sparring ", with: ""))") }
        parts.append(g.endTime.formatted(.relative(presentation: .named)))
        return parts.joined(separator: ", ")
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Theme.accent : Theme.line)
        .disabled(!enabled)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func notes(game: ChessGame, parsed: ParsedGame) -> some View {
        let moments = game.moments
        if moments.isEmpty {
            Text(game.result == .loss ? "No single big mistake. It slipped away little by little." : "No big mistakes. A clean game.").font(.text(.title2, .semibold)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: moments.count == 1 ? "The move to remember" : "Moves to remember")
                ForEach(moments) { m in
                    if parsed.moves.indices.contains(m.ply) {
                        MomentNote(moment: m, game: game, parsed: parsed, isShown: ply == m.ply,
                                   onJump: { go(m.ply) },
                                   onExplain: {
                                       go(m.ply)
                                       exploring = Exploration(moment: m, position: parsed.positions[m.ply], game: game, elo: Int(store.state.rating))
                                   },
                                   onTrain: { unit in flow = store.flow(for: unit) },
                                   onPlay: parsed.positions[0] == .start && MaiaEngine.isBundled
                                       ? { playOn = playConfig(from: m.ply, game: game, parsed: parsed) } : nil)
                    }
                }
            }
        }
    }

    private func numbers(game: ChessGame, parsed: ParsedGame, analysis a: GameAnalysis) -> some View {
        let accuracy = { (side: PieceColor) in game.accuracy(of: side).map { "\(Int($0.rounded()))%" } ?? "–" }
        let target = store.state.settings.analysisLevel
        return DisclosureGroup(isExpanded: $showNumbers) {
            VStack(alignment: .leading, spacing: 14) {
                TileRow {
                    StatTile(value: accuracy(game.userColor), label: "Your accuracy")
                    StatTile(value: accuracy(game.userColor.opposite), label: "Theirs")
                    StatTile(value: a.evals[safe: ply]?.label ?? "–", label: "This position")
                }
                EvalGraph(analysis: a, moments: game.moments, userColor: game.userColor, ply: $ply)
                Text("Higher is better for you. Drag to move through the game.").font(.footnote).foregroundStyle(Theme.quiet)
                if let from = game.fromPly, from > 0, let start = parsed.positions[safe: from] {
                    Text("Accuracy counts from move \(start.fullmoveNumber), where you picked this game up.").font(.footnote).foregroundStyle(Theme.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let opening = parsed.opening { Text(opening.name).font(.text(.subheadline)).foregroundStyle(Theme.quiet) }
                HStack {
                    Text("Read at depth \(a.depth)").font(.footnote).foregroundStyle(Theme.quiet)
                    Spacer()
                    if target.depth > a.depth, !redoing {
                        Button("Read again at \(target.depth)") { Haptics.tap(); redoing = true }.buttonStyle(SmallButtonStyle())
                    }
                }
            }
            .padding(.top, 12)
        } label: {
            Text("Numbers").font(.text(.title3, .semibold)).foregroundStyle(Theme.ink)
        }
        .row()
    }

    @ViewBuilder
    private var analysisStatus: some View {
        if let b = batchOnThisGame { reading(b.gameProgress) }
        else if let p = games.soloProgress[gameId] { reading(p) }
        else { ownAnalysisStatus }
    }

    @ViewBuilder
    private var ownAnalysisStatus: some View {
        switch analyzer.phase {
        case .failed:
            VStack(alignment: .leading, spacing: 12) {
                Text("Stockfish didn't finish.").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                Button("Try again") { retry += 1 }
                    .buttonStyle(SecondaryButtonStyle())
            }
        default:
            reading(analyzer.progress, remaining: analyzer.progress > 0 ? analyzer.estimatedRemainingSeconds : nil)
        }
    }

    private func reading(_ progress: Double, remaining: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Reading the game…").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                Group {
                    if let remaining { Text(AnalysisLevel.formatRemaining(remaining)).font(.subheadline) }
                    Text("\(Int(progress * 100))%").font(.number(.subheadline))
                }
                .foregroundStyle(Theme.quiet)
                .contentTransition(.numericText())
            }
            ProgressCapsule(value: progress * 100, total: 100)
        }
        .transition(.opacity)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if let g = game {
                    Picker("I played", selection: Binding(get: { g.userColor },
                                                         set: {
                                                             if $0 != g.userColor { store.forgetPersonal(gameId: gameId) }
                                                             games.setUserColor($0, for: gameId)
                                                             orient()
                                                         })) {
                        Text("I played White").tag(PieceColor.white)
                        Text("I played Black").tag(PieceColor.black)
                    }
                    if let u = g.url, let url = URL(string: u) {
                        Link(destination: url) { Label("Open on chess.com", systemImage: "safari") }
                    }
                    if g.analysis != nil, !redoing {
                        Button { redoing = true } label: {
                            Label("Analyze again", systemImage: "arrow.clockwise")
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
        }
    }

    // MARK: Actions

    private func setUp() {
        guard parsed == nil, let g = game else {
            if game == nil { Log.review.error("Game \(gameId, privacy: .public) not found"); invalid = true }
            return
        }
        guard let p = ParsedGame(g) else {
            Log.review.error("Game \(gameId, privacy: .public) didn't parse (source \(g.source.rawValue, privacy: .public))")
            invalid = true
            return
        }
        Log.review.info("Review ready: \(gameId, privacy: .public), \(p.moves.count) plies")
        parsed = p
        board.interactive = false
        board.orientation = g.userColor
        board.setPosition(p.positions[0])
        openAnalysis()
        decorate()
    }

    private func orient() {
        guard let g = game else { return }
        withAnimation(.smooth) { board.orientation = g.userColor }
    }

    private func go(_ target: Int) {
        guard let p = parsed else { return }
        ply = max(0, min(p.moves.count, target))
    }

    /// Keeps the board in step with `ply`, whoever changed it (buttons, graph, move list).
    private func sync(from old: Int, to t: Int) {
        guard let p = parsed, t <= p.moves.count else { return }
        if t == old + 1, board.position == p.positions[old] {
            board.play(p.moves[old])
        } else if t == old - 1, board.previousPosition == p.positions[t] {
            board.undo()
        } else {
            withAnimation(.smooth(duration: 0.2)) {
                board.setPosition(p.positions[t], lastMove: t > 0 ? p.moves[t - 1] : nil)
            }
        }
        decorate()
    }

    /// What went wrong and what was better, for the move about to be played. The square of a graded move gets its color.
    private func decorate() {
        guard let p = parsed else { return }
        var arrows: [BoardArrow] = []
        var marks: [Square: Color] = [:]
        if let a = analysis {
            if ply > 0, let cls = a.classes[safe: ply - 1], cls.symbol != nil {
                marks[p.moves[ply - 1].to] = (cls.isError ? Theme.slip : Theme.warning).opacity(0.4)
            }
            if ply < p.moves.count, let cls = a.classes[safe: ply], cls.symbol != nil,
               let b = a.best[safe: ply] ?? nil, let m = Move(uci: b) {
                if cls.isError { arrows.append(BoardArrow(from: p.moves[ply].from, to: p.moves[ply].to, color: Theme.slip)) }
                arrows.append(BoardArrow(from: m.from, to: m.to))
            }
        }
        board.arrows = arrows
        board.highlights = marks
    }

    private func analyzeIfNeeded() async {
        if parsed == nil { setUp() }
        guard let g = game, parsed != nil, !needsSide, batchOnThisGame == nil, games.soloProgress[gameId] == nil else { return }
        guard analysis == nil || redoing else {
            noteReviewed(g)
            return
        }
        games.beginReviewAnalysis(gameId)
        defer { games.endReviewAnalysis(gameId) }
        let level = store.state.settings.analysisLevel
        let bench = store.state.settings.benchmarkMsPerMove
        Log.review.info("Analysis started: \(gameId, privacy: .public) at depth \(level.depth)")
        let started = Date()
        if let a = await analyzer.run(game: g, level: level, benchmarkMsPerMove: bench) {
            Log.review.info("Analysis finished: \(gameId, privacy: .public) in \(Date().timeIntervalSince(started), format: .fixed(precision: 1))s")
            games.setAnalysis(a, for: gameId)
            redoing = false
            noteReviewed(g)
            Haptics.success()
            decorate()
        } else {
            Log.review.error("Analysis ended without a result: \(gameId, privacy: .public) after \(Date().timeIntervalSince(started), format: .fixed(precision: 1))s, cancelled \(Task.isCancelled)")
        }
    }

    /// Games read before the answer to a mistake was kept get it now, so the notes can say what really happens.
    private func fillReplies() async {
        guard controller == nil, let p = parsed, let a = analysis, !redoing else { return }
        let level = store.state.settings.analysisLevel
        for m in a.keyMoments where m.reply == nil && p.positions.indices.contains(m.ply + 1) {
            let line = await StockfishService.shared.analyse(p.positions[m.ply + 1], depth: level.checkDepth, maxMillis: level.checkMillis).first
            if Task.isCancelled { return }
            if let line { games.setReply(line, forMoveAt: m.ply, in: gameId) }
        }
    }

    private func noteReviewed(_ g: ChessGame) {
        store.markPlan(.review)
        // Only the one Today would suggest, or reviewing an older game would bring that one back.
        let newest = games.visibleGames(username: store.state.settings.username).first { $0.source == .chesscom && $0.userColorKnown }
        if g.id == newest?.id, store.state.lastReviewed != g.id { store.state.lastReviewed = g.id }
    }

    /// A sparring game that starts right where you went wrong.
    private func playConfig(from ply: Int, game: ChessGame, parsed: ParsedGame) -> SparringGameConfig? {
        guard parsed.positions[0] == .start else { return nil }
        let rating = game.source == .sparring ? game.opponent.rating : game.opponent.rating.map(SparringLevel.lichess(fromChessCom:))
        let band = SparringLevel.band(for: rating ?? Int(store.state.rating))
        return SparringGameConfig(userColor: game.userColor, band: band, userElo: SparringLevel.elo(band),
                                  playedMoves: Array(parsed.moves.prefix(ply)), course: game.course, fromPly: ply)
    }
}

// MARK: - Pieces of the review

/// Asked once for a pasted game whose names we don't know.
private struct SideQuestion: View {
    let game: ChessGame
    let final: Position
    var pick: (PieceColor) -> Void

    /// The names help you pick, unless the game came without them.
    private func label(_ c: PieceColor) -> String {
        let name = c == .white ? game.white.username : game.black.username
        return name.isEmpty || name == "?" || name == c.name ? c.name : "\(c.name), \(name)"
    }

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            MiniBoard(position: final).frame(maxWidth: 260)
            Text("Which side were you?").font(.text(.title2, .semibold)).foregroundStyle(Theme.ink)
            VStack(spacing: 10) {
                Button(label(.white)) { pick(.white) }.buttonStyle(SecondaryButtonStyle())
                Button(label(.black)) { pick(.black) }.buttonStyle(SecondaryButtonStyle())
            }
            Spacer()
        }
        .padding(16)
    }
}

/// The game's moves as one line you can scroll. Your mistakes are red on a red tint.
struct MoveRibbon: View {
    let sans: [String]
    let classes: [MoveClass]?
    let userColor: PieceColor
    var first: Position = .start
    @Binding var ply: Int

    var body: some View {
        let offset = first.turn == .white ? 0 : 1
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(sans.enumerated()), id: \.offset) { i, san in
                        let white = (i + offset) % 2 == 0
                        if white || i == 0 {
                            Text("\(first.fullmoveNumber + (i + offset) / 2)\(white ? "." : "…")")
                                .font(.number(.footnote, .regular)).foregroundStyle(Theme.quiet).padding(.leading, 8)
                        }
                        Button { ply = i + 1 } label: { cell(san, slip: isSlip(i, white: white), current: ply == i + 1) }
                            .buttonStyle(.plain)
                            .id(i + 1)
                    }
                }
                .padding(.horizontal, 12)
            }
            .onAppear { proxy.scrollTo(ply, anchor: .center) }
            .onChange(of: ply) { _, p in withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo(p, anchor: .center) } }
        }
        .frame(minHeight: 44)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func isSlip(_ i: Int, white: Bool) -> Bool {
        guard let classes, classes.indices.contains(i) else { return false }
        return classes[i].isError && white == (userColor == .white)
    }

    private func cell(_ san: String, slip: Bool, current: Bool) -> some View {
        Text(san)
            .font(.move(.callout, current ? .bold : .regular))
            .foregroundStyle(slip ? Theme.failure : Theme.ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background { if slip { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.failure.opacity(0.14)) } }
            .frame(minHeight: 44)
            .overlay(alignment: .bottom) { if current { Rectangle().fill(Theme.accent).frame(height: 2) } }
            .contentShape(Rectangle())
            .accessibilityLabel(slip ? "\(san), a mistake" : san)
            .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// One line that says what a game taught you.
enum GameHeadline {
    static func sentence(_ g: ChessGame) -> String {
        guard let a = g.analysis, let pgn = g.parsed, a.fits(moves: pgn.moves) else { return "Not read yet" }
        let positions = pgn.positions
        if g.isRound, let course = OpeningCourse.course(g.course),
           let d = OpeningDebrief(course: course, moves: pgn.moves, positions: positions, analysis: a, userColor: g.userColor, won: false) {
            if let m = d.moments.first { return "\(positions[m.ply].numbered(m.played)), \(positions[m.ply].san(m.best)) was better" }
            if !d.playedOpening, !d.ruledOut { return "Never became a \(course.name)" }
            return d.win >= 60 ? "Came out better" : d.isGood ? "Came out level" : "Came out worse"
        }
        let drop = { (ply: Int) in a.evals[ply].win(for: g.userColor) - a.evals[ply + 1].win(for: g.userColor) }
        guard let m = g.moments.max(by: { drop($0.ply) < drop($1.ply) }) else { return "No big mistakes" }
        return what(m, analysis: a, positions: positions) + ", move \(positions[m.ply].fullmoveNumber)"
    }

    private static func what(_ m: KeyMoment, analysis a: GameAnalysis, positions: [Position]) -> String {
        let p = positions[m.ply]
        switch m.motif {
        case .mateIn1: return "Missed mate in one"
        case .mateIn2: return "Missed mate in two"
        case .mate: return "Missed a forced mate"
        case .fork: return "Missed a fork"
        case .discoveredAttack: return "Missed a discovered attack"
        case .hangingPiece:
            return "Missed a free \(Move(uci: m.best).flatMap { p.capturedPiece($0) }?.kind.name ?? "piece")"
        case .generic:
            // What the other side could do about it says more than the grade.
            if let n = a.evals[m.ply + 1].mate(for: p.turn.opposite), n > 0 { return "Walked into mate" }
            if m.refutation != nil, let reply = a.best[m.ply + 1].flatMap({ Move(uci: $0) }),
               let lost = positions[m.ply + 1].capturedPiece(reply), lost.kind != .pawn { return "Lost a \(lost.kind.name)" }
            return "Slipped with \(Move(uci: m.played).map { p.san($0) } ?? m.played)"
        }
    }
}

struct EvalGraph: View {
    let analysis: GameAnalysis
    let moments: [KeyMoment]
    let userColor: PieceColor
    @Binding var ply: Int

    private struct Point: Identifiable {
        let id: Int
        let win: Double
    }

    var body: some View {
        let points = analysis.evals.enumerated().map { Point(id: $0.offset, win: $0.element.win(for: userColor)) }
        let n = max(1, points.count - 1)
        let marks = moments.map { m in (m, analysis.evals[safe: m.ply + 1]?.win(for: userColor) ?? 50) }
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(points) { p in
                    AreaMark(x: .value("Ply", p.id), yStart: .value("Base", 0), yEnd: .value("You", p.win))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Theme.accent.opacity(0.25))
                }
                RuleMark(y: .value("Even", 50))
                    .foregroundStyle(Theme.line)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                RuleMark(x: .value("Now", ply))
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                ForEach(marks, id: \.0.id) { m, win in
                    PointMark(x: .value("Ply", m.ply + 1), y: .value("You", win))
                        .foregroundStyle(m.kind.color)
                        .symbolSize(44)
                }
            }
            .chartXScale(domain: 0...n)
            .chartYScale(domain: 0...100)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartPlotStyle { plot in
                plot.overlay(alignment: .bottom) { Hairline() }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            guard let frame = proxy.plotFrame else { return }
                            let x = v.location.x - geo[frame].origin.x
                            if let value: Double = proxy.value(atX: x) {
                                let t = max(0, min(n, Int(value.rounded())))
                                if t != ply { jump(to: t) }
                            }
                        })
                }
            }
            .frame(height: 92)
            .accessibilityLabel("How the game went, from your side")
        }
    }

    private func jump(to t: Int) { ply = t }
}

/// A note next to the game: the move, what was better and why.
private struct MomentNote: View {
    let moment: KeyMoment
    let game: ChessGame
    let parsed: ParsedGame
    let isShown: Bool
    var onJump: () -> Void
    var onExplain: () -> Void
    var onTrain: (Unit) -> Void
    var onPlay: (() -> Void)?

    @EnvironmentObject private var store: Store

    /// Room for a three-digit move number, so the text lines up from note to note.
    @ScaledMetric(relativeTo: .body) private var numberWidth: CGFloat = 32

    private var puzzleId: String { "game-\(game.id)-\(moment.ply)" }
    private var added: Bool { store.hasPersonal(puzzleId) }

    var body: some View {
        let pos = parsed.positions[moment.ply]
        let best = Move(uci: moment.best).map { pos.san($0) } ?? moment.best
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onJump) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(pos.fullmoveNumber)").font(.number(.body)).foregroundStyle(Theme.quiet)
                        .frame(width: numberWidth, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        (Text(parsed.sans[moment.ply]).font(.move(.body)).foregroundStyle(Theme.failure)
                         + Text("  ") + Text(Image(systemName: "arrow.right")).font(.caption.weight(.semibold)).foregroundStyle(Theme.quiet)
                         + Text("  ") + Text(best).font(.move(.body, .semibold)).foregroundStyle(Theme.success))
                            .accessibilityLabel("You played \(parsed.sans[moment.ply]), \(best) was better")
                        Text([moment.why, moment.point(in: pos)].compactMap { $0 }.joined(separator: " ")).font(.text(.body)).foregroundStyle(Theme.ink)
                        if let from = game.fromPly, moment.ply < from, let start = parsed.positions[safe: from] {
                            Text("Already played when you picked this game up on move \(start.fullmoveNumber).").font(.text(.subheadline)).foregroundStyle(Theme.quiet)
                        }
                        if let r = moment.refutation { Text(r).font(.text(.subheadline)).foregroundStyle(Theme.quiet) }
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the position")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button("Show me why", action: onExplain).buttonStyle(SmallButtonStyle())
                    if let onPlay { Button("Play from here", action: onPlay).buttonStyle(SmallButtonStyle()) }
                    // Saved positions come back in the Daily mix; tapping again takes this one out.
                    // Only for moments that make a fair puzzle.
                    if added || moment.lesson != nil {
                        Button(added ? "Saved" : "Save", systemImage: added ? "checkmark" : "plus", action: added ? remove : save)
                            .buttonStyle(SmallButtonStyle())
                            .accessibilityHint(added ? "Takes it out of your Daily mix" : "Adds it to your Daily mix")
                    }
                    if let unit = moment.motif.unit {
                        Button("Practice \(unit.title.lowercased())") { onTrain(unit) }.buttonStyle(SmallButtonStyle())
                    }
                }
                .padding(.leading, numberWidth + 12)
                .padding(.trailing, 16)
            }
            .padding(.trailing, -16)
        }
        .row()
        .background(isShown ? Theme.accentSoft.padding(.horizontal, -16) : nil)
        .animation(.smooth(duration: 0.25), value: added)
    }

    private func remove() {
        store.removePersonal(puzzleId)
        Haptics.tap()
    }

    private func save() {
        let rating = Int((store.state.rating / 50).rounded() * 50)
        guard let p = PersonalPuzzle.make(from: moment, game: game, positions: parsed.positions,
                                          moves: parsed.moves, rating: rating) else { return }
        store.addPersonal(p, gameId: game.id)
        Haptics.success()
    }
}

fileprivate extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
