import SwiftUI

/// What to explore: a mistake with both of its lines, or just a position to try things in.
struct Exploration: Identifiable {
    let id = UUID()
    let root: Position
    let you: PieceColor
    /// About how strong the other side and you are, to know which moves they'd think of.
    let theirElo: Int, yourElo: Int
    var better: [Move] = [], played: [Move] = []
    var betterEval: Eval?, playedEval: Eval?

    init(position: Position, game: ChessGame, elo: Int) {
        root = position
        you = game.userColor
        yourElo = game.lichessElo
        theirElo = game.source == .sparring ? game.opponent.rating ?? elo : game.opponent.rating.map(SparringLevel.lichess(fromChessCom:)) ?? elo
    }

    init(moment m: KeyMoment, position: Position, game: ChessGame, elo: Int) {
        self.init(position: position, game: game, elo: elo)
        better = m.line.compactMap { Move(uci: $0) }
        played = ([m.played] + (m.reply ?? [])).compactMap { Move(uci: $0) }
        betterEval = game.analysis?.evals[m.ply]
        playedEval = game.analysis?.evals[m.ply + 1]
    }
}

/// Walks through a line one move at a time, says what each move does, and answers "what if they play something else?"
@MainActor
final class LineExplorer: ObservableObject {
    enum Track: Hashable { case better, played, own }

    struct Step: Equatable {
        let move: Move
        let san: String
        let before: Position, after: Position
        let text: String
        let threats: [MoveStory.Threat]
    }

    struct Reply: Identifiable, Equatable {
        var id: String { move.uci }
        let move: Move
        let san: String
        /// How many people at that level play it, 0...1.
        let share: Double?
        let isBest: Bool
        /// Best play after it, once it's been looked at.
        var line: [Move] = []
        var eval: Eval?
        var outcome: LineOutcome?
    }

    let what: Exploration
    let board = BoardModel()

    @Published private(set) var track: Track = .own
    @Published private(set) var steps: [Step] = []
    /// How many of `steps` are on the board.
    @Published private(set) var cursor = 0
    @Published private(set) var outcome: LineOutcome?
    @Published private(set) var thinking = false
    /// What to say about a move you tried yourself.
    @Published private(set) var note: String?
    @Published private(set) var replies: [Reply] = []
    @Published private(set) var failed = false
    private(set) var seen: Set<Track> = []

    private var lineTask: Task<Void, Never>?
    private var repliesTask: Task<Void, Never>?
    private var repliesCache: [String: [Reply]] = [:]
    private var cache: [String: EngineLine] = [:]

    private static let depth = 16, millis = 1500

    init(_ what: Exploration) {
        self.what = what
        board.orientation = what.you
        board.setPosition(what.root)
        board.onUserMove = { [weak self] in self?.tried($0) }
    }

    var position: Position { cursor == 0 ? what.root : steps[cursor - 1].after }
    var current: Step? { cursor == 0 ? nil : steps[cursor - 1] }
    var next: Step? { steps.indices.contains(cursor) ? steps[cursor] : nil }
    var theirTurn: Bool { position.turn != what.you }
    var isOver: Bool { position.outcome != nil }

    func start() {
        guard steps.isEmpty else { return }
        if !what.better.isEmpty { open(.better) } else { decorate() }
    }

    func close() {
        lineTask?.cancel()
        repliesTask?.cancel()
    }

    // MARK: Lines

    /// Starts one of the two lines from the beginning.
    func open(_ t: Track) {
        let line = t == .better ? what.better : what.played, eval = t == .better ? what.betterEval : what.playedEval
        guard let first = line.first, what.root.isLegal(first) else { return }
        reset(to: 0)
        track = t
        seen.insert(t)
        steps = []
        // A line of a move or two says nothing yet, so it's worked out now.
        if let eval, line.count >= 4 || line.reduce(what.root, { $0.isLegal($1) ? $0.applying($1) : $0 }).outcome != nil { lay(line, eval: eval) }
        else { lay([first], eval: nil); extend() }
        show(0)
    }

    /// Puts moves after the ones on the board and says where they lead.
    private func lay(_ moves: [Move], eval: Eval?) {
        steps = Array(steps.prefix(cursor))
        var line: [Move] = [], p = position
        for m in moves {
            guard p.isLegal(m) else { break }
            line.append(m)
            p = p.applying(m)
        }
        let stop = eval == nil ? line.count : LineReader.stop(of: line, from: position, root: what.root)
        for m in line.prefix(stop) { append(m) }
        guard let eval, let last = steps.last else { return }
        outcome = LineOutcome.make(from: what.root, to: last.after, eval: eval, side: what.you)
    }

