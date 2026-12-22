import SwiftUI

/// Everything you can practice, whenever you like. What to do today is on the Today page.
struct LibraryView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @ObservedObject private var saved = SparringSave.shared
    @State private var flow: LearnFlow?
    @State private var launch: SparringLaunch?
    @State private var opening: OpeningTarget?
    @State private var showCompleted = false
    @State private var showSkipped = false
    @State private var showLevels = false

    private struct OpeningTarget: Identifiable {
        let side: PieceColor
        let course: String?
        var id: String { side.name + (course ?? "") }
    }
    private enum Page: Hashable { case mistakes }

    /// Mastered units that need nothing right now. These move out of the path into the folded section at the end.
    private func isFinished(_ unit: Unit) -> Bool { store.unitState(unit) == .done && !store.progress(unit).weakSpot }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    section("Your openings") { OpeningChoices { opening = OpeningTarget(side: $0, course: $1) } }
                    section("Your mistakes") { mistakes }
                    section("Free game") { FreeGameRow(play: playFree) }
                    lessons
                }
                .padding(16)
            }
            .page()
            .navigationTitle("Library")
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .mistakes: MistakesView()
                }
            }
            .navigationDestination(for: String.self) { id in
                if let u = Curriculum.unit(id) { UnitDetailView(unit: u) { flow = $0 } }
            }
        }
        .fullScreenCover(item: $flow) { f in LearnFlowView(flow: f, onClose: { flow = nil }, onChange: { flow = $0 }) }
        .fullScreenCover(item: $launch) { SparringGameView(config: $0.config, rehearse: $0.rehearse) }
        .sheet(item: $opening) { OpeningsView(side: $0.side, openAt: $0.course) }
        .sheet(isPresented: $showLevels) { LevelsSheet() }
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: title)
            content()
        }
    }

    @ViewBuilder private var mistakes: some View {
        let count = store.state.personal.count
        if count == 0 {
            Text("Positions from your own games collect here once a game has been looked at.")
                .font(.subheadline).foregroundStyle(Theme.quiet).row()
        } else {
            NavigationLink(value: Page.mistakes) {
                HStack(spacing: 14) {
                    if let p = store.state.personal.first, let position = p.startPosition {
                        MiniBoard(position: position, orientation: p.solverColor).id(p.id).frame(width: 64, height: 64).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(count) position\(count == 1 ? "" : "s") from your games").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                        Text("Find the move you missed").font(.subheadline).foregroundStyle(Theme.quiet)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
                }
                .row()
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
        }
    }

    // MARK: Lessons

    private var lessons: some View {
        let finished = Set(Curriculum.units.filter(isFinished).map(\.id))
        let skipped = Set(Curriculum.units.filter(store.isSkipped).map(\.id))
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    SectionHeader(title: "Lessons")
                    Button("What the dots mean") { showLevels = true }.font(.subheadline).foregroundStyle(Theme.accent)
                }
                if !store.practicedUnits.isEmpty {
                    HStack(spacing: 12) {
                        Text("Mixed puzzles from what you've learned").font(.subheadline).foregroundStyle(Theme.quiet)
                        Spacer(minLength: 8)
                        Button("Start") {
                            Haptics.tap()
                            flow = .mix(store.buildMix(count: Store.mixGoal))
                        }
                        .buttonStyle(SmallButtonStyle())
                        .accessibilityLabel("Start mixed puzzles")
                    }
                    .row()
                }
            }
            ForEach(Curriculum.stages) { stage in
                let all = Curriculum.units.filter { $0.stage == stage.id }
                let open = all.filter { !finished.contains($0.id) && !skipped.contains($0.id) }
                if !open.isEmpty {
                    StageSection(stage: stage, units: open, doneCount: all.filter { finished.contains($0.id) }.count, totalCount: all.count)
                }
            }
            if !finished.isEmpty {
                FoldedUnits(title: "Completed", subtitle: "\(finished.count) unit\(finished.count == 1 ? "" : "s") done",
                            symbol: "checkmark", tint: Theme.success, ids: finished, isExpanded: $showCompleted)
            }
            if !skipped.isEmpty {
                FoldedUnits(title: "Skipped", subtitle: "\(skipped.count) unit\(skipped.count == 1 ? "" : "s") below your starting level",
                            symbol: "forward", tint: Theme.quiet, ids: skipped, isExpanded: $showSkipped)
            }
        }
    }

    private func playFree() {
        Haptics.tap()
        if let game = saved.current {
            launch = SparringGameConfig(resuming: game).map { SparringLaunch(config: $0) }
        } else {
            launch = SparringLaunch(config: FreeGame.config(games.chessComRating(username: store.state.settings.username)))
        }
    }
}

