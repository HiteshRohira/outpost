import Foundation

/// Turns games into practice without being asked: analyzes new ones, then saves the worst mistakes
/// as puzzles that come back in the Daily mix. Controlled by "Turn my games into practice" in You.
@MainActor
enum AutoPractice {
    static let perGame = 3
    /// The mix takes about six reviews a day, so much more than this would only pile up.
    static let perDay = 9
    static let gamesPerRun = 5
    static let maxAge: TimeInterval = 7 * 86400

    /// Recent games still waiting for analysis, newest first.
    static func pending(in games: [ChessGame], now: Date = Date()) -> [ChessGame] {
        Array(games.lazy.filter {
            $0.analysis == nil && $0.userColorKnown && $0.source != .pasted && now.timeIntervalSince($0.endTime) < maxAge
        }
        .sorted { $0.endTime > $1.endTime }
        .prefix(gamesPerRun))
    }

    /// Starts analyzing recent games in the background, unless the phone needs to save power.
    static func run(store: Store, games: GamesStore) {
        guard store.state.settings.autoPractice, !games.isBatchAnalyzing else { return }
        let info = ProcessInfo.processInfo
        guard !info.isLowPowerModeEnabled, info.thermalState == .nominal || info.thermalState == .fair else { return }
        let list = pending(in: games.visibleGames(username: store.state.settings.username.trimmingCharacters(in: .whitespaces)))
        guard !list.isEmpty else { return }
        games.startBatchAnalysis(from: list, level: store.state.settings.analysisLevel,
                                 benchmarkMsPerMove: store.state.settings.benchmarkMsPerMove, maxCount: gamesPerRun, quiet: true)
    }

    /// Mistakes worth practicing from one game, worst first.
    static func puzzles(from game: ChessGame, rating: Int) -> [Puzzle] {
        guard let a = game.analysis, let pgn = game.parsed, a.fits(moves: pgn.moves) else { return [] }
        let positions = pgn.positions
        let from = game.fromPly ?? 0
        let drop = { (ply: Int) in a.evals[ply].win(for: game.userColor) - a.evals[ply + 1].win(for: game.userColor) }
        var found: [(ply: Int, puzzle: Puzzle)] = a.keyMoments.filter { $0.ply >= from }.compactMap { m in
            PersonalPuzzle.make(from: m, game: game, positions: positions, moves: pgn.moves, rating: rating).map { (m.ply, $0) }
        }
        // In an opening course smaller slips count too: those first moves are what you're learning.
        if let course = OpeningCourse.course(game.course),
           let debrief = OpeningDebrief(course: course, moves: pgn.moves, positions: positions, analysis: a,
                                        userColor: game.userColor, fromPly: from) {
            for m in debrief.moments where !found.contains(where: { $0.ply == m.ply }) {
                found.append((m.ply, openingPuzzle(m, game: game, positions: positions, moves: pgn.moves, rating: rating)))
            }
        }
        return found.sorted { drop($0.ply) > drop($1.ply) }.prefix(perGame).map(\.puzzle)
    }

    static func openingPuzzle(_ m: OpeningDebrief.Moment, game: ChessGame, positions: [Position], moves: [Move], rating: Int) -> Puzzle {
        let id = "game-\(game.id)-\(m.ply)"
        // Openings rarely have just one right move: accept every sound one.
        let sound = OpeningData.shared?.entry(for: positions[m.ply])?.replies
            .filter { $0.drop <= OpeningCourse.soundDrop && $0.move != m.best && $0.move != m.played }.map(\.move.uci) ?? []
        guard m.ply > 0 else {
            return Puzzle(id: id, fen: positions[0].fen, moves: [m.best.uci], rating: rating, themes: [], hasSetupMove: false, alternatives: sound)
        }
        return Puzzle(id: id, fen: positions[m.ply - 1].fen, moves: [moves[m.ply - 1].uci, m.best.uci],
                      rating: rating, themes: [], hasSetupMove: true, alternatives: sound)
    }
}

extension Store {
    /// Called once for every finished analysis, whichever screen asked for it.
    func gameAnalyzed(_ game: ChessGame) {
        guard game.userColorKnown else { return }
        recordCourseGame(game)
        guard state.settings.autoPractice else { return }
        let key = Self.dayKey(now())
        if state.autoAddedDay != key { state.autoAddedDay = key; state.autoAdded = 0 }
        let rating = Int((state.rating / 50).rounded() * 50)
        for p in AutoPractice.puzzles(from: game, rating: rating) {
            guard state.autoAdded < AutoPractice.perDay else { return }
            guard !hasPersonal(p.id), !state.removedPersonal.contains(p.id) else { continue }
            addPersonal(p, gameId: game.id)
            state.autoAdded += 1
        }
    }

    // MARK: Opening courses

    func startCourse(_ course: OpeningCourse, band: Int) {
        if state.courses[course.id] == nil { state.courses[course.id] = CourseProgress(band: band) }
        state.activeCourse = course.id
    }

    /// Counts a course game towards the next level. Games picked up from a later position don't count.
    private func recordCourseGame(_ game: ChessGame) {
        guard let course = OpeningCourse.course(game.course), game.fromPly == nil, let a = game.analysis, let pgn = game.parsed,
              var progress = state.courses[course.id], game.courseLevel == progress.level,
              let debrief = OpeningDebrief(course: course, moves: pgn.moves, positions: pgn.positions, analysis: a, userColor: game.userColor)
        else { return }
        let points = switch game.result { case .win: 1.0; case .draw: 0.5; default: 0.0 }
        progress.add(CourseGame(gameId: game.id, date: game.endTime, goodOpening: debrief.isGood, points: points))
        state.courses[course.id] = progress
    }
}
