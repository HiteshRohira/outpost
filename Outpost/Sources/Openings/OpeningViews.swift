import SwiftUI

// MARK: - Openings sheet

/// Pick an opening to learn, or go straight to one.
struct OpeningsView: View {
    let openAt: String?
    let chessComRating: Int?
    var onReview: (ChessGame) -> Void

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [String] = []
    @State private var opened = false

    var body: some View {
        let suggestion = CourseSuggestion.make(from: games.visibleGames(username: store.state.settings.username.trimmingCharacters(in: .whitespaces)))
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Learn one opening at a time: play it against real replies, fix what went wrong, then face a stronger partner.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    ForEach(OpeningCourse.all) { c in
                        NavigationLink(value: c.id) {
                            RowCard(symbol: c.symbol, title: c.name, subtitle: subtitle(c, suggestion: suggestion))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Openings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .navigationDestination(for: String.self) { id in
                if let c = OpeningCourse.course(id) {
                    CourseView(course: c, chessComRating: chessComRating, onReview: onReview)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
                }
            }
        }
        .onAppear {
            guard !opened else { return }
            opened = true
            if let openAt { path = [openAt] }
        }
    }

    private func subtitle(_ c: OpeningCourse, suggestion: CourseSuggestion) -> String {
        let side = "You play \(c.side == .white ? "White" : "Black")"
        if let p = store.state.courses[c.id] { return "\(side) · Level \(p.level) · \(p.gamesPlayed) game\(p.gamesPlayed == 1 ? "" : "s")" }
        return "\(side). \(suggestion.course == c ? suggestion.reason : c.tagline)"
    }
}

// MARK: - One opening

struct CourseView: View {
    let course: OpeningCourse
    let chessComRating: Int?
    var onReview: (ChessGame) -> Void

    @EnvironmentObject private var store: Store
    @State private var game: SparringGameConfig?
    @State private var confirmReplace = false
    @ObservedObject private var saved = SparringSave.shared

    private var lichessRating: Int? { chessComRating.map(SparringLevel.lichess(fromChessCom:)) }
    private var startBand: Int {
        SparringLevel.band(for: lichessRating ?? [1000, 1000, 1200, 1500][min(3, max(0, store.state.experience))])
    }
    private var progress: CourseProgress { store.state.courses[course.id] ?? CourseProgress(band: startBand) }
    private var unfinished: SavedSparringGame? { saved.current.flatMap { $0.course == course.id ? $0 : nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(course.tagline).foregroundStyle(.secondary)
                LineBoard(course: course)
                IdeasCard(course: course)
                levelCard
                RepliesCard(course: course, rating: SparringLevel.elo(progress.band))
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(course.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { playButton }
        .fullScreenCover(item: $game) { SparringGameView(config: $0, onReview: onReview) }
    }

    private var playButton: some View {
        Group {
            if let unfinished {
                Button("Resume your game") { game = SparringGameConfig(resuming: unfinished) }
            } else {
                Button("Play level \(progress.level)") {
                    if saved.current == nil { start() } else { confirmReplace = true }
                }
                .confirmationDialog("Start this game? Your other unfinished game will be deleted.",
                                    isPresented: $confirmReplace, titleVisibility: .visible) {
                    Button("Delete it and start", role: .destructive, action: start)
                }
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!MaiaEngine.isBundled)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func start() {
        SparringSave.shared.clear()
        store.startCourse(course, band: startBand)
        game = SparringGameConfig(course: course, progress: progress, userElo: lichessRating)
    }

    private var levelCard: some View {
        let p = progress
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Level \(p.level)").font(.headline)
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<CourseProgress.window, id: \.self) { i in
                        let g = i < p.recent.count ? p.recent[i] : nil
                        Image(systemName: g == nil ? "circle" : g!.goodOpening ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(g == nil ? Color.secondary.opacity(0.4) : g!.goodOpening ? Theme.success : Theme.warning)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("\(p.goodCount) good openings in your last \(p.recent.count) games")
            }
            Text("To move up: come out of the opening in good shape in \(CourseProgress.goodNeeded) of your last \(CourseProgress.window) games, and score at least half the points.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Stepper {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Partner \(SparringLevel.label(p.band))").font(.subheadline.weight(.semibold))
                    Text("Lichess scale. Goes up with each level.").font(.caption).foregroundStyle(.secondary)
                }
            } onIncrement: { shift(1) } onDecrement: { shift(-1) }
        }
        .card()
    }

    private func shift(_ by: Int) {
        var p = progress
        guard let i = SparringLevel.bands.firstIndex(of: p.band), SparringLevel.bands.indices.contains(i + by) else { return }
        p.band = SparringLevel.bands[i + by]
        // Results against a different partner don't say much about this one.
        p.recent = []
        store.state.courses[course.id] = p
        Haptics.tap()
    }
}

/// Steps through the opening's typical line on a board.
private struct LineBoard: View {
    let course: OpeningCourse
    @EnvironmentObject private var store: Store
    @StateObject private var board = BoardModel()
    @State private var ply = 0
    @State private var moves: [Move] = []