    private func append(_ m: Move) {
        let before = steps.last?.after ?? what.root, last = steps.last
        steps.append(Step(move: m, san: before.san(m), before: before, after: before.applying(m),
                          text: MoveStory.tell(m, in: before, after: last?.move, lastWasCapture: last.map { $0.before.isCapture($0.move) } ?? false, you: what.you),
                          threats: MoveStory.threats(of: m, in: before)))
    }

    /// Works out how the line goes on after its last move.
    private func extend(then advance: Bool = false) {
        guard let end = steps.last?.after ?? Optional(what.root) else { return }
        guard end.outcome == nil else {
            outcome = LineOutcome.make(from: what.root, to: end, eval: .level, side: what.you)
            return
        }
        lineTask?.cancel()
        thinking = true
        failed = false
        lineTask = Task { [weak self] in
            let line = await self?.look(end)
            guard let self, !Task.isCancelled else { return }
            self.thinking = false
            guard let line else { self.failed = true; return }
            let at = self.cursor
            self.cursor = self.steps.count
            self.lay(line.pv.compactMap { Move(uci: $0) }, eval: line.eval)
            self.cursor = at
            if advance { self.go(to: at + 1) } else { self.decorate(); self.findReplies() }
        }
    }

    private func look(_ p: Position) async -> EngineLine? {
        if let known = cache[p.fen] { return known }
        let line = await StockfishService.shared.analyse(p, depth: Self.depth, maxMillis: Self.millis).first
        if let line { cache[p.fen] = line }
        return line
    }

    // MARK: Moving through

    func go(to target: Int) {
        let t = max(0, min(steps.count, target)), old = cursor
        guard t != old else { return }
        note = nil
        show(t)
    }

    /// One step on. Past the end of the line, Stockfish goes on with it.
    func forward() {
        if next != nil { go(to: cursor + 1) } else if !thinking, !isOver { extend(then: true) }
    }

    private func show(_ t: Int) {
        let old = cursor
        cursor = t
        let p = position
        if t == old + 1, board.position == steps[old].before { board.play(steps[old].move) }
        else if t == old - 1, board.previousPosition == p { board.undo() }
        else if board.position != p { withAnimation(.smooth(duration: 0.2)) { board.setPosition(p, lastMove: current?.move) } }
        decorate()
        findReplies()
    }

    private func reset(to t: Int) {
        lineTask?.cancel()
        repliesTask?.cancel()
        thinking = false
        failed = false
        note = nil
        outcome = nil
        replies = []
        cursor = t
    }

    /// Draws what the last move attacks: blue when it's yours, red when it's theirs.
    private func decorate() {
        board.highlights = [:]
        if let s = current {
            let color = s.before.turn == what.you ? Theme.hint : Theme.slip
            board.arrows = s.threats.filter { s.after[$0.to]?.kind != .king }.prefix(2).map { BoardArrow(from: $0.from, to: $0.behind ?? $0.to, color: color) }
        } else if let s = next {
            board.arrows = [BoardArrow(from: s.move.from, to: s.move.to, color: track == .played ? Theme.slip : Theme.hint)]
        } else {
            board.arrows = []
        }
    }

    // MARK: Your own tries

    /// A move made on the board, which already shows it.
    private func tried(_ m: Move) {
        if next?.move == m { note = nil; cursor += 1; decorate(); findReplies(); return }
        let before = position, mine = before.turn == what.you
        reset(to: cursor)
        track = .own
        steps = Array(steps.prefix(cursor))
        append(m)
        cursor += 1
        decorate()
        let after = position
        guard after.outcome == nil else { extend(); return }
        thinking = true
        lineTask = Task { [weak self] in
            let best = mine ? await self?.look(before) : nil
            let answer = await self?.look(after)
            guard let self, !Task.isCancelled else { return }
            self.thinking = false
            guard let answer else { self.failed = true; return }
            let at = self.cursor
            self.cursor = self.steps.count
            self.lay(answer.pv.compactMap { Move(uci: $0) }, eval: answer.eval)
            self.cursor = at
            if mine, let best { self.note = Self.verdict(on: m, in: before, best: best, answer: answer) }
            self.findReplies()
        }
    }

