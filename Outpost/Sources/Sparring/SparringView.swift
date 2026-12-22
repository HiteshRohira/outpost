import SwiftUI

// MARK: - Strength levels

/// Maia-2 knows 11 rating bands; the picker offers exactly those, so the label never overpromises.
/// These are Lichess ratings, because that's where Maia and the opening data come from.
enum SparringLevel {
    static let bands: [Int] = [1000, 1100, 1200, 1300, 1400, 1500, 1600, 1700, 1800, 1900, 2000]

    static func band(for rating: Int) -> Int {
        if rating < 1100 { return 1000 }
        if rating >= 2000 { return 2000 }
        return (rating / 100) * 100
    }

    static func label(_ band: Int) -> String {
        switch band {
        case ..<1100: "Under 1100"
        case 2000...: "2000+"
        default: "\(band)–\(band + 99)"
        }
    }

    /// Representative Elo to feed the model for a band.
    static func elo(_ band: Int) -> Int { band < 1100 ? 1000 : band + 50 }

    /// The same player's usual rating on Lichess, which runs higher than chess.com's, most of all for
    /// beginners. A straight line through the published rapid comparisons (1000 → 1430, 1600 → 1865,
    /// 1800 → 2015); any one player can be about 100 off either way.
    static func lichess(fromChessCom r: Int) -> Int { Int((1430 + 0.73 * Double(r - 1000)).rounded()) }
}

enum SparringSide: String, CaseIterable, Identifiable {
    case white, random, black
    var id: String { rawValue }
    var title: String {
        switch self {
        case .white: "White"
        case .random: "Random"
        case .black: "Black"
        }
    }
    func resolve() -> PieceColor {
        switch self {
        case .white: .white
        case .black: .black
        case .random: Bool.random() ? .white : .black
        }
    }
}

struct SparringResult: Equatable {
    enum Kind { case win, loss, draw }
    let kind: Kind
    let reason: String

    var title: String {
        switch kind {
        case .win: "You won"
        case .loss: "You lost"
        case .draw: "Draw"
        }
    }

    /// chess.com-style result codes, so finished games read like imported ones.
    func codes(userColor: PieceColor) -> (white: String, black: String) {
        let mine: String, theirs: String
        switch kind {
        case .win: mine = "win"; theirs = reason == "Resigned" ? "resigned" : "checkmated"
        case .loss: mine = reason == "Resigned" ? "resigned" : "checkmated"; theirs = "win"
        case .draw:
            let code = reason == "Stalemate" ? "stalemate" : reason == "Repetition" ? "repetition"
                : reason == "Insufficient material" ? "insufficient" : "50move"
            mine = code; theirs = code
        }
        return userColor == .white ? (mine, theirs) : (theirs, mine)
    }
}

// MARK: - Controller

@MainActor
final class SparringController: ObservableObject {
    let board: BoardModel
    let userColor: PieceColor
    let opponentBand: Int
    let userElo: Int
    let startedAt: Date
    let course: OpeningCourse?
    let courseLevel: Int?
    /// Set when playing on from an earlier position; those games aren't kept if you leave.
    let fromPly: Int?
    private let style: OpeningPartner.Style
    /// The half-move where the partner made its planned mistake; one per game.
    private(set) var mistakePly: Int?

    @Published private(set) var thinking = false
    @Published private(set) var result: SparringResult?
    @Published private(set) var moves: [Move] = []
    @Published private(set) var engineMissing = false
    /// Set once the game is over, unless it was too short to keep.
    @Published private(set) var finishedGame: ChessGame?

    private var positions: [Position] = [.start]
    private var replyTask: Task<Void, Never>?
    private var username = ""
    private var onFinish: ((ChessGame, _ saved: @escaping @MainActor () -> Void) -> Void)?

