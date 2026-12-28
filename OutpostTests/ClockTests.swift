import XCTest
@testable import Outpost

@MainActor
final class ClockTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)
    private let long = PGNGame.parse("1. e4 e5 2. Nf3 Nc6 *")!.moves

    func testOnlyOneSideRunsAndMovesAddTheIncrement() {
        var c = GameClock(TimeControl(minutes: 15, increment: 10))
        c.moved(.white, at: t)
        XCTAssertEqual(c.left(.white, at: t), 900, "nothing is added before the clocks go")
        c.run(.white, at: t)
        XCTAssertEqual(c.left(.white, at: t + 30), 870)
        XCTAssertEqual(c.left(.black, at: t + 30), 900)
        c.moved(.white, at: t + 30)
        c.run(.black, at: t + 30)
        XCTAssertEqual(c.left(.white, at: t + 100), 880)
        XCTAssertEqual(c.left(.black, at: t + 5000), 0, "never below zero")
    }

    func testASavedClockStandsStill() throws {
        var c = GameClock(TimeControl(minutes: 5))
        c.run(.black, at: t)
        c.pause(at: t + 100)
        let back = try JSONDecoder().decode(GameClock.self, from: JSONEncoder().encode(c))
        XCTAssertNil(back.running)
        XCTAssertEqual(back.left(.black), 200)
        let old = Data(#"{"startedAt":0,"userColor":"white","band":1200,"userElo":1200,"moves":["e2e4"]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(SavedSparringGame.self, from: old).clock, "games saved before there were clocks")
    }

    func testReadingTheTime() {
        XCTAssertEqual([600, 59.2, 10, 9.96, 8.4, 0.01, 0].map(GameClock.text), ["10:00", "1:00", "0:10", "0:10", "0:08.4", "0:00.1", "0:00.0"])
    }

    private func game(left: Double, moves: [Move], user: PieceColor = .white) -> SparringController {
        var clock = GameClock(TimeControl(minutes: 3))
        clock.run(user, at: t)
        clock.pause(at: t + 180 - left)
        return SparringController(config: SparringGameConfig(userColor: user, band: 1200, userElo: 1200, playedMoves: moves, fromPly: 0, clock: clock))
    }

    func testRunningOutOfTimeLoses() async throws {
        let c = game(left: 0.3, moves: long)
        var saved: ChessGame?
        c.start(username: "me") { g, _ in saved = g }
        XCTAssertEqual(c.clock?.running, .white)
        for _ in 0..<40 where c.result == nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(c.result, SparringResult(kind: .loss, reason: SparringResult.outOfTime))
        XCTAssertFalse(c.board.interactive)
        XCTAssertNil(c.clock?.running)
        XCTAssertEqual([saved?.white.result, saved?.black.result], ["timeout", "win"])
        XCTAssertEqual(saved?.parsed?.headers["TimeControl"], "180")
    }

    func testTimeStopsWhileYouAreAway() async throws {
        let c = game(left: 0.4, moves: long)
        c.start(username: "me") { _, _ in }
        c.leave()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertNil(c.result)
        XCTAssertGreaterThan(c.clock?.left(.white) ?? 0, 0)
        c.comeBack()
        XCTAssertEqual(c.clock?.running, .white)
        c.stop()
        c.comeBack()
        XCTAssertNil(c.clock?.running, "closed for good")
    }

    func testTheFirstMovesAreFree() {
        let c = game(left: 100, moves: [])
        c.start(username: "me") { _, _ in }
        XCTAssertNil(c.clock?.running)
        c.stop()
    }

    func testALoneKingCannotWinOnTime() {
        let p = Position(fen: "4k3/8/8/8/8/8/4P3/4K1N1 w - - 0 1")!
        XCTAssertTrue(p.canMate(.white))
        XCTAssertFalse(p.canMate(.black))
        XCTAssertFalse(Position(fen: "4k3/8/8/8/8/8/8/4K1N1 w - - 0 1")!.canMate(.white))
        XCTAssertEqual(SparringResult(kind: .draw, reason: SparringResult.tooLittleToMate).codes(userColor: .white).white, "timevsinsufficient")
    }

    func testThePartnerHurriesWhenItsTimeRunsLow() {
        for _ in 0..<200 {
            XCTAssertLessThan(SparringController.thinkingTime(left: 10), 0.5)
            XCTAssertLessThanOrEqual(SparringController.thinkingTime(left: 600), 5.4)
        }
    }
}
