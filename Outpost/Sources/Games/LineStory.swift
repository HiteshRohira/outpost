import Foundation

/// What changed hands between two positions, from one side's view. Equal trades cancel out, and a bishop counts as a knight.
struct MaterialSwing: Equatable {
    /// Pieces, not pawns, biggest first.
    private(set) var won: [PieceKind] = []
    private(set) var lost: [PieceKind] = []
    private(set) var pawns = 0

    init(from a: Position, to b: Position, for side: PieceColor) {
        func net(_ kind: PieceKind) -> Int {
            func lead(_ p: Position) -> Int { p.board.reduce(0) { $0 + ($1?.kind == kind ? ($1?.color == side ? 1 : -1) : 0) } }
            return lead(b) - lead(a)
        }
        var bishops = net(.bishop), knights = net(.knight)
        let traded = bishops * knights < 0 ? min(abs(bishops), abs(knights)) : 0
        bishops -= traded * bishops.signum()
        knights -= traded * knights.signum()
        for (kind, n) in [(PieceKind.queen, net(.queen)), (.rook, net(.rook)), (.bishop, bishops), (.knight, knights)] where n != 0 {
            let list = Array(repeating: kind, count: abs(n))
            if n > 0 { won += list } else { lost += list }
        }
        pawns = net(.pawn)
    }

    var points: Int { won.reduce(0) { $0 + $1.value } - lost.reduce(0) { $0 + $1.value } + pawns }

    /// "a bishop", "a queen for a rook". Nil when nothing came of it.
    var gain: String? {
        guard points > 0 else { return nil }
        let up = Self.list(won, pawns: max(0, pawns)), down = Self.list(lost, pawns: max(0, -pawns))
        guard let up else { return nil }
        return down.map { "\(up) for \($0)" } ?? up
    }

    private static func list(_ pieces: [PieceKind], pawns: Int) -> String? {
        var parts: [String] = []
        for kind in [PieceKind.queen, .rook, .bishop, .knight] {
            if let s = count(pieces.filter { $0 == kind }.count, kind) { parts.append(s) }
        }
        if let s = count(pawns, .pawn) { parts.append(s) }
        guard let last = parts.popLast() else { return nil }
        return parts.isEmpty ? last : parts.joined(separator: ", ") + " and " + last
    }

    private static func count(_ n: Int, _ kind: PieceKind) -> String? {
        switch n {
        case ...0: nil
        case 1: "a \(kind.name)"
        case 2: "two \(kind.name)s"
        case 3: "three \(kind.name)s"
        default: "\(n) \(kind.name)s"
        }
    }
}

/// Where a line ends up for you.
struct LineOutcome: Equatable {
    enum Tone { case good, bad, level }
    let text: String
    let tone: Tone

    /// Below 40 or above 60 out of 100, one side is clearly better.
    private static let clear = 60.0

    /// `root` is where the count starts, `end` where the line was stopped, `eval` what Stockfish thinks of it.
    static func make(from root: Position, to end: Position, eval: Eval, side: PieceColor) -> LineOutcome {
        if end.isCheckmate { return end.turn == side ? LineOutcome(text: "You get checkmated.", tone: .bad) : LineOutcome(text: "You checkmate.", tone: .good) }
        if let n = eval.mate(for: side) {
            return n > 0 ? LineOutcome(text: "You have a forced mate.", tone: .good) : LineOutcome(text: "You get mated by force.", tone: .bad)
        }
        let win = eval.win(for: side)
        let mine = MaterialSwing(from: root, to: end, for: side), theirs = MaterialSwing(from: root, to: end, for: side.opposite)
        // Material says one thing and the position can say another. Then both get said.
        if let gain = mine.gain {
            if win >= clear { return LineOutcome(text: "You win \(gain).", tone: .good) }
            return win > 100 - clear ? LineOutcome(text: "You win \(gain), but they get enough for it.", tone: .level)
                : LineOutcome(text: "You win \(gain), but they end up better.", tone: .bad)
        }
        if let loss = theirs.gain {
            if win <= 100 - clear { return LineOutcome(text: "You lose \(loss).", tone: .bad) }
            return win < clear ? LineOutcome(text: "You lose \(loss), but get enough back to be about level.", tone: .level)
                : LineOutcome(text: "You give up \(loss) and still come out better.", tone: .good)
        }
        if win >= clear { return LineOutcome(text: "Nothing is won, but you stand better.", tone: .good) }
        return win <= 100 - clear ? LineOutcome(text: "Nothing is lost yet, but they stand better.", tone: .bad)
            : LineOutcome(text: "It stays about level.", tone: .level)
    }
}

