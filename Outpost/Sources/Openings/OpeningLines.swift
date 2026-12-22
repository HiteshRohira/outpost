import Foundation

extension OpeningCourse {
    var mainLineMoves: [Move] {
        var p = Position.start
        var out: [Move] = []
        for san in mainLine {
            guard let m = p.move(fromSAN: san) else { break }
            out.append(m)
            p = p.applying(m)
        }
        return out
    }

    /// The first position that is clearly this opening with the partner to move.
    var keyPosition: Position {
        var p = Position.start
        for m in mainLineMoves {
            if p.turn == side.opposite, defining.isSubset(of: Set(mainLineMoves.prefix(p.plyFromStart).map(\.uci))) { break }
            p = p.applying(m)
        }
        return p
    }
}

extension OpeningCourse {
    /// How many half-moves it takes to reach `keyPosition`.
    var firstMoveCount: Int { keyPosition.plyFromStart }

    /// The moves that make this opening, such as "1. e4 e5 2. Nf3 Nc6 3. Bc4".
    var firstMoves: String {
        mainLine.prefix(firstMoveCount).enumerated().map { $0.offset % 2 == 0 ? "\($0.offset / 2 + 1). \($0.element)" : $0.element }
            .joined(separator: " ")
    }
}

private extension Position {
    var plyFromStart: Int { (fullmoveNumber - 1) * 2 + (turn == .black ? 1 : 0) }
}
