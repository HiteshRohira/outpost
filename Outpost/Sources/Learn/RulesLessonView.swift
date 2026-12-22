import SwiftUI

struct RuleDrill {
    enum Mode { case free, legal }
    let title: String
    let instruction: String
    let done: String
    let mode: Mode
    let fen: String
    var setupLastMove: String?
    let stars: [String]
}

enum RuleDrills {
    static let all: [RuleDrill] = [
        RuleDrill(title: "Rook", instruction: "Rooks slide in straight lines. Collect every star.", done: "Straight lines, any distance.",
                  mode: .free, fen: "8/8/8/8/8/8/8/R7 w - - 0 1", stars: ["a5", "e5", "e8"]),
        RuleDrill(title: "Bishop", instruction: "Bishops slide diagonally. Collect every star.", done: "A bishop stays on one color all game.",
                  mode: .free, fen: "8/8/8/8/8/8/8/2B5 w - - 0 1", stars: ["f4", "h6", "d2"]),
        RuleDrill(title: "Queen", instruction: "The queen moves like a rook and a bishop together.", done: "The strongest piece on the board.",
                  mode: .free, fen: "8/8/8/8/8/8/8/3Q4 w - - 0 1", stars: ["d5", "a8", "h1"]),
        RuleDrill(title: "Knight", instruction: "Knights jump in an L: two squares, then one to the side.", done: "Knights jump over anything in the way.",
                  mode: .free, fen: "8/8/8/8/8/8/8/1N6 w - - 0 1", stars: ["c3", "e4", "f6"]),
        RuleDrill(title: "King", instruction: "The king steps one square in any direction.", done: "Slow, but it's the piece you must protect.",
                  mode: .free, fen: "8/8/8/8/8/8/8/4K3 w - - 0 1", stars: ["e2", "f3", "g3"]),
        RuleDrill(title: "Pawn", instruction: "Pawns go forward, two squares on their first move. They capture diagonally.", done: "Pawns never move backward.",
                  mode: .free, fen: "8/8/3np3/8/8/8/4P3/8 w - - 0 1", stars: ["e4", "e5", "d6"]),
        RuleDrill(title: "Check", instruction: "Attack the king: move the rook to the star.", done: "Check! The king must move, block, or capture.",
                  mode: .legal, fen: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1", stars: ["a8"]),
        RuleDrill(title: "Checkmate", instruction: "Now check a king that can't escape.", done: "Checkmate. No escape, no block, no capture. Game over.",
                  mode: .legal, fen: "6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1", stars: ["a8"]),
        RuleDrill(title: "Castling", instruction: "Castle: move the king two squares toward the rook.", done: "The rook hops over. Castle early to keep your king safe.",
                  mode: .legal, fen: "4k3/8/8/8/8/8/5PPP/4K2R w K - 0 1", stars: ["g1"]),
        RuleDrill(title: "En passant", instruction: "Black's pawn just jumped past yours. Capture it as if it had moved one square.", done: "En passant. It's only allowed right after the jump.",
                  mode: .legal, fen: "7k/4p3/8/3P4/8/8/8/4K3 b - - 0 1", setupLastMove: "e7e5", stars: ["e6"]),
        RuleDrill(title: "Promotion", instruction: "Push the pawn to the last rank.", done: "A pawn that reaches the end becomes any piece you like.",
                  mode: .legal, fen: "7k/3P4/8/8/8/8/8/4K3 w - - 0 1", stars: ["d8"]),
    ]

    /// Moves on an otherwise empty board (no kings, no check rules).
    static func freeMoves(_ pos: Position, _ sq: Square) -> [Move] {
        guard let p = pos[sq] else { return [] }
        if p.kind == .pawn {
            let dir = p.color == .white ? 1 : -1
            var out: [Move] = []
            if let one = sq.offset(0, dir), pos[one] == nil {
                out.append(Move(from: sq, to: one))
                if sq.rank == (p.color == .white ? 1 : 6), let two = sq.offset(0, 2 * dir), pos[two] == nil { out.append(Move(from: sq, to: two)) }
            }
            for df in [-1, 1] {
                if let t = sq.offset(df, dir), let q = pos[t], q.color != p.color { out.append(Move(from: sq, to: t)) }
            }
            return out
        }
        return pos.attackedSquares(from: sq).filter { pos[$0]?.color != p.color }.map { Move(from: sq, to: $0) }
    }
}

struct RulesLessonView: View {
    let unit: Unit
    var onClose: () -> Void
    var onNext: (LearnFlow) -> Void
    @EnvironmentObject private var store: Store
    @State private var step = 0  // 0 intro, 1...n drills, n+1 done
    @State private var lastAdvance = Date.distantPast

