import Foundation

// MARK: - Basic types

enum PieceColor: String, Codable, Hashable, CaseIterable {
    case white, black
    var opposite: PieceColor { self == .white ? .black : .white }
    var fenChar: String { self == .white ? "w" : "b" }
    var name: String { self == .white ? "White" : "Black" }
}

enum PieceKind: Character, Codable, Hashable, CaseIterable {
    case king = "k", queen = "q", rook = "r", bishop = "b", knight = "n", pawn = "p"

    var value: Int {
        switch self {
        case .king: 0
        case .queen: 9
        case .rook: 5
        case .bishop, .knight: 3
        case .pawn: 1
        }
    }

    var sanLetter: String {
        switch self {
        case .king: "K"
        case .queen: "Q"
        case .rook: "R"
        case .bishop: "B"
        case .knight: "N"
        case .pawn: ""
        }
    }

    var name: String {
        switch self {
        case .king: "king"
        case .queen: "queen"
        case .rook: "rook"
        case .bishop: "bishop"
        case .knight: "knight"
        case .pawn: "pawn"
        }
    }
}

struct Piece: Hashable, Codable {
    let color: PieceColor
    let kind: PieceKind

    /// Asset name such as "wK" or "bN".
    var assetName: String {
        (color == .white ? "w" : "b") + String(kind.rawValue).uppercased()
    }

    var fenChar: Character {
        let c = kind.rawValue
        return color == .white ? Character(c.uppercased()) : c
    }

    init(color: PieceColor, kind: PieceKind) {
        self.color = color
        self.kind = kind
    }

    init?(fenChar: Character) {
        guard let kind = PieceKind(rawValue: Character(fenChar.lowercased())) else { return nil }
        self.kind = kind
        self.color = fenChar.isUppercase ? .white : .black
    }
}

/// A board square, 0 = a1 … 63 = h8.
struct Square: Hashable, Codable, Comparable, Identifiable {
    let index: Int
    var id: Int { index }
    var file: Int { index % 8 }
    var rank: Int { index / 8 }

    init(_ index: Int) { self.index = index }
    init?(file: Int, rank: Int) {
        guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
        index = rank * 8 + file
    }
    init?(_ name: some StringProtocol) {
        let chars = Array(name)
        guard chars.count == 2,
              let f = chars[0].asciiValue, let r = chars[1].asciiValue,
              (97...104).contains(f), (49...56).contains(r) else { return nil }
        index = Int(r - 49) * 8 + Int(f - 97)
    }

    var name: String { fileName + String(rank + 1) }
    var fileName: String { String(UnicodeScalar(UInt8(97 + file))) }
    var isLight: Bool { (file + rank) % 2 == 1 }

    func offset(_ df: Int, _ dr: Int) -> Square? { Square(file: file + df, rank: rank + dr) }

    static func < (a: Square, b: Square) -> Bool { a.index < b.index }
    static let all: [Square] = (0..<64).map(Square.init)
}

struct Move: Hashable, Codable {
    let from: Square
    let to: Square
    var promotion: PieceKind? = nil

    var uci: String {
        from.name + to.name + (promotion.map { String($0.rawValue) } ?? "")
    }

    init(from: Square, to: Square, promotion: PieceKind? = nil) {
        self.from = from
        self.to = to
        self.promotion = promotion
    }

    init?(uci: String) {
        guard uci.count == 4 || uci.count == 5,
              let f = Square(uci.prefix(2)),
              let t = Square(uci.dropFirst(2).prefix(2)) else { return nil }
        from = f
        to = t
        if uci.count == 5 {
            guard let p = PieceKind(rawValue: uci.last!), p != .king, p != .pawn else { return nil }
            promotion = p
        }
    }
}

struct CastlingRights: Hashable, Codable {
    var whiteKing = false, whiteQueen = false, blackKing = false, blackQueen = false

    var fen: String {
        var s = ""
        if whiteKing { s += "K" }
        if whiteQueen { s += "Q" }
        if blackKing { s += "k" }
        if blackQueen { s += "q" }
        return s.isEmpty ? "-" : s
    }
}

