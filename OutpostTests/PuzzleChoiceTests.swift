import XCTest
@testable import Outpost

/// Which mistakes become puzzles, and what's shown around them. The positions are from real games.
@MainActor
final class PuzzleChoiceTests: XCTestCase {
    private func line(_ cp: Int, _ pv: String, mate: Int? = nil) -> EngineLine {
        EngineLine(eval: Eval(cp: cp, mate: mate), pv: pv.split(separator: " ").map(String.init), depth: 16, multipv: 1)
    }

    private func evidence(_ fen: String, played: String, lines: [EngineLine], after: EngineLine, threat: EngineLine?, human: [String: Double]?) -> PuzzleChoice.Evidence {
        PuzzleChoice.Evidence(position: Position(fen: fen)!, played: Move(uci: played)!, lines: lines, after: after, threat: threat,
                              human: human.map { Dictionary(uniqueKeysWithValues: $0.map { (Move(uci: $0.key)!, $0.value) }) })
    }

    private let pinned = "rnb1k2r/ppp2ppp/2q1p3/3p4/1b1PPBn1/1PN3P1/P1PQ1PBP/R3K1NR w KQkq - 1 10"
    private let loose = "rnb1kb1r/ppp2ppp/2q1p3/3p4/3P1Bn1/1PN3PB/P1PQPP1P/R3K1NR w KQkq - 0 8"

    // MARK: Which ones

    /// 8. a3 is best because of a pin two moves later. One in a hundred would find it, and it isn't a puzzle.
    func testQuietEngineMovesAreNotPuzzles() {
        let lines = [line(84, "a2a3 g4f6 g1f3 b8d7"), line(30, "c3b1"), line(26, "c3d1")]
        let after = line(-823, "f8b4 c3a4 b4d2 f4d2 e8g8 h2h3 g4f6 g1f3"), threat = line(-822, "f8b4 d2d1 b4c3 e1f1 e6e5")
        XCTAssertNil(PuzzleChoice.lesson(evidence(loose, played: "h3g2", lines: lines, after: after, threat: threat, human: ["a2a3": 0.01, "h3g4": 0.83])))
        // Without Maia it still fails: nothing is won, and the threat isn't there to be seen.
        XCTAssertNil(PuzzleChoice.lesson(evidence(loose, played: "h3g2", lines: lines, after: after, threat: threat, human: nil)))
    }

    /// 7. Bd2 was a little better than three other sensible moves.
    func testAPuzzleNeedsOneClearAnswer() {
        let fen = "rnb1kb1r/ppp1pppp/2q5/3p4/3P1Bn1/1PN3PB/P1P1PP1P/R2QK1NR w KQkq - 1 7"
        let e = evidence(fen, played: "d1d2", lines: [line(121, "f4d2 f7f5 g1f3"), line(1, "c3b1"), line(-8, "c3a4")],
                         after: line(-430, "e7e5 f4e5 f8b4 h3g2 c6e6"), threat: line(-700, "c6c3 f4d2 c3c6 d2c1"), human: nil)
        XCTAssertNil(PuzzleChoice.lesson(e))
        XCTAssertNil(PuzzleChoice.lesson(evidence(fen, played: "d1d2", lines: e.lines, after: e.after, threat: e.threat, human: ["f4d2": 0.12])))
    }

    func testStoppingAThreatYouCanSeeIsAPuzzle() throws {
        let lines = [line(157, "g1e2 g4f6 f2f3"), line(-674, "e1c1"), line(-759, "e4d5")]
        let after = line(-1102, "c6c3 f4d2 c3a1 e2d1 a1d1 e1d1"), threat = line(-950, "b4c3 e4e5 c3d2 f4d2 f7f6 g1f3")
        let lesson = try XCTUnwrap(PuzzleChoice.lesson(evidence(pinned, played: "d2e2", lines: lines, after: after, threat: threat, human: ["g1e2": 0.68])))
        XCTAssertEqual(lesson.kind, .defend)
        XCTAssertEqual(lesson.threat, "b4c3")
    }

    func testAFreeQueenIsAPuzzle() throws {
        let fen = "rnb1kbQ1/p5p1/1p6/2pqP3/3P1P2/4B2B/PPP1K3/6RR w - - 0 29"
        // Other moves win too, but nobody would call that unclear.
        let lines = [line(2072, "g8d5 c8a6 e2d1 a6b5 d5a8 c5d4"), line(1095, "e5e6"), line(846, "g1g7")]
        let after = line(-303, "d5g8 g2a8 c8a6")
        let lesson = try XCTUnwrap(PuzzleChoice.lesson(evidence(fen, played: "h3g2", lines: lines, after: after, threat: nil, human: ["g8d5": 0.76])))
        XCTAssertEqual([lesson.kind.rawValue, lesson.prize], ["win", "a queen"])
        // Still winning after the miss. Letting three pawns' worth or more go is worth a look, less isn't.
        let miss = { (cp: Int) in PuzzleChoice.lesson(self.evidence(fen, played: "h3g2", lines: lines, after: self.line(cp, "c8a6"), threat: nil, human: ["g8d5": 0.76])) }
        XCTAssertNotNil(miss(600))
        XCTAssertNil(miss(800))
    }