    private var drills: [RuleDrill] { RuleDrills.all }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .buttonStyle(.plain)
            .accessibilityLabel("Close")
                ProgressCapsule(value: Double(step + 1), total: Double(drills.count + 2))
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            ZStack {
                Group {
                    if step == 0 {
                        intro
                    } else if step <= drills.count {
                        DrillView(drill: drills[step - 1], onNext: advance)
                    } else {
                        finished
                    }
                }
                .id(step)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
            }
            .frame(maxHeight: .infinity)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private func advance() {
        guard Date().timeIntervalSince(lastAdvance) > 0.5, step <= drills.count else { return }
        lastAdvance = Date()
        Haptics.tap()
        if step == drills.count { store.completeLesson(unit) }
        withAnimation(.smooth(duration: 0.35)) { step += 1 }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(unit.cards[0].title).font(.system(.title2, design: .rounded).bold()).padding(.top, 18)
            Text(unit.cards[0].body).fixedSize(horizontal: false, vertical: true)
            Text(unit.cards[1].body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            MiniBoard(position: .start).frame(maxWidth: 330).frame(maxWidth: .infinity)
            Spacer(minLength: 0)
            Button("Let's move pieces", action: advance).buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var finished: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.seal.fill").font(.system(size: 76)).foregroundStyle(Theme.accent)
                .symbolEffect(.bounce, value: step)
            Text("You know the rules").font(.system(.title, design: .rounded).bold())
            if store.nextUnit?.id == "mateIn1" { Text("Next: your first checkmates.").foregroundStyle(.secondary) }
            Spacer()
            VStack(spacing: 10) {
                if let next = store.nextStep(after: .testOut(unit)) {
                    Button(next.title) { onNext(next.flow) }.buttonStyle(PrimaryButtonStyle())
                }
                Button("Done", action: onClose).buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(16)
        .onAppear { Haptics.success() }
    }
}

struct DrillView: View {
    let drill: RuleDrill
    var onNext: () -> Void

    @EnvironmentObject private var store: Store
    @StateObject private var board = BoardModel()
    @State private var complete = false
    @State private var missed = false
    @State private var revert: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(drill.title).font(.system(.title2, design: .rounded).bold()).padding(.top, 14)
            Text(complete ? drill.done : drill.instruction)
                .font(.body.weight(.medium))
                .foregroundStyle(complete ? Theme.accent : .primary)
                .frame(minHeight: 48, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .animation(.easeInOut, value: complete)
            BoardView(model: board, showCoordinates: store.state.settings.showCoordinates)
            HStack {
                if missed && !complete {
                    Label("Aim for the star.", systemImage: "star").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                }
                Spacer()
                if drill.mode == .free && !complete {
                    Button { setup() } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                        .font(.subheadline.weight(.semibold))
                }
            }
            .frame(height: 24)
            Spacer(minLength: 0)
            Button("Continue", action: onNext)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!complete)
                .opacity(complete ? 1 : 0.45)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .onAppear(perform: setup)
        .onDisappear { revert?.cancel(); revert = nil }
    }

    private func setup() {
        revert?.cancel(); revert = nil
        let pos: Position
        if drill.mode == .free {
            var pieces: [Square: Piece] = [:]
            let p = Position(fen: drill.fen + "")
            if let p { pos = p } else {
                // Parse board part only (no kings).
                let rows = drill.fen.split(separator: " ")[0].split(separator: "/")
                for (i, row) in rows.enumerated() {
                    var file = 0
                    for ch in row {
                        if let n = ch.wholeNumberValue { file += n } else {
                            if let pc = Piece(fenChar: ch), let s = Square(file: file, rank: 7 - i) { pieces[s] = pc }
                            file += 1
                        }
                    }
                }
                pos = Position(pieces: pieces)
            }
            board.movesProvider = { RuleDrills.freeMoves($0, $1) }
        } else {
            var p = Position(fen: drill.fen) ?? .start
            var last: Move?
            if let s = drill.setupLastMove, let m = Move(uci: s) { p = p.applying(m); last = m }
            pos = p
            board.movesProvider = nil
            board.setPosition(pos, lastMove: last)
        }
        if drill.mode == .free { board.setPosition(pos) }
        board.userColor = .white
        board.orientation = .white
        board.interactive = true
        board.stars = Set(drill.stars.compactMap { Square($0) })
        complete = false
        missed = false
        board.onUserMove = { m in moved(m) }
    }

    private func moved(_ m: Move) {
        if board.stars.contains(m.to) {
            _ = withAnimation(.spring(duration: 0.35)) { board.stars.remove(m.to) }
            Haptics.success()
            if board.stars.isEmpty {
                withAnimation { complete = true }
                board.interactive = false
            }
        } else if drill.mode == .legal {
            missed = true
            board.interactive = false
            revert?.cancel()
            revert = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                board.shake()
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                board.undo()
                board.interactive = true
            }
            return
        }
        if drill.mode == .free { board.setTurn(.white) }
    }
}