enum GameOutcome: Equatable {
    case checkmate(winner: PieceColor)
    case stalemate
    case insufficientMaterial
    case fiftyMoveRule
}

// MARK: - Position

struct Position: Hashable {
    var board: [Piece?] = Array(repeating: nil, count: 64)
    var turn: PieceColor = .white
    var castling = CastlingRights()
    var enPassant: Square? = nil
    var halfmoveClock = 0
    var fullmoveNumber = 1

    static let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    static let start = Position(fen: startFEN)!

    subscript(sq: Square) -> Piece? {
        get { board[sq.index] }
        set { board[sq.index] = newValue }
    }

    // MARK: FEN

    init?(fen: String) {
        let parts = fen.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let rows = parts[0].split(separator: "/")
        guard rows.count == 8 else { return nil }
        for (i, row) in rows.enumerated() {
            let rank = 7 - i
            var file = 0
            for ch in row {
                if let n = ch.wholeNumberValue {
                    file += n
                } else {
                    guard let piece = Piece(fenChar: ch), file < 8 else { return nil }
                    board[rank * 8 + file] = piece
                    file += 1
                }
            }
            guard file == 8 else { return nil }
        }
        guard parts[1] == "w" || parts[1] == "b" else { return nil }
        turn = parts[1] == "w" ? .white : .black
        if parts.count > 2 {
            let c = parts[2]
            castling = CastlingRights(whiteKing: c.contains("K"), whiteQueen: c.contains("Q"),
                                      blackKing: c.contains("k"), blackQueen: c.contains("q"))
        }
        if parts.count > 3, parts[3] != "-" { enPassant = Square(parts[3]) }
        if parts.count > 4 { halfmoveClock = Int(parts[4]) ?? 0 }
        if parts.count > 5 { fullmoveNumber = Int(parts[5]) ?? 1 }
        sanitizeCastling()
        // Both kings must exist exactly once.
        guard board.filter({ $0 == Piece(color: .white, kind: .king) }).count == 1,
              board.filter({ $0 == Piece(color: .black, kind: .king) }).count == 1 else { return nil }
    }

    private mutating func sanitizeCastling() {
        let wk = Piece(color: .white, kind: .king), bk = Piece(color: .black, kind: .king)
        let wr = Piece(color: .white, kind: .rook), br = Piece(color: .black, kind: .rook)
        if board[4] != wk { castling.whiteKing = false; castling.whiteQueen = false }
        if board[60] != bk { castling.blackKing = false; castling.blackQueen = false }
        if board[7] != wr { castling.whiteKing = false }
        if board[0] != wr { castling.whiteQueen = false }
        if board[63] != br { castling.blackKing = false }
        if board[56] != br { castling.blackQueen = false }
    }

    var fen: String {
        var rows: [String] = []
        for rank in stride(from: 7, through: 0, by: -1) {
            var row = ""
            var empty = 0
            for file in 0..<8 {
                if let p = board[rank * 8 + file] {
                    if empty > 0 { row += String(empty); empty = 0 }
                    row.append(p.fenChar)
                } else {
                    empty += 1
                }
            }
            if empty > 0 { row += String(empty) }
            rows.append(row)
        }
        let ep = enPassant?.name ?? "-"
        return "\(rows.joined(separator: "/")) \(turn.fenChar) \(castling.fen) \(ep) \(halfmoveClock) \(fullmoveNumber)"
    }

    /// FEN without move counters, used to detect repetitions.
    var repetitionKey: String {
        fen.split(separator: " ").prefix(4).joined(separator: " ")
    }

    // MARK: Attacks

    static let knightJumps = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
    static let kingSteps = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
    static let rookDirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    static let bishopDirs = [(1, 1), (1, -1), (-1, 1), (-1, -1)]

    func kingSquare(_ color: PieceColor) -> Square? {
        let king = Piece(color: color, kind: .king)
        guard let i = board.firstIndex(of: king) else { return nil }
        return Square(i)
    }