    init(config: SparringGameConfig) {
        userColor = config.userColor
        opponentBand = config.band
        userElo = config.userElo
        startedAt = config.startedAt
        course = OpeningCourse.course(config.course)
        courseLevel = config.courseLevel
        fromPly = config.fromPly
        style = config.style
        mistakePly = config.mistakePly
        board = BoardModel(position: .start, orientation: config.userColor)
        board.userColor = config.userColor
        for m in config.playedMoves { record(m) }
        board.replay(config.playedMoves)
        board.onUserMove = { [weak self] m in self?.userPlayed(m) }
    }

    var position: Position { positions.last ?? .start }
    var canTakeBack: Bool { result == nil && userMoveCount > 0 && moves.count > (fromPly ?? 0) + (position.turn == userColor ? 1 : 0) }
    /// Moves made in this sitting.
    var newMoveCount: Int { moves.count - (fromPly ?? 0) }

    /// Shows a move that fits the opening, while it is still being played from known positions.
    func showOpeningMove() {
        guard let m = suggestedMove else { return }
        board.arrows = [BoardArrow(from: m.from, to: m.to, color: Theme.hint)]
        Haptics.tap()
    }

    var suggestedMove: Move? {
        guard let course, result == nil, !thinking, position.turn == userColor, moves.count < OpeningDebrief.endPly else { return nil }
        return course.recommendedMove(in: position)
    }
    private var userMoveCount: Int {
        // The user's moves are at even plies as White, odd plies as Black.
        let first = userColor == .white ? 0 : 1
        return moves.count > first ? (moves.count - first + 1) / 2 : 0
    }

    /// Begins or resumes the game. `onFinish` gets the finished game as soon as it ends, and calls `saved` once it is stored.
    func start(username: String, onFinish: @escaping (ChessGame, _ saved: @escaping @MainActor () -> Void) -> Void) {
        self.username = username
        self.onFinish = onFinish
        guard result == nil, !thinking else { return }
        if moves.isEmpty { Sounds.play(.start) }
        // The app may have quit between the last move and the result.
        if !moves.isEmpty, checkGameOver() { return }
        if position.turn != userColor { scheduleReply() }
    }

    func stop() {
        replyTask?.cancel()
        thinking = false
        onFinish = nil
    }

    private func userPlayed(_ m: Move) {
        board.arrows = []
        record(m)
        save()
        if !checkGameOver() { scheduleReply() }
    }

    private func record(_ m: Move) {
        positions.append(position.applying(m))
        moves.append(m)
    }

    /// Keeps the game for later. Before the user's first move there is nothing worth keeping.
    private func save() {
        guard fromPly == nil else { return }
        guard userMoveCount > 0 else { SparringSave.shared.clear(); return }
        SparringSave.shared.store(SavedSparringGame(startedAt: startedAt, userColor: userColor, band: opponentBand,
                                                    userElo: userElo, moves: moves.map(\.uci),
                                                    course: course?.id, courseLevel: courseLevel, style: style, mistakePly: mistakePly))
    }

    private func scheduleReply() {
        board.interactive = false
        thinking = true
        let pos = position
        let elo = SparringLevel.elo(opponentBand)
        let oppo = userElo
        let ply = moves.count
        let style = style, slipped = mistakePly != nil || (course?.isStillComing(after: moves) ?? false)
        // A course can need the partner's first move to happen at all (1. e4 for the Caro-Kann).
        let forced = course?.partnerStart[safe: ply / 2].flatMap { Move(uci: $0) }.flatMap { pos.isLegal($0) ? $0 : nil }
        replyTask = Task { [weak self] in
            let clock = ContinuousClock()
            let started = clock.now
            let choice: OpeningPartner.Choice?
            if let forced { choice = .init(move: forced, isMistake: false) } else {
                choice = await MaiaEngine.shared.reply(in: pos, ply: ply, elo: elo, opponentElo: oppo, style: style, mistakeMade: slipped)
            }
            // A short, human pause so replies don't land instantly. Quicker in the opening
            // and when there's only one legal move.
            let pause: Double
            if pos.legalMoves.count == 1 { pause = 0.35 }
            else if ply < 8 { pause = .random(in: 0.35...0.8) }
            else { pause = .random(in: 0.6...1.5) + (pos.isInCheck ? 0.3 : 0) }
            let elapsed = Double(started.duration(to: clock.now).components.attoseconds) / 1e18
                + Double(started.duration(to: clock.now).components.seconds)
            if pause > elapsed { try? await Task.sleep(for: .seconds(pause - elapsed)) }
            guard let self, !Task.isCancelled, self.position == pos else { return }
            self.thinking = false
            guard let choice else {
                Log.sparring.error("Maia returned no move at ply \(ply)")
                self.engineMissing = true
                return
            }
            if choice.isMistake, self.mistakePly == nil { self.mistakePly = self.moves.count }
            self.board.play(choice.move)
            self.record(choice.move)
            self.save()
            if !self.checkGameOver() { self.board.interactive = true }
        }
    }

