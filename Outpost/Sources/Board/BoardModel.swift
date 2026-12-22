import SwiftUI

struct BoardArrow: Hashable {
    let from: Square
    let to: Square
    var color: Color = Theme.hint
    /// 0...1: how strongly it's drawn, e.g. how often people play it.
    var strength: Double = 1
}

extension Position {
    /// A position with only the given pieces (no validation; for drills and diagrams).
    init(pieces: [Square: Piece], turn: PieceColor = .white) {
        for (s, p) in pieces { board[s.index] = p }
        self.turn = turn
    }
}

@MainActor
final class BoardModel: ObservableObject {
    struct Placed: Identifiable, Hashable {
        let id: Int
        var piece: Piece
        var square: Square
    }

    private struct Snapshot {
        let position: Position
        let pieces: [Placed]
        let lastMove: Move?
    }

    @Published private(set) var pieces: [Placed] = []
    @Published private(set) var position: Position
    @Published var orientation: PieceColor = .white
    @Published var selected: Square?
    @Published private(set) var lastMove: Move?
    @Published var highlights: [Square: Color] = [:]
    @Published var arrows: [BoardArrow] = []
    @Published var stars: Set<Square> = []
    @Published var interactive = true
    @Published private(set) var shakeCount = 0
    @Published var pendingPromotion: (from: Square, to: Square)?
    @Published var pulseSquare: Square?
    @Published var showCheck = true

    /// Which side the user may move. nil = whoever is to move.
    var userColor: PieceColor?
    /// Override for legal moves (drills).
    var movesProvider: ((Position, Square) -> [Move])?
    /// Called after the user's move is shown on the board.
    var onUserMove: ((Move) -> Void)?
    /// Puzzles judge the user's move themselves (correct / wrong / solved), so they turn off the
    /// check and mate sounds the board would otherwise layer on it.
    var userMoveOutcomeSounds = true

    private var nextId = 0
    private var history: [Snapshot] = []

    init(position: Position = .start, orientation: PieceColor = .white) {
        self.position = position
        self.orientation = orientation
        rebuildPieces()
    }

    private func rebuildPieces() {
        pieces = Square.all.compactMap { sq in
            guard let p = position[sq] else { return nil }
            nextId += 1
            return Placed(id: nextId, piece: p, square: sq)
        }
    }

    func setPosition(_ p: Position, lastMove: Move? = nil) {
        position = p
        self.lastMove = lastMove
        selected = nil
        pendingPromotion = nil
        highlights = [:]
        arrows = []
        pulseSquare = nil
        history = []
        rebuildPieces()
    }

    /// Replaces the position, animating pieces that can be matched by square.
    func transition(to p: Position, lastMove: Move?, animated: Bool = true) {
        if let m = lastMove, p == position.applying(m) {
            play(m, animated: animated)
            return
        }
        withAnimation(animated ? .smooth(duration: 0.22) : nil) {
            setPosition(p, lastMove: lastMove)
        }
    }

    // MARK: Moves

    func legalMoves(from sq: Square) -> [Move] {
        if let movesProvider { return movesProvider(position, sq) }
        return position.legalMoves(from: sq)
    }

    func canSelect(_ sq: Square) -> Bool {
        guard interactive, let p = position[sq] else { return false }
        if let userColor { return p.color == userColor && (movesProvider != nil || position.turn == userColor) }
        return p.color == position.turn
    }

    var targets: Set<Square> {
        guard let s = selected else { return [] }
        return Set(legalMoves(from: s).map(\.to))
    }

    /// Plays earlier moves in one go, without sound or animation, keeping them undoable (resuming a game).
    func replay(_ moves: [Move]) {
        for m in moves { play(m, animated: false, silent: true) }
    }

    func play(_ m: Move, animated: Bool = true, outcomeSound: Bool = true, silent: Bool = false) {
        history.append(Snapshot(position: position, pieces: pieces, lastMove: lastMove))
        let before = position
        let isCapture = before.isCapture(m)
        var newPieces = pieces
        // Remove captured piece
        let capturedSquare: Square? = before.isEnPassant(m) ? Square(file: m.to.file, rank: m.from.rank) : (before[m.to] != nil ? m.to : nil)
        if let cs = capturedSquare { newPieces.removeAll { $0.square == cs } }
        if let i = newPieces.firstIndex(where: { $0.square == m.from }) {
            newPieces[i].square = m.to
            if let promo = m.promotion { newPieces[i].piece = Piece(color: newPieces[i].piece.color, kind: promo) }
        }
        if before.isCastling(m) {
            let rank = m.from.rank
            let (rf, rt) = m.to.file == 6 ? (7, 5) : (0, 3)
            if let i = newPieces.firstIndex(where: { $0.square == Square(file: rf, rank: rank)! }) {
                newPieces[i].square = Square(file: rt, rank: rank)!
            }
        }
        let next = before.applying(m)
        withAnimation(animated ? .snappy(duration: 0.24) : nil) {
            pieces = newPieces
            position = next
            lastMove = m
            selected = nil
            pendingPromotion = nil
        }
        if silent { return }
        if isCapture { Haptics.capture() } else { Haptics.move() }
        if outcomeSound { Sounds.playMove(m, from: before, to: next) } else { Sounds.play(Sounds.moveEffect(m, in: before)) }
    }

    var previousPosition: Position? { history.last?.position }

    /// Undo the last played move, with animation.
    func undo(animated: Bool = true) {
        guard let snap = history.popLast() else { return }
        withAnimation(animated ? .snappy(duration: 0.26) : nil) {
            pieces = snap.pieces
            position = snap.position
            lastMove = snap.lastMove
            selected = nil
        }
    }

    func shake() {
        withAnimation(.linear(duration: 0.42)) { shakeCount += 1 }
    }

    /// Set the side to move without animation (drills).
    func setTurn(_ c: PieceColor) { position.turn = c }

    // MARK: Input

    /// Returns true if the input produced a move (or a promotion prompt).
    @discardableResult
    func attempt(from: Square, to: Square, dragged: Bool) -> Bool {
        let moves = legalMoves(from: from).filter { $0.to == to }
        guard !moves.isEmpty else {
            if dragged, from != to, interactive { Sounds.play(.illegal) }
            return false
        }
        if moves.count > 1, moves.contains(where: { $0.promotion != nil }) {
            pendingPromotion = (from, to)
            return true
        }
        commitUser(moves[0], dragged: dragged)
        return true
    }

    func choosePromotion(_ kind: PieceKind?) {
        guard let p = pendingPromotion else { return }
        pendingPromotion = nil
        guard let kind else { selected = nil; return }
        commitUser(Move(from: p.from, to: p.to, promotion: kind), dragged: false)
    }

    private func commitUser(_ m: Move, dragged: Bool) {
        play(m, animated: !dragged, outcomeSound: userMoveOutcomeSounds)
        onUserMove?(m)
    }

    func tap(_ sq: Square, wasSelected: Bool) {
        guard interactive, pendingPromotion == nil else { return }
        if let s = selected, s != sq, targets.contains(sq) {
            attempt(from: s, to: sq, dragged: false)
            return
        }
        if canSelect(sq) {
            if wasSelected && selected == sq { selected = nil } else { selected = sq }
        } else {
            selected = nil
        }
    }
}
