import SwiftUI

/// A round or game to put on screen.
struct SparringLaunch: Identifiable {
    let id = UUID()
    let config: SparringGameConfig
    var rehearse = false
}

extension Store {
    private func startBand(chessCom: Int?) -> Int {
        SparringLevel.band(for: chessCom.map(SparringLevel.lichess(fromChessCom:)) ?? [1000, 1000, 1200, 1500][min(3, max(0, state.experience))])
    }

    func courseProgress(_ course: OpeningCourse, chessCom: Int?) -> CourseProgress {
        state.courses[course.id] ?? CourseProgress(band: startBand(chessCom: chessCom))
    }

    /// Playing an opening is choosing it. Before your very first round with it you walk through the moves once.
    func startRound(_ course: OpeningCourse, chessCom: Int?, against reply: Move? = nil) -> SparringLaunch {
        SparringSave.shared.clear()
        startCourse(course, band: startBand(chessCom: chessCom))
        let progress = courseProgress(course, chessCom: chessCom)
        return SparringLaunch(config: SparringGameConfig(course: course, progress: progress,
                                                         userElo: chessCom.map(SparringLevel.lichess(fromChessCom:)), reply: reply),
                              rehearse: progress.gamesPlayed == 0)
    }
}

// MARK: - Openings sheet

/// The list of openings for one color, or one opening's page. The list goes away once you've played one.
struct OpeningsView: View {
    let side: PieceColor
    /// The opening shown on its own.
    @State private var only: String?
    @State private var path: [String] = []

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @Environment(\.dismiss) private var dismiss

