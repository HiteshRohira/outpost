import SwiftUI

enum LearnFlow: Identifiable, Equatable {
    case lesson(Unit)
    case practice(Unit)
    case testOut(Unit)
    case mix([MixItem])

    var id: String {
        switch self {
        case .lesson(let u): "lesson-\(u.id)"
        case .practice(let u): "practice-\(u.id)"
        case .testOut(let u): "test-\(u.id)"
        case .mix: "mix"
        }
    }
}

struct LearnView: View {
    @EnvironmentObject private var store: Store
    @State private var path = NavigationPath()
    @State private var flow: LearnFlow?
    @State private var sparring: SparringEntry?
    @State private var resumed: SparringGameConfig?
    /// A resumed game to open in Games once its screen has closed.
    @State private var pendingReview: String?
    @EnvironmentObject private var games: GamesStore
    @EnvironmentObject private var router: Router
    @ObservedObject private var saved = SparringSave.shared
    @State private var showCompleted = false

    /// Mastered units that need nothing right now. These move out of the map into the collapsed section at the end.
    private func isFinished(_ unit: Unit) -> Bool {
        store.unitState(unit) == .done && !store.progress(unit).weakSpot
    }

    var body: some View {
        let finished = Set(Curriculum.units.filter(isFinished).map(\.id))
        NavigationStack(path: $path) {
            Group {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        TodayCard(plan: plan, start: start)
                            .padding(.horizontal, 16)
                        CourseRow { sparring = .openings($0) }
                            .padding(.horizontal, 16)
                        SparringRow { sparring = .setup }
                            .padding(.horizontal, 16)
                        ForEach(Curriculum.stages) { stage in
                            let all = Curriculum.units.filter { $0.stage == stage.id }
                            let open = all.filter { !finished.contains($0.id) }
                            if !open.isEmpty {
                                StageSection(stage: stage, units: open,
                                             doneCount: all.count - open.count, totalCount: all.count)
                                    .padding(.horizontal, 16)
                            }
                        }
                        if !finished.isEmpty {
                            CompletedSection(finished: finished, isExpanded: $showCompleted)
                                .padding(.horizontal, 16)
                        }
                    }
                    .padding(.vertical, 12)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Learn")
            .navigationDestination(for: String.self) { id in
                if let u = Curriculum.unit(id) {
                    UnitDetailView(unit: u) { flow = $0 }
                }
            }
            .sparringSheet($sparring)
        }
        .fullScreenCover(item: $flow) { f in
            flowView(f)
                .environmentObject(store)
        }
        .fullScreenCover(item: $resumed, onDismiss: openPendingReview) { cfg in
            SparringGameView(config: cfg) { g in
                pendingReview = g.id
                resumed = nil
            }
        }
    }

    private var plan: DailyPlan {
        DailyPlan.make(store: store, games: games.visibleGames(username: store.state.settings.username.trimmingCharacters(in: .whitespaces)),
                       unfinished: saved.current)
    }

    private func start(_ action: DailyPlan.Action) {
        Haptics.tap()
        switch action {
        case .mix: flow = .mix(store.buildMix(count: max(4, Store.mixGoal - store.mixDoneToday)))
        case .learn(let f): flow = f
        case .resumeSparring: resumed = saved.current.flatMap { SparringGameConfig(resuming: $0) }
        case .course(let id): sparring = .openings(id)
        case .spar: sparring = .setup
        case .review(let id): openReview(id)
        }
    }

    private func openPendingReview() {
        guard let id = pendingReview else { return }
        pendingReview = nil
        openReview(id)
    }

    private func openReview(_ id: String) {
        router.tab = .games
        // Let the tab switch land before pushing onto its stack.
        DispatchQueue.main.async { router.openGameId = id }
    }

    private func flowView(_ f: LearnFlow) -> some View {
        LearnFlowView(flow: f, onClose: { flow = nil }, onChange: { flow = $0 })
    }
}

/// Presents a lesson, practice or test-out flow. Reused by Learn, Coach Insights and Train.
struct LearnFlowView: View {
    let flow: LearnFlow
    var onClose: () -> Void
    /// Called when a finished lesson hands off to practice.
    var onChange: (LearnFlow?) -> Void

