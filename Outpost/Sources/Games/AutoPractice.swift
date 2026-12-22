import Foundation

/// Turns games into practice without being asked: analyzes new ones, then saves the worst mistakes
/// as puzzles that come back in the Daily mix. Controlled by "Turn my games into practice" in You.
@MainActor
enum AutoPractice {
    static let perGame = 3
    static let perDay = 6
    /// Nothing new is added while this many positions from games are still waiting to be practiced: a mix
    /// holds about six reviews, and each position comes back five times, so a backlog would never clear.
    static let maxWaiting = 6
    static let gamesPerRun = 5
    static let maxAge: TimeInterval = 7 * 86400

    static var phoneIsReady: Bool {
        let info = ProcessInfo.processInfo
        return !info.isLowPowerModeEnabled && (info.thermalState == .nominal || info.thermalState == .fair)
    }

    /// Recent games still waiting for analysis, newest first.
    /// `practiced`: games with saved positions. Those are read whatever their age, so the positions can be checked.
    static func pending(in games: [ChessGame], coursesOnly: Bool = false, skipping: Set<String> = [], practiced: Set<String> = [], now: Date = Date()) -> [ChessGame] {
        Array(games.lazy.filter {
            $0.analysis == nil && $0.userColorKnown && !skipping.contains($0.id)
                && (practiced.contains($0.id) || $0.source != .pasted && now.timeIntervalSince($0.endTime) < maxAge && (!coursesOnly || $0.course != nil))
        }
        .sorted { $0.endTime > $1.endTime }
        .prefix(gamesPerRun))
    }

    /// Fills up practice from games already analyzed, then starts analyzing recent ones in the background,
    /// unless the phone needs to save power. With the setting off, only course games are analyzed, because
    /// they decide when you move up a level.
    static func run(store: Store, games: GamesStore) {
        let list = games.visibleGames(username: store.state.settings.username.trimmingCharacters(in: .whitespaces))
        let on = store.state.settings.autoPractice
        if on {
            // Reading a game back takes a moment, so only the newest few.
            store.addPractice(from: Array(list.lazy.filter { $0.analysis != nil && store.now().timeIntervalSince($0.endTime) < maxAge }.prefix(10)))
        }
        guard !games.isBatchAnalyzing, phoneIsReady else { return }
        let waiting = pending(in: list, coursesOnly: !on, skipping: games.failedAnalyses, practiced: Set(store.state.personalSource.values))
        guard !waiting.isEmpty else { return }
        games.startBatchAnalysis(from: waiting, level: store.state.settings.analysisLevel,
                                 benchmarkMsPerMove: store.state.settings.benchmarkMsPerMove, maxCount: gamesPerRun, quiet: true)
    }

    /// Mistakes worth practicing from one game, worst first.
    static func puzzles(from game: ChessGame, rating: Int) -> [Puzzle] { Array(fairPuzzles(from: game, rating: rating).prefix(perGame)) }

    /// Every mistake in the game that makes a fair puzzle, worst first. Most games have a few at most, and some have none.
    static func fairPuzzles(from game: ChessGame, rating: Int) -> [Puzzle] {
        guard let a = game.analysis, let pgn = game.parsed, a.fits(moves: pgn.moves) else { return [] }
        let positions = pgn.positions
        let from = game.fromPly ?? 0
        let drop = { (ply: Int) in a.evals[ply].win(for: game.userColor) - a.evals[ply + 1].win(for: game.userColor) }
        var found: [(ply: Int, puzzle: Puzzle)] = a.keyMoments.filter { $0.ply >= from && $0.lesson != nil }.compactMap { m in
            PersonalPuzzle.make(from: m, game: game, positions: positions, moves: pgn.moves, rating: rating).map { (m.ply, $0) }
        }
        // In an opening course smaller slips count too, and quiet moves: those first moves are what you're learning.
        if let course = OpeningCourse.course(game.course),
           let debrief = OpeningDebrief(course: course, moves: pgn.moves, positions: positions, analysis: a,
                                        userColor: game.userColor, won: game.result == .win, fromPly: from) {
            for m in debrief.moments where !found.contains(where: { $0.ply == m.ply }) {
                if let p = openingPuzzle("game-\(game.id)-\(m.ply)", ply: m.ply, game: game, positions: positions, moves: pgn.moves, rating: rating) {
                    found.append((m.ply, p))
                }
            }
        }
        return found.sorted { drop($0.ply) > drop($1.ply) }.map(\.puzzle)
    }

    /// Which half-move of its game a position came from. Personal puzzle ids are `game-<gameId>-<ply>`.
    static func ply(of p: Puzzle) -> Int? { p.id.split(separator: "-").last.flatMap { Int($0) } }