    init(side: PieceColor, openAt: String? = nil) {
        self.side = side
        _only = State(initialValue: openAt)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let c = OpeningCourse.course(only) {
                    CourseView(course: c, onSwitch: { withAnimation(.smooth(duration: 0.25)) { only = nil } })
                } else {
                    picker
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    private var picker: some View {
        let suggested = CourseSuggestion.make(for: side, from: games.visibleGames(username: store.state.settings.username.trimmingCharacters(in: .whitespaces)))
        let chosen = store.chosenOpening(side)
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(chosen == nil ? "Pick one and play short rounds with it. You can switch any time."
                     : "Switching keeps your level in the \(chosen!.name).")
                    .font(.text(.body)).foregroundStyle(Theme.quiet)
                let groups = OpeningCourse.groups.filter { $0.courses.first?.side == side }
                ForEach(groups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        if groups.count > 1 { SectionHeader(title: group.title) }
                        VStack(spacing: 0) {
                            ForEach(group.courses) { c in
                                NavigationLink(value: c.id) {
                                    OpeningRow(course: c, isChosen: chosen == c, progress: store.state.courses[c.id],
                                               suggestion: chosen == nil && suggested.course == c ? suggested : nil)
                                }
                                .buttonStyle(PressableStyle())
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .page()
        .navigationTitle("With \(side.name)")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: String.self) { id in
            if let c = OpeningCourse.course(id) { CourseView(course: c, onChosen: { settle(on: id) }) }
        }
    }

    /// Choosing is done, so the list goes away. Swapped in place, without a page sliding over the same page.
    private func settle(on id: String) {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            only = id
            path = []
        }
    }
}

/// One choice in the list: the position it leads to, what it's called, the moves that make it, and whether it's yours.
private struct OpeningRow: View {
    let course: OpeningCourse
    let isChosen: Bool
    let progress: CourseProgress?
    let suggestion: CourseSuggestion?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            MiniBoard(position: course.keyPosition, orientation: course.side).frame(width: 72, height: 72).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(course.name).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                Text(course.firstMoves).font(.move(.footnote)).foregroundStyle(Theme.quiet)
                Text(note ?? course.tagline).font(.subheadline).foregroundStyle(note == nil ? Theme.quiet : Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if isChosen { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Theme.accent) }
        }
        .row()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var note: String? {
        if let p = progress, p.gamesPlayed > 0 || p.level > 1 {
            return "Level \(p.level), \(p.gamesPlayed) round\(p.gamesPlayed == 1 ? "" : "s") played"
        }
        return suggestion.map { "Suggested. \($0.reason)" }
    }
}

// MARK: - One opening

/// One opening on a board: the position it leads to, what people answer there, and a button to play it.
struct CourseView: View {
    let course: OpeningCourse
    /// Called after the first round, once this has become your opening.
    var onChosen: () -> Void = {}
    /// Goes to the list to pick another. Not offered when the list is already behind this page.
    var onSwitch: (() -> Void)?

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @ObservedObject private var saved = SparringSave.shared
    @StateObject private var board = BoardModel()
    @State private var ply = 0
    /// The answer you picked to practice against.
    @State private var reply: Move?
    @State private var launch: SparringLaunch?
    @State private var reviewing: ReviewTarget?
    @State private var rehearsing = false
    @State private var confirmReplace = false
    @State private var newBand: Int?

    private struct ReviewTarget: Identifiable { let id: String }

    private var chessCom: Int? { games.chessComRating(username: store.state.settings.username) }
    private var progress: CourseProgress { store.courseProgress(course, chessCom: chessCom) }
    private var unfinished: SavedSparringGame? { saved.current.flatMap { $0.course == course.id ? $0 : nil } }
    private var isChosen: Bool { store.chosenOpening(course.side) == course }
    private var key: Int { course.firstMoveCount }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(course.tagline).font(.text(.body)).foregroundStyle(Theme.quiet)
                    boardBlock
                    replies
                }
                IdeasCard(course: course)
                rounds
            }
            .padding(16)
        }
        .page()
        .navigationTitle(course.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
        .safeAreaInset(edge: .bottom) { playButton }
        .onAppear(perform: setUp)
        .fullScreenCover(item: $launch, onDismiss: { if isChosen { onChosen() } }) { SparringGameView(config: $0.config, rehearse: $0.rehearse) }
        .fullScreenCover(item: $reviewing) { ReviewCover(gameId: $0.id) }
        .fullScreenCover(isPresented: $rehearsing) {
            RehearsalView(course: course, doneTitle: "Done", canClose: true) { rehearsing = false }
        }
        .confirmationDialog("Change your partner's strength? Your \(progress.recent.count) mark\(progress.recent.count == 1 ? "" : "s") at this level start\(progress.recent.count == 1 ? "s" : "") over\(unfinished == nil ? "" : ", and your unfinished round won't count").",
                            isPresented: Binding(get: { newBand != nil }, set: { if !$0 { newBand = nil } }), titleVisibility: .visible, presenting: newBand) { band in
            Button("Change to \(SparringLevel.label(band))") { setPartner(band) }
        }
    }

    private var menu: some View {
        Menu {
            Button("Rehearse the moves", systemImage: "arrow.clockwise") { rehearsing = true }
            Menu("Partner: \(SparringLevel.label(progress.band))", systemImage: "person") {
                ForEach(SparringLevel.bands, id: \.self) { band in
                    Button {
                        guard band != progress.band else { return }
                        if progress.recent.isEmpty, unfinished == nil { setPartner(band) } else { newBand = band }
                    } label: {
                        if band == progress.band { Label(SparringLevel.label(band), systemImage: "checkmark") } else { Text(SparringLevel.label(band)) }
                    }
                }
            }
            if let onSwitch { Button("Switch opening", systemImage: "arrow.left.arrow.right", action: onSwitch) }
        } label: { Image(systemName: "ellipsis") }
            .accessibilityLabel("More")
    }

    private func setPartner(_ band: Int) {
        var p = progress
        p.band = band
        // Results against a different partner don't say much about this one.
        p.recent = []
        store.state.courses[course.id] = p
        Haptics.tap()
    }

    // MARK: The board

    private func setUp() {
        guard board.arrows.isEmpty, reply == nil else { return }
        board.interactive = false
        board.orientation = course.side
        board.showCheck = false
        go(to: key)
    }

    private func go(to target: Int) {
        let line = course.mainLineMoves
        ply = max(0, min(line.count, target))
        reply = nil
        withAnimation(.smooth(duration: 0.2)) {
            board.setPosition(line.prefix(ply).reduce(.start) { $0.applying($1) }, lastMove: ply > 0 ? line[ply - 1] : nil)
        }
        board.arrows = ply == key ? answers.map { item in
            BoardArrow(from: item.reply.move.from, to: item.reply.move.to, color: isMistake(item.reply) ? Theme.slip : Theme.hint,
                       strength: min(1, 0.45 + item.share))
        } : []
    }

    private func pick(_ m: Move) {
        Haptics.tap()
        guard reply != m else { return go(to: key) }
        reply = m
        ply = key
        let after = course.keyPosition.applying(m)
        withAnimation(.smooth(duration: 0.2)) { board.setPosition(after, lastMove: m) }
        board.arrows = course.recommendedMove(in: after).map { [BoardArrow(from: $0.from, to: $0.to)] } ?? []
    }

    private var boardBlock: some View {
        VStack(spacing: 0) {
            BoardView(model: board, showCoordinates: store.state.settings.showCoordinates)
                .padding(.trailing, -8).padding(.leading, store.state.settings.showCoordinates ? -14 : -8)
            HStack {
                step("chevron.left", "Previous move", enabled: ply > 0) { go(to: ply - 1) }
                Text(caption).font(.move(.subheadline)).foregroundStyle(Theme.ink).frame(maxWidth: .infinity)
                    .lineLimit(1).minimumScaleFactor(0.7)
                step("chevron.right", "Next move", enabled: ply < course.mainLine.count) { go(to: ply + 1) }
            }
        }
    }

    private var caption: String {
        if let reply {
            let after = course.keyPosition.applying(reply)
            let answer = course.recommendedMove(in: after).map { ", then \(after.san($0))" } ?? ""
            return course.keyPosition.numbered(reply) + answer
        }
        guard ply > 0 else { return "Start" }
        let n = (ply - 1) / 2 + 1
        return "\(n)\(ply % 2 == 1 ? ". " : "…")\(course.mainLine[ply - 1])"
    }

    private func step(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 60, height: 40).contentShape(Rectangle())
        }
        .foregroundStyle(enabled ? Theme.accent : Theme.line)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    // MARK: Replies

    private var answers: [(reply: OpeningData.Reply, share: Double)] {
        Array(OpeningData.shared?.entry(for: course.keyPosition)?.popularity(at: SparringLevel.elo(progress.band))?.prefix(4) ?? [])
    }

    private func isMistake(_ r: OpeningData.Reply) -> Bool { r.drop >= OpeningPartner.mistakeDrop }

    @ViewBuilder private var replies: some View {
        let list = answers
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "What \(course.side.opposite.name) plays here")
                Text("Tap one to practice against it.").font(.subheadline).foregroundStyle(Theme.quiet).padding(.top, 2).padding(.bottom, 4)
                ForEach(list, id: \.reply) { item in
                    Button { pick(item.reply.move) } label: {
                        HStack(spacing: 12) {
                            RoundMark(kind: reply == item.reply.move ? .chosen : .empty, size: 14)
                            Text(course.keyPosition.numbered(item.reply.move)).font(.move(.body)).foregroundStyle(Theme.ink)
                            Spacer()
                            if isMistake(item.reply) { Text("a mistake").font(.text(.subheadline)).foregroundStyle(Theme.failure) }
                            Text("\(Int((item.share * 100).rounded()))%").font(.number(.subheadline)).foregroundStyle(Theme.quiet)
                                .frame(minWidth: 40, alignment: .trailing)
                        }
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .bottom) { Hairline() }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(reply == item.reply.move ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
    }

    // MARK: Your rounds

    @ViewBuilder private var rounds: some View {
        let list = Array(games.rounds(of: course.id).prefix(8))
        if progress.gamesPlayed > 0 || !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "Your rounds")
                if progress.gamesPlayed > 0 { MarksRow(progress: progress).row() }
                ForEach(list) { g in
                    Button { reviewing = ReviewTarget(id: g.id) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(GameHeadline.sentence(g)).font(.text(.body)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Text(g.endTime.formatted(.relative(presentation: .named))).font(.footnote).foregroundStyle(Theme.quiet)
                        }
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .bottom) { Hairline() }
                }
            }
        }
    }

    // MARK: Play

    private var playButton: some View {
        VStack(spacing: 8) {
            if !isChosen, let other = store.chosenOpening(course.side) {
                Text("This replaces the \(other.name). Your level there is kept.").font(.footnote).foregroundStyle(Theme.quiet).multilineTextAlignment(.center)
            }
            if let unfinished, reply == nil {
                Button("Resume your round") { launch = SparringGameConfig(resuming: unfinished).map { SparringLaunch(config: $0) } }
            } else {
                Button(reply.map { "Play against \(course.keyPosition.numbered($0))" } ?? "Play a round") {
                    if saved.current == nil { start() } else { confirmReplace = true }
                }
                .confirmationDialog("Start this round? Your unfinished one will be deleted.", isPresented: $confirmReplace, titleVisibility: .visible) {
                    Button("Delete it and start", role: .destructive, action: start)
                }
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!MaiaEngine.isBundled)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.page.ignoresSafeArea())
        .overlay(alignment: .top) { Hairline() }
    }

    private func start() {
        Haptics.tap()
        launch = store.startRound(course, chessCom: chessCom, against: reply)
    }
}