    /// Squares of `color` pieces that attack `target`.
    func attackers(of target: Square, by color: PieceColor) -> [Square] {
        var result: [Square] = []
        // Pawns
        let pawnDir = color == .white ? -1 : 1
        for df in [-1, 1] {
            if let s = target.offset(df, pawnDir), self[s] == Piece(color: color, kind: .pawn) { result.append(s) }
        }
        for (df, dr) in Self.knightJumps {
            if let s = target.offset(df, dr), self[s] == Piece(color: color, kind: .knight) { result.append(s) }
        }
        for (df, dr) in Self.kingSteps {
            if let s = target.offset(df, dr), self[s] == Piece(color: color, kind: .king) { result.append(s) }
        }
        for (dirs, kinds) in [(Self.rookDirs, [PieceKind.rook, .queen]), (Self.bishopDirs, [PieceKind.bishop, .queen])] {
            for (df, dr) in dirs {
                var cur = target.offset(df, dr)
                while let s = cur {
                    if let p = self[s] {
                        if p.color == color, kinds.contains(p.kind) { result.append(s) }
                        break
                    }
                    cur = s.offset(df, dr)
                }
            }
        }
        return result
    }

    func isAttacked(_ sq: Square, by color: PieceColor) -> Bool {
        !attackers(of: sq, by: color).isEmpty
    }

    var isInCheck: Bool {
        guard let k = kingSquare(turn) else { return false }
        return isAttacked(k, by: turn.opposite)
    }

    /// Squares a piece on `from` attacks (ignores whose turn it is and pins).
    func attackedSquares(from: Square) -> [Square] {
        guard let p = self[from] else { return [] }
        var out: [Square] = []
        switch p.kind {
        case .pawn:
            let dir = p.color == .white ? 1 : -1
            for df in [-1, 1] { if let s = from.offset(df, dir) { out.append(s) } }
        case .knight:
            for (df, dr) in Self.knightJumps { if let s = from.offset(df, dr) { out.append(s) } }
        case .king:
            for (df, dr) in Self.kingSteps { if let s = from.offset(df, dr) { out.append(s) } }
        case .bishop, .rook, .queen:
            var dirs: [(Int, Int)] = []
            if p.kind != .bishop { dirs += Self.rookDirs }
            if p.kind != .rook { dirs += Self.bishopDirs }
            for (df, dr) in dirs {
                var cur = from.offset(df, dr)
                while let s = cur {
                    out.append(s)
                    if self[s] != nil { break }
                    cur = s.offset(df, dr)
                }
            }
        }
        return out
    }

    // MARK: Move generation

    private func pseudoMoves() -> [Move] {
        var moves: [Move] = []
        let us = turn
        for from in Square.all {
            guard let p = self[from], p.color == us else { continue }
            switch p.kind {
            case .pawn:
                let dir = us == .white ? 1 : -1
                let startRank = us == .white ? 1 : 6
                let promoRank = us == .white ? 7 : 0
                func add(_ to: Square) {
                    if to.rank == promoRank {
                        for k in [PieceKind.queen, .rook, .bishop, .knight] { moves.append(Move(from: from, to: to, promotion: k)) }
                    } else {
                        moves.append(Move(from: from, to: to))
                    }
                }
                if let one = from.offset(0, dir), self[one] == nil {
                    add(one)
                    if from.rank == startRank, let two = from.offset(0, 2 * dir), self[two] == nil {
                        moves.append(Move(from: from, to: two))
                    }
                }
                for df in [-1, 1] {
                    guard let to = from.offset(df, dir) else { continue }
                    if let target = self[to], target.color != us {
                        add(to)
                    } else if to == enPassant {
                        moves.append(Move(from: from, to: to))
                    }
                }
            case .king:
                for to in attackedSquares(from: from) where self[to]?.color != us {
                    moves.append(Move(from: from, to: to))
                }
                // Castling
                let rank = us == .white ? 0 : 7
                guard from == Square(file: 4, rank: rank) else { continue }
                let them = us.opposite
                let kingSide = us == .white ? castling.whiteKing : castling.blackKing
                let queenSide = us == .white ? castling.whiteQueen : castling.blackQueen
                if kingSide,
                   self[Square(file: 5, rank: rank)!] == nil, self[Square(file: 6, rank: rank)!] == nil,
                   self[Square(file: 7, rank: rank)!] == Piece(color: us, kind: .rook),
                   !isAttacked(from, by: them),
                   !isAttacked(Square(file: 5, rank: rank)!, by: them),
                   !isAttacked(Square(file: 6, rank: rank)!, by: them) {
                    moves.append(Move(from: from, to: Square(file: 6, rank: rank)!))
                }
                if queenSide,
                   self[Square(file: 3, rank: rank)!] == nil, self[Square(file: 2, rank: rank)!] == nil,
                   self[Square(file: 1, rank: rank)!] == nil,
                   self[Square(file: 0, rank: rank)!] == Piece(color: us, kind: .rook),
                   !isAttacked(from, by: them),
                   !isAttacked(Square(file: 3, rank: rank)!, by: them),
                   !isAttacked(Square(file: 2, rank: rank)!, by: them) {
                    moves.append(Move(from: from, to: Square(file: 2, rank: rank)!))
                }
            default:
                for to in attackedSquares(from: from) where self[to]?.color != us {
                    moves.append(Move(from: from, to: to))
                }
            }
        }
        return moves
    }