    /// An opening position people know. The answer is the sound move they play most, not the engine's favorite, and every
    /// other sound one counts too. Nil when nobody gets here, or when what you played was fine.
    static func openingPuzzle(_ id: String, ply: Int, game: ChessGame, positions: [Position], moves: [Move], rating: Int, evenIfFine: Bool = false) -> Puzzle? {
        guard let entry = OpeningData.shared?.entry(for: positions[ply]) else { return nil }
        let usual = entry.popularity(at: game.lichessElo, minimumGames: 0)?.map(\.reply) ?? entry.replies
        let sound = usual.filter { $0.drop <= OpeningCourse.soundDrop }.map(\.move)
        guard let answer = sound.first, evenIfFine || !sound.contains(moves[ply]) else { return nil }
        let others = sound.dropFirst().map(\.uci)
        guard ply > 0 else {
            return Puzzle(id: id, fen: positions[0].fen, moves: [answer.uci], rating: rating, themes: [], hasSetupMove: false, alternatives: others)
        }
        return Puzzle(id: id, fen: positions[ply - 1].fen, moves: [moves[ply - 1].uci, answer.uci],
                      rating: rating, themes: [], hasSetupMove: true, alternatives: others)
    }
}

extension Store {
    /// Called once for every finished analysis, whichever screen asked for it.
    func gameAnalyzed(_ game: ChessGame) {
        guard game.userColorKnown else { return }
        recordCourseGame(game)
        refreshPersonal(from: game)
        if state.settings.autoPractice { addPractice(from: [game]) }
    }

    /// A closer look can change what's worth practicing: positions already saved from this game are corrected, or dropped
    /// when they don't make a fair puzzle after all.
    private func refreshPersonal(from game: ChessGame) {
        let saved = state.personalSource.filter { $0.value == game.id }.map(\.key)
        guard !saved.isEmpty else { return }
        let fair = Dictionary(AutoPractice.fairPuzzles(from: game, rating: puzzleRating).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in saved {
            if let p = fair[id], let i = state.personal.firstIndex(where: { $0.id == id }) { state.personal[i] = p } else { dropPersonal(id) }
        }
    }

    private var puzzleRating: Int { Int((state.rating / 50).rounded() * 50) }

    /// Saves the worst mistakes of these games for the Daily mix, until there's enough for today.
    /// What doesn't fit now gets another chance on later days (see `AutoPractice.run`).
    func addPractice(from games: [ChessGame]) {
        let key = Self.dayKey(now())
        var added = state.autoAddedDay == key ? state.autoAdded : 0
        let own = Set(state.personal.map(\.id))
        var waiting = dueReviews().filter { own.contains($0.puzzleId) }.count
        let rating = puzzleRating
        for game in games where game.analysis != nil && game.userColorKnown {
            guard added < AutoPractice.perDay, waiting < AutoPractice.maxWaiting else { return }
            for (rank, p) in AutoPractice.puzzles(from: game, rating: rating).enumerated() {
                guard added < AutoPractice.perDay, waiting < AutoPractice.maxWaiting else { return }
                guard !hasPersonal(p.id), !state.removedPersonal.contains(p.id) else { continue }
                // The mix takes the latest due first: the newest game, and its worst mistake.
                addPersonal(p, gameId: game.id, due: game.endTime.addingTimeInterval(-Double(rank)))
                added += 1
                waiting += 1
                state.autoAddedDay = key
                state.autoAdded = added
            }
        }
    }

    // MARK: Opening courses

    /// Resigning before this many half-moves leaves your marks alone.
    static let shortestRound = 8

    func startCourse(_ course: OpeningCourse, band: Int) {
        if state.courses[course.id] == nil { state.courses[course.id] = CourseProgress(band: band) }
        state.activeCourse = course.id
        chooseOpening(course)
    }

    /// Makes this the opening you're learning with its color. Your level in the one it replaces is kept.
    func chooseOpening(_ course: OpeningCourse) {
        state.openings[course.side.rawValue] = course.id
    }

    func chosenOpening(_ side: PieceColor) -> OpeningCourse? { OpeningCourse.course(state.openings[side.rawValue]) }

    /// The opening to play next: with one for each color, they take turns.
    var nextOpening: OpeningCourse? {
        let last = OpeningCourse.course(state.activeCourse)?.side ?? .black
        return chosenOpening(last.opposite) ?? chosenOpening(last)
    }

    /// Counts a course game towards the next level. Games picked up from a later position don't count.
    private func recordCourseGame(_ game: ChessGame) {
        guard let course = OpeningCourse.course(game.course), game.fromPly == nil, let a = game.analysis, let pgn = game.parsed,
              var progress = state.courses[course.id], game.courseLevel == progress.level,
              game.opponent.rating == SparringLevel.elo(progress.band), // the partner was changed halfway
              // Stopping after a few moves isn't a bad opening, it's no opening at all.
              pgn.moves.count >= Self.shortestRound || game.user.result != "resigned",
              let debrief = OpeningDebrief(course: course, moves: pgn.moves, positions: pgn.positions, analysis: a,
                                          userColor: game.userColor, won: game.result == .win)
        else { return }
        // A round has no winner, so coming out well is the point it scores.
        let points = switch game.result { case .win: 1.0; case .draw: 0.5; case .loss: 0.0; case .unknown: debrief.isGood ? 1.0 : 0.0 }
        progress.add(CourseGame(gameId: game.id, date: game.endTime, goodOpening: debrief.isGood, points: points, helped: game.helped))
        state.courses[course.id] = progress
    }
}