    var body: some View {
        VStack(spacing: 10) {
            BoardView(model: board, showCoordinates: store.state.settings.showCoordinates)
            HStack {
                step("chevron.left", "Previous move", enabled: ply > 0) { board.undo(); ply -= 1 }
                Text(caption).font(.headline.monospacedDigit()).frame(maxWidth: .infinity)
                step("chevron.right", "Next move", enabled: ply < moves.count) { board.play(moves[ply]); ply += 1 }
            }
        }
        .onAppear {
            guard moves.isEmpty else { return }
            board.interactive = false
            board.orientation = course.side
            moves = course.mainLineMoves
        }
    }

    private var caption: String {
        guard ply > 0 else { return "A typical game" }
        let n = (ply - 1) / 2 + 1
        return "\(n)\(ply % 2 == 1 ? "." : "…") \(course.mainLine[ply - 1])"
    }

    private func step(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 60, height: 40).contentShape(Rectangle())
        }
        .foregroundStyle(enabled ? Theme.accent : Color.secondary.opacity(0.4))
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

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

private extension Position {
    var plyFromStart: Int { (fullmoveNumber - 1) * 2 + (turn == .black ? 1 : 0) }
}

private struct IdeasCard: View {
    let course: OpeningCourse
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The plan").font(.headline)
            ForEach(Array(course.ideas.enumerated()), id: \.offset) { i, idea in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)").font(.subheadline.bold().monospacedDigit()).foregroundStyle(Theme.accent)
                    Text(idea).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// What people at the partner's rating really answer, and how good it is.
private struct RepliesCard: View {
    let course: OpeningCourse
    let rating: Int

    var body: some View {
        let position = course.keyPosition
        if let top = OpeningData.shared?.entry(for: position)?.popularity(at: rating)?.prefix(5), !top.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("What you'll meet").font(.headline)
                ForEach(top, id: \.reply) { item in
                    HStack {
                        Text(position.san(item.reply.move)).font(.subheadline.weight(.bold).monospaced())
                            .frame(minWidth: 52, alignment: .leading)
                        Text("\(Int((item.share * 100).rounded()))%").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        let v = verdict(item.reply.drop)
                        Chip(text: v.0, color: v.1)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("From Lichess games at this level, graded by Stockfish.").font(.caption).foregroundStyle(.secondary)
            }
            .card()
        }
    }