/// Says in plain words what a move does, for someone who doesn't see it yet.
enum MoveStory {
    /// Something a move hits, and the line to draw for it.
    struct Threat: Equatable {
        let from: Square, to: Square
        /// What stands behind it on the same line, when that's part of the point.
        var behind: Square?
        /// The piece that moved out of the way, rather than the one that attacks.
        var opened = false
    }

    // MARK: What it attacks

    static func threats(of m: Move, in p: Position) -> [Threat] {
        let next = p.applying(m), us = p.turn
        var found: [Threat] = []
        for s in Square.all {
            guard let piece = next[s], piece.color == us else { continue }
            let moved = s == m.to
            // Other pieces only count when this move opened their line.
            if !moved, ![.bishop, .rook, .queen].contains(piece.kind) { continue }
            for t in next.attackedSquares(from: s) {
                guard let target = next[t], target.color != us, moved || MotifDetector.onLine(from: s, to: t, through: m.from) else { continue }
                if !moved, p.attackedSquares(from: s).contains(t) { continue }
                let behind = behind(t, from: s, in: next)
                let worthIt = MotifDetector.isValuableTarget(target, on: t, attackerValue: MotifDetector.worth(piece.kind), in: next)
                // A piece that can't move away without giving up something bigger is worth pointing at even when it's guarded.
                let holdsBack = target.kind != .pawn && behind.map { MotifDetector.worth(next[$0]!.kind) > MotifDetector.worth(target.kind) } ?? false
                guard worthIt || holdsBack else { continue }
                found.append(Threat(from: s, to: t, behind: behind, opened: !moved))
            }
        }
        return found.sorted { (value($0, next), $1.to) > (value($1, next), $0.to) }
    }

    private static func value(_ t: Threat, _ p: Position) -> Int { p[t.to].map { MotifDetector.worth($0.kind) } ?? 0 }

    /// The next piece behind `t`, seen from a bishop, rook or queen, if it's theirs too and worth having.
    private static func behind(_ t: Square, from s: Square, in p: Position) -> Square? {
        guard let piece = p[s], let target = p[t], [.bishop, .rook, .queen].contains(piece.kind) else { return nil }
        let df = (t.file - s.file).signum(), dr = (t.rank - s.rank).signum()
        var cur = t.offset(df, dr)
        while let c = cur {
            if let found = p[c] {
                guard found.color == target.color, found.kind != .pawn else { return nil }
                return MotifDetector.worth(found.kind) > piece.kind.value || p.attackers(of: c, by: found.color).filter { $0 != t }.isEmpty ? c : nil
            }
            cur = c.offset(df, dr)
        }
        return nil
    }

    // MARK: In words