    var legalMoves: [Move] {
        pseudoMoves().filter { m in
            let next = applying(m)
            guard let k = next.kingSquare(turn) else { return false }
            return !next.isAttacked(k, by: turn.opposite)
        }
    }

    func legalMoves(from sq: Square) -> [Move] {
        legalMoves.filter { $0.from == sq }
    }

    func isLegal(_ move: Move) -> Bool { legalMoves.contains(move) }

    func isCastling(_ m: Move) -> Bool {
        self[m.from]?.kind == .king && abs(m.to.file - m.from.file) == 2
    }

    func isEnPassant(_ m: Move) -> Bool {
        self[m.from]?.kind == .pawn && m.to == enPassant && m.from.file != m.to.file && self[m.to] == nil
    }

    func isCapture(_ m: Move) -> Bool { self[m.to] != nil || isEnPassant(m) }

    func capturedPiece(_ m: Move) -> Piece? {
        if isEnPassant(m) { return Piece(color: turn.opposite, kind: .pawn) }
        return self[m.to]
    }

    /// Plays a move without checking legality.
    func applying(_ m: Move) -> Position {
        var next = self
        guard let piece = self[m.from] else { return next }
        let us = piece.color
        next.enPassant = nil
        if isEnPassant(m) {
            next[Square(file: m.to.file, rank: m.from.rank)!] = nil
        }
        if isCastling(m) {
            let rank = m.from.rank
            if m.to.file == 6 {
                next[Square(file: 5, rank: rank)!] = next[Square(file: 7, rank: rank)!]
                next[Square(file: 7, rank: rank)!] = nil
            } else {
                next[Square(file: 3, rank: rank)!] = next[Square(file: 0, rank: rank)!]
                next[Square(file: 0, rank: rank)!] = nil
            }
        }
        let capture = self[m.to] != nil || isEnPassant(m)
        next[m.to] = m.promotion.map { Piece(color: us, kind: $0) } ?? piece
        next[m.from] = nil
        if piece.kind == .pawn, abs(m.to.rank - m.from.rank) == 2 {
            next.enPassant = Square(file: m.from.file, rank: (m.from.rank + m.to.rank) / 2)
        }
        // Castling rights
        if piece.kind == .king {
            if us == .white { next.castling.whiteKing = false; next.castling.whiteQueen = false }
            else { next.castling.blackKing = false; next.castling.blackQueen = false }
        }
        for sq in [m.from, m.to] {
            switch sq.index {
            case 0: next.castling.whiteQueen = false
            case 7: next.castling.whiteKing = false
            case 56: next.castling.blackQueen = false
            case 63: next.castling.blackKing = false
            default: break
            }
        }
        next.halfmoveClock = (piece.kind == .pawn || capture) ? 0 : halfmoveClock + 1
        if us == .black { next.fullmoveNumber += 1 }
        next.turn = us.opposite
        return next
    }

    // MARK: Game state

