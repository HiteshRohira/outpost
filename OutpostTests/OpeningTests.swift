import XCTest
@testable import Outpost

@MainActor
final class OpeningTests: XCTestCase {
    private func position(_ sans: String) -> Position {
        sans.split(separator: " ").reduce(.start) { p, s in p.applying(p.move(fromSAN: String(s))!) }
    }
    private var data: OpeningData { get throws { try XCTUnwrap(OpeningData.shared, "openings.bin is missing or doesn't match the loader") } }

    // MARK: Data

    func testDataAgreesWithKnownOpenings() throws {
        let start = try XCTUnwrap(data.entry(for: .start)?.popularity(at: 1400))
        XCTAssertEqual(start[0].reply.move.uci, "e2e4")
        XCTAssertGreaterThan(start[0].share, 0.5)
        XCTAssertEqual(start.reduce(0) { $0 + $1.share }, 1, accuracy: 0.05)
        // 1. e4 e5 2. Nf3 f6 is a well-known mistake; 2...Nc6 is the main move.
        let replies = try XCTUnwrap(data.entry(for: position("e4 e5 Nf3"))).replies
        XCTAssertLessThan(try XCTUnwrap(replies.first { $0.move.uci == "b8c6" }).drop, 3)
        XCTAssertGreaterThan(try XCTUnwrap(replies.first { $0.move.uci == "f7f6" }).drop, 8)
    }

    func testMoveOrderDoesNotMatter() throws {
        XCTAssertEqual(OpeningData.key(for: position("d4 d5 Bf4 Nf6 Nf3")), OpeningData.key(for: position("Nf3 Nf6 d4 d5 Bf4")))
    }

    func testRejectsDamagedData() {
        XCTAssertNil(OpeningData(Data()))
        XCTAssertNil(OpeningData(Data("OPN2".utf8) + Data(repeating: 6, count: 40)))
    }

    // MARK: The partner