    private func go(_ next: LearnFlow) {
        onChange(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { onChange(next) }
    }

    var body: some View {
        switch flow {
        case .lesson(let u):
            if u.isRulesUnit {
                RulesLessonView(unit: u, onClose: onClose, onNext: go)
            } else {
                LessonFlowView(unit: u) { startPractice in
                    if startPractice { go(.practice(u)) } else { onChange(nil) }
                }
            }
        case .practice(let u):
            PuzzleSessionView(source: .practice(u, count: 10), onClose: onClose, onNext: go)
        case .testOut(let u):
            PuzzleSessionView(source: .testOut(u), onClose: onClose, onNext: go)
        case .mix(let items):
            PuzzleSessionView(source: .list(items, title: SessionSource.mixTitle), onClose: onClose, onNext: go)
        }
    }
}

struct StageSection: View {
    let stage: Stage
    /// The units to draw, in curriculum order.
    let units: [Unit]
    /// When set, shows how much of the stage is done (e.g. "2 of 6 done").
    var doneCount = 0
    var totalCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stage.title).font(.headline)
                    Text(stage.subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if doneCount > 0 {
                    Text("\(doneCount) of \(totalCount) done").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 10)
            .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(units.enumerated()), id: \.element.id) { i, unit in
                    NavigationLink(value: unit.id) {
                        PathNode(unit: unit, isFirst: i == 0, isLast: i == units.count - 1)
                    }
                    .buttonStyle(PressableStyle())
                    .id(unit.id)
                }
            }
            .padding(.vertical, 6)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
    }
}

