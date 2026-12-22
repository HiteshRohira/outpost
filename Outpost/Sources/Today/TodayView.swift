import SwiftUI

/// The first page: one thing to do now, on a real board, and the rest of the day under it.
struct TodayView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var saved = SparringSave.shared
    @State private var flow: LearnFlow?
    @State private var launch: SparringLaunch?
    @State private var choosing: PieceColor?
    @State private var reviewing: ReviewTarget?
    @State private var showYou = false
    @State private var picture: HeroPicture?

    private struct ReviewTarget: Identifiable { let id: String }

    private var username: String { store.state.settings.username.trimmingCharacters(in: .whitespaces) }
    private var plan: DailyPlan { DailyPlan.make(store: store, games: games.listedGames(username: username), unfinished: saved.current) }

    var body: some View {
        // Coming back the next morning draws the new day.
        let _ = scenePhase
        let plan = plan
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let next = plan.next { hero(next) } else { allDone }
                rest(plan)
                secondOpening
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .page()
        .onChange(of: heroKey(plan.next), initial: true) { _, _ in picture = plan.next.flatMap(picture(for:)) }
        .fullScreenCover(item: $flow) { f in LearnFlowView(flow: f, onClose: { flow = nil }, onChange: { flow = $0 }) }
        .fullScreenCover(item: $launch) { SparringGameView(config: $0.config, rehearse: $0.rehearse) }
        .fullScreenCover(item: $reviewing) { ReviewCover(gameId: $0.id) }
        .sheet(item: $choosing) { OpeningsView(side: $0) }
        .sheet(isPresented: $showYou) { YouView() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(store.now().formatted(.dateTime.weekday(.wide)))
                .font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if store.streak > 1 {
                Text("\(store.streak) days in a row").font(.subheadline).foregroundStyle(Theme.quiet)
                    .multilineTextAlignment(.trailing)
            }
            Button { showYou = true } label: {
                Image(systemName: "person.crop.circle").font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Theme.quiet).frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
            }
            .padding(.leading, -8)
            .accessibilityLabel("You and settings")
        }
        // The board starts right under it.
        .padding(.bottom, -14)
    }

    // MARK: The next thing

    private func hero(_ step: DailyPlan.Step) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { start(step.action) } label: {
                Group {
                    if let picture {
                        MiniBoard(position: picture.position, orientation: picture.side, lastMove: picture.lastMove, arrows: picture.arrows)
                    } else {
                        RoundedRectangle(cornerRadius: Theme.boardRadius, style: .continuous).fill(Theme.track).aspectRatio(1, contentMode: .fit)
                    }
                }
                .frame(maxWidth: 430)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -8)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title).font(.text(.title2, .semibold)).foregroundStyle(Theme.ink)
                Text(step.subtitle).font(.subheadline).foregroundStyle(Theme.quiet)
            }
            .fixedSize(horizontal: false, vertical: true)
            Button(step.cta) { start(step.action) }.buttonStyle(PrimaryButtonStyle())
        }
    }

    private var allDone: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("That's everything for today.").font(.text(.title2, .semibold)).foregroundStyle(Theme.ink)
            Text("Come back tomorrow, or keep going for fun.").font(.subheadline).foregroundStyle(Theme.quiet)
            if let course = store.nextOpening {
                Button("Another round of the \(course.name)") { start(.course(course.id)) }
                    .buttonStyle(SecondaryButtonStyle()).padding(.top, 14)
            }
        }
        .padding(.top, 12)
    }

    // MARK: The rest of the day

    @ViewBuilder private func rest(_ plan: DailyPlan) -> some View {
        let others = plan.steps.filter { $0.kind != plan.next?.kind }
        let rest = others.filter { !$0.isDone } + others.filter(\.isDone)
        if !rest.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if plan.next != nil {
                    Text(plan.isFullDay ? "A full day already. More, if you like:" : "Also today")
                        .font(.subheadline).foregroundStyle(Theme.quiet)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(rest) { step in
                    if step.isDone { row(step) } else {
                        Button { start(step.action) } label: { row(step) }.buttonStyle(PressableStyle())
                    }
                }
            }
        }
    }

    private func row(_ step: DailyPlan.Step) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if step.isDone {
                    Text(step.kind.doneTitle).font(.text(.body)).foregroundStyle(Theme.quiet)
                } else {
                    Text(step.title).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                    Text(step.kind.label).font(.subheadline).foregroundStyle(Theme.quiet)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if step.isDone {
                Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success)
            } else {
                if step.action == .mix, store.mixDoneToday > 0 {
                    Text("\(store.mixDoneToday) / \(Store.mixGoal)").font(.number(.subheadline)).foregroundStyle(Theme.quiet)
                        .accessibilityLabel("\(store.mixDoneToday) of \(Store.mixGoal) done")
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
            }
        }
        .row()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(step.isDone ? "Done" : "Not done")
    }

    /// Once the first opening has settled in, a quiet line offers one for the other color.
    @ViewBuilder private var secondOpening: some View {
        let missing = PieceColor.allCases.first { store.chosenOpening($0) == nil }
        if let missing, let other = store.chosenOpening(missing.opposite), (store.state.courses[other.id]?.gamesPlayed ?? 0) >= 3 {
            Button { choosing = missing } label: {
                (Text("You have the \(other.name) with \(other.side.name). ").foregroundStyle(Theme.quiet)
                    + Text("Add one with \(missing.name)").foregroundStyle(Theme.accent).fontWeight(.medium))
                    .font(.subheadline).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
        }
    }

    private func start(_ action: DailyPlan.Action) {
        Haptics.tap()
        switch action {
        case .mix: flow = .mix(store.buildMix(count: max(4, Store.mixGoal - store.mixDoneToday)))
        case .learn(let f): flow = f
        case .resumeSparring: launch = saved.current.flatMap { SparringGameConfig(resuming: $0) }.map { SparringLaunch(config: $0) }
        case .course(let id):
            guard let course = OpeningCourse.course(id) else { return }
            launch = store.startRound(course, chessCom: games.chessComRating(username: username))
        case .chooseOpening(let side): choosing = side
        case .review(let id): reviewing = ReviewTarget(id: id)
        }
    }

    // MARK: The board in the picture

    private struct HeroPicture {
        var position: Position
        var side: PieceColor = .white
        var lastMove: Move?
        var arrows: [BoardArrow] = []
    }

    private func heroKey(_ step: DailyPlan.Step?) -> String {
        guard let step else { return "" }
        return switch step.action {
        case .mix: "mix-\(store.dueReviews().first?.puzzleId ?? "")"
        case .learn(let f): f.id
        case .resumeSparring: "resume-\(saved.current?.moves.count ?? 0)-\(saved.current?.startedAt.timeIntervalSince1970 ?? 0)"
        case .course(let id): "course-\(id)"
        case .chooseOpening(let side): "choose-\(side.name)"
        case .review(let id): "review-\(id)-\(games.game(id)?.analysis != nil)"
        }
    }

    private func picture(for step: DailyPlan.Step) -> HeroPicture? {
        switch step.action {
        case .course(let id):
            return OpeningCourse.course(id).map { HeroPicture(position: $0.keyPosition, side: $0.side) }
        case .chooseOpening(let side):
            let ideas = side == .white ? ["e2e4", "d2d4", "c2c4"] : ["e7e5", "c7c5", "d7d5"]
            return HeroPicture(position: .start, side: side, arrows: ideas.compactMap { Move(uci: $0) }.map { BoardArrow(from: $0.from, to: $0.to) })
        case .resumeSparring:
            guard let g = saved.current, let moves = g.replay() else { return HeroPicture(position: .start) }
            return HeroPicture(position: moves.reduce(.start) { $0.applying($1) }, side: g.userColor, lastMove: moves.last)
        case .review(let id):
            guard let g = games.game(id), let pgn = g.parsed else { return HeroPicture(position: .start) }
            // The position where it went wrong, without giving away the answer.
            if let p = AutoPractice.puzzles(from: g, rating: Int(store.state.rating)).first { return picture(of: p) }
            return HeroPicture(position: pgn.positions.last ?? .start, side: g.userColor, lastMove: pgn.moves.last)
        case .mix:
            if let p = store.dueReviews().first.flatMap({ store.puzzleForId($0.puzzleId) }) { return picture(of: p) }
            return store.practicedUnits.last.flatMap(example(of:))
        case .learn(.lesson(let u)), .learn(.practice(let u)), .learn(.testOut(let u)): return example(of: u)
        case .learn(.mix): return nil
        }
    }

    private func example(of unit: Unit) -> HeroPicture? {
        guard !unit.isRulesUnit, let p = PuzzleBank.shared.easiest(for: unit, count: 1).first else { return HeroPicture(position: .start) }
        return picture(of: p)
    }

    private func picture(of p: Puzzle) -> HeroPicture? {
        p.startPosition.map { HeroPicture(position: $0, side: p.solverColor, lastMove: p.hasSetupMove ? p.moves.first.flatMap { Move(uci: $0) } : nil) }
    }
}

extension PieceColor: Identifiable {
    var id: Self { self }
}

private extension DailyPlan.Kind {
    var label: String {
        switch self {
        case .play: "Opening practice"
        case .review: "Your last game"
        case .fresh: "Puzzles"
        case .learn: "Lesson"
        }
    }
    var doneTitle: String {
        switch self {
        case .play: "Played"
        case .review: "Looked back at a game"
        case .fresh: "Daily mix done"
        case .learn: "Learned something"
        }
    }
}