    static func verdict(on m: Move, in p: Position, best: EngineLine, answer: EngineLine) -> String {
        let lost = best.eval.win(for: p.turn) - answer.eval.win(for: p.turn)
        guard best.move != m.uci, lost >= 8 else { return "Good. That's as strong as anything here." }
        let better = best.move.flatMap { Move(uci: $0) }.map { p.san($0) }
        if lost < WinMath.mistakeDrop { return "Playable\(better.map { ", but \($0) is stronger" } ?? "")." }
        return [LineReader.refutation(m, in: p, answer: answer) ?? "That gives a lot away.", better.map { "\($0) was the move." }].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: What if they play something else?

    /// The answers people at that level would think of, and the best one, each with where it leads.
    private func findReplies() {
        repliesTask?.cancel()
        replies = []
        let p = position
        guard theirTurn, p.outcome == nil, !thinking || next != nil else { return }
        if let known = repliesCache[p.fen] { replies = known; return }
        repliesTask = Task { [weak self] in
            // Stepping through quickly shouldn't start a search for every move.
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled, let best = await self.look(p), !Task.isCancelled else { return }
            let people = await MaiaEngine.shared.predict(p, moverElo: self.what.theirElo, opponentElo: self.what.yourElo)
            guard !Task.isCancelled else { return }
            var found = Self.candidates(best: best.move.flatMap { Move(uci: $0) }, people: people?.moves ?? [], in: p)
            self.replies = found
            for i in found.indices {
                let after = p.applying(found[i].move)
                if after.outcome != nil {
                    found[i].eval = .level
                    found[i].outcome = LineOutcome.make(from: self.what.root, to: after, eval: .level, side: self.what.you)
                } else {
                    guard let line = await self.look(after), !Task.isCancelled else { return }
                    let moves = line.pv.compactMap { Move(uci: $0) }, stop = LineReader.stop(of: moves, from: after, root: self.what.root)
                    found[i].line = moves
                    found[i].eval = line.eval
                    found[i].outcome = LineOutcome.make(from: self.what.root, to: moves.prefix(stop).reduce(after) { $0.applying($1) }, eval: line.eval, side: self.what.you)
                }
                self.replies = found
            }
            self.repliesCache[p.fen] = found
        }
    }

    /// Up to three: the best move, and the ones people play most. A move that one in twelve plays is still worth an answer.
    static func candidates(best: Move?, people: [(move: Move, probability: Double)], in p: Position) -> [Reply] {
        var picked = Array(people.filter { $0.probability >= 0.08 }.prefix(3).map(\.move))
        if let best, !picked.contains(best) { picked = Array(picked.prefix(2)) + [best] }
        return picked.map { m in Reply(move: m, san: p.san(m), share: people.first { $0.move == m }?.probability, isBest: m == best) }
    }

    /// Goes down one of their answers instead of the one in the line.
    func play(_ r: Reply) {
        if next?.move == r.move { forward(); return }
        guard let eval = r.eval else { return }
        let at = cursor
        reset(to: at)
        track = .own
        lay([r.move] + r.line, eval: eval)
        show(at + 1)
    }
}

// MARK: - The screen

struct LineExplorerView: View {
    @StateObject private var line: LineExplorer
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @Environment(\.dismiss) private var dismiss

    init(_ what: Exploration) { _line = StateObject(wrappedValue: LineExplorer(what)) }

    private var what: Exploration { line.what }
    private var them: String { what.you.opposite.name }