extension Position {
    /// A move with its number, such as "2…c5".
    func numbered(_ m: Move) -> String { "\(fullmoveNumber)\(turn == .white ? "." : "…")\(turn == .white ? " " : "")\(san(m))" }
}

/// The last five rounds as marks, and what's still needed.
struct MarksRow: View {
    let progress: CourseProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(0..<CourseProgress.window, id: \.self) { i in
                    RoundMark(kind: i < progress.recent.count ? kind(progress.recent[i]) : .empty)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(progress.recent.filter(\.goodOpening).count) good rounds of your last \(progress.recent.count)")
            Text(progress.standing).font(.subheadline).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func kind(_ g: CourseGame) -> RoundMark.Kind { !g.goodOpening ? .slip : g.helped == true ? .helped : .good }
}

private struct IdeasCard: View {
    let course: OpeningCourse
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "The plan")
            ForEach(Array(course.ideas.enumerated()), id: \.offset) { i, idea in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(i + 1)").font(.number(.body)).foregroundStyle(Theme.quiet)
                    Text(idea).font(.text(.body)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CourseIdeasSheet: View {
    let course: OpeningCourse
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { IdeasCard(course: course).padding(16) }
                .page()
                .navigationTitle(course.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Rehearsal

/// Walks through the opening's own moves once: an arrow shows each, you play it, the other side answers.
struct RehearsalView: View {
    let course: OpeningCourse
    let doneTitle: String
    var canClose = false
    var onDone: () -> Void

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var board = BoardModel()
    @State private var ply = 0
    @State private var arrows = true
    @State private var finished = false
    @State private var work: Task<Void, Never>?

    /// Up to six of your own moves.
    private var line: [Move] { Array(course.mainLineMoves.prefix(course.side == .white ? 11 : 12)) }
    private var mine: Int { course.side == .white ? 0 : 1 }
    private var step: Int { (ply - mine + 1) / 2 }
    private var steps: Int { (line.count - mine + 1) / 2 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                CloseButton { work?.cancel(); dismiss() }
                Spacer()
                if !canClose {
                    Button("Skip") { work?.cancel(); onDone() }.font(.subheadline).foregroundStyle(Theme.accent)
                        .frame(minWidth: 44, minHeight: 36)
                }
            }
            .overlay { Text(course.name).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 52) }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            ProgressCapsule(value: Double(finished ? steps : step), total: Double(steps)).padding(.horizontal, 16).padding(.vertical, 12)
            BoardView(model: board, showCoordinates: store.state.settings.showCoordinates)
                .padding(.trailing, 8).padding(.leading, store.state.settings.showCoordinates ? 2 : 8)
                .layoutPriority(1)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(headline).font(.text(.title2, .semibold)).foregroundStyle(Theme.ink)
                        Text(note).font(.text(.body)).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                }
                .scrollBounceBehavior(.basedOnSize)
                if finished {
                    VStack(spacing: 4) {
                        Button(doneTitle, action: onDone).buttonStyle(PrimaryButtonStyle())
                        Button(arrows ? "Again, without the arrows" : "Again") { arrows = false; begin() }.buttonStyle(QuietButtonStyle())
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
            .animation(.smooth(duration: 0.25), value: finished)
        }
        .page()
        .onAppear { if ply == 0, !finished { begin() } }
        .onDisappear { work?.cancel() }
    }

    private var headline: String {
        if finished { return "That's the \(course.name)." }
        return arrows ? "Play the arrow." : "What comes next?"
    }

    private var note: String {
        if finished { return "Real partners won't always follow along. When they don't, keep to the plan." }
        return course.ideas[min(course.ideas.count - 1, step * course.ideas.count / max(1, steps))]
    }

    private func begin() {
        work?.cancel()
        finished = false
        ply = 0
        board.orientation = course.side
        board.userColor = course.side
        board.setPosition(.start)
        board.onUserMove = { played($0) }
        advance()
    }

    private func played(_ m: Move) {
        board.arrows = []
        guard m == line[ply] else {
            board.interactive = false
            work = Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                board.shake()
                Haptics.failure()
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                board.undo()
                // One wrong try and the arrow is back.
                point()
            }
            return
        }
        ply += 1
        advance()
    }

    private func point() {
        board.interactive = true
        board.arrows = [BoardArrow(from: line[ply].from, to: line[ply].to)]
    }

    private func advance() {
        board.interactive = false
        guard ply < line.count else {
            Haptics.success()
            finished = true
            return
        }
        if ply % 2 == mine {
            board.interactive = true
            if arrows { point() }
            return
        }
        work = Task {
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }
            board.play(line[ply])
            ply += 1
            advance()
        }
    }
}

// MARK: - After a round

/// How the opening went, in sentences.
struct OpeningVerdict: View {
    let course: OpeningCourse
    let debrief: OpeningDebrief
    let positions: [Position]
    var helped = false
    var leveledUpTo: Int?
    /// Shows a half-move on the board above.
    var onJump: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let leveledUpTo {
                Text("Level \(leveledUpTo). Your partner is stronger now.").font(.text(.headline, .semibold)).foregroundStyle(Theme.success)
            }
            Text(title).font(.text(.title3, .semibold)).foregroundStyle(debrief.isGood ? Theme.ink : Theme.failure)
            if let why { Text(why).font(.text(.subheadline)).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true) }
            if !debrief.moments.isEmpty {
                VStack(spacing: 0) {
                    ForEach(debrief.moments.prefix(3), id: \.self) { m in
                        Button { onJump(m.ply) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text("\(positions[m.ply].fullmoveNumber)").font(.number(.body, .semibold)).foregroundStyle(Theme.failure)
                                Text(sentence(m)).font(.text(.body)).foregroundStyle(Theme.ink)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .bottom) { Hairline() }
                        .accessibilityHint("Shows the position")
                    }
                }
            }
            if debrief.moments.isEmpty, debrief.punished > 0 {
                Text("You made the most of your partner's mistake.").font(.text(.body)).foregroundStyle(Theme.ink)
            }
            if helped, debrief.isGood {
                Text("Half a mark, because you had help.").font(.text(.subheadline)).foregroundStyle(Theme.quiet)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        if debrief.win >= 60 { return "You came out better." }
        if debrief.win >= OpeningDebrief.goodWin { return "You came out level." }
        if debrief.win >= debrief.goodWin { return "You came out fine for a \(course.name)." }
        return "You came out worse."
    }