    /// Nothing is won and nothing is threatened, but every other move is much worse and most people see why.
    func testTheOneNaturalMoveIsAPuzzle() {
        let fen = "r1bqkb1r/ppp1pppp/2n2n2/3p4/3PP3/2N5/PPP2PPP/R1BQKBNR b KQkq - 0 4"
        let lines = [line(-170, "d5e4 d4d5 c6e5"), line(40, "e7e6"), line(60, "c8g4")]
        func lesson(_ human: [String: Double]?, second: Int = 40) -> MomentLesson? {
            PuzzleChoice.lesson(evidence(fen, played: "h7h6", lines: [lines[0], line(second, "e7e6"), lines[2]], after: line(90, "e4d5 f6d5"), threat: nil, human: human))
        }
        XCTAssertEqual(lesson(["d5e4": 0.84])?.kind, .only)
        XCTAssertNil(lesson(["d5e4": 0.05]))
        XCTAssertNil(lesson(["d5e4": 0.84], second: -100), "another move is nearly as good")
        XCTAssertNil(lesson(nil), "nobody to ask")
    }

    func testALostGameHasNoPuzzles() {
        let hanging = "4k3/8/8/3n4/8/8/8/3RK3 w - - 0 1"
        let lesson = { (cp: Int) in PuzzleChoice.lesson(self.evidence(hanging, played: "e1e2", lines: [self.line(cp, "d1d5 e8e7"), self.line(cp - 400, "d1d2")],
                                                                      after: self.line(cp - 700, "d5f4"), threat: nil, human: nil)) }
        XCTAssertEqual(lesson(500)?.prize, "a knight")
        XCTAssertNil(lesson(-400))
    }

    /// Real line: the queen is won on the first move, but captures go on to the end of it.
    func testWinningsCountWhileCapturesGoOn() {
        let p = Position(fen: "rnb1kbQ1/p5p1/1p6/2pqP3/3P1P2/4B2B/PPP1K3/6RR w - - 0 29")!
        XCTAssertEqual(LineReader.payoff(of: "g8d5 c8h3 h1h3 c5d4 d5a8 d4e3 a8b8".split(separator: " ").map(String.init), from: p, for: .white, within: 5)?.prize, "a queen")
    }

    // MARK: Reading a line

    func testTradesDoNotCountAsWinnings() {
        let p = PGNGame.parse("1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 *")!.positions.last!
        XCTAssertNil(LineReader.payoff(of: ["b5c6", "d7c6", "e1g1", "f8d6"], from: p, for: .white, within: 5))
        XCTAssertNil(LineReader.payoff(of: ["b5c6"], from: p, for: .white, within: 5), "it's about to be taken back")
        let hanging = Position(fen: "4k3/8/8/3n4/8/8/8/3RK3 w - - 0 1")!
        XCTAssertEqual(LineReader.payoff(of: ["d1d5", "e8e7"], from: hanging, for: .white, within: 5)?.prize, "a knight")
    }

    /// The knight on g4 really is free. The app has to say why taking it goes wrong.
    func testAWrongMoveIsExplained() {
        let p = Position(fen: loose)!
        let r = LineReader.refusal(Move(uci: "h3g4")!, in: p, answer: line(-75, "f8b4 e1c1 b4c3 d2d3 a7a5 f4d2"))
        XCTAssertEqual(r.text, "Bxg4 takes a knight, but Bb4 wins a knight back.")
        XCTAssertTrue(r.showsReply)
        XCTAssertEqual(LineReader.refusal(Move(uci: "h3g2")!, in: p, answer: line(-900, "", mate: -2)).text, "Not that one.", "no line, nothing to claim")
        let vague = LineReader.refusal(Move(uci: "g1f3")!, in: p, answer: line(-20, "b8d7 e1g1"), best: Eval(cp: 84))
        XCTAssertEqual(vague.text, "Nf3 is playable, but there's something clearly better.")
    }

    // MARK: Leading up to it

