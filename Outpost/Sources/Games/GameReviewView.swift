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

struct GameReviewView: View {
    let gameId: String

    @EnvironmentObject private var games: GamesStore
    @EnvironmentObject private var store: Store
    @StateObject private var board = BoardModel()
    @StateObject private var analyzer = GameAnalyzer()
    @State private var parsed: ParsedGame?
    @State private var ply = 0
    @State private var flow: LearnFlow?
    @State private var showMoves = false
    @State private var invalid = false
    @State private var retry = 0
    /// Analyzing again. The old analysis stays on screen until the new one is ready.
    @State private var redoing = false
    @State private var playOn: SparringGameConfig?
    @EnvironmentObject private var router: Router
    /// A game played from here, to open once its screen has closed.
    @State private var pendingReview: String?

    private var game: ChessGame? { games.game(gameId) }
    /// Cached analysis, only if it matches this game's moves (else it's redone).
    private var analysis: GameAnalysis? {
        guard let a = game?.analysis, let p = parsed, a.fits(moves: p.moves) else { return nil }
        return a
    }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    if let game, let parsed {
                        content(game: game, parsed: parsed, width: geo.size.width, proxy: proxy)
                    } else if invalid {
                        EmptyStateView(symbol: "exclamationmark.triangle", title: "Can't read this game",
                                       message: "The moves didn't parse.")
                            .padding(.top, 60)
                    } else {
                        ProgressView().padding(.top, 80).frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(game.map { "vs \($0.opponent.username)" } ?? "Game")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task(id: gameId) { setUp() }
        .task(id: analysisKey) { await analyzeIfNeeded() }
        .fullScreenCover(item: $flow) { f in flowView(f).environmentObject(store) }
        .fullScreenCover(item: $playOn, onDismiss: openPendingReview) { cfg in
            SparringGameView(config: cfg) { g in
                pendingReview = g.id
                playOn = nil
            }
        }
        .sensoryFeedback(.selection, trigger: ply) { _, _ in Haptics.enabled }
        .onChange(of: ply) { old, new in sync(from: old, to: new) }
        // Side switched or "Analyze again": drop the old arrows and grade marks right away.
        // Also redraws when the batch finishes this game while it's open.
        .onChange(of: analysis == nil) { _, _ in decorate() }
    }

    private var analysisKey: String {
        "\(gameId)-\(game?.userColor.rawValue ?? "")-\(analysis == nil)-\(retry)-\(batchOnThisGame != nil)-\(redoing)-\(games.soloProgress[gameId] != nil)"
    }

    /// Batch analysis currently working on this game: show its progress instead of starting a second run.
    private var batchOnThisGame: GamesStore.BatchProgress? {
        guard let b = games.batchProgress, b.currentGameId == gameId else { return nil }
        return b
    }

    // MARK: Layout