/// Every position saved from your own games. Practice them together, one at a time, or take one out.
struct MistakesView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @State private var flow: MistakeSession?

    private struct MistakeSession: Identifiable { let id = UUID(); let items: [MixItem] }

    var body: some View {
        List {
            ForEach(store.state.personal) { p in
                Button { flow = MistakeSession(items: [MixItem(puzzle: p, context: .personal)]) } label: { row(p) }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions {
                        Button("Remove", role: .destructive) { withAnimation { store.removePersonal(p.id) } }
                    }
            }
        }
        .listStyle(.plain)
        .pageList()
        .overlay {
            if store.state.personal.isEmpty {
                EmptyStateView(symbol: "checkmark", title: "Nothing here", message: "Positions from your next games will collect here.")
            }
        }
        .navigationTitle("Your mistakes")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !store.state.personal.isEmpty {
                Button("Practice \(min(10, store.state.personal.count))") { flow = MistakeSession(items: next()) }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.page.ignoresSafeArea())
                    .overlay(alignment: .top) { Hairline() }
            }
        }
        .fullScreenCover(item: $flow) { s in PuzzleSessionView(source: .list(s.items, title: "Your mistakes")) { flow = nil } }
    }

    private func row(_ p: Puzzle) -> some View {
        let game = store.state.personalSource[p.id].flatMap { games.game($0) }
        let move = p.startPosition?.fullmoveNumber ?? 1
        return HStack(spacing: 14) {
            if let position = p.startPosition { MiniBoard(position: position, orientation: p.solverColor).frame(width: 72, height: 72).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 3) {
                Text("Move \(move) with \(p.solverColor.name)").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                if let game { Text(source(game)).font(.subheadline).foregroundStyle(Theme.quiet) }
                Text(when(p)).font(.footnote).foregroundStyle(Theme.quiet)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet).accessibilityHidden(true)
        }
        .row()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func source(_ g: ChessGame) -> String {
        if let c = OpeningCourse.course(g.course) { return "\(c.name) round" }
        return g.source == .sparring ? "Free game" : "Against \(g.opponent.username)"
    }

    private func when(_ p: Puzzle) -> String {
        guard let due = store.state.reviews[p.id]?.due else { return "Learned" }
        return due <= store.now() ? "Ready to practice" : "Comes back \(due.formatted(.relative(presentation: .named)))"
    }

    /// The ones that are due first, then the ones coming up.
    private func next() -> [MixItem] {
        let due = { (p: Puzzle) in store.state.reviews[p.id]?.due ?? .distantFuture }
        return store.state.personal.sorted { due($0) < due($1) }.prefix(10).map { MixItem(puzzle: $0, context: .personal) }
    }
}

private struct LevelsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(1...5, id: \.self) { l in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            LevelDots(level: l, size: 8).frame(width: 60, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Curriculum.levelNames[l]).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                                Text(Curriculum.levelDescriptions[l]).font(.subheadline).foregroundStyle(Theme.quiet)
                            }
                        }
                        .row()
                    }
                }
                .padding(16)
            }
            .page()
            .navigationTitle("What the dots mean")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