/// Finished units, grouped by stage, behind a header that starts collapsed.
struct CompletedSection: View {
    let finished: Set<String>
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                Haptics.tap()
                withAnimation(.smooth(duration: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.success)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Completed").font(.body.weight(.semibold)).foregroundStyle(.primary)
                        Text("\(finished.count) unit\(finished.count == 1 ? "" : "s") done")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .card()
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

            if isExpanded {
                ForEach(Curriculum.stages) { stage in
                    let units = Curriculum.units.filter { $0.stage == stage.id && finished.contains($0.id) }
                    if !units.isEmpty {
                        StageSection(stage: stage, units: units)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

struct PathNode: View {
    let unit: Unit
    let isFirst: Bool
    let isLast: Bool
    @EnvironmentObject private var store: Store

    var body: some View {
        let state = store.unitState(unit)
        let up = store.progress(unit)
        HStack(spacing: 14) {
            UnitIcon(unit: unit, state: state, size: 44, level: up.level)
                .frame(width: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(unit.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(state == .locked ? .secondary : .primary)
                HStack(spacing: 8) {
                    if unit.isRulesUnit {
                        Text(up.level >= 3 ? "Done" : unit.subtitle).font(.caption).foregroundStyle(.secondary)
                    } else if state == .locked {
                        Text(unit.subtitle).font(.caption).foregroundStyle(.tertiary)
                    } else {
                        LevelDots(level: up.level, size: 6)
                        if up.weakSpot {
                            Text("Weak spot").font(.caption2.weight(.bold)).foregroundStyle(Theme.warning)
                        } else if Mastery.isCheckDue(up, now: Date()) {
                            Text("Check-up due").font(.caption2.weight(.bold)).foregroundStyle(Theme.hint)
                        }
                    }
                }
            }
            Spacer()
            if state == .next {
                Text("Next").font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.accent, in: Capsule())
            } else {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 6)
        .frame(minHeight: 66)
        // Behind the row, so the line always runs its full height even when large text makes it taller.
        .background(alignment: .leading) {
            VStack(spacing: 0) {
                Rectangle().fill(isFirst ? .clear : lineColor(state)).frame(width: 3)
                Rectangle().fill(isLast ? .clear : lineColor(state)).frame(width: 3)
            }
            .frame(width: 52)
        }
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func lineColor(_ s: UnitState) -> Color {
        s == .locked ? Color(.tertiarySystemFill) : Theme.accent.opacity(0.35)
    }
}

// MARK: - Unit page

struct UnitDetailView: View {
    let unit: Unit
    var start: (LearnFlow) -> Void
    @EnvironmentObject private var store: Store
    @State private var showStats = false

    var body: some View {
        let up = store.progress(unit)
        let state = store.unitState(unit)
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    UnitIcon(unit: unit, state: state == .locked ? .locked : .next, size: 76, level: up.level)
                        .padding(.top, 8)
                    Text(unit.title).font(.system(.title, design: .rounded).bold())
                    Text(unit.subtitle).foregroundStyle(.secondary)
                }

                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "lightbulb.fill").foregroundStyle(Theme.gold).font(.title3)
                    Text(unit.keyIdea).font(.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .card()

                if !unit.isRulesUnit {
                    levelCard(up)
                }

                VStack(spacing: 10) {
                    if state == .locked {
                        if let i = Curriculum.index(of: unit.id), i > 0 {
                            Label("Unlocks after \(Curriculum.units[i - 1].title)", systemImage: "lock")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .padding(.bottom, 4)
                        }
                        if !unit.isRulesUnit {
                            Button("Test out") { start(.testOut(unit)) }.buttonStyle(PrimaryButtonStyle())
                            Text("Solve 3 puzzles cleanly to skip ahead.").font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Button(primaryTitle(up)) { start(primaryFlow(up)) }
                            .buttonStyle(PrimaryButtonStyle())
                        if !unit.isRulesUnit, up.level < 3 {
                            Button("Test out") { start(.testOut(unit)) }.buttonStyle(SecondaryButtonStyle())
                        }
                        if up.lessonDone {
                            Button("Replay lesson") { start(.lesson(unit)) }
                                .font(.subheadline.weight(.semibold))
                                .padding(.top, 4)
                        }
                    }
                }

                if !unit.isRulesUnit, up.attempts > 0 {
                    DisclosureGroup(isExpanded: $showStats) {
                        VStack(spacing: 8) {
                            statLine("Unit rating", "\(Int(up.rating.rounded()))")
                            statLine("Puzzles tried", "\(up.attempts)")
                            statLine("Clean, last 10", "\(up.recentCleanCount)/\(min(10, up.recent.count))")
                            statLine("Puzzles in this unit", "\(PuzzleBank.shared.puzzles(for: unit).count)")
                        }
                        .padding(.top, 8)
                    } label: {
                        Text("Stats").font(.subheadline.weight(.semibold))
                    }
                    .card()
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statLine(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit() }.font(.subheadline)
    }

    private func levelCard(_ up: UnitProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                LevelDots(level: up.level, size: 10)
                Text(Curriculum.levelNames[up.level]).font(.headline)
                Spacer()
                if up.weakSpot { Chip(text: "Weak spot", color: Theme.warning) }
            }
            Text(nextStepHint(up)).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func nextStepHint(_ up: UnitProgress) -> String {
        if up.weakSpot { return "This slipped. A few easier puzzles will rebuild it." }
        switch up.level {
        case 0: return "Start with a short lesson."
        case 1: return "Solve 3 puzzles on your own to reach Practising."
        case 2:
            let n = Mastery.cleanSolvesToSolid(up) ?? 1
            return "\(n) more clean solve\(n == 1 ? "" : "s") to reach Solid and unlock the next unit."
        case 3:
            if Mastery.isCheckDue(up, now: Date()) { return "A surprise check-up is waiting in your Daily mix." }
            return "A surprise check-up will show up in your Daily mix tomorrow."
        case 4: return "One more check-up in a few days, on harder puzzles."
        default: return Curriculum.levelDescriptions[up.level]
        }
    }

    private func primaryTitle(_ up: UnitProgress) -> String {
        if unit.isRulesUnit { return up.lessonDone ? "Replay drills" : "Start lesson" }
        if !up.lessonDone { return "Start lesson" }
        if up.level >= 3 && !up.weakSpot { return "Review" }
        return "Continue practice"
    }

    private func primaryFlow(_ up: UnitProgress) -> LearnFlow {
        if unit.isRulesUnit || !up.lessonDone { return .lesson(unit) }
        return .practice(unit)
    }
}