    private struct Dice { var seed: UInt64; mutating func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) } }

    private func sample(_ p: Position, _ style: OpeningPartner.Style, rating: Int = 1200, count: Int = 400) throws -> [Move: Int] {
        var dice = Dice(seed: 7)
        let d = try data
        return (0..<count).reduce(into: [:]) { out, _ in
            if let c = OpeningPartner.choose(p, rating: rating, style: style, data: d, roll: { dice.next() }) { out[c.move, default: 0] += 1 }
        }
    }

    /// The bug that started this: Maia answered 1. e4 with Nh6 and then went straight back.
    func testPartnerNeverAnswersE4WithNh6() throws {
        let replies = try sample(position("e4"), .common)
        XCTAssertEqual(replies.values.reduce(0, +), 400)
        XCTAssertNil(replies[Move(uci: "g8h6")!])
        XCTAssertGreaterThan(replies[Move(uci: "e7e5")!] ?? 0, 120)
    }

    func testStrongPartnerAvoidsMistakesAndTheOtherMakesThem() throws {
        let p = position("e4 e5 Nf3")
        let entry = try XCTUnwrap(data.entry(for: p))
        let drop = Dictionary(uniqueKeysWithValues: entry.replies.map { ($0.move, $0.drop) })
        XCTAssertLessThanOrEqual(try sample(p, .strong).keys.compactMap { drop[$0] }.max()!, OpeningPartner.strongDrop)
        XCTAssertTrue(try sample(p, .mistake).keys.contains { drop[$0]! >= OpeningPartner.mistakeDrop })
    }

    func testOnlyOneMistakePerGame() throws {
        let p = position("e4 e5 Nf3")
        var dice = Dice(seed: 3)
        for _ in 0..<200 {
            let c = try XCTUnwrap(OpeningPartner.choose(p, rating: 1200, style: .mistake, mistakeMade: true, data: data, roll: { dice.next() }))
            XCTAssertFalse(c.isMistake)
        }
    }

    func testStockfishKeepsMaiaFromPlayingNonsense() {
        let good = Move(uci: "e7e5")!, bad = Move(uci: "g8h6")!, unlisted = Move(uci: "a7a5")!
        let w = OpeningPartner.reweigh([(bad, 0.6), (good, 0.2), (unlisted, 0.2)], drops: [good: 0, bad: 11])
        XCTAssertEqual(w.max { $0.weight < $1.weight }?.move, good)
    }

    // MARK: Courses

    func testCourseLinesAreLegalAndRecognized() {
        for c in OpeningCourse.all {
            XCTAssertEqual(c.mainLineMoves.count, c.mainLine.count, c.name)
            XCTAssertTrue(c.isPlayed(in: c.mainLineMoves), c.name)
            XCTAssertEqual(c.keyPosition.turn, c.side.opposite, c.name)
        }
        XCTAssertFalse(OpeningCourse.course("london")!.isPlayed(in: PGNGame.parse(Fixtures.scholars)!.moves))
    }

    /// Plays each course many times against the partner, following the recommended moves. You should reach
    /// the opening and come out of it in good shape, or the advice (or the data) is wrong.
    func testRecommendedMovesLeadToAGoodOpening() throws {
        let d = try data
        for c in OpeningCourse.all {
            for style in OpeningPartner.Style.allCases {
                var dice = Dice(seed: 11)
                var reached = 0, fine = 0, plies = 0, counted = 0, ruledOut = 0
                let n = 60
                for _ in 0..<n {
                    var p = Position.start, moves: [Move] = [], positions = [p], last = 50.0, slipped = false
                    while moves.count < OpeningDebrief.endPly {
                        let m: Move?
                        if p.turn == c.side { m = c.recommendedMove(in: p, data: d) }
                        else if moves.count / 2 < c.partnerStart.count { m = Move(uci: c.partnerStart[moves.count / 2]) }
                        else {
                            let choice = OpeningPartner.choose(p, rating: 1200, style: style, mistakeMade: slipped || c.isStillComing(after: moves), data: d, roll: { dice.next() })
                            slipped = slipped || choice?.isMistake == true
                            m = choice?.move
                        }
                        guard let m else { break }
                        if let e = d.entry(for: p) { last = p.turn == c.side ? e.win : 100 - e.win }
                        moves.append(m)
                        p = p.applying(m)
                        positions.append(p)
                    }
                    if !c.isPlayed(in: moves), c.wasRuledOut(in: moves, positions: positions, data: d) { ruledOut += 1; continue }
                    counted += 1
                    plies += moves.count
                    if c.isPlayed(in: moves) { reached += 1 }
                    if last >= c.goodWin - 3 { fine += 1 }
                }
                print("COURSE \(c.id) \(style): reached \(reached)/\(counted), fine \(fine)/\(counted), ruled out \(ruledOut), average length \(Double(plies) / Double(counted))")
                // Some openings are on the board after one move, others take three each, so count from there.
                let key = c.keyPosition, start = (key.fullmoveNumber - 1) * 2 + (key.turn == .black ? 1 : 0)
                XCTAssertGreaterThanOrEqual(Double(plies) / Double(counted), max(6, Double(start) + 3), "\(c.name) \(style): real games should last a few moves past the setup")
                XCTAssertLessThan(Double(ruledOut) / Double(n), 0.2, "\(c.name) \(style)")
                XCTAssertGreaterThan(Double(reached) / Double(counted), 0.95, "\(c.name) \(style)")
                XCTAssertGreaterThan(Double(fine) / Double(counted), 0.95, "\(c.name) \(style)")
            }
        }
    }

    func testOpeningCanBeRuledOutByThePartner() throws {
        let london = OpeningCourse.course("london")!
        func ruledOut(_ sans: String) -> Bool {
            let pgn = PGNGame.parse(sans + " *")!
            return london.wasRuledOut(in: pgn.moves, positions: pgn.positions, data: OpeningData.shared)
        }
        XCTAssertTrue(ruledOut("1. d4 e5 2. dxe5 Nc6 3. Nf3"), "taking the pawn beats Bf4")
        XCTAssertFalse(ruledOut("1. d4 d5 2. c4 e6 3. Nc3"), "Bf4 was there and you chose something else")
        XCTAssertFalse(ruledOut("1. c4 e5 2. Nc3 Nf6"), "you never went for it")
        XCTAssertFalse(ruledOut("1. d4 d5 2. e3 Nf6 3. Nf3"), "your own pawn shut the bishop in")
        XCTAssertFalse(ruledOut("1. d4 g6 2. e4 Bg7"), "Bf4 isn't best against g6, but it's still fine")
        let caro = OpeningCourse.course("carokann")!, french = PGNGame.parse("1. e4 e6 2. d4 d5 *")!
        XCTAssertFalse(caro.wasRuledOut(in: french.moves, positions: french.positions), "c6 was there on move one")
    }

    func testOtherOpeningsAreNotMistakenForTheCourse() {
        let moves = { (s: String) in PGNGame.parse(s + " *")!.moves }
        XCTAssertFalse(OpeningCourse.course("carokann")!.isPlayed(in: moves("1. d4 d5 2. c4 c6 3. Nf3 Nf6")), "that's a Slav")
        XCTAssertFalse(OpeningCourse.course("london")!.isPlayed(in: moves("1. d4 d5 2. c4 e6 3. Nc3 Nf6 4. Bf4 Be7")), "that's a Queen's Gambit")
        XCTAssertTrue(OpeningCourse.course("london")!.isPlayed(in: moves("1. d4 d5 2. Nf3 Nf6 3. Bf4 e6")))
    }

    /// The whole reply path, not just the choice: the opening data has to come before Maia.
    func testEngineUsesRealRepliesInTheOpening() async throws {
        let p = position("e4"), known = Set(try XCTUnwrap(data.entry(for: p)).replies.map(\.move))
        for _ in 0..<20 {
            let c = await MaiaEngine.shared.reply(in: p, ply: 1, elo: 1200, opponentElo: 1200, style: .common, mistakeMade: false)
            XCTAssertTrue(known.contains(try XCTUnwrap(c).move))
        }
    }

    func testTakingBackThePartnersMistakeAllowsAnother() {
        let moves = ["d2d4", "d7d5", "c1f4", "f7f6"].map { Move(uci: $0)! }
        func controller(_ ply: Int?) -> SparringController {
            SparringController(config: SparringGameConfig(userColor: .white, band: 1200, userElo: 1200, playedMoves: moves, course: "london",
                                                          courseLevel: 1, style: .mistake, mistakePly: ply, fromPly: 0))
        }
        let a = controller(3)
        a.takeBack()
        XCTAssertEqual(a.position, position("d4 d5"))
        XCTAssertNil(a.mistakePly)
        let b = controller(1)
        b.takeBack()
        XCTAssertEqual(b.mistakePly, 1, "that one is still on the board")
    }

    func testLevelUpNeedsGoodOpeningsAndResults() {
        func play(_ results: [(Bool, Double)]) -> CourseProgress {
            var p = CourseProgress(band: 1200)
            for (i, r) in results.enumerated() { p.add(CourseGame(gameId: "\(i)", date: .now, goodOpening: r.0, points: r.1)) }
            return p
        }
        XCTAssertEqual(play([(true, 1), (true, 0), (true, 1), (false, 0), (true, 0.5)]).level, 2)
        XCTAssertEqual(play([(true, 1), (true, 0), (true, 1), (false, 0), (true, 0.5)]).band, 1300)
        XCTAssertEqual(play([(true, 1), (true, 0), (true, 1), (false, 0), (true, 0)]).level, 1, "two points of five isn't half")
        XCTAssertEqual(play([(false, 1), (false, 1), (true, 1), (true, 1), (true, 1)]).level, 1, "winning isn't enough")
        var p = CourseProgress(band: 2000)
        for i in 0..<5 { p.add(CourseGame(gameId: "\(i)", date: .now, goodOpening: true, points: 1)); p.add(CourseGame(gameId: "\(i)", date: .now, goodOpening: true, points: 1)) }
        XCTAssertEqual(p.band, 2000)
        XCTAssertEqual(p.gamesPlayed, 5, "analyzing a game twice counts once")
    }

    func testStyleWeightsAddUp() {
        for level in 1...6 {
            XCTAssertEqual(CourseProgress.styleWeights(level: level).reduce(0) { $0 + $1.1 }, 1, accuracy: 1e-9)
        }
        XCTAssertEqual(CourseProgress.rollStyle(level: 1, roll: 0), .mistake)
        XCTAssertEqual(CourseProgress.rollStyle(level: 1, roll: 0.999), .strong)
    }

    func testHelpCountsHalf() {
        func play(_ helped: [Bool]) -> CourseProgress {
            var p = CourseProgress(band: 1200)
            for (i, h) in helped.enumerated() { p.add(CourseGame(gameId: "\(i)", date: .now, goodOpening: true, points: 1, helped: h)) }
            return p
        }
        XCTAssertEqual(play([false, false, true]).credit, 2.5)
        XCTAssertEqual(play([false, false, false, true, true]).level, 2, "three and two halves make four")
        XCTAssertEqual(play([false, false, true, true, true]).level, 1)
    }

    private static let londonRound = "d4 d5 Bf4 Nf6 e3 e6 Nf3 c5 c3 Nc6 Nbd2 Bd6 Bg3 O-O Bd3 b6 O-O Bb7 Qe2 Re8 Rfe1 a6 h3 a5"

    private func moves(_ sans: String) -> [Move] {
        var p = Position.start
        return sans.split(separator: " ").map { s in
            let m = p.move(fromSAN: String(s))!
            p = p.applying(m)
            return m
        }
    }

    func testARoundEndsAfterTwelveMovesEach() throws {
        let line = moves(Self.londonRound)
        XCTAssertEqual(line.count, OpeningDebrief.roundPly)
        let c = SparringController(config: SparringGameConfig(userColor: .white, band: 1200, userElo: 1200, playedMoves: line, course: "london", courseLevel: 1))
        var ended: ChessGame?
        c.start(username: "") { g, _ in ended = g }
        XCTAssertEqual(c.result?.kind, .round)
        XCTAssertEqual(ended?.isRound, true)
        XCTAssertEqual(ended?.result, .unknown, "nobody won")

        // Playing the same position out goes on.
        let on = try XCTUnwrap(SparringGameConfig.playOut(XCTUnwrap(ended), band: 1200, userElo: 1200))
        let d = SparringController(config: on)
        XCTAssertFalse(d.isRound)
        d.start(username: "") { _, _ in }
        XCTAssertNil(d.result)
        d.stop()
    }

    func testThePartnerPlaysTheReplyYouAskedFor() async throws {
        let line = moves("d4 d5 Bf4"), wanted = Move(uci: "h7h6")!
        let c = SparringController(config: SparringGameConfig(userColor: .white, band: 1200, userElo: 1200, playedMoves: line, course: "london",
                                                              courseLevel: 1, fromPly: 0, reply: wanted))
        XCTAssertEqual(OpeningCourse.course("london")!.firstMoveCount, 3)
        c.start(username: "") { _, _ in }
        for _ in 0..<40 where c.moves.count < 4 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(c.moves.last, wanted)
        c.stop()
    }

    func testGivingUpEarlyLeavesYourMarksAlone() {
        func game(_ sans: String) -> ChessGame {
            var g = Fixtures.game(pgn: sans + " 0-1", whiteWins: false)
            g = ChessGame(id: g.id, url: nil, pgn: g.pgn, endTime: g.endTime, timeClass: "", white: g.white,
                          black: GamePlayer(username: "Sparring", rating: SparringLevel.elo(1200), result: "win"),
                          userColor: .white, userColorKnown: true, source: .sparring, analysis: nil, course: "london", courseLevel: 1)
            let n = g.parsed!.positions.count
            g.analysis = Fixtures.analysis(g.parsed!, cps: Array(repeating: 20, count: n), best: Array(repeating: nil, count: n))
            return g
        }
        let store = Store(inMemory: true)
        store.startCourse(OpeningCourse.course("london")!, band: 1200)
        store.gameAnalyzed(game("1. d4 d5 2. Bf4 Nf6"))
        XCTAssertEqual(store.state.courses["london"]?.gamesPlayed, 0)
        store.gameAnalyzed(game("1. d4 d5 2. Bf4 Nf6 3. e3 e6 4. Nf3 c5"))
        XCTAssertEqual(store.state.courses["london"]?.gamesPlayed, 1)
    }

    func testAGameSaysWhatHappenedInIt() {
        var g = Fixtures.game(pgn: "1. e4 e5 2. Nf3 Nc6 3. a3 Nf6 1-0")
        XCTAssertEqual(GameHeadline.sentence(g), "Not read yet")
        g.analysis = Fixtures.analysis(g.parsed!, cps: Array(repeating: 20, count: 7), best: Array(repeating: nil, count: 7))
        XCTAssertEqual(GameHeadline.sentence(g), "No big mistakes")
        XCTAssertEqual(GameHeadline.sentence(londonGame().0), "3. a3, c4 was better")
    }

    // MARK: After a game

    /// 1. d4 d5 2. Bf4 f6? (missed: 3. e3 is fine but suppose c4 was best) and a slip of our own later.
    private func londonGame() -> (ChessGame, PGNGame) {
        var g = Fixtures.game(pgn: "1. d4 d5 2. Bf4 f6 3. a3 Nc6 4. g4 e5 0-1", whiteWins: false)
        g = ChessGame(id: g.id, url: nil, pgn: g.pgn, endTime: g.endTime, timeClass: "", white: g.white,
                      black: GamePlayer(username: "Sparring", rating: SparringLevel.elo(1200), result: "win"),
                      userColor: .white, userColorKnown: true, source: .sparring, analysis: nil)
        g.course = "london"
        g.courseLevel = 1
        let pgn = g.parsed!
        // Black's 2...f6 hands White a lot; 3. a3 gives it back; 4. g4 loses more.
        g.analysis = Fixtures.analysis(pgn, cps: [20, 20, 20, 0, 150, 0, 0, -400, -400],
                                       best: ["d2d4", "d7d5", "c1f4", "g8f6", "c2c4", "b8c6", "e2e3", "e7e5", nil])
        // Nobody gets as far as move 4 in this line, so it's only practice if it makes a fair puzzle.
        for i in g.analysis!.keyMoments.indices { g.analysis!.keyMoments[i].lesson = MomentLesson(kind: .win, payoff: 1, prize: "a pawn") }
        return (g, pgn)
    }

    func testDebriefFindsTheMissedChanceAndTheSlip() throws {
        let (g, pgn) = londonGame()
        let d = try XCTUnwrap(OpeningDebrief(course: OpeningCourse.course("london")!, moves: pgn.moves, positions: pgn.positions,
                                             analysis: g.analysis!, userColor: .white, won: false))
        XCTAssertTrue(d.playedOpening)
        XCTAssertFalse(d.isGood)
        XCTAssertEqual(d.moments.map(\.ply), [4, 6])
        XCTAssertEqual(d.moments.map(\.missedChance), [true, false])
    }

    func testDebriefOfGifts() throws {
        var pgn = PGNGame.parse("1. d4 d5 2. Bf4 f6 3. e3 Nc6 4. Nf3 e6 1-0")!
        func debrief(_ cps: [Int], won: Bool = true) -> OpeningDebrief {
            OpeningDebrief(course: OpeningCourse.course("london")!, moves: pgn.moves, positions: pgn.positions,
                           analysis: Fixtures.analysis(pgn, cps: cps, best: Array(repeating: "c2c4", count: 8) + [nil]), userColor: .white, won: won)!
        }
        // A gift of 9 points in winning chances, below what counts as a slip of your own.
        XCTAssertEqual(debrief([20, 20, 20, 20, 120, 20, 20, 20, 20]).moments.map(\.missedChance), [true])
        // Keeping it is praised; handing half of it back isn't.
        XCTAssertEqual(debrief([20, 20, 20, 20, 160, 155, 155, 155, 155]).punished, 1)
        let half = debrief([20, 20, 20, 20, 160, 85, 85, 85, 85])
        XCTAssertEqual(half.punished, 0)
        XCTAssertEqual(half.moments.map(\.ply), [4])
        // Resigning on move four proves nothing about the opening.
        XCTAssertTrue(debrief([20, 20, 20, 20, 20, 20, 20, 20, 20]).isGood)
        XCTAssertFalse(debrief([20, 20, 20, 20, 20, 20, 20, 20, 20], won: false).isGood)
        pgn = PGNGame.parse("1. d4 d5 2. e3 Nf6 3. Nf3 e6 4. Bd3 c5 1-0")!
        XCTAssertFalse(debrief([20, 20, 20, 20, 20, 20, 20, 20, 20]).isGood, "a good position, but not a London")
    }

    func testReplaysAreJudgedOnlyOnTheNewMoves() throws {
        let sans = "1. d4 d5 2. Bf4 Nf6 3. e3 e6 4. Nf3 c5 5. c3 Nc6 6. Nbd2 Bd6 7. Bg3 O-O 8. Bd3 b6 9. O-O Bb7 10. Qe2 Re8 11. Rfe1 a6 12. h3 a5 1-0"
        let pgn = try XCTUnwrap(PGNGame.parse(sans))
        let analysis = Fixtures.analysis(pgn, cps: Array(repeating: 20, count: pgn.positions.count), best: Array(repeating: nil, count: pgn.positions.count))
        func debrief(_ from: Int) -> OpeningDebrief? {
            OpeningDebrief(course: OpeningCourse.course("london")!, moves: pgn.moves, positions: pgn.positions, analysis: analysis, userColor: .white, won: true, fromPly: from)
        }
        XCTAssertEqual(debrief(0)?.isReplay, false)
        XCTAssertEqual(debrief(8)?.isReplay, true)
        XCTAssertNil(debrief(22), "the opening was over before this game began")
    }

    func testReplayAccuracyCountsOnlyTheNewMoves() throws {
        var g = Fixtures.game(pgn: "1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0")
        // White's first moves throw a lot away; the last one is mate.
        g.analysis = Fixtures.analysis(g.parsed!, cps: [30, -600, -600, -900, 0, 0, 900, 1000], best: Array(repeating: nil, count: 8))
        let whole = try XCTUnwrap(g.userAccuracy)
        g.fromPly = 6
        XCTAssertGreaterThan(try XCTUnwrap(g.userAccuracy), whole)
        XCTAssertNil(g.accuracy(of: .black), "Black never got to move")
    }

    func testAMistakeFromBeforeYouPickedTheGameUpIsStillNamed() throws {
        // Black loses the game with 3...Nf6, then plays on from after it.
        let pgn = "1. e4 e5 2. Bc4 Nc6 3. Qh5 Nf6 4. d3 d6 5. Nf3 Be7 1-0"
        var g = Fixtures.game(pgn: pgn, userColor: .black)
        let parsed = try XCTUnwrap(g.parsed)
        var best = [String?](repeating: nil, count: parsed.positions.count)
        best[5] = "g7g6"
        var a = Fixtures.analysis(parsed, cps: [20, 20, 20, 20, 20, 20, 610, 600, 600, 600, 600], best: best, userColor: .black)
        XCTAssertEqual(a.keyMoments.map(\.ply), [5])
        g.analysis = a
        XCTAssertEqual(g.moments, a.keyMoments, "nothing is listed twice")

        a.keyMoments = [] // what the analysis finds when only the later moves are new
        g.fromPly = 7
        g.analysis = a
        XCTAssertEqual(try XCTUnwrap(g.userAccuracy), 100, accuracy: 0.01)
        XCTAssertEqual(g.moments.map(\.played), ["g8f6"])
        XCTAssertEqual(GameHeadline.sentence(g), "Slipped with Nf6, move 3")
        XCTAssertTrue(AutoPractice.puzzles(from: g, rating: 1200).isEmpty, "the first game already asked about it")
    }

    func testReadingOnlyTheOpening() throws {
        XCTAssertEqual(PGNGame.parse(Fixtures.scholars, maxPlies: 3)?.moves, Array(try XCTUnwrap(PGNGame.parse(Fixtures.scholars)).moves.prefix(3)))
    }

    func testAnalyzedCourseGameBecomesPracticeAndProgress() {
        let store = Store(inMemory: true)
        store.startCourse(OpeningCourse.course("london")!, band: 1200)
        let (g, _) = londonGame()
        store.gameAnalyzed(g)
        XCTAssertEqual(store.state.personal.map(\.id).sorted(), ["game-g1-4", "game-g1-6"])
        XCTAssertEqual(store.dueReviews().count, 2, "ready for the next Daily mix")
        XCTAssertEqual(store.state.courses["london"]?.recent.map(\.goodOpening), [false])

        // Taking one out is final, even when the game is analyzed again.
        store.removePersonal("game-g1-4")
        store.gameAnalyzed(g)
        XCTAssertEqual(store.state.personal.map(\.id), ["game-g1-6"])
        XCTAssertEqual(store.state.courses["london"]?.gamesPlayed, 1)
    }

    func testToggleOffAddsNothingButStillCountsTheCourse() {
        let store = Store(inMemory: true)
        store.state.settings.autoPractice = false
        store.startCourse(OpeningCourse.course("london")!, band: 1200)
        store.gameAnalyzed(londonGame().0)
        XCTAssertTrue(store.state.personal.isEmpty)
        XCTAssertEqual(store.state.courses["london"]?.gamesPlayed, 1)
    }

    private func londonGame(id: String, endTime: Date = .now) -> ChessGame {
        let g = londonGame().0
        return ChessGame(id: id, url: nil, pgn: g.pgn, endTime: endTime, timeClass: "", white: g.white, black: g.black,
                         userColor: .white, userColorKnown: true, source: .sparring, analysis: g.analysis, course: "london", courseLevel: 1)
    }

    func testReplaysOnlyCountTheNewMoves() {
        let store = Store(inMemory: true)
        store.startCourse(OpeningCourse.course("london")!, band: 1200)
        var g = londonGame().0
        g.fromPly = 6
        store.gameAnalyzed(g)
        XCTAssertEqual(store.state.personal.map(\.id), ["game-g1-6"], "only moves made this time")
        XCTAssertEqual(store.state.courses["london"]?.gamesPlayed, 0, "a replay isn't a course game")
    }

    func testPracticeFillsUpWithoutPilingUp() {
        let store = Store(inMemory: true)
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        store.now = { clock }
        let list = (1...9).map { londonGame(id: "g\($0)", endTime: clock - Double($0) * 3600) }
        func solveAll() { for r in store.dueReviews() { store.record(store.puzzleForId(r.puzzleId)!, context: .personal, score: .clean) } }
        store.addPractice(from: list)
        XCTAssertEqual(store.state.personal.count, 6)
        // Newest game first, worst mistake first.
        XCTAssertEqual(store.dueReviews().last.map(\.puzzleId), store.state.personal.last?.id)
        XCTAssertTrue(store.dueReviews().suffix(2).allSatisfy { $0.puzzleId.hasPrefix("game-g1-") })
        solveAll()
        store.addPractice(from: list)
        XCTAssertEqual(store.state.personal.count, 6, "enough for one day")
        clock += Mastery.reviewIntervals[1] * 86400 + 60
        XCTAssertEqual(store.dueReviews().count, 6)
        store.addPractice(from: list)
        XCTAssertEqual(store.state.personal.count, 6, "not while those are waiting")
        solveAll()
        store.addPractice(from: list)
        XCTAssertEqual(store.state.personal.count, 12, "the rest gets its turn")
    }

    func testACourseGameAgainstAnotherPartnerDoesNotCount() {
        let store = Store(inMemory: true)
        store.startCourse(OpeningCourse.course("london")!, band: 1500)
        store.gameAnalyzed(londonGame().0)
        XCTAssertEqual(store.state.courses["london"]?.gamesPlayed, 0)
    }

    func testWhichGamesGetAnalyzed() {
        let now = Date()
        var guessed = Fixtures.game(id: "guess", source: .chesscom, endTime: now)
        guessed.userColorKnown = false
        let list = [guessed, Fixtures.game(id: "old", source: .chesscom, endTime: now - 8 * 86400), Fixtures.game(id: "pasted", source: .pasted, endTime: now)]
            + (0..<8).map { Fixtures.game(id: "n\($0)", source: .chesscom, endTime: now - Double($0) * 60) }
        XCTAssertEqual(AutoPractice.pending(in: list, now: now).map(\.id), ["n0", "n1", "n2", "n3", "n4"])
        XCTAssertEqual(AutoPractice.pending(in: list, skipping: ["n0"], now: now).first?.id, "n1")
        var course = Fixtures.game(id: "course", endTime: now)
        course.course = "london"
        XCTAssertEqual(AutoPractice.pending(in: list + [course], coursesOnly: true, now: now).map(\.id), ["course"], "levels need these even with the setting off")
    }

    func testSuggestionFollowsYourGames() {
        let caro = "1. e4 c6 2. d4 d5 3. e5 Bf5 *", d4 = "1. d4 d5 2. c4 e6 *"
        func games(_ pgn: String, _ n: Int, _ color: PieceColor = .white) -> [ChessGame] {
            (0..<n).map { Fixtures.game(id: "\(pgn.count)-\($0)", source: .chesscom, pgn: pgn, userColor: color) }
        }
        let suggest = { (side: PieceColor, list: [ChessGame]) in CourseSuggestion.make(for: side, from: list) }
        XCTAssertEqual(suggest(.black, games(caro, 3, .black)).course.id, "carokann")
        XCTAssertEqual(suggest(.white, games(d4, 3)).course.id, "queensgambit")
        XCTAssertTrue(suggest(.white, games("1. d4 Nf6 2. Nf3 e6 *", 4)).reason.contains("1. d4"))
        let mixed = games("1. e4 e6 2. d4 d5 *", 2, .black) + games("1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 *", 2)
        XCTAssertEqual(suggest(.white, mixed).course.id, "ruylopez")
        XCTAssertEqual(suggest(.black, mixed).course.id, "french")
        XCTAssertEqual(suggest(.white, []).course.id, "london")
        XCTAssertEqual(suggest(.black, []).course.id, "carokann")
    }

    func testOneOpeningForEachColor() {
        let store = Store(inMemory: true)
        let course = { (id: String) in OpeningCourse.course(id)! }
        XCTAssertNil(store.nextOpening)
        store.chooseOpening(course("french"))
        XCTAssertEqual(store.nextOpening?.id, "french")
        store.chooseOpening(course("italian"))
        XCTAssertEqual(store.nextOpening?.id, "italian", "White first")
        store.startCourse(course("italian"), band: 1200)
        XCTAssertEqual(store.nextOpening?.id, "french", "they take turns")
        store.startCourse(course("french"), band: 1200)
        XCTAssertEqual(store.nextOpening?.id, "italian")

        // Switching replaces only that color, and the old level waits for you.
        store.state.courses["italian"]?.level = 3
        store.chooseOpening(course("ruylopez"))
        XCTAssertEqual(store.chosenOpening(.white)?.id, "ruylopez")
        XCTAssertEqual(store.chosenOpening(.black)?.id, "french")
        XCTAssertEqual(store.nextOpening?.id, "ruylopez")
        store.chooseOpening(course("italian"))
        XCTAssertEqual(store.state.courses["italian"]?.level, 3)
    }

    func testOpeningsPlayedBeforeChoosingExistedAreKept() throws {
        let json = #"{"activeCourse":"carokann","courses":{"london":{"band":1200,"gamesPlayed":4},"carokann":{"band":1300}}}"#
        let state = try JSONDecoder().decode(AppState.self, from: Data(json.utf8))
        XCTAssertEqual(state.openings, ["white": "london", "black": "carokann"])
        let again = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(again.openings, state.openings)
    }

    func testCatalog() {
        let all = OpeningCourse.all
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(OpeningCourse.groups.flatMap(\.courses).count, all.count, "every opening is in the list")
        XCTAssertEqual(OpeningCourse.course("italian")?.firstMoves, "1. e4 e5 2. Nf3 Nc6 3. Bc4")
        XCTAssertEqual(OpeningCourse.course("french")?.firstMoves, "1. e4 e6 2. d4 d5")
        for c in all {
            XCTAssertTrue(c.defining.isSubset(of: Set(c.setup)), c.name)
            let own = c.mainLineMoves.enumerated().filter { $0.offset % 2 == (c.side == .white ? 0 : 1) }.map(\.element.uci)
            XCTAssertTrue(Set(own).isSubset(of: Set(c.setup)), "\(c.name): \(own.filter { !c.setup.contains($0) })")
            XCTAssertNotNil(OpeningData.shared?.entry(for: c.keyPosition)?.popularity(at: 1000), "\(c.name) has replies to show")
        }
    }

    func testChessComRatingsAreConverted() {
        XCTAssertEqual(SparringLevel.lichess(fromChessCom: 1000), 1430)
        XCTAssertEqual(Double(SparringLevel.lichess(fromChessCom: 1600)), 1865, accuracy: 10)
        XCTAssertEqual(Double(SparringLevel.lichess(fromChessCom: 1800)), 2015, accuracy: 10)
    }

    func testOlderSavedGameStillResumes() throws {
        let json = #"{"startedAt":0,"userColor":"white","band":1200,"userElo":1200,"moves":["e2e4","e7e5"]}"#
        let saved = try JSONDecoder().decode(SavedSparringGame.self, from: Data(json.utf8))
        XCTAssertEqual(SparringGameConfig(resuming: saved)?.playedMoves.count, 2)
    }
}