    /// Takes back the user's last move (and the reply to it, if one was played).
    func takeBack() {
        guard canTakeBack else { return }
        replyTask?.cancel()
        thinking = false
        let lastWasUser = position.turn != userColor
        let count = lastWasUser ? 1 : 2
        for _ in 0..<count {
            board.undo()
            moves.removeLast()
            positions.removeLast()
        }
        // Taking the mistake back gives the partner another go at one.
        if let ply = mistakePly, ply >= moves.count { mistakePly = nil }
        save()
        board.arrows = []
        board.interactive = true
        Haptics.tap()
    }

    func resign() {
        guard result == nil else { return }
        replyTask?.cancel()
        thinking = false
        finish(SparringResult(kind: .loss, reason: "Resigned"))
    }

    @discardableResult
    private func checkGameOver() -> Bool {
        let p = position
        var r: SparringResult?
        switch p.outcome {
        case .checkmate(let winner):
            r = SparringResult(kind: winner == userColor ? .win : .loss, reason: "Checkmate")
        case .stalemate: r = SparringResult(kind: .draw, reason: "Stalemate")
        case .insufficientMaterial: r = SparringResult(kind: .draw, reason: "Insufficient material")
        case .fiftyMoveRule: r = SparringResult(kind: .draw, reason: "50-move rule")
        case nil:
            let key = p.repetitionKey
            if positions.filter({ $0.repetitionKey == key }).count >= 3 {
                r = SparringResult(kind: .draw, reason: "Repetition")
            }
        }
        guard let r else { return false }
        finish(r)
        return true
    }

    private func finish(_ r: SparringResult) {
        Log.sparring.info("Game over: \(r.title, privacy: .public) by \(r.reason, privacy: .public) after \(self.moves.count) plies, partner \(self.opponentBand)")
        board.interactive = false
        // The unfinished copy goes only once the finished game is safely on disk.
        let game = moves.count >= 2 && newMoveCount > 0 ? makeGame(r) : nil
        let started = fromPly == nil ? startedAt : nil
        // Let go of the callback: it holds the screen, which holds this.
        let report = onFinish
        onFinish = nil
        if let game { report?(game) { SparringSave.shared.clear(startedAt: started) } }
        else { SparringSave.shared.clear(startedAt: started) }
        withAnimation(.smooth) {
            finishedGame = game
            result = r
        }
        switch r.kind {
        case .win: Haptics.success()
        case .loss: Haptics.failure()
        case .draw:
            Haptics.warning()
            if r.reason == "Repetition" || r.reason == "50-move rule" { Sounds.play(.draw, after: 0.3) }
        }
    }

