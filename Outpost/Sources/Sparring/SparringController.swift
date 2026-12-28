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
    /// `.round`: an opening round reached its last move. Nobody won or lost.
    enum Kind { case win, loss, draw, round }
    let kind: Kind
    let reason: String

    var title: String {
        switch kind {
        case .win: "You won"
        case .loss: "You lost"
        case .draw: "Draw"
        case .round: "Round over"
        }
    }

    static let outOfTime = "Time ran out", tooLittleToMate = "Time ran out, with too little left to mate"

    private var lost: String { reason == "Resigned" ? "resigned" : reason == Self.outOfTime ? "timeout" : "checkmated" }

    /// chess.com-style result codes, so finished games read like imported ones.
    func codes(userColor: PieceColor) -> (white: String, black: String) {
        let mine: String, theirs: String
        switch kind {
        case .win: mine = "win"; theirs = lost
        case .loss: mine = lost; theirs = "win"
        case .draw:
            let code = reason == "Stalemate" ? "stalemate" : reason == "Repetition" ? "repetition"
                : reason == "Insufficient material" ? "insufficient" : reason == Self.tooLittleToMate ? "timevsinsufficient" : "50move"
            mine = code; theirs = code
        case .round: mine = ""; theirs = ""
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
    /// The partner's reply you asked to practice against.
    private let reply: Move?
    /// You asked for a hint or took a move back.
    @Published private(set) var helped: Bool
    /// The half-move where the partner made its planned mistake; one per game.
    private(set) var mistakePly: Int?

    @Published private(set) var thinking = false
    @Published private(set) var result: SparringResult?
    @Published private(set) var moves: [Move] = []
    @Published private(set) var engineMissing = false
    /// Set once the game is over, unless it was too short to keep.
    @Published private(set) var finishedGame: ChessGame?

    /// Nil in games without a clock, like opening rounds.
    @Published private(set) var clock: GameClock?
    private var flagTask: Task<Void, Never>?
    /// False while the app is in the background or the game is closed. No time passes then.
    private var isPresent = false

    private(set) var positions: [Position] = [.start]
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
        reply = config.reply
        helped = config.helped
        clock = config.clock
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

    /// An opening round ends by itself after twelve moves. Games picked up from a position go on to the end.
    var isRound: Bool { course != nil && fromPly == nil }

    /// Shows a move that fits the opening, while it is still being played from known positions.
    func showOpeningMove() {
        guard let m = suggestedMove else { return }
        board.arrows = [BoardArrow(from: m.from, to: m.to)]
        helped = true
        save()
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
        isPresent = true
        // The app may have quit between the last move and the result.
        if !moves.isEmpty, checkGameOver() { return }
        runClock()
        if position.turn != userColor { scheduleReply() }
    }

    func stop() {
        replyTask?.cancel()
        thinking = false
        onFinish = nil
        leave()
    }

    // MARK: Time

    /// The app went to the background, or the game was closed.
    func leave() {
        guard isPresent else { return }
        isPresent = false
        flagTask?.cancel()
        guard clock != nil, result == nil else { return }
        clock?.pause()
        if userMoveCount > 0 { save() }
    }

    func comeBack() {
        guard !isPresent, result == nil, onFinish != nil else { return }
        isPresent = true
        runClock()
    }

    /// Lets the time of the side to move run. Like online, the first move of each side is free.
    private func runClock() {
        flagTask?.cancel()
        guard clock != nil else { return }
        clock?.pause()
        guard result == nil, isPresent, moves.count >= 2 else { return }
        let side = position.turn
        clock?.run(side)
        let left = clock?.left(side) ?? 0
        flagTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled else { return }
            self?.ranOut(side)
        }
    }

    private func ranOut(_ side: PieceColor) {
        guard result == nil, let clock, clock.running == side else { return }
        guard clock.left(side) <= 0 else { runClock(); return }
        replyTask?.cancel()
        thinking = false
        if !position.canMate(side.opposite) { finish(SparringResult(kind: .draw, reason: SparringResult.tooLittleToMate)) }
        else { finish(SparringResult(kind: side == userColor ? .loss : .win, reason: SparringResult.outOfTime)) }
    }

    private func userPlayed(_ m: Move) {
        board.arrows = []
        clock?.moved(userColor)
        record(m)
        runClock()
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
                                                    course: course?.id, courseLevel: courseLevel, style: style, mistakePly: mistakePly,
                                                    reply: reply?.uci, helped: helped, clock: clock))
    }

    private func scheduleReply() {
        board.interactive = false
        thinking = true
        let pos = position
        let elo = SparringLevel.elo(opponentBand)
        let oppo = userElo
        let ply = moves.count
        let left = clock?.left(position.turn)
        let style = style, slipped = mistakePly != nil || (course?.isStillComing(after: moves) ?? false)
        // A course can need the partner's first move to happen at all (1. e4 for the Caro-Kann).
        let forced = wantedReply ?? course?.partnerStart[safe: ply / 2].flatMap { Move(uci: $0) }.flatMap { pos.isLegal($0) ? $0 : nil }
        replyTask = Task { [weak self] in
            let clock = ContinuousClock()
            let started = clock.now
            let choice: OpeningPartner.Choice?
            if let forced { choice = .init(move: forced, isMistake: Self.isMistake(forced, in: pos)) } else {
                choice = await MaiaEngine.shared.reply(in: pos, ply: ply, elo: elo, opponentElo: oppo, style: style, mistakeMade: slipped)
            }
            // A short, human pause so replies don't land instantly. Quicker in the opening
            // and when there's only one legal move.
            let pause: Double
            if pos.legalMoves.count == 1 { pause = 0.35 }
            else if ply < 8 { pause = .random(in: 0.35...0.8) }
            else if let left { pause = Self.thinkingTime(left: left) }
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
            self.clock?.moved(pos.turn)
            self.board.play(choice.move)
            self.record(choice.move)
            self.runClock()
            self.save()
            if !self.checkGameOver() { self.board.interactive = true }
        }
    }

    /// With a clock the partner takes its time too, less as it runs low, but never so long that you're only waiting.
    static func thinkingTime(left: Double) -> Double { min(5, left / 60) * .random(in: 0.3...1) + min(0.4, left / 60) }

    /// Practicing against one reply: the partner follows the typical line until your opening is on the board, then plays it.
    private var wantedReply: Move? {
        guard let reply, let course else { return nil }
        let line = course.mainLineMoves, key = course.firstMoveCount
        guard moves.count <= key, moves == Array(line.prefix(moves.count)) else { return nil }
        return moves.count == key ? reply : line[moves.count]
    }

    private static func isMistake(_ m: Move, in p: Position) -> Bool {
        (OpeningData.shared?.entry(for: p)?.replies.first { $0.move == m }?.drop ?? 0) >= OpeningPartner.mistakeDrop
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
        helped = true
        // The time spent stays spent.
        runClock()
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
        if r == nil, isRound, moves.count >= OpeningDebrief.roundPly { r = SparringResult(kind: .round, reason: "Twelve moves each") }
        guard let r else { return false }
        finish(r)
        return true
    }

    private func finish(_ r: SparringResult) {
        Log.sparring.info("Game over: \(r.title, privacy: .public) by \(r.reason, privacy: .public) after \(self.moves.count) plies, partner \(self.opponentBand)")
        board.interactive = false
        board.pendingPromotion = nil
        flagTask?.cancel()
        clock?.pause()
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
        case .win, .round: Haptics.success()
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
        case (.round, _): resultTag = "*"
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
        [TimeControl "\(clock?.control.id ?? "-")"]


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
                         course: course?.id, courseLevel: courseLevel, fromPly: fromPly, helped: helped ? true : nil)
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
    var reply: Move? = nil
    var helped = false
    var clock: GameClock? = nil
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
                  style: saved.style ?? .common, mistakePly: saved.mistakePly,
                  reply: saved.reply.flatMap { Move(uci: $0) }, helped: saved.helped ?? false, clock: saved.clock)
    }

    /// The next round of an opening. `reply`: the partner's answer to practice against, instead of whatever comes.
    init(course: OpeningCourse, progress: CourseProgress, userElo: Int?, reply: Move? = nil) {
        self.init(userColor: course.side, band: progress.band, userElo: userElo ?? SparringLevel.elo(progress.band),
                  course: course.id, courseLevel: progress.level, style: CourseProgress.rollStyle(level: progress.level), reply: reply)
    }
}

extension SparringGameConfig {
    /// Goes on from where an opening round stopped, to the end of the game. It has no more say about your level.
    static func playOut(_ game: ChessGame, band: Int, userElo: Int) -> SparringGameConfig? {
        guard let moves = game.parsed?.moves else { return nil }
        return SparringGameConfig(userColor: game.userColor, band: band, userElo: userElo, playedMoves: moves,
                                  course: game.course, fromPly: moves.count)
    }
}

extension Position {
    /// Whether `side` has enough left to ever give mate. A lone king, or a king with one bishop or knight, doesn't.
    func canMate(_ side: PieceColor) -> Bool {
        let pieces = board.compactMap { $0 }.filter { $0.color == side && $0.kind != .king }
        return pieces.count > 1 || pieces.contains { [.pawn, .rook, .queen].contains($0.kind) }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
