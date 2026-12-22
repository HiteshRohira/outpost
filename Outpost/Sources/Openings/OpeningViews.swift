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
        let list = games.visibleGames(username: store.state.settings.username.trimmingCharacters(in: .whitespaces))
        let suggested = [PieceColor.white, .black].filter { store.chosenOpening($0) == nil }.map { CourseSuggestion.make(for: $0, from: list) }
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Pick one opening with White and one with Black. Play it against real replies, fix what went wrong, then face a stronger partner. You can switch any time and keep your level.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    ForEach(OpeningCourse.groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            // Not a SectionHeader: capitals would turn e4 into E4.
                            Text(group.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 4)
                                .accessibilityAddTraits(.isHeader)
                            VStack(spacing: 0) {
                                ForEach(group.courses) { c in
                                    if c != group.courses.first { Divider().padding(.leading, 66) }
                                    NavigationLink(value: c.id) {
                                        OpeningRow(course: c, isChosen: store.chosenOpening(c.side) == c, progress: store.state.courses[c.id],
                                                   suggestion: suggested.first { $0.course == c })
                                    }
                                    .buttonStyle(PressableStyle())
                                }
                            }
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                        }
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
}

/// One choice in the list: what it's called, the moves that make it, and whether it's yours.
private struct OpeningRow: View {
    let course: OpeningCourse
    let isChosen: Bool
    let progress: CourseProgress?
    let suggestion: CourseSuggestion?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: course.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(course.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(course.firstMoves).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                if let note {
                    Text(note).font(.caption.weight(.medium)).foregroundStyle(Theme.accent)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if isChosen {
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.accent)
            } else {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var note: String? {
        if let p = progress, p.gamesPlayed > 0 || p.level > 1 {
            return "Level \(p.level) · \(p.gamesPlayed) game\(p.gamesPlayed == 1 ? "" : "s")"
        }
        return suggestion.map { "Suggested. \($0.reason)" }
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

    private var isChosen: Bool { store.chosenOpening(course.side) == course }

    private var playButton: some View {
        VStack(spacing: 8) {
            if !isChosen {
                if let other = store.chosenOpening(course.side) {
                    Text("Replaces the \(other.name). Your level there is kept.").font(.footnote).foregroundStyle(.secondary)
                }
                Button("Make it my \(course.side.name) opening") {
                    Haptics.tap()
                    withAnimation(.smooth(duration: 0.25)) { store.chooseOpening(course) }
                }
            } else if let unfinished {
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
        .disabled(isChosen && !MaiaEngine.isBundled)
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

extension OpeningCourse {
    /// The moves that make this opening, such as "1. e4 e5 2. Nf3 Nc6 3. Bc4".
    var firstMoves: String {
        mainLine.prefix(keyPosition.plyFromStart).enumerated().map { $0.offset % 2 == 0 ? "\($0.offset / 2 + 1). \($0.element)" : $0.element }
            .joined(separator: " ")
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
            if debrief.endedEarly, !debrief.isReplay, debrief.win >= debrief.goodWin {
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
        if debrief.win >= debrief.goodWin { return "You came out fine for a \(course.name)" }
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

/// The two openings you're learning, one for each color, and the way to change them.
struct CourseRow: View {
    var open: (String?) -> Void
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Your openings").font(.headline)
                Spacer()
                if store.chosenOpening(.white) != nil || store.chosenOpening(.black) != nil {
                    Button("Change") { Haptics.tap(); open(nil) }.font(.subheadline.weight(.semibold)).tint(Theme.accent)
                }
            }
            row(.white)
            Divider()
            row(.black)
        }
        .card()
    }

    private func row(_ side: PieceColor) -> some View {
        let course = store.chosenOpening(side)
        return Button { Haptics.tap(); open(course?.id) } label: {
            HStack(spacing: 14) {
                Circle()
                    .fill(side == .white ? Color.white : Color(white: 0.15))
                    .overlay(Circle().strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1))
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(course?.name ?? "Choose an opening").font(.body.weight(.semibold))
                        .foregroundStyle(course == nil ? Theme.accent : .primary)
                    Text(course.map(status) ?? "With \(side.name)").font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("With \(side.name): \(course.map { "\($0.name), \(status($0))" } ?? "choose an opening")")
    }

    private func status(_ c: OpeningCourse) -> String {
        guard let p = store.state.courses[c.id] else { return "Not played yet" }
        return "Level \(p.level) · \(p.goodCount) of \(CourseProgress.goodNeeded) good games"
    }
}
