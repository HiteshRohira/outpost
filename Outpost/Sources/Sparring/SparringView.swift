import SwiftUI

// MARK: - Starting a round or a game

/// Full-screen sparring that can start itself again: rehearse the line once, play, look at the verdict, play again.
/// Nothing in here leaves for another tab.
struct SparringGameView: View {
    @State private var config: SparringGameConfig
    @State private var rehearsing: Bool
    @EnvironmentObject private var store: Store

    /// `rehearse`: walk through the opening's moves first. For the very first round.
    init(config: SparringGameConfig, rehearse: Bool = false) {
        _config = State(initialValue: config)
        _rehearsing = State(initialValue: rehearse && config.course != nil && config.playedMoves.isEmpty)
    }

    var body: some View {
        ZStack {
            if rehearsing, let course = OpeningCourse.course(config.course) {
                RehearsalView(course: course, doneTitle: "Play my first round") { withAnimation(.smooth(duration: 0.3)) { rehearsing = false } }
                    .transition(.opacity)
            } else {
                SparringBoardView(config: config, onNext: { next in withAnimation(.smooth(duration: 0.3)) { config = next } })
                    .id(config.id)
                    .transition(.opacity)
            }
        }
        .page()
    }
}

/// The board, and under it whatever the moment needs: two buttons while you play, the verdict once it's over.
private struct SparringBoardView: View {
    let config: SparringGameConfig
    var onNext: (SparringGameConfig) -> Void

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var controller: SparringController
    @State private var confirmResign = false
    @State private var confirmLeave = false
    @State private var showIdeas = false
    @State private var fixing: FixSheet?
    @State private var fixed = false
    @State private var showReview = false
    /// Looking back at an earlier half-move while the game goes on. It has its own board, so a reply can't land on the wrong one.
    @State private var lookingAt: Int?
    @StateObject private var lookBoard = BoardModel()
    /// Which half-move the board shows once the game is over.
    @State private var shownPly = 0
    /// Course level before this game, to notice when it moved you up.
    @State private var levelBefore = 0

    private struct FixSheet: Identifiable { let id = UUID(); let items: [MixItem] }

