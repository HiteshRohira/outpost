import Foundation
@testable import Outpost

enum Fixtures {
    static let scholars = "1. e4 e5 2. Bc4 Nc6 3. Qh5 Nf6 4. Qxf7# 1-0"

    static func game(id: String = "g1", source: ChessGame.Source = .sparring, pgn: String = scholars, endTime: Date = Date(),
                     userColor: PieceColor = .white, whiteWins: Bool = true) -> ChessGame {
        ChessGame(id: id, url: nil, pgn: pgn, endTime: endTime, timeClass: "rapid",
                  white: GamePlayer(username: "me", rating: 1000, result: whiteWins ? "win" : "resigned"),
                  black: GamePlayer(username: "them", rating: 1000, result: whiteWins ? "resigned" : "win"),
                  userColor: userColor, userColorKnown: true, source: source, analysis: nil)
    }

    /// An analysis with the given White evals (centipawns), one per position.
    static func analysis(_ pgn: PGNGame, cps: [Int], best: [String?], userColor: PieceColor = .white) -> GameAnalysis {
        let evals = cps.map { Eval(cp: $0) }
        let graded = WinMath.grade(moves: pgn.moves, positions: pgn.positions, evals: evals, best: best)
        let moments = graded.classes.enumerated()
            .filter { $0.element.isError && pgn.positions[$0.offset].turn == userColor && best[$0.offset] != nil }
            .map { i, kind in
                KeyMoment(ply: i, played: pgn.moves[i].uci, best: best[i]!, line: [best[i]!], kind: kind, motif: .generic,
                          why: "", refutation: nil, alternatives: [])
            }
        return GameAnalysis(depth: 12, evals: evals, best: best, classes: graded.classes, accuracies: graded.accuracies,
                            whiteAccuracy: graded.white, blackAccuracy: graded.black, keyMoments: moments)
    }

    static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