    @ViewBuilder
    private func content(game: ChessGame, parsed: ParsedGame, width: CGFloat, proxy: ScrollViewProxy) -> some View {
        let side = min(width - 32 - 18, 560)
        VStack(spacing: 14) {
            VStack(spacing: 8) {
                PlayerStrip(player: game.opponent, isUser: false, result: nil)
                HStack(spacing: 6) {
                    EvalBar(eval: analysis?.evals[safe: ply], orientation: game.userColor)
                        .frame(width: 12, height: side)
                    BoardView(model: board, showCoordinates: store.state.settings.showCoordinates)
                        .frame(width: side, height: side)
                }
                PlayerStrip(player: game.user, isUser: true, result: game.result)
            }
            .id("board")

            controls(parsed: parsed)

            if let a = analysis {
                if redoing { ownAnalysisStatus }
                if let course = OpeningCourse.course(game.course),
                   let debrief = OpeningDebrief(course: course, moves: parsed.moves, positions: parsed.positions, analysis: a,
                                                userColor: game.userColor, won: game.result == .win, fromPly: game.fromPly ?? 0) {
                    OpeningDebriefCard(course: course, debrief: debrief, positions: parsed.positions, onJump: { go($0) },
                                       onPlay: { playOn = playConfig(from: $0, game: game, parsed: parsed) })
                }
                accuracyRow(game: game, analysis: a)
                reviewMetaBar(parsed: parsed, analysis: a)
                EvalGraph(analysis: a, userColor: game.userColor, ply: $ply)
                    .card()
                keyMoments(game: game, parsed: parsed, analysis: a, proxy: proxy)
                moveList(parsed: parsed, analysis: a)
            } else {
                analysisStatus
                moveList(parsed: parsed, analysis: nil)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .animation(.smooth(duration: 0.35), value: analysis != nil)
    }

    private func controls(parsed: ParsedGame) -> some View {
        let n = parsed.moves.count
        let cls: MoveClass? = ply > 0 ? analysis?.classes[safe: ply - 1] : nil
        return HStack(spacing: 4) {
            stepButton("backward.end.fill", label: "First move", enabled: ply > 0) { go(0) }
            stepButton("chevron.left", label: "Previous move", enabled: ply > 0) { go(ply - 1) }
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Text(ply == 0 ? "Start" : parsed.moveLabel(ply - 1))
                        .font(.headline.monospacedDigit())
                    if let s = cls?.symbol {
                        Text(s).font(.headline.bold()).foregroundStyle(cls!.color)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                if let e = analysis?.evals[safe: ply] {
                    Text(e.label).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    Text("\(ply)/\(n)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .contentTransition(.numericText())
            stepButton("chevron.right", label: "Next move", enabled: ply < n) { go(ply + 1) }
            stepButton("forward.end.fill", label: "Last move", enabled: ply < n) { go(n) }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 46, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(enabled ? Theme.accent : Color.secondary.opacity(0.4))
        .disabled(!enabled)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var analysisStatus: some View {
        if let b = batchOnThisGame {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Analyzing · Depth \(b.level.depth)", systemImage: "cpu")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(Int(b.gameProgress * 100))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                ProgressCapsule(value: b.gameProgress * 100, total: 100)
                Text("Part of “Analyze recent games”")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .card()
            .transition(.opacity)
        } else if let p = games.soloProgress[gameId] {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Analyzing", systemImage: "cpu").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(Int(p * 100))%").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                ProgressCapsule(value: p * 100, total: 100)
            }
            .card()
            .transition(.opacity)
        } else {
            ownAnalysisStatus
        }
    }

    @ViewBuilder
    private var ownAnalysisStatus: some View {
        switch analyzer.phase {
        case .failed:
            VStack(spacing: 10) {
                Label("Analysis didn't finish", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold))
                Button("Try again") { retry += 1 }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .card()
        default:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Analyzing · Depth \(analyzer.activeLevel.depth)", systemImage: "cpu")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if analyzer.progress > 0, let rem = analyzer.estimatedRemainingSeconds {
                        Text(AnalysisLevel.formatRemaining(rem))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                    Text("\(Int(analyzer.progress * 100))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                ProgressCapsule(value: analyzer.progress * 100, total: 100)
            }
            .card()
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func reviewMetaBar(parsed: ParsedGame, analysis a: GameAnalysis) -> some View {
        let targetLevel = store.state.settings.analysisLevel
        let canUpgrade = targetLevel.depth > a.depth
        HStack(spacing: 8) {
            if let opening = parsed.opening {
                Label(opening.name, systemImage: "book")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if a.depth > 0 {
                Text("Depth \(a.depth)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }
            if canUpgrade, !redoing {
                Button {
                    Haptics.tap()
                    redoing = true
                } label: {
                    Label("Re-analyze at Depth \(targetLevel.depth)", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.mini)
                .tint(Theme.accent)
            }
        }
        .padding(.horizontal, 4)
    }

    private func accuracyRow(game: ChessGame, analysis a: GameAnalysis) -> some View {
        // In a game played on from an earlier position, only the moves made this time count.
        let from = game.fromPly ?? 0
        let isMine = { (ply: Int) in (ply % 2 == 0) == (startTurn == game.userColor) }
        let average = { (own: Bool) -> Double in
            let list = a.accuracies.enumerated().filter { $0.offset >= from && isMine($0.offset) == own }.map(\.element)
            return list.isEmpty ? 100 : list.reduce(0, +) / Double(list.count)
        }
        let mine = from > 0 ? average(true) : game.userColor == .white ? a.whiteAccuracy : a.blackAccuracy
        let theirs = from > 0 ? average(false) : game.userColor == .white ? a.blackAccuracy : a.whiteAccuracy
        let userMoves = a.classes.enumerated().filter { $0.offset >= from && isMine($0.offset) }.map(\.element)
        return TileRow {
            StatTile(value: "\(Int(mine.rounded()))", label: "Your accuracy", symbol: "scope")
            StatTile(value: "\(Int(theirs.rounded()))", label: "Opponent", symbol: "person", tint: .secondary)
            StatTile(value: "\(userMoves.filter(\.isError).count)", label: "Mistakes", symbol: "exclamationmark.circle",
                     tint: Theme.warning)
        }
    }

    private var startTurn: PieceColor { parsed?.positions.first?.turn ?? .white }

    @ViewBuilder
    private func keyMoments(game: ChessGame, parsed: ParsedGame, analysis a: GameAnalysis, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Key moments", trailing: a.keyMoments.isEmpty ? nil : "\(a.keyMoments.count)")
            if a.keyMoments.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill").font(.title2).foregroundStyle(Theme.success)
                    Text("No big mistakes. Clean game.").font(.subheadline.weight(.medium))
                    Spacer()
                }
                .card()
            } else {
                ForEach(a.keyMoments) { m in
                    KeyMomentCard(moment: m, game: game, parsed: parsed,
                                  onJump: {
                                      go(m.ply)
                                      withAnimation(.smooth) { proxy.scrollTo("board", anchor: .top) }
                                  },
                                  onTrain: { unit in flow = trainFlow(for: unit) },
                                  onPlay: { playOn = playConfig(from: m.ply, game: game, parsed: parsed) })
                }
            }
        }
    }

    private func moveList(parsed: ParsedGame, analysis a: GameAnalysis?) -> some View {
        DisclosureGroup(isExpanded: $showMoves) {
            MoveListGrid(parsed: parsed, classes: a?.classes, ply: $ply)
                .padding(.top, 10)
        } label: {
            Label("All moves", systemImage: "list.number")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
        }
        .tint(Theme.accent)
        .card()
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
                Image(systemName: "ellipsis.circle")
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
        ply = 0
        board.setPosition(p.positions[0])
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

    /// Best-move arrow and a colored square for the last move's grade.
    private func decorate() {
        guard let p = parsed else { return }
        var arrows: [BoardArrow] = []
        var marks: [Square: Color] = [:]
        if let a = analysis {
            if ply > 0, let cls = a.classes[safe: ply - 1], cls.symbol != nil {
                marks[p.moves[ply - 1].to] = cls.color.opacity(0.45)
            }
            if ply < p.moves.count, let cls = a.classes[safe: ply], cls.symbol != nil,
               let b = a.best[safe: ply] ?? nil, let m = Move(uci: b) {
                arrows.append(BoardArrow(from: m.from, to: m.to, color: Theme.accent))
            }
        }
        board.arrows = arrows
        board.highlights = marks
    }

    private func analyzeIfNeeded() async {
        if parsed == nil { setUp() }
        guard let g = game, parsed != nil, batchOnThisGame == nil, games.soloProgress[gameId] == nil else { return }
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

    private func noteReviewed(_ g: ChessGame) {
        store.markPlan(.play)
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

    private func openPendingReview() {
        guard let id = pendingReview else { return }
        pendingReview = nil
        router.openGameId = id
    }

    private func trainFlow(for unit: Unit) -> LearnFlow {
        store.progress(unit).lessonDone ? .practice(unit) : .lesson(unit)
    }

    @ViewBuilder
    private func flowView(_ f: LearnFlow) -> some View {
        switch f {
        case .lesson(let u):
            LessonFlowView(unit: u) { startPractice in
                flow = nil
                if startPractice {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { flow = .practice(u) }
                }
            }
        case .practice(let u), .testOut(let u):
            PuzzleSessionView(source: .practice(u, count: 10)) { flow = nil }
        case .mix: EmptyView()
        }
    }
}

// MARK: - Pieces of the review

private struct PlayerStrip: View {
    let player: GamePlayer
    let isUser: Bool
    let result: GameResult?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isUser ? "person.fill" : "person")
                .font(.caption)
                .foregroundStyle(isUser ? Theme.accent : .secondary)
            Text(player.username)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let r = player.rating {
                Text(verbatim: "\(r)").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let result, result != .unknown {
                Chip(text: result.word, color: result.color)
            }
        }
        .padding(.horizontal, 4)
    }
}

struct EvalBar: View {
    let eval: Eval?
    let orientation: PieceColor

    var body: some View {
        let w = (eval?.whiteWin ?? 50) / 100
        GeometryReader { geo in
            ZStack(alignment: orientation == .white ? .bottom : .top) {
                Rectangle().fill(Color(white: 0.24))
                Rectangle().fill(Color(white: 0.95))
                    .frame(height: geo.size.height * w)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Color.primary.opacity(0.08)))
        .animation(.smooth(duration: 0.35), value: w)
        .accessibilityElement()
        .accessibilityLabel("Evaluation \(eval?.label ?? "unknown")")
    }
}

struct EvalGraph: View {
    let analysis: GameAnalysis
    let userColor: PieceColor
    @Binding var ply: Int

    private struct Point: Identifiable {
        let id: Int
        let win: Double
    }

    var body: some View {
        let points = analysis.evals.enumerated().map { Point(id: $0.offset, win: $0.element.whiteWin) }
        let n = max(1, points.count - 1)
        let marks = analysis.keyMoments.map { m in (m, analysis.evals[safe: m.ply + 1]?.whiteWin ?? 50) }
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(points) { p in
                    AreaMark(x: .value("Ply", p.id), yStart: .value("Base", 0), yEnd: .value("White", p.win))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color(white: 0.95))
                }
                RuleMark(y: .value("Even", 50))
                    .foregroundStyle(Color.gray.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                RuleMark(x: .value("Now", ply))
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                ForEach(marks, id: \.0.id) { m, win in
                    PointMark(x: .value("Ply", m.ply + 1), y: .value("White", win))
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
                plot.background(Color(white: 0.24))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
            .accessibilityLabel("Evaluation graph")
        }
    }

    private func jump(to t: Int) { ply = t }
}

private struct KeyMomentCard: View {
    let moment: KeyMoment
    let game: ChessGame
    let parsed: ParsedGame
    var onJump: () -> Void
    var onTrain: (Unit) -> Void
    var onPlay: () -> Void

    @EnvironmentObject private var store: Store

    private var puzzleId: String { "game-\(game.id)-\(moment.ply)" }
    private var added: Bool { store.hasPersonal(puzzleId) }

    var body: some View {
        if moment.ply >= 0, moment.ply < parsed.moves.count {
            card(pos: parsed.positions[moment.ply])
        }
    }

    @ViewBuilder
    private func card(pos: Position) -> some View {
        let best = Move(uci: moment.best)
        let played = Move(uci: moment.played)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Chip(text: moment.kind.label, color: moment.kind.color)
                Text("Move \(pos.fullmoveNumber)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if moment.motif != .generic {
                    Text(moment.motif.label).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            Button(action: onJump) {
                HStack(alignment: .top, spacing: 12) {
                    MiniBoard(position: pos, orientation: game.userColor,
                              lastMove: moment.ply > 0 ? parsed.moves[moment.ply - 1] : nil,
                              arrows: [played.map { BoardArrow(from: $0.from, to: $0.to, color: Theme.failure) },
                                       best.map { BoardArrow(from: $0.from, to: $0.to, color: Theme.accent) }].compactMap { $0 })
                        .frame(width: 116, height: 116)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            moveTag(parsed.sans[moment.ply], color: Theme.failure, symbol: "xmark")
                            moveTag(best.map { pos.san($0) } ?? moment.best, color: Theme.accent, symbol: "checkmark")
                        }
                        Text(moment.why)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let r = moment.refutation {
                            Text(r)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(PressableStyle())

            HStack(spacing: 8) {
                // Saved positions come back in the Daily mix; tapping again takes this one out.
                Button(action: added ? remove : practice) {
                    Label(added ? "In your mix" : "Save for practice", systemImage: added ? "checkmark" : "plus")
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .buttonStyle(CompactButtonStyle(filled: false))
                .accessibilityHint(added ? "Takes it out of your Daily mix" : "Adds it to your Daily mix")
                if parsed.positions[0] == .start, MaiaEngine.isBundled {
                    Button(action: onPlay) {
                        Label("Play from here", systemImage: "play.fill").lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .buttonStyle(CompactButtonStyle(filled: true))
                }
            }
            if let unit = moment.motif.unit {
                Button { onTrain(unit) } label: {
                    Label("Train \(unit.title.lowercased())", systemImage: unit.symbol)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .foregroundStyle(Theme.accent)
            }
        }
        .card()
        .animation(.smooth(duration: 0.25), value: added)
    }

    private func moveTag(_ text: String, color: Color, symbol: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.caption2.bold())
            Text(text).font(.subheadline.weight(.bold).monospaced())
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.13), in: Capsule())
    }

    private func remove() {
        store.removePersonal(puzzleId)
        Haptics.tap()
    }

    private func practice() {
        let rating = Int((store.state.rating / 50).rounded() * 50)
        guard let p = PersonalPuzzle.make(from: moment, game: game, positions: parsed.positions,
                                          moves: parsed.moves, rating: rating) else { return }
        store.addPersonal(p, gameId: game.id)
        Haptics.success()
    }
}

struct CompactButtonStyle: ButtonStyle {
    var filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .foregroundStyle(filled ? Color.white : Theme.accent)
            .background(filled ? Theme.accent : Theme.accentSoft, in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct MoveListGrid: View {
    let parsed: ParsedGame
    let classes: [MoveClass]?
    @Binding var ply: Int

    var body: some View {
        let offset = parsed.positions[0].turn == .white ? 0 : 1
        let rows = (parsed.moves.count + offset + 1) / 2
        LazyVGrid(columns: [GridItem(.fixed(30), alignment: .trailing), GridItem(.flexible()), GridItem(.flexible())],
                  alignment: .leading, spacing: 4) {
            ForEach(0..<rows, id: \.self) { r in
                Text("\(parsed.positions[0].fullmoveNumber + r).")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                cell(r * 2 - offset)
                cell(r * 2 + 1 - offset)
            }
        }
    }

    @ViewBuilder
    private func cell(_ i: Int) -> some View {
        if i >= 0, i < parsed.moves.count {
            let cls = classes?[safe: i]
            Button { ply = i + 1 } label: {
                HStack(spacing: 4) {
                    Text(parsed.sans[i]).font(.subheadline.monospaced())
                    if let cls, let s = cls.symbol {
                        Text(s).font(.caption.bold()).foregroundStyle(cls.color)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(ply == i + 1 ? Theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Color.clear.frame(height: 1)
        }
    }
}

fileprivate extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
