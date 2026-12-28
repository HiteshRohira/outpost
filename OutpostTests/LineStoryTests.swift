import XCTest
@testable import Outpost

/// Explaining lines, checked on a real game: 13. Qxe4 was played, 13. Nxc6 was better.
@MainActor
final class LineStoryTests: XCTestCase {
    private let root = Position(fen: "r2qr1k1/pp1b1pp1/2nbp2p/2p1N3/3PpB2/1PP1P1P1/P1Q2P1P/2KR1B1R w - - 0 13")!
    /// Stockfish's own lines.
    private let better = "e5c6 d7c6 d4c5 e6e5 d1d6 d8e7 f4h6 a8d8 f1c4", afterPlayed = "c6e5 d4e5 d7c6 e4c2 c6h1 e3e4 d6e5 d1d8 e5f4 d8d2 f4d2 c1d2 f7f5"

    private func moves(_ s: String) -> [Move] { s.split(separator: " ").map { Move(uci: String($0))! } }
    private func play(_ s: String, from p: Position? = nil) -> Position { moves(s).reduce(p ?? root) { $0.applying($1) } }
    private func tell(_ uci: String, after line: String) -> String {
        let before = moves(line), p = play(line)
        let last = before.last, wasCapture = last.map { play(before.dropLast().map(\.uci).joined(separator: " ")).isCapture($0) } ?? false
        return MoveStory.tell(Move(uci: uci)!, in: p, after: last, lastWasCapture: wasCapture, you: .white)
    }

    // MARK: What was won

    func testEqualTradesCancelOut() {
        func gain(_ line: String) -> String? { MaterialSwing(from: root, to: play(line), for: .white).gain }
        XCTAssertNil(gain("e5c6 d7c6"), "a knight for a knight")
        XCTAssertEqual(gain("e5c6 d7c6 d4c5 d8a5 d1d6 a5c5"), "a bishop", "the knights and a pawn each were traded")
        XCTAssertEqual(gain("e5c6 d7c6 d4c5 d6c5 d1d8 e8d8"), "a queen for a rook")
        XCTAssertEqual(MaterialSwing(from: root, to: play("c2e4 c6e5 d4e5 d7c6 e4c2 c6h1"), for: .black).gain, "a rook for a pawn")
    }

    func testTheOutcomeSaysWhenMaterialIsNotTheWholeStory() {
        let end = play("c2e4 c6e5 d4e5 d7c6 e4c2 c6h1")
        XCTAssertEqual(LineOutcome.make(from: root, to: end, eval: Eval(cp: -36), side: .white),
                       LineOutcome(text: "You lose a rook for a pawn, but get enough back to be about level.", tone: .level))
        XCTAssertEqual(LineOutcome.make(from: root, to: end, eval: Eval(cp: -600), side: .white).text, "You lose a rook for a pawn.")
        XCTAssertEqual(LineOutcome.make(from: root, to: end, eval: Eval(cp: 0, mate: -3), side: .white).tone, .bad)
        XCTAssertEqual(LineOutcome.make(from: root, to: root, eval: Eval(cp: 10), side: .white).text, "It stays about level.")
    }

    // MARK: How far a line is shown

    func testALineStopsOnceSomethingIsWon() {
        XCTAssertEqual(LineReader.stop(of: moves(better), from: root, root: root), 5)
        let p = play("c2e4")
        XCTAssertEqual(LineReader.stop(of: moves(afterPlayed), from: p, root: root), 5)
        let mate = PGNGame.parse(Fixtures.scholars)!
        XCTAssertEqual(LineReader.stop(of: mate.moves, from: .start, root: .start), 7, "a mate is shown to the end")
        XCTAssertEqual(LineReader.stop(of: [], from: root, root: root), 0)
    }

    // MARK: What a move does

    func testEachMoveIsExplained() {
        XCTAssertEqual(tell("d7c6", after: "e5c6"), "Black takes back.")
        XCTAssertEqual(tell("d4c5", after: "e5c6 d7c6"),
                       "You take a pawn and attack the bishop on d6. Now the rook on d1 hits it too, with the queen right behind it.")
        XCTAssertEqual(tell("d8a5", after: "e5c6 d7c6 d4c5"), "The queen steps out from behind the bishop, where it was next in line.")
        XCTAssertEqual(tell("d7c6", after: "c2e4 c6e5 d4e5"), "The bishop attacks the queen on e4, with the rook right behind it.")
        XCTAssertEqual(tell("e4c2", after: "c2e4 c6e5 d4e5 d7c6"), "The queen gets out of danger. But now the rook on h1 can be taken.")
        XCTAssertEqual(tell("c6h1", after: "c2e4 c6e5 d4e5 d7c6 e4c2"), "Black takes the rook for free.")
    }

    // MARK: The notes