    var hasInsufficientMaterial: Bool {
        let pieces = board.compactMap { $0 }.filter { $0.kind != .king }
        if pieces.isEmpty { return true }
        if pieces.count == 1, pieces[0].kind == .bishop || pieces[0].kind == .knight { return true }
        return false
    }

    var outcome: GameOutcome? {
        if legalMoves.isEmpty {
            return isInCheck ? .checkmate(winner: turn.opposite) : .stalemate
        }
        if hasInsufficientMaterial { return .insufficientMaterial }
        if halfmoveClock >= 100 { return .fiftyMoveRule }
        return nil
    }

    var isCheckmate: Bool { isInCheck && legalMoves.isEmpty }

    // MARK: SAN

    func san(_ m: Move) -> String {
        guard let piece = self[m.from] else { return m.uci }
        var s: String
        if isCastling(m) {
            s = m.to.file == 6 ? "O-O" : "O-O-O"
        } else {
            s = piece.kind.sanLetter
            if piece.kind == .pawn {
                if isCapture(m) { s += m.from.fileName + "x" }
                s += m.to.name
                if let p = m.promotion { s += "=" + p.sanLetter }
            } else {
                let others = legalMoves.filter { $0.to == m.to && $0.from != m.from && self[$0.from] == piece }
                if !others.isEmpty {
                    let sameFile = others.contains { $0.from.file == m.from.file }
                    let sameRank = others.contains { $0.from.rank == m.from.rank }
                    if !sameFile { s += m.from.fileName }
                    else if !sameRank { s += String(m.from.rank + 1) }
                    else { s += m.from.name }
                }
                if isCapture(m) { s += "x" }
                s += m.to.name
            }
        }
        let next = applying(m)
        if next.isInCheck { s += next.legalMoves.isEmpty ? "#" : "+" }
        return s
    }

