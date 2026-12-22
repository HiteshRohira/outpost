import XCTest
@testable import Outpost

final class ChessTests: XCTestCase {
    private func perft(_ p: Position, _ depth: Int) -> Int {
        let moves = p.legalMoves
        return depth == 1 ? moves.count : moves.reduce(0) { $0 + perft(p.applying($1), depth - 1) }
    }

    /// Published move counts. Wrong castling, en passant, promotion or pin handling shows up here.
    func testLegalMoveCounts() throws {
        XCTAssertEqual(perft(.start, 3), 8902)
        let kiwipete = try XCTUnwrap(Position(fen: "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"))
        XCTAssertEqual(perft(kiwipete, 2), 2039)
        let endgame = try XCTUnwrap(Position(fen: "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1"))
        XCTAssertEqual(perft(endgame, 3), 2812)
        let promotions = try XCTUnwrap(Position(fen: "n1n5/PPPk4/8/8/8/8/4Kppp/5N1N b - - 0 1"))
        XCTAssertEqual(perft(promotions, 2), 496)
    }

    func testSANRoundTrip() throws {
        let kiwipete = try XCTUnwrap(Position(fen: "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"))
        for p in [kiwipete] + kiwipete.legalMoves.map(kiwipete.applying) {
            for m in p.legalMoves { XCTAssertEqual(p.move(fromSAN: p.san(m)), m, "\(p.san(m)) in \(p.fen)") }
        }
    }

    func testPGNWithCommentsAndVariations() throws {
        let g = try XCTUnwrap(PGNGame.parse("[White \"a\"]\n\n1. e4 {best} e5 (1... c5 2. Nf3) 2. Nf3 $1 Nc6 3. Bb5 1/2-1/2"))
        XCTAssertEqual(g.moves.map(\.uci), ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5"])
        XCTAssertNil(PGNGame.parse("1. e4 e5 2. Ke3"), "a game with an impossible move must not import half-read")
    }

    func testGradingUsesTheMoversSide() {
        let moves = [Move(uci: "e2e4")!, Move(uci: "f7f6")!]
        let positions = [Position.start, Position.start.applying(moves[0]), Position.start.applying(moves[0]).applying(moves[1])]
        let g = WinMath.grade(moves: moves, positions: positions, evals: [Eval(cp: 30), Eval(cp: 30), Eval(cp: 500)], best: ["e2e4", "e7e5", nil])
        XCTAssertEqual(g.classes, [.best, .blunder])
        XCTAssertEqual(g.white, 100)
        XCTAssertLessThan(g.black, 40)
    }
}