    var body: some View {
        VStack(spacing: 0) {
            topBar.padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 8)
            BoardView(model: line.board, showCoordinates: store.state.settings.showCoordinates)
                .padding(.trailing, 8).padding(.leading, store.state.settings.showCoordinates ? 2 : 8)
                .layoutPriority(1)
            HStack(spacing: 0) {
                stepButton("chevron.left", label: "Previous move", enabled: line.cursor > 0) { line.go(to: line.cursor - 1) }
                MoveRibbon(sans: line.steps.map(\.san), classes: nil, userColor: what.you, first: what.root,
                           ply: Binding(get: { line.cursor }, set: { line.go(to: $0) }))
                stepButton("chevron.right", label: "Next move", enabled: !line.isOver && !line.thinking) { line.forward() }
            }
            .background(alignment: .bottom) { Hairline() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    story
                    if line.theirTurn, !line.isOver, !line.replies.isEmpty { replies }
                    Text("Move any piece on the board to try your own idea.").font(.footnote).foregroundStyle(Theme.quiet)
                }
                .padding(16)
            }
            button.padding(.horizontal, 16).padding(.vertical, 8).overlay(alignment: .top) { Hairline() }
        }
        .page()
        .onAppear {
            // Reading other games in the background waits meanwhile.
            games.beginReviewAnalysis(pauseKey)
            line.start()
        }
        .onDisappear {
            line.close()
            games.endReviewAnalysis(pauseKey)
        }
    }

    private var pauseKey: String { "explore-\(what.id)" }

    private var topBar: some View {
        HStack {
            CloseButton { dismiss() }
            Spacer(minLength: 8)
            if what.better.isEmpty { Text("Try moves").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink) } else { picker }
            Spacer(minLength: 8)
            Color.clear.frame(width: 36, height: 36)
        }
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Theme.accent : Theme.line)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    // MARK: Text

    private func name(_ t: LineExplorer.Track) -> String {
        (t == .better ? what.better : what.played).first.map { what.root.san($0) } ?? ""
    }

    private var picker: some View {
        Picker("Which move", selection: Binding(get: { line.track }, set: { line.open($0) })) {
            Text("\(name(.better)), better").tag(LineExplorer.Track.better)
            Text("\(name(.played)), yours").tag(LineExplorer.Track.played)
        }
        .pickerStyle(.segmented)
    }

    private var story: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let s = line.current {
                Text(s.before.numbered(s.move)).font(.move(.title3, .semibold)).foregroundStyle(Theme.ink)
                Text(s.text).font(.text(.body)).foregroundStyle(Theme.ink)
            } else if let first = line.next {
                Text(line.track == .played ? "You played \(first.san). Here's what it runs into." : "\(first.san) was better. Here's why.")
                    .font(.text(.body)).foregroundStyle(Theme.ink)
            } else {
                Text("\(line.theirTurn ? them : "You") to move.").font(.text(.body)).foregroundStyle(Theme.ink)
            }
            if let note = line.note { Text(note).font(.text(.body)).foregroundStyle(Theme.ink) }
            if line.thinking {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking ahead…").font(.subheadline).foregroundStyle(Theme.quiet) }
            } else if line.failed {
                Text("Stockfish didn't answer. Tap the arrow to try again.").font(.subheadline).foregroundStyle(Theme.warning)
            } else if let o = line.outcome {
                Text("\(Text(line.next == nil ? "Result: " : "Where it goes: ").foregroundStyle(Theme.quiet))\(Text(o.text).foregroundStyle(o.color))")
                    .font(.text(.subheadline, .semibold))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var replies: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "What could \(them) play?")
            ForEach(line.replies) { r in
                Button { line.play(r) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(r.san).font(.move(.body, .semibold)).foregroundStyle(Theme.accent).frame(minWidth: 64, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            if let o = r.outcome { Text(o.text).font(.text(.body)).foregroundStyle(o.color) }
                            else { Text("Looking…").font(.text(.body)).foregroundStyle(Theme.quiet) }
                            if let d = detail(r) { Text(d).font(.footnote).foregroundStyle(Theme.quiet) }
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
                    }
                    .row()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(r.outcome == nil)
                .accessibilityHint("Follows this answer")
            }
        }
    }

    private func detail(_ r: LineExplorer.Reply) -> String? {
        let often = r.share.map { $0 >= 0.01 ? "\(Int(($0 * 100).rounded()))% of players at this level" : "Hardly anyone at this level plays it" }
        let parts = [r.isBest ? "Best answer" : nil, often].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    // MARK: The one button

    @ViewBuilder private var button: some View {
        if let next = line.next {
            Button("\(line.theirTurn ? "\(them) plays" : "You play") \(next.san)") { line.forward() }.buttonStyle(PrimaryButtonStyle())
        } else if line.thinking {
            Button("Looking ahead…") {}.buttonStyle(PrimaryButtonStyle()).disabled(true)
        } else if !what.better.isEmpty, line.track == .better, !line.seen.contains(.played) {
            Button("Now see where \(name(.played)) goes") { line.open(.played) }.buttonStyle(PrimaryButtonStyle())
        } else if !what.better.isEmpty, line.track == .own {
            Button("Back to \(name(.better))") { line.open(.better) }.buttonStyle(PrimaryButtonStyle())
        } else if what.better.isEmpty, !line.isOver {
            Button("Show the best move") { line.forward() }.buttonStyle(PrimaryButtonStyle())
        } else {
            Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle())
        }
    }
}

private extension LineOutcome {
    var color: Color {
        switch tone {
        case .good: Theme.success
        case .bad: Theme.failure
        case .level: Theme.ink
        }
    }
}