    /// The finished game as a ChessGame, ready for Stockfish review in Games.
    private func makeGame(_ result: SparringResult) -> ChessGame {
        let me = username.isEmpty ? "You" : username
        let partner = "Sparring \(SparringLevel.label(opponentBand))"
        let codes = result.codes(userColor: userColor)
        let resultTag: String
        switch (result.kind, userColor) {
        case (.draw, _): resultTag = "1/2-1/2"
        case (.win, .white), (.loss, .black): resultTag = "1-0"
        default: resultTag = "0-1"
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy.MM.dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        var pgn = """
        [Event "Outpost sparring"]
        [Site "Outpost"]
        [Date "\(df.string(from: startedAt))"]
        [White "\(userColor == .white ? me : partner)"]
        [Black "\(userColor == .black ? me : partner)"]
        [Result "\(resultTag)"]


        """
        var body: [String] = []
        for (i, m) in moves.enumerated() {
            if i % 2 == 0 { body.append("\(i / 2 + 1).") }
            body.append(positions[i].san(m))
        }
        body.append(resultTag)
        pgn += body.joined(separator: " ")

        let opponentRating = SparringLevel.elo(opponentBand)
        let white = GamePlayer(username: userColor == .white ? me : partner,
                               rating: userColor == .white ? nil : opponentRating, result: codes.white)
        let black = GamePlayer(username: userColor == .black ? me : partner,
                               rating: userColor == .black ? nil : opponentRating, result: codes.black)
        return ChessGame(id: ChessGame.sparringId(startedAt: startedAt), url: nil, pgn: pgn,
                         endTime: Date(), timeClass: "sparring", white: white, black: black,
                         userColor: userColor, userColorKnown: true, source: .sparring, analysis: nil,
                         course: course?.id, courseLevel: courseLevel, fromPly: fromPly)
    }
}

// MARK: - Setup

struct SparringSetupView: View {
    /// Best guess at the user's playing strength (latest chess.com rating), if known.
    let suggestedRating: Int?
    var onReview: (ChessGame) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("sparring.band") private var storedBand = 0
    @AppStorage("sparring.side") private var storedSide = SparringSide.random.rawValue
    @State private var band = 1200
    @State private var game: SparringGameConfig?
    @State private var confirmReplace = false
    @ObservedObject private var saved = SparringSave.shared