    func testNotesNameTheMoveThatWinsIt() {
        let answer = { (cp: Int) in EngineLine(eval: Eval(cp: cp), pv: self.afterPlayed.split(separator: " ").map(String.init), depth: 20, multipv: 1) }
        XCTAssertEqual(LineReader.refutation(Move(uci: "c2e4")!, in: root, answer: answer(-36)),
                       "Qxe4 takes a pawn, but after Nxe5 dxe5, Bc6 wins a rook. You get some of it back.")
        XCTAssertEqual(LineReader.refutation(Move(uci: "c2e4")!, in: root, answer: answer(-600)), "Qxe4 takes a pawn, but after Nxe5 dxe5, Bc6 wins a rook.")
        let m = KeyMoment(ply: 24, played: "c2e4", best: "e5c6", line: better.split(separator: " ").map(String.init), kind: .blunder, motif: .discoveredAttack,
                          why: "Nxc6 uncovers an attack on the bishop.", refutation: nil, alternatives: [])
        XCTAssertEqual(m.point(in: root), "After Bxc6, dxc5 hits the bishop on d6, with the queen right behind it, and wins material.")
        // Black gives a check before taking the rook back, so the queen isn't free.
        let line = "e5c6 d7c6 d4c5 d6c5 d1d8 c5a3 c1b1 a8d8 f4c7 d8d7".split(separator: " ").map(String.init)
        XCTAssertEqual(LineReader.payoff(of: line, from: root, for: .white, within: 7)?.prize, "a queen for a rook")
        XCTAssertEqual(LineReader.payoff(of: line, from: root, for: .white, within: 7)?.ply, 5, "not the first capture, which was only a trade")
    }

    // MARK: Other answers

    func testTheirAnswersAreTheOnesPeoplePlayAndTheBest() {
        let p = play("e5c6 d7c6 d4c5"), best = Move(uci: "e6e5")!
        let people = [("d6c5", 0.5), ("d8a5", 0.2), ("d6f4", 0.12), ("d6e7", 0.09), ("e6e5", 0.01)].map { (move: Move(uci: $0.0)!, probability: $0.1) }
        let found = LineExplorer.candidates(best: best, people: people, in: p)
        XCTAssertEqual(found.map(\.san), ["Bxc5", "Qa5", "e5"])
        XCTAssertEqual(found.map(\.isBest), [false, false, true])
        XCTAssertEqual(LineExplorer.candidates(best: best, people: [], in: p).map(\.san), ["e5"], "without Maia there's still the best one")
    }

    private func exploration() -> Exploration {
        var g = Exploration(position: root, game: Fixtures.game(), elo: 1200)
        g.better = moves(better)
        g.betterEval = Eval(cp: 548)
        g.played = moves("c2e4 " + afterPlayed)
        g.playedEval = Eval(cp: -36)
        return g
    }

    func testSteppingThroughBothLines() {
        let e = LineExplorer(exploration())
        e.start()
        XCTAssertEqual(e.steps.map(\.san), ["Nxc6", "Bxc6", "dxc5", "e5", "Rxd6"])
        XCTAssertEqual(e.outcome?.text, "You win a bishop and a pawn.")
        for _ in 0..<5 { e.forward() }
        XCTAssertEqual(e.board.position, e.steps[4].after)
        XCTAssertNil(e.next)
        e.go(to: 2)
        XCTAssertEqual(e.board.position, play("e5c6 d7c6"))
        e.open(.played)
        XCTAssertEqual(e.cursor, 0)
        XCTAssertEqual(e.board.position, root)
        XCTAssertEqual(e.steps.map(\.san), ["Qxe4", "Nxe5", "dxe5", "Bc6", "Qc2", "Bxh1"])
        XCTAssertEqual(e.outcome?.tone, .level)
        e.close()
    }

    /// Making the next move of the line on the board follows it, anything else starts your own.
    func testMovesOnTheBoardFollowTheLineOrLeaveIt() {
        let e = LineExplorer(exploration())
        e.start()
        e.board.attempt(from: Square("e5")!, to: Square("c6")!, dragged: false)
        XCTAssertEqual([e.cursor, e.steps.count], [1, 5])
        XCTAssertEqual(e.track, .better)
        e.board.attempt(from: Square("b7")!, to: Square("c6")!, dragged: false)
        XCTAssertEqual(e.track, .own)
        XCTAssertEqual(e.steps.map(\.san), ["Nxc6", "bxc6"])
        XCTAssertNil(e.outcome, "not known yet")
        e.close()
    }

    func testAnalysisKeepsTheirAnswer() throws {
        let m = KeyMoment(ply: 0, played: "e2e4", best: "d2d4", line: ["d2d4"], kind: .mistake, motif: .generic, why: "", refutation: nil, alternatives: [], reply: ["e7e5"])
        XCTAssertEqual(try JSONDecoder().decode(KeyMoment.self, from: JSONEncoder().encode(m)), m)
        let old = Data(#"{"ply":0,"played":"e2e4","best":"d2d4"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(KeyMoment.self, from: old).reply)
    }
}