    private func verdict(_ drop: Double) -> (String, Color) {
        if drop <= OpeningPartner.strongDrop { return ("Strong", Theme.success) }
        if drop < OpeningPartner.mistakeDrop { return ("Playable", .secondary) }
        return ("Mistake", Theme.failure)
    }
}

struct CourseIdeasSheet: View {
    let course: OpeningCourse
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                IdeasCard(course: course).padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(course.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - After a game

struct OpeningDebriefCard: View {
    let course: OpeningCourse
    let debrief: OpeningDebrief
    let positions: [Position]
    var leveledUpTo: Int?
    /// Jumps to a half-move, where there is a board to jump on.
    var onJump: ((Int) -> Void)?
    /// Plays on from a half-move against the partner.
    var onPlay: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let leveledUpTo {
                Label("Level \(leveledUpTo) unlocked", systemImage: "arrow.up.circle.fill")
                    .font(.headline).foregroundStyle(Theme.accent)
            }
            Label(title, systemImage: debrief.isGood ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.headline)
                .foregroundStyle(debrief.isGood ? Theme.success : Theme.warning)
            if debrief.isReplay {
                Text("Played on from an earlier position, so it doesn't count towards your level.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if debrief.ruledOut, !debrief.endedEarly {
                Text("Your partner's first moves called for something other than a \(course.name), so this game still counts.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if !debrief.playedOpening, !debrief.ruledOut {
                Text("This one never became a \(course.name). Look at the plan before the next game.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if debrief.endedEarly, !debrief.isReplay, debrief.win >= OpeningDebrief.goodWin {
                Text("The game ended before move 10, so it doesn't count as a good opening yet.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(debrief.moments.prefix(3), id: \.self) { m in
                let row = Text(sentence(m)).font(.subheadline).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if let onJump {
                    HStack(spacing: 12) {
                        Button { onJump(m.ply) } label: { HStack { row; Spacer(minLength: 0) }.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Shows the position")
                        if let onPlay {
                            Button { onPlay(m.ply) } label: { Image(systemName: "play.fill").font(.footnote) }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.circle)
                                .accessibilityLabel("Play from move \(positions[m.ply].fullmoveNumber)")
                        }
                    }
                } else { row }
            }
            if debrief.moments.isEmpty, debrief.punished > 0 {
                Text("You made the most of your partner's mistake.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        // The result screen is short on space, and would cut the sentences off.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var title: String {
        if debrief.win >= 60 { return "You came out better" }
        if debrief.win >= OpeningDebrief.goodWin { return "You came out level" }
        return "You came out worse"
    }

    private func sentence(_ m: OpeningDebrief.Moment) -> String {
        let p = positions[m.ply]
        let number = "Move \(p.fullmoveNumber)"
        return m.missedChance
            ? "\(number): your partner slipped, and \(p.san(m.best)) would have punished it."
            : "\(number): \(p.san(m.best)) was better than \(p.san(m.played))."
    }
}

// MARK: - Learn tab

/// The opening you're learning, or a suggestion for a first one.
struct CourseRow: View {
    var open: (String?) -> Void
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore

    var body: some View {
        if let c = OpeningCourse.course(store.state.activeCourse), let p = store.state.courses[c.id] {
            Button { Haptics.tap(); open(c.id) } label: {
                RowCard(symbol: c.symbol, title: c.name,
                        subtitle: "Level \(p.level) · \(p.goodCount) good opening\(p.goodCount == 1 ? "" : "s") of \(CourseProgress.goodNeeded) needed")
            }
            .buttonStyle(PressableStyle())
        } else {
            let s = CourseSuggestion.make(from: games.visibleGames(username: store.state.settings.username.trimmingCharacters(in: .whitespaces)))
            VStack(alignment: .leading, spacing: 12) {
                RowCard(symbol: s.course.symbol, title: "Learn the \(s.course.name)", subtitle: s.reason) { EmptyView() }
                    .padding(-16)
                HStack(spacing: 8) {
                    Button("Take a look") { Haptics.tap(); open(s.course.id) }.buttonStyle(CompactButtonStyle(filled: true))
                    Button("Choose another") { Haptics.tap(); open(nil) }.buttonStyle(CompactButtonStyle(filled: false))
                }
            }
            .card()
        }
    }
}