    func move(fromSAN raw: String) -> Move? {
        let clean = raw.replacingOccurrences(of: "0-0-0", with: "O-O-O")
            .replacingOccurrences(of: "0-0", with: "O-O")
            .trimmingCharacters(in: CharacterSet(charactersIn: "+#!?"))
        if let m = quickMove(fromCleanSAN: clean) { return m }
        // Slow path for unusual notation: spells out every legal move to compare.
        let strip: (String) -> String = { $0.trimmingCharacters(in: CharacterSet(charactersIn: "+#!?")) }
        let candidates = legalMoves
        if let exact = candidates.first(where: { strip(san($0)) == clean }) { return exact }
        // Lenient: allow missing "=" in promotions (e.g. "e8Q") or over-specified moves.
        let loose = clean.replacingOccurrences(of: "=", with: "")
        if let m = candidates.first(where: { strip(san($0)).replacingOccurrences(of: "=", with: "") == loose }) { return m }
        // Over-specified piece moves like "Ngf3" or "R1e1": match piece, target and the given hint.
        let chars = Array(loose.replacingOccurrences(of: "x", with: ""))
        guard chars.count >= 4, let kind = PieceKind(rawValue: Character(chars[0].lowercased())), chars[0].isUppercase,
              let to = Square(String(chars.suffix(2))) else { return nil }
        let hint = String(chars.dropFirst().dropLast(2))
        let matches = candidates.filter { m in
            guard self[m.from]?.kind == kind, m.to == to else { return false }
            return hint.isEmpty || m.from.name == hint || m.from.fileName == hint || String(m.from.rank + 1) == hint
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Reads well-formed SAN directly: finds the moves that fit the piece, target and hint, then checks
    /// only those for legality. Returns nil when the text is unusual or fits more than one move.
    private func quickMove(fromCleanSAN clean: String) -> Move? {
        func legal(_ m: Move) -> Bool {
            let next = applying(m)
            guard let k = next.kingSquare(turn) else { return false }
            return !next.isAttacked(k, by: turn.opposite)
        }
        if clean == "O-O" || clean == "O-O-O" {
            let file = clean == "O-O" ? 6 : 2
            return pseudoMoves().first { isCastling($0) && $0.to.file == file && legal($0) }
        }
        var chars = Array(clean)
        var kind = PieceKind.pawn
        if let c = chars.first, "KQRBN".contains(c) {
            kind = PieceKind(rawValue: Character(c.lowercased()))!
            chars.removeFirst()
        }
        var promotion: PieceKind?
        if kind == .pawn, let c = chars.last, "QRBN".contains(c) {
            promotion = PieceKind(rawValue: Character(c.lowercased()))
            chars.removeLast()
            if chars.last == "=" { chars.removeLast() }
        }
        guard chars.count >= 2, let to = Square(String(chars.suffix(2))) else { return nil }
        chars.removeLast(2)
        let captures = chars.last == "x"
        if captures { chars.removeLast() }
        // What's left says which piece moved: "", a file, a rank or a square. A pawn capture needs its file.
        let hint = String(chars)
        if kind == .pawn, captures != (hint.count == 1) { return nil }
        let matches = pseudoMoves().filter { m in
            guard m.to == to, m.promotion == promotion, self[m.from]?.kind == kind,
                  !isCastling(m), isCapture(m) == captures else { return false }
            guard hint.isEmpty || m.from.fileName == hint || String(m.from.rank + 1) == hint || m.from.name == hint
            else { return false }
            return legal(m)
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

// MARK: - PGN

struct PGNGame {
    var headers: [String: String] = [:]
    var startPosition: Position = .start
    var moves: [Move] = []

    /// Positions before each move, plus the final position (count = moves.count + 1).
    var positions: [Position] {
        var out = [startPosition]
        var cur = startPosition
        for m in moves {
            cur = cur.applying(m)
            out.append(cur)
        }
        return out
    }

    /// `maxPlies` stops early, for when only the opening matters.
    static func parse(_ text: String, maxPlies: Int = .max) -> PGNGame? {
        var game = PGNGame()
        // Tag pairs can be on their own lines or run together on one line (pasted text).
        var body = text
        if let re = try? NSRegularExpression(pattern: #"\[\s*([A-Za-z0-9_]+)\s+"((?:[^"\\]|\\.)*)"\s*\]"#) {
            let ns = body as NSString
            for m in re.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
                game.headers[ns.substring(with: m.range(at: 1))] = ns.substring(with: m.range(at: 2))
            }
            body = re.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
        }
        if let fen = game.headers["FEN"] {
            guard let p = Position(fen: fen) else { return nil }
            game.startPosition = p
        }
        // Strip comments, variations and NAGs in one pass. "{...}" comments don't nest and may
        // contain ';'; a ';' outside braces comments out the rest of its line. Variations nest.
        // Leave a space where any of these were, so "e4{!}e5" doesn't glue moves together.
        var cleaned = ""
        var inBrace = false, inLineComment = false, parenDepth = 0
        for ch in body {
            if inLineComment {
                if ch.isNewline { inLineComment = false; cleaned.append(" ") }
                continue
            }
            if inBrace {
                if ch == "}" { inBrace = false; cleaned.append(" ") }
                continue
            }
            if ch == "{" { inBrace = true; continue }
            if ch == ";" { inLineComment = true; continue }
            if ch == "(" { parenDepth += 1; continue }
            if ch == ")" { parenDepth = max(0, parenDepth - 1); if parenDepth == 0 { cleaned.append(" ") }; continue }
            if parenDepth > 0 { continue }
            cleaned.append(ch)
        }
        var pos = game.startPosition
        for rawToken in cleaned.split(whereSeparator: { $0.isWhitespace }) {
            if game.moves.count >= maxPlies { break }
            var token = String(rawToken)
            if token.hasPrefix("$") { continue }
            if ["1-0", "0-1", "1/2-1/2", "*"].contains(token) { break }
            // Remove move numbers like "12." or "12..." possibly glued to the move.
            if let r = token.range(of: #"^\d+\.+"#, options: .regularExpression) {
                token.removeSubrange(r)
            }
            // Standalone "..." (black-to-move marker after a comment) carries no move.
            if token.isEmpty || token.allSatisfy({ $0 == "." }) { continue }
            // A move we can't read means the game is wrong; don't import half of it.
            guard let m = pos.move(fromSAN: token) else { return nil }
            game.moves.append(m)
            pos = pos.applying(m)
        }
        return game
    }
}