    func testALeadInNeverStartsInTheMiddleOfATrade() throws {
        let pgn = try XCTUnwrap(PGNGame.parse("1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. c3 Nf6 5. d3 d6 6. O-O O-O 7. h3 h6 8. d4 exd4 9. cxd4 Bb6 10. Nc3 Nxe4 11. Nxe4 d5 12. Bd3 dxe4 13. Bxe4 Re8 *"))
        let positions = pgn.positions
        for ply in 9..<pgn.moves.count {
            let lead = try XCTUnwrap(LeadIn.make(ply: ply, positions: positions, moves: pgn.moves))
            let start = ply - 1 - lead.moves.count
            XCTAssertEqual(lead.start, positions[start])
            XCTAssertTrue((LeadIn.usual...LeadIn.longest).contains(ply - start))
            if ply - start < LeadIn.longest { XCTAssertFalse(positions[start - 1].isCapture(pgn.moves[start - 1])) }
            XCTAssertEqual(lead.moves.reduce(lead.start) { $0.applying($1) }, positions[ply - 1])
        }
        XCTAssertEqual(LeadIn.make(ply: 8, positions: positions, moves: pgn.moves)?.start, .start, "early on, from move one")
        XCTAssertNil(LeadIn.make(ply: 1, positions: positions, moves: pgn.moves))
        // The bishop that matters came to b6 five half-moves ago.
        let far = try XCTUnwrap(LeadIn.make(ply: 22, positions: positions, moves: pgn.moves, focus: [Square("b6")!]))
        XCTAssertLessThanOrEqual(21 - far.moves.count, 17)
    }

    func testThePuzzleWaitsForTheLeadInAndCanReplayIt() async throws {
        let pgn = PGNGame.parse(Fixtures.scholars)!, ply = 6
        let puzzle = Puzzle(id: "game-g1-6", fen: pgn.positions[5].fen, moves: [pgn.moves[5].uci, "h5f7"], rating: 800, themes: [])
        let lead = try XCTUnwrap(LeadIn.make(ply: ply, positions: pgn.positions, moves: pgn.moves))
        let c = PuzzleController(puzzle: puzzle, questions: [], lead: lead)
        XCTAssertEqual(c.board.position, .start)
        c.start()
        XCTAssertEqual(c.phase, .setup)
        XCTAssertFalse(c.board.interactive)
        c.skipLead()
        XCTAssertEqual(c.phase, .solving)
        XCTAssertEqual(c.board.position, pgn.positions[6])
        XCTAssertEqual(c.board.lastMove, pgn.moves[5])
        c.replayLead()
        XCTAssertEqual(c.phase, .setup)
        for _ in 0..<80 where c.phase == .setup { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(c.phase, .solving)
        XCTAssertEqual(c.board.position, pgn.positions[6])
    }

    // MARK: Positions saved before

    /// Old analyses can't say what's fair, so those games are read again, and what isn't fair goes.
    func testSavedPositionsAreCheckedAgain() throws {
        let store = Store(inMemory: true)
        var g = Fixtures.game(pgn: "1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 4. Ng5 h6 5. a3 d5 1-0")
        g.analysis = Fixtures.analysis(g.parsed!, cps: [20, 20, 20, 20, 20, 20, 20, 20, 300, -100, -100], best: Array(repeating: "g5f7", count: 10) + [nil])
        let p = try XCTUnwrap(PersonalPuzzle.make(from: g.analysis!.keyMoments[0], game: g, positions: g.parsed!.positions, moves: g.parsed!.moves, rating: 800))
        store.addPersonal(p, gameId: g.id)
        let unread = Fixtures.game(id: g.id, source: .pasted, endTime: .now - 90 * 86400)
        XCTAssertEqual(AutoPractice.pending(in: [unread], practiced: [g.id]).map(\.id), [g.id], "read again whatever its age")
        XCTAssertTrue(AutoPractice.pending(in: [unread]).isEmpty)
        store.gameAnalyzed(g)
        XCTAssertTrue(store.state.personal.isEmpty)
        XCTAssertTrue(store.state.reviews.isEmpty)
        XCTAssertTrue(store.state.removedPersonal.isEmpty, "a deeper look may still bring it back")
        g.analysis!.keyMoments[0].lesson = MomentLesson(kind: .win, payoff: 1, prize: "material")
        store.gameAnalyzed(g)
        XCTAssertEqual(store.state.personal.map(\.id), [p.id])
    }

    func testAnalysesFromAnOlderVersionAreRedone() throws {
        let dir = try Fixtures.temporaryFolder(), games = GamesStore(directory: dir)
        var g = Fixtures.game()
        g.analysis = Fixtures.analysis(g.parsed!, cps: Array(repeating: 0, count: 8), best: Array(repeating: nil, count: 8))
        var old = Fixtures.game(id: "old")
        old.analysis = g.analysis
        old.analysis!.version = 1
        games.addLocalGame(g)
        games.addLocalGame(old)
        XCTAssertTrue(games.flush())
        let again = GamesStore(directory: dir)
        XCTAssertNotNil(again.game(g.id)?.analysis)
        XCTAssertNil(try XCTUnwrap(again.game("old")).analysis)
    }
}