    /// One to three short sentences. `last` is the move before it, to tell a recapture. `you` is the person's side.
    static func tell(_ m: Move, in p: Position, after last: Move?, lastWasCapture: Bool, you: PieceColor) -> String {
        guard let piece = p[m.from] else { return "" }
        let next = p.applying(m), mine = p.turn == you
        let who = mine ? "You" : p.turn.name
        func verb(_ base: String, _ other: String? = nil) -> String { "\(who) \(mine ? base : other ?? base + "s")" }

        var out: [String] = []
        if let captured = p.capturedPiece(m) {
            if lastWasCapture, last?.to == m.to { out.append("\(verb("take")) back.") }
            else {
                let free = captured.kind != .pawn && next.attackers(of: m.to, by: p.turn.opposite).isEmpty
                out.append("\(verb("take")) \(captured.kind == .pawn ? "a" : "the") \(captured.kind.name)\(free ? " for free" : "").")
            }
        } else if p.isCastling(m) {
            out.append("\(verb("castle")), and the king is safer.")
        }
        if let promo = m.promotion { out.append("\(verb("get")) a new \(promo.name).") }
        if next.isCheckmate { return (out + ["That's checkmate."]).joined(separator: " ") }

        let threats = threats(of: m, in: p)
        if next.isInCheck {
            let more = threats.first { next[$0.to]?.kind != .king && !$0.opened }.flatMap { next[$0.to]?.kind.name }
            out.append(more.map { "It's check, and it hits the \($0) too." } ?? "It's check.")
        } else {
            let direct = threats.filter { !$0.opened }
            if direct.count > 1 {
                out.append("The \(piece.kind.name) attacks the \(name(direct[0], next)) and the \(name(direct[1], next)) at once.")
            } else if let t = direct.first, out.count == 1, p.isCapture(m) {
                out[0] = "\(out[0].dropLast()) and \(mine ? "attack" : "attacks") the \(name(t, next))\(tail(t, next))."
            } else if let t = direct.first {
                out.append("The \(m.promotion?.name ?? piece.kind.name) attacks the \(name(t, next))\(tail(t, next)).")
            }
            if let t = threats.first(where: \.opened), let slider = next[t.from] {
                if t.to == direct.first?.to { out.append("Now the \(slider.kind.name) on \(t.from.name) hits it too\(tail(t, next)).") }
                else { out.append("It opens the line from the \(slider.kind.name) on \(t.from.name) to the \(name(t, next))\(tail(t, next)).") }
            }
        }
        // Getting a piece out of danger explains a move that otherwise looks like nothing.
        if out.isEmpty, piece.kind != .pawn, piece.kind != .king, inDanger(m.from, in: p), !inDanger(m.to, in: next) {
            out.append("The \(piece.kind.name) gets out of danger.")
        } else if out.isEmpty, let front = shield(of: m.from, in: p), shield(of: m.to, in: next) == nil {
            out.append("The \(piece.kind.name) steps out from behind the \(p[front]!.kind.name), where it was next in line.")
        } else if out.isEmpty, p.isInCheck {
            out.append(piece.kind == .king ? "The king steps out of check." : "The \(piece.kind.name) blocks the check.")
        }
        if out.count < 3, let left = leftHanging(by: m, in: p, next: next) {
            out.append("But now the \(next[left]!.kind.name) on \(left.name) can be taken.")
        }
        if out.isEmpty { out.append("The \(piece.kind.name) goes to \(m.to.name).") }
        return out.joined(separator: " ")
    }

    /// "hits the bishop on d6, with the queen right behind it": the main thing a move attacks.
    static func hits(_ m: Move, in p: Position) -> String? {
        let next = p.applying(m), all = threats(of: m, in: p).filter { next[$0.to]?.kind != .king }
        return (all.first { $0.behind != nil } ?? all.first).map { "hits the \(name($0, next))\(tail($0, next))" }
    }

    private static func name(_ t: Threat, _ p: Position) -> String { "\(p[t.to]!.kind.name) on \(t.to.name)" }
    private static func tail(_ t: Threat, _ p: Position) -> String {
        t.behind.map { ", with the \(p[$0]!.kind.name) right behind it" } ?? ""
    }

    /// The piece in front of `s` on a line an enemy bishop, rook or queen is hitting.
    private static func shield(of s: Square, in p: Position) -> Square? {
        guard let piece = p[s] else { return nil }
        for a in Square.all where p[a]?.color == piece.color.opposite {
            if let front = p.attackedSquares(from: a).first(where: { p[$0]?.color == piece.color && behind($0, from: a, in: p) == s }) { return front }
        }
        return nil
    }

    /// Something cheaper attacks it, or nothing guards it.
    private static func inDanger(_ s: Square, in p: Position) -> Bool {
        guard let piece = p[s], piece.kind != .king else { return false }
        let attackers = p.attackers(of: s, by: piece.color.opposite)
        guard !attackers.isEmpty else { return false }
        return p.attackers(of: s, by: piece.color).isEmpty || attackers.contains { p[$0].map { MotifDetector.worth($0.kind) < piece.kind.value } ?? false }
    }

    /// The biggest piece this move leaves to be taken that wasn't in danger before.
    private static func leftHanging(by m: Move, in p: Position, next: Position) -> Square? {
        guard !next.isInCheck else { return nil }
        let takeable = Set(next.legalMoves.map(\.to))
        return Square.all.filter { s in
            guard let piece = next[s], piece.color == p.turn, piece.kind != .pawn, takeable.contains(s), inDanger(s, in: next) else { return false }
            // The piece that just took something is about to be taken back, which the next step says.
            if s == m.to { return !p.isCapture(m) }
            return !inDanger(s, in: p)
        }.max { next[$0]!.kind.value < next[$1]!.kind.value }
    }
}