    init(config: SparringGameConfig, onNext: @escaping (SparringGameConfig) -> Void) {
        self.config = config
        self.onNext = onNext
        _controller = StateObject(wrappedValue: SparringController(config: config))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 12)
                .padding(.top, 4)
            playerRow(name: "Partner", detail: SparringLevel.label(config.band),
                      color: config.userColor.opposite, active: controller.thinking)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
            BoardView(model: lookingAt == nil ? controller.board : lookBoard, showCoordinates: store.state.settings.showCoordinates)
                .padding(.trailing, 8)
                .padding(.leading, store.state.settings.showCoordinates ? 2 : 8)
                .layoutPriority(1)
            if controller.result != nil { verdict } else {
                playerRow(name: "You", detail: nil, color: config.userColor,
                          active: controller.result == nil && !controller.thinking && controller.position.turn == config.userColor)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                playing
            }
        }
        .onAppear(perform: begin)
        .fullScreenCover(item: $fixing) { f in
            PuzzleSessionView(source: .list(f.items, title: SessionSource.fixTitle)) { fixing = nil }
        }
        .fullScreenCover(isPresented: $showReview) {
            if let g = controller.finishedGame { ReviewCover(gameId: g.id) }
        }
        .sheet(isPresented: $showIdeas) {
            if let c = controller.course { CourseIdeasSheet(course: c) }
        }
        .onChange(of: controller.result) { _, r in if r != nil { shownPly = controller.moves.count } }
        .onChange(of: shownPly) { _, ply in show(ply) }
        .onChange(of: controller.moves.count) { _, _ in lookingAt = nil }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { controller.leave() } else if phase == .active { controller.comeBack() }
        }
        .onDisappear { if !showReview, fixing == nil { controller.stop() } }
    }

    private func begin() {
        guard controller.result == nil else { return }
        levelBefore = config.course.flatMap { store.state.courses[$0]?.level } ?? 0
        controller.start(username: store.state.settings.username) { g, saved in
            games.addLocalGame(g, then: saved)
            // Very short games say nothing about the day.
            if controller.newMoveCount >= 10 {
                store.markPlan(.play)
                store.logActivity()
            }
            if g.course != nil || store.state.settings.autoPractice {
                games.analyzeNow(g.id, level: store.state.settings.analysisLevel)
            }
        }
    }

    // MARK: Around the board

    private var topBar: some View {
        HStack {
            CloseButton {
                // Everything else is saved after every move and can be resumed.
                if controller.fromPly != nil, controller.newMoveCount > 0, controller.result == nil {
                    confirmLeave = true
                    return
                }
                controller.stop()
                dismiss()
            }
            .confirmationDialog("Leave this game? Games played from a position aren't saved until they end.",
                                isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Leave", role: .destructive) { controller.stop(); dismiss() }
            }
            Spacer()
            VStack(spacing: 0) {
                Text(controller.course?.name ?? "Free game").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(progressText).font(.footnote.monospacedDigit()).foregroundStyle(Theme.quiet).contentTransition(.numericText())
            }
            Spacer()
            Menu {
                if controller.course != nil { Button("The plan", systemImage: "book") { showIdeas = true } }
                if controller.result == nil {
                    Button("Resign", systemImage: "flag", role: .destructive) { confirmResign = true }
                        .disabled(controller.moves.isEmpty)
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.quiet).frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More")
            .confirmationDialog("Resign this \(controller.isRound ? "round" : "game")?", isPresented: $confirmResign, titleVisibility: .visible) {
                Button("Resign", role: .destructive) { controller.resign() }
            }
        }
    }

    private var progressText: String {
        let move = controller.moves.count / 2 + 1
        if controller.result != nil { return "\((controller.moves.count + 1) / 2) moves" }
        return controller.isRound ? "Move \(min(12, move)) of 12" : "Move \(move)"
    }

    private func playerRow(name: String, detail: String?, color: PieceColor, active: Bool) -> some View {
        HStack(spacing: 9) {
            SideDot(color: color)
            Text(name).font(.text(.subheadline, .semibold)).foregroundStyle(Theme.ink)
            if active, name == "Partner" { ProgressView().controlSize(.small) }
            if controller.clock != nil, let detail { Text(detail).font(.number(.subheadline)).foregroundStyle(Theme.quiet) }
            Spacer(minLength: 8)
            if let clock = controller.clock { ClockLabel(clock: clock, side: color) }
            else if let detail { Text(detail).font(.number(.subheadline)).foregroundStyle(Theme.quiet) }
            else if active, name != "Partner" { Text("Your move").font(.text(.subheadline, .medium)).foregroundStyle(Theme.accent) }
        }
        .accessibilityElement(children: .combine)
        .animation(.easeOut(duration: 0.15), value: active)
    }

    // MARK: While playing

    private var playing: some View {
        VStack(spacing: 12) {
            ScoreSheet(sans: sans, ply: lookingAt ?? controller.moves.count, onSelect: look(at:))
                .frame(maxHeight: .infinity)
            if controller.engineMissing {
                Label("The sparring model couldn't load on this device.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.warning)
            } else {
                if controller.isRound {
                    Text(controller.helped ? "You had help, so this round counts half." : "A hint or a take-back makes this round count half.")
                        .font(.footnote).foregroundStyle(Theme.quiet).multilineTextAlignment(.center)
                }
                HStack(spacing: 10) {
                    if lookingAt != nil {
                        Button("Back to the game") { look(at: controller.moves.count) }.buttonStyle(PrimaryButtonStyle())
                    } else {
                        Button { controller.takeBack() } label: { toolLabel("Take back", "arrow.uturn.backward") }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(!controller.canTakeBack)
                        if controller.isRound {
                            Button { controller.showOpeningMove() } label: { toolLabel("Hint", "lightbulb") }
                                .buttonStyle(SecondaryButtonStyle())
                                .disabled(controller.suggestedMove == nil || !controller.board.arrows.isEmpty)
                        }
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.5)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    /// Shows an earlier position. The last move is the game itself.
    private func look(at ply: Int) {
        guard ply < controller.moves.count, controller.positions.indices.contains(ply) else { lookingAt = nil; return }
        lookBoard.interactive = false
        lookBoard.orientation = config.userColor
        lookBoard.setPosition(controller.positions[ply], lastMove: ply > 0 ? controller.moves[ply - 1] : nil)
        lookingAt = ply
        Haptics.tap()
    }

    /// The symbols differ in height, and the buttons shouldn't.
    private func toolLabel(_ title: String, _ symbol: String) -> some View {
        Label { Text(title) } icon: { Image(systemName: symbol).frame(height: 18) }
    }

    // MARK: Afterwards

    /// The saved game, with its analysis once that's done.
    private var finished: ChessGame? { controller.finishedGame.flatMap { games.game($0.id) ?? $0 } }

    private func debrief(_ game: ChessGame) -> OpeningDebrief? {
        guard let course = controller.course, let a = game.analysis, let pgn = game.parsed else { return nil }
        return OpeningDebrief(course: course, moves: pgn.moves, positions: pgn.positions, analysis: a,
                              userColor: game.userColor, won: game.result == .win, fromPly: game.fromPly ?? 0)
    }

    private var verdict: some View {
        let game = finished
        let looking = game.map { games.soloProgress[$0.id] != nil } ?? false
        let mistakes = game.map { AutoPractice.puzzles(from: $0, rating: Int(store.state.rating)) } ?? []
        return VStack(spacing: 0) {
            if let game {
                MoveRibbon(sans: sans, classes: game.analysis?.classes, userColor: config.userColor, ply: $shownPly)
                    .background(alignment: .bottom) { Hairline() }
            }
            ScrollView {
                verdictText(game, looking: looking).padding(.horizontal, 16).padding(.vertical, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            buttons(game, mistakes: mistakes)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .overlay(alignment: .top) { Hairline() }
        }
        .animation(.smooth(duration: 0.3), value: looking)
    }

    @ViewBuilder private func verdictText(_ game: ChessGame?, looking: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let r = controller.result, r.kind != .round {
                Text("\(Text("\(r.title).").foregroundStyle(resultColor(r.kind))) \(Text("\(r.reason).").foregroundStyle(Theme.quiet))")
                    .font(.text(.title3, .semibold)).fixedSize(horizontal: false, vertical: true)
            }
            if looking {
                let percent = (game.flatMap { games.soloProgress[$0.id] } ?? 0) * 100
                HStack(alignment: .firstTextBaseline) {
                    Text(controller.isRound ? "Reading your opening…" : "Reading your game…").font(.text(.body)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text("\(Int(percent))%").font(.number(.subheadline)).foregroundStyle(Theme.quiet).contentTransition(.numericText())
                }
                ProgressCapsule(value: percent, total: 100)
            } else if let game, let course = controller.course, let d = debrief(game), let positions = game.parsed?.positions {
                let level = store.state.courses[course.id]?.level ?? 0
                OpeningVerdict(course: course, debrief: d, positions: positions, helped: game.helped == true,
                               leveledUpTo: game.fromPly == nil && level > levelBefore ? level : nil,
                               onJump: { shownPly = $0 })
                if game.fromPly == nil, let p = store.state.courses[course.id] {
                    // The list of slips already ends in a line.
                    if d.moments.isEmpty { Hairline().padding(.vertical, 2) }
                    MarksRow(progress: p)
                }
            } else if let game, game.analysis != nil {
                Text(GameHeadline.sentence(game)).font(.text(.body)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            } else if controller.isRound, controller.moves.count < Store.shortestRound {
                Text("Too short to say anything about the opening, so it doesn't count.").font(.text(.body)).foregroundStyle(Theme.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func resultColor(_ kind: SparringResult.Kind) -> Color {
        switch kind {
        case .win: Theme.success
        case .loss: Theme.failure
        case .draw, .round: Theme.ink
        }
    }

    @ViewBuilder private func buttons(_ game: ChessGame?, mistakes: [Puzzle]) -> some View {
        let again = controller.isRound || controller.course != nil ? "Next round" : "Play again"
        VStack(spacing: 2) {
            if !mistakes.isEmpty, !fixed, let game {
                HStack(spacing: 10) {
                    Button(fixTitle(mistakes)) {
                        for p in mistakes { store.addPersonal(p, gameId: game.id) }
                        fixed = true
                        store.state.askedGames.insert(game.id)
                        fixing = FixSheet(items: mistakes.map { MixItem(puzzle: $0, context: .personal) })
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button(again, action: playAgain).buttonStyle(SecondaryButtonStyle())
                }
            } else {
                Button(again, action: playAgain).buttonStyle(PrimaryButtonStyle())
            }
            HStack {
                if controller.result?.kind == .round, let game, let on = SparringGameConfig.playOut(game, band: config.band, userElo: config.userElo) {
                    Button("Play this one out") { onNext(on) }.buttonStyle(QuietButtonStyle())
                }
                if game != nil {
                    Button("Full review") { showReview = true }.buttonStyle(QuietButtonStyle())
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.5)
    }

    /// "Fix move 6", or how many there are.
    private func fixTitle(_ mistakes: [Puzzle]) -> String {
        guard mistakes.count == 1, let ply = AutoPractice.ply(of: mistakes[0]) else { return "Fix \(mistakes.count) moves" }
        return "Fix move \(ply / 2 + 1)"
    }

    private func playAgain() {
        Haptics.tap()
        if let course = controller.course {
            guard let p = store.state.courses[course.id] else { return dismiss() }
            onNext(SparringGameConfig(course: course, progress: p, userElo: config.userElo))
        } else {
            // The other color this time.
            onNext(SparringGameConfig(userColor: config.userColor.opposite, band: config.band, userElo: config.userElo,
                                      clock: config.clock.map { GameClock($0.control) }))
        }
    }

    private var sans: [String] { zip(controller.positions, controller.moves).map { $0.san($1) } }

    /// Puts a half-move on the board, with what would have been better when it was a slip.
    private func show(_ ply: Int) {
        guard controller.result != nil, controller.positions.indices.contains(ply) else { return }
        withAnimation(.smooth(duration: 0.2)) {
            controller.board.setPosition(controller.positions[ply], lastMove: ply > 0 ? controller.moves[ply - 1] : nil)
        }
        controller.board.arrows = []
        if let a = finished?.analysis, a.classes.indices.contains(ply), a.classes[ply].symbol != nil,
           controller.positions[ply].turn == config.userColor, let best = a.best[ply].flatMap({ Move(uci: $0) }) {
            let played = controller.moves[ply]
            controller.board.arrows = [BoardArrow(from: played.from, to: played.to, color: Theme.slip), BoardArrow(from: best.from, to: best.to)]
        }
    }
}

/// The moves so far, two to a line like on paper. Tap one to see the board as it was.
private struct ScoreSheet: View {
    let sans: [String]
    /// The half-move on the board.
    let ply: Int
    var onSelect: (Int) -> Void

    @ScaledMetric(relativeTo: .body) private var numberWidth: CGFloat = 32

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(stride(from: 0, to: sans.count, by: 2)), id: \.self) { i in
                        HStack(spacing: 8) {
                            Text("\(i / 2 + 1)").font(.number(.subheadline, .regular)).foregroundStyle(Theme.quiet)
                                .frame(width: numberWidth, alignment: .leading)
                            cell(i)
                            if i + 1 < sans.count { cell(i + 1) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                        }
                        .overlay(alignment: .bottom) { Hairline() }
                        .id(i / 2)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .overlay {
                if sans.isEmpty { Text("The moves show up here as you play.").font(.subheadline).foregroundStyle(Theme.quiet) }
            }
            .onAppear { proxy.scrollTo((sans.count - 1) / 2, anchor: .bottom) }
            .onChange(of: sans.count) { _, n in withAnimation(.smooth(duration: 0.25)) { proxy.scrollTo((n - 1) / 2, anchor: .bottom) } }
        }
    }

    private func cell(_ i: Int) -> some View {
        let current = ply == i + 1
        return Button { onSelect(i + 1) } label: {
            Text(sans[i]).font(.move(.body, current ? .bold : .regular)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .background(current ? Theme.accentSoft : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the board after this move")
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// A game review on top of whatever you were doing.
struct ReviewCover: View {
    let gameId: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            GameReviewView(gameId: gameId)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

// MARK: - Free game settings

struct SparringSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(FreeGame.bandKey) private var storedBand = 0
    @AppStorage(FreeGame.sideKey) private var storedSide = SparringSide.random.rawValue
    @AppStorage(FreeGame.timeKey) private var storedTime = TimeControl.usual
    /// Best guess at the user's playing strength (latest chess.com rating), if known.
    let suggestedRating: Int?

    private var band: Int { storedBand > 0 ? storedBand : FreeGame.defaultBand(suggestedRating) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Partner's rating").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                            Spacer(minLength: 8)
                            Text(SparringLevel.label(band)).font(.number(.headline)).foregroundStyle(Theme.ink).contentTransition(.numericText())
                        }
                        Slider(value: Binding(get: { Double(SparringLevel.bands.firstIndex(of: band) ?? 2) },
                                              set: { storedBand = SparringLevel.bands[Int($0.rounded())] }),
                               in: 0...Double(SparringLevel.bands.count - 1), step: 1)
                            .accessibilityLabel("Partner's rating")
                            .accessibilityValue(SparringLevel.label(band))
                            .onChange(of: storedBand) { _, _ in Haptics.tap() }
                        Text(suggestedRating.map { "On the Lichess scale. Your chess.com \(String($0)) is about \(String(SparringLevel.lichess(fromChessCom: $0))) there." }
                             ?? "On the Lichess scale, which runs higher than chess.com's.")
                            .font(.footnote).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                    .row()
                    VStack(alignment: .leading, spacing: 10) {
                        Text("You play").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                        Picker("You play", selection: $storedSide) {
                            ForEach(SparringSide.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                    }
                    .row()
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Time each").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                        Picker("Time each", selection: $storedTime) {
                            Text("None").tag(TimeControl.none)
                            ForEach(TimeControl.all) { Text($0.label).tag($0.id) }
                        }
                        .pickerStyle(.segmented)
                    }
                    .row()
                }
                .padding(.horizontal, 16)
            }
            .page()
            .navigationTitle("Free game")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

/// A full game without an opening to learn. Starts with the settings used last.
enum FreeGame {
    static let bandKey = "sparring.band", sideKey = "sparring.side", timeKey = "sparring.time"

    static func defaultBand(_ chessCom: Int?) -> Int { chessCom.map { SparringLevel.band(for: SparringLevel.lichess(fromChessCom: $0)) } ?? 1200 }

    static func band(_ chessCom: Int?) -> Int {
        let stored = UserDefaults.standard.integer(forKey: bandKey)
        return stored > 0 ? stored : defaultBand(chessCom)
    }
    static var side: SparringSide { UserDefaults.standard.string(forKey: sideKey).flatMap(SparringSide.init) ?? .random }

    /// Ten minutes each unless you picked something else. Nil without a clock.
    static var time: TimeControl? {
        let id = UserDefaults.standard.string(forKey: timeKey) ?? TimeControl.usual
        return TimeControl.all.first { $0.id == id }
    }

    static func config(_ chessCom: Int?) -> SparringGameConfig {
        let band = band(chessCom)
        return SparringGameConfig(userColor: side.resolve(), band: band,
                                  userElo: chessCom.map(SparringLevel.lichess(fromChessCom:)) ?? SparringLevel.elo(band),
                                  clock: time.map { GameClock($0) })
    }
}

extension GamesStore {
    /// Latest chess.com rating (rapid first), used to pitch the partner at your level.
    func chessComRating(username: String) -> Int? {
        let mine = visibleGames(username: username.trimmingCharacters(in: .whitespaces)).filter { $0.source == .chesscom && $0.userColorKnown }
        return (mine.first { $0.timeClass == "rapid" } ?? mine.first)?.user.rating
    }
}

/// The free game in the Library: one tap plays, "Change" picks the partner.
struct FreeGameRow: View {
    var play: () -> Void
    @State private var showSetup = false
    @ObservedObject private var saved = SparringSave.shared
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @AppStorage(FreeGame.bandKey) private var storedBand = 0
    @AppStorage(FreeGame.sideKey) private var storedSide = SparringSide.random.rawValue
    @AppStorage(FreeGame.timeKey) private var storedTime = TimeControl.usual

    var body: some View {
        let time = TimeControl.all.first { $0.id == storedTime }?.sentence ?? "No clock"
        let rating = games.chessComRating(username: store.state.settings.username)
        let band = storedBand > 0 ? storedBand : FreeGame.defaultBand(rating)
        let side = SparringSide(rawValue: storedSide) ?? .random
        VStack(alignment: .leading, spacing: 12) {
            if let game = saved.current {
                Text("Unfinished: \(game.summary)").font(.subheadline).foregroundStyle(Theme.quiet)
            } else {
                Text("Any opening, played to the end against a partner who plays like a person rated \(SparringLevel.label(band)). \(side == .random ? "Random color." : "You play \(side.title).") \(time).")
                    .font(.subheadline).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(saved.current == nil ? "Play" : "Resume", action: play).buttonStyle(SmallButtonStyle(filled: true))
                if saved.current == nil { Button("Change game") { showSetup = true }.buttonStyle(SmallButtonStyle()) }
            }
            .disabled(!MaiaEngine.isBundled)
        }
        .row()
        .sheet(isPresented: $showSetup) { SparringSetupView(suggestedRating: rating) }
    }
}