    private var why: String? {
        if debrief.isReplay { return "Played on from an earlier position, so it doesn't count towards your level." }
        if debrief.ruledOut, !debrief.endedEarly { return "Your partner's first moves called for something other than a \(course.name), so this still counts." }
        if !debrief.playedOpening, !debrief.ruledOut { return "This one never became a \(course.name). Look at the plan before the next round." }
        if debrief.endedEarly, debrief.win >= debrief.goodWin { return "It ended before move 10, so it doesn't count as a good round yet." }
        return nil
    }

    private func sentence(_ m: OpeningDebrief.Moment) -> String {
        let p = positions[m.ply]
        return m.missedChance
            ? "Your partner slipped, and \(p.san(m.best)) would have punished it."
            : "\(p.san(m.best)) was better than \(p.san(m.played))."
    }
}

// MARK: - Library

/// Your two openings, one for each color.
struct OpeningChoices: View {
    var open: (PieceColor, String?) -> Void
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(spacing: 0) {
            row(.white)
            row(.black)
        }
    }

    private func row(_ side: PieceColor) -> some View {
        let course = store.chosenOpening(side)
        return Button { Haptics.tap(); open(side, course?.id) } label: {
            HStack(spacing: 14) {
                if let course {
                    MiniBoard(position: course.keyPosition, orientation: side).frame(width: 64, height: 64).accessibilityHidden(true)
                } else {
                    RoundedRectangle(cornerRadius: Theme.boardRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1)
                        .overlay(Image(systemName: "plus").foregroundStyle(Theme.accent))
                        .frame(width: 64, height: 64)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        SideDot(color: side, size: 11)
                        Text("With \(side.name)").font(.footnote).foregroundStyle(Theme.quiet)
                    }
                    Text(course?.name ?? "Pick an opening").font(.text(.headline, .semibold)).foregroundStyle(course == nil ? Theme.accent : Theme.ink)
                    if let course { Text(status(course)).font(.subheadline).foregroundStyle(Theme.quiet) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
            }
            .row()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("With \(side.name): \(course.map { "\($0.name), \(status($0))" } ?? "pick an opening")")
    }

    private func status(_ c: OpeningCourse) -> String {
        guard let p = store.state.courses[c.id], p.gamesPlayed > 0 else { return "Not played yet" }
        return "Level \(p.level), \(p.gamesPlayed) round\(p.gamesPlayed == 1 ? "" : "s") played"
    }
}