    private var bandIndex: Int { SparringLevel.bands.firstIndex(of: band) ?? 2 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let unfinished = saved.current {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Unfinished game").font(.headline)
                                Text(unfinished.summary)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Button("Resume game") { resume(unfinished) }
                                .buttonStyle(PrimaryButtonStyle())
                                .disabled(!MaiaEngine.isBundled)
                        }
                        .card()
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "person.2.fill")
                            .font(.title)
                            .foregroundStyle(Theme.accent)
                        Text("A partner who plays like a person at your level: openings from real games, then the same habits and slips.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Partner's rating").font(.headline)
                                Text("Lichess scale").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(SparringLevel.label(band))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(Theme.accent)
                                .contentTransition(.numericText())
                        }
                        Slider(value: Binding(get: { Double(bandIndex) },
                                              set: { band = SparringLevel.bands[Int($0.rounded())] }),
                               in: 0...Double(SparringLevel.bands.count - 1), step: 1)
                            .tint(Theme.accent)
                            .accessibilityLabel("Partner's rating")
                            .accessibilityValue(SparringLevel.label(band))
                            .onChange(of: band) { _, _ in Haptics.tap() }
                        if let r = suggestedRating {
                            Button {
                                withAnimation { band = SparringLevel.band(for: SparringLevel.lichess(fromChessCom: r)) }
                            } label: {
                                Label("Match me: chess.com \(String(r)) is about \(String(SparringLevel.lichess(fromChessCom: r))) on Lichess",
                                      systemImage: "person.crop.circle")
                                    .font(.footnote)
                                    .multilineTextAlignment(.leading)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("You play").font(.headline)
                        Picker("You play", selection: $storedSide) {
                            ForEach(SparringSide.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                    }
                    .card()

                    if !MaiaEngine.isBundled {
                        Label("The sparring model isn't in this build.", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                    }

                    Group {
                        if saved.current == nil {
                            Button("Start game", action: startNew)
                                .buttonStyle(PrimaryButtonStyle())
                        } else {
                            Button("Start a new game") { confirmReplace = true }
                                .buttonStyle(SecondaryButtonStyle())
                                .confirmationDialog("Start a new game? Your unfinished game will be deleted.",
                                                    isPresented: $confirmReplace, titleVisibility: .visible) {
                                    Button("Delete it and start new", role: .destructive, action: startNew)
                                }
                        }
                    }
                    .disabled(!MaiaEngine.isBundled)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Sparring")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .onAppear {
                if storedBand > 0 { band = storedBand }
                else if let r = suggestedRating { band = SparringLevel.band(for: SparringLevel.lichess(fromChessCom: r)) }
                Task { await MaiaEngine.shared.load() } // warm up while the user picks
            }
            .fullScreenCover(item: $game) { cfg in
                // The presenter dismisses this whole flow, then opens the review.
                SparringGameView(config: cfg, onReview: onReview)
            }
        }
    }

    private func startNew() {
        SparringSave.shared.clear()
        storedBand = band
        let side = (SparringSide(rawValue: storedSide) ?? .random).resolve()
        game = SparringGameConfig(userColor: side, band: band,
                                  userElo: suggestedRating.map(SparringLevel.lichess(fromChessCom:)) ?? SparringLevel.elo(band))
    }

    private func resume(_ unfinished: SavedSparringGame) {
        game = SparringGameConfig(resuming: unfinished)
    }
}

struct SparringGameConfig: Identifiable {
    let id = UUID()
    let userColor: PieceColor
    let band: Int
    let userElo: Int
    var startedAt = Date()
    /// Moves already on the board when resuming.
    var playedMoves: [Move] = []
    var course: String? = nil
    var courseLevel: Int? = nil
    var style: OpeningPartner.Style = .common
    var mistakePly: Int? = nil
    var fromPly: Int? = nil
}

extension SparringGameConfig {
    /// Picks up a saved game. A save that no longer makes sense is dropped, and this is nil.
    @MainActor
    init?(resuming saved: SavedSparringGame) {
        guard let moves = saved.replay() else {
            Log.sparring.error("Saved game has a move that doesn't fit: \(saved.moves.joined(separator: " "), privacy: .public)")
            Haptics.warning()
            SparringSave.shared.clear()
            return nil
        }
        Log.sparring.info("Resuming after \(moves.count) plies")
        self.init(userColor: saved.userColor, band: saved.band, userElo: saved.userElo, startedAt: saved.startedAt,
                  playedMoves: moves, course: saved.course, courseLevel: saved.courseLevel,
                  style: saved.style ?? .common, mistakePly: saved.mistakePly)
    }

    /// The next game of an opening course.
    init(course: OpeningCourse, progress: CourseProgress, userElo: Int?) {
        self.init(userColor: course.side, band: progress.band, userElo: userElo ?? SparringLevel.elo(progress.band),
                  course: course.id, courseLevel: progress.level, style: CourseProgress.rollStyle(level: progress.level))
    }
}

// MARK: - Game

struct SparringGameView: View {
    let config: SparringGameConfig
    var onReview: (ChessGame) -> Void

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller: SparringController
    @State private var confirmResign = false
    @State private var confirmLeave = false
    @State private var showIdeas = false
    @State private var practice: PracticeSheet?
    /// Course level before this game, to notice when it moved you up.
    @State private var levelBefore = 0

    private struct PracticeSheet: Identifiable { let id = UUID(); let items: [MixItem] }

    init(config: SparringGameConfig, onReview: @escaping (ChessGame) -> Void) {
        self.config = config
        self.onReview = onReview
        _controller = StateObject(wrappedValue: SparringController(config: config))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 16)
                .padding(.top, 8)
            playerRow(name: "Partner", detail: SparringLevel.label(config.band),
                      color: config.userColor.opposite, active: controller.thinking)
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
            BoardView(model: controller.board, showCoordinates: store.state.settings.showCoordinates)
                .padding(.horizontal, 6)
            playerRow(name: "You", detail: nil, color: config.userColor,
                      active: controller.result == nil && !controller.thinking && controller.position.turn == config.userColor)
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
            Spacer(minLength: 8)
            bottomArea
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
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
        .fullScreenCover(item: $practice) { p in
            PuzzleSessionView(source: .list(p.items, title: "From this game")) { practice = nil }
        }
        .sheet(isPresented: $showIdeas) {
            if let c = controller.course { CourseIdeasSheet(course: c) }
        }
        .onDisappear { controller.stop() }
    }

    private var topBar: some View {
        HStack {
            Button {
                // Saved after every move, so it can be resumed from the setup screen this returns to.
                if controller.fromPly != nil, controller.newMoveCount > 0, controller.result == nil {
                    confirmLeave = true
                    return
                }
                controller.stop()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .confirmationDialog("Leave this game? Games played from a position aren't saved until they end.",
                                isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Leave", role: .destructive) { controller.stop(); dismiss() }
            }
            Spacer()
            VStack(spacing: 0) {
                Text(controller.course?.name ?? "Sparring").font(.headline)
                if let from = controller.fromPly {
                    Text("From move \(from / 2 + 1)").font(.caption).foregroundStyle(.secondary)
                } else if let level = controller.courseLevel {
                    Text("Level \(level)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if controller.course != nil {
                Button { showIdeas = true } label: {
                    Image(systemName: "book")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 34, height: 34)
                        .background(Theme.accentSoft, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Opening ideas")
            } else {
                Color.clear.frame(width: 34, height: 34)
            }
        }
    }

    private func playerRow(name: String, detail: String?, color: PieceColor, active: Bool) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color == .white ? Color.white : Color.black)
                .overlay(Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1))
                .frame(width: 14, height: 14)
            Text(name).font(.subheadline.weight(.semibold))
            if let detail {
                Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            if active {
                if name == "Partner" {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Your move").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: active)
    }

    @ViewBuilder private var bottomArea: some View {
        if let r = controller.result {
            VStack(spacing: 12) {
                VStack(spacing: 4) {
                    Text(r.title).font(.title2.weight(.bold))
                        .foregroundStyle(r.kind == .win ? Theme.success : r.kind == .loss ? Theme.failure : .primary)
                    let count = (controller.moves.count + 1) / 2
                    Text("\(r.reason) · \(count) move\(count == 1 ? "" : "s")\(controller.finishedGame == nil ? "" : " · Saved to Games")")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .card()
                if let g = controller.finishedGame, let course = controller.course { courseResult(g, course) }
                if let g = controller.finishedGame {
                    Button {
                        onReview(g)
                    } label: {
                        Label("Review with Stockfish", systemImage: "cpu")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                Button("Done") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if controller.engineMissing {
            Label("The sparring model couldn't load on this device.", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Theme.warning)
        } else {
            // Training wheels: level 1 will show you a move.
            if controller.courseLevel == 1, controller.suggestedMove != nil, controller.board.arrows.isEmpty {
                Button { controller.showOpeningMove() } label: {
                    Label("Show me a move", systemImage: "lightbulb").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Theme.accent)
                .padding(.bottom, 10)
            }
            HStack(spacing: 12) {
                Button {
                    controller.takeBack()
                } label: {
                    Label("Take back", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(!controller.canTakeBack)
                Button {
                    confirmResign = true
                } label: {
                    Label("Resign", systemImage: "flag")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(controller.moves.isEmpty)
                .confirmationDialog("Resign this game?", isPresented: $confirmResign, titleVisibility: .visible) {
                    Button("Resign", role: .destructive) { controller.resign() }
                }
            }
        }
    }
}

extension SparringGameView {
    /// How the opening went, once Stockfish has looked at the game.
    @ViewBuilder fileprivate func courseResult(_ g: ChessGame, _ course: OpeningCourse) -> some View {
        if let game = games.game(g.id), let a = game.analysis, let pgn = game.parsed {
            // None after a replay that began past the opening.
            if let debrief = OpeningDebrief(course: course, moves: pgn.moves, positions: pgn.positions, analysis: a,
                                            userColor: game.userColor, won: game.result == .win, fromPly: game.fromPly ?? 0) {
                let level = store.state.courses[course.id]?.level ?? 0
                OpeningDebriefCard(course: course, debrief: debrief, positions: pgn.positions,
                                   leveledUpTo: game.fromPly == nil && level > levelBefore ? level : nil)
            }
            let items = AutoPractice.puzzles(from: game, rating: Int(store.state.rating)).map { MixItem(puzzle: $0, context: .personal) }
            if !items.isEmpty {
                Button("Practice \(items.count == 1 ? "the position" : "\(items.count) positions") you missed") {
                    for i in items { store.addPersonal(i.puzzle, gameId: game.id) }
                    practice = PracticeSheet(items: items)
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        } else if games.soloProgress[g.id] != nil {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Looking at your opening…").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .card()
        }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Launching

/// Which sparring screen to open.
enum SparringEntry: Identifiable, Equatable {
    case setup
    /// The opening picker, or one opening's page.
    case openings(String?)

    var id: String {
        switch self {
        case .setup: "setup"
        case .openings(let c): "openings-\(c ?? "")"
        }
    }
}

/// Presents sparring or an opening course and, once a game is over, hands it to Games for review.
/// Shared by Learn and Train so both open the same flow.
private struct SparringSheet: ViewModifier {
    @Binding var entry: SparringEntry?
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var games: GamesStore
    /// Game to open in Games once the sheet (and the game screen on top of it) has fully closed.
    @State private var pendingReview: String?

    /// Latest chess.com rating (rapid first), used to pitch the partner at the user's level.
    private var chessComRating: Int? {
        let mine = games.visibleGames(username: store.state.settings.username.trimmingCharacters(in: .whitespaces))
            .filter { $0.source == .chesscom && $0.userColorKnown }
        return (mine.first { $0.timeClass == "rapid" } ?? mine.first)?.user.rating
    }

    func body(content: Content) -> some View {
        content.sheet(item: $entry, onDismiss: openPendingReview) { e in
            let review = { (game: ChessGame) in
                Log.sparring.info("Review requested for \(game.id, privacy: .public), \(game.parsed?.moves.count ?? -1) plies")
                pendingReview = game.id
                entry = nil
            }
            Group {
                switch e {
                case .setup: SparringSetupView(suggestedRating: chessComRating, onReview: review)
                case .openings(let id): OpeningsView(openAt: id, chessComRating: chessComRating, onReview: review)
                }
            }
            .environmentObject(store)
            .environmentObject(games)
        }
    }

    /// Switching tabs and pushing the review while the sheet and game screen are still animating away
    /// can leave the Games screen half-drawn and stuck, so wait until the dismissal has finished.
    private func openPendingReview() {
        guard let id = pendingReview else { return }
        pendingReview = nil
        Log.sparring.info("Sheet dismissed, opening review for \(id, privacy: .public)")
        router.tab = .games
        // Let the tab switch land before pushing onto its stack.
        DispatchQueue.main.async { router.openGameId = id }
    }
}

extension View {
    func sparringSheet(_ entry: Binding<SparringEntry?>) -> some View {
        modifier(SparringSheet(entry: entry))
    }
}

/// The "Spar with Maia" entry point card.
struct SparringRow: View {
    var action: () -> Void
    @ObservedObject private var saved = SparringSave.shared

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            if let game = saved.current {
                RowCard(symbol: "person.2.fill", title: "Resume your game with Maia", subtitle: game.summary)
            } else {
                RowCard(symbol: "person.2.fill", title: "Spar with Maia",
                        subtitle: "A full game against a human-like partner at your level")
            }
        }
        .buttonStyle(PressableStyle())
    }
}
