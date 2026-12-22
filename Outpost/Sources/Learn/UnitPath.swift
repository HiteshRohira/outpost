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

/// Presents a lesson, practice or test-out flow. Used by every page that starts one.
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
                    Text(stage.title).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                    Text(stage.subtitle).font(.subheadline).foregroundStyle(Theme.quiet)
                }
                Spacer()
                if doneCount > 0 {
                    Text("\(doneCount) / \(totalCount)").font(.number(.subheadline)).foregroundStyle(Theme.quiet)
                        .accessibilityLabel("\(doneCount) of \(totalCount) done")
                }
            }
            .padding(.bottom, 4)
            ForEach(units) { unit in
                NavigationLink(value: unit.id) { UnitRow(unit: unit) }
                    .buttonStyle(PressableStyle())
                    .id(unit.id)
            }
        }
        .padding(.top, 14)
    }
}

/// Units that are off your path (completed or skipped), grouped by stage, behind a header that starts collapsed.
struct FoldedUnits: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let ids: Set<String>
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Haptics.tap()
                withAnimation(.smooth(duration: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(tint)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                        Text(subtitle).font(.subheadline).foregroundStyle(Theme.quiet)
                    }
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.quiet)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .row()
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

            if isExpanded {
                ForEach(Curriculum.stages) { stage in
                    let units = Curriculum.units.filter { $0.stage == stage.id && ids.contains($0.id) }
                    if !units.isEmpty {
                        StageSection(stage: stage, units: units)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

struct UnitRow: View {
    let unit: Unit
    @EnvironmentObject private var store: Store

    var body: some View {
        let state = store.unitState(unit)
        let up = store.progress(unit)
        HStack(spacing: 14) {
            Image(systemName: state == .done ? "checkmark" : unit.symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(state == .next ? Theme.accent : state == .done ? Theme.success : Theme.quiet)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(unit.title).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                if unit.isRulesUnit {
                    detail(up.level >= 3 ? "Done" : unit.subtitle)
                } else if up.level == 0 {
                    detail(unit.subtitle)
                } else {
                    HStack(spacing: 10) {
                        LevelDots(level: up.level)
                        if up.weakSpot {
                            Text("Weak spot").font(.subheadline.weight(.medium)).foregroundStyle(Theme.warning)
                        } else if Mastery.isCheckDue(up, now: Date()) {
                            detail("Check-up due")
                        }
                    }
                    .frame(minHeight: 20)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if state == .next { Text("Next").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
        }
        .row()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func detail(_ text: String) -> some View { Text(text).font(.subheadline).foregroundStyle(Theme.quiet) }
}

// MARK: - Unit page

struct UnitDetailView: View {
    let unit: Unit
    var start: (LearnFlow) -> Void
    @EnvironmentObject private var store: Store
    @State private var showStats = false

    var body: some View {
        let up = store.progress(unit)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(unit.title).font(.text(.title2, .semibold)).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(unit.subtitle).font(.subheadline).foregroundStyle(Theme.quiet)
                }

                CoachBubble(text: unit.keyIdea)

                if !unit.isRulesUnit { level(up) }

                VStack(spacing: 10) {
                    Button(primaryTitle(up)) { start(primaryFlow(up)) }
                        .buttonStyle(PrimaryButtonStyle())
                    if !unit.isRulesUnit, up.level < 3 {
                        Button("I know this already") { start(.testOut(unit)) }.buttonStyle(SecondaryButtonStyle())
                        Text("Solve 3 puzzles cleanly to mark it as solid.").font(.subheadline).foregroundStyle(Theme.quiet)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                    if up.lessonDone, !unit.isRulesUnit {
                        Button("Replay lesson") { start(.lesson(unit)) }.buttonStyle(QuietButtonStyle())
                    }
                }

                if !unit.isRulesUnit, up.attempts > 0 {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            Haptics.tap()
                            withAnimation(.smooth(duration: 0.3)) { showStats.toggle() }
                        } label: {
                            HStack {
                                Text("Stats").font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
                                    .rotationEffect(.degrees(showStats ? 180 : 0))
                            }
                            .row()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityValue(showStats ? "Expanded" : "Collapsed")
                        if showStats {
                            statLine("Unit rating", "\(Int(up.rating.rounded()))")
                            statLine("Puzzles tried", "\(up.attempts)")
                            statLine("Clean, last 10", "\(up.recentCleanCount) / \(min(10, up.recent.count))")
                            statLine("Puzzles in this unit", "\(PuzzleBank.shared.puzzles(for: unit).count)")
                        }
                    }
                }
            }
            .padding(16)
        }
        .page()
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statLine(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.text(.body)).foregroundStyle(Theme.quiet)
            Spacer()
            Text(v).font(.number(.body)).foregroundStyle(Theme.ink)
        }
        .row()
    }

    private func level(_ up: UnitProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(Curriculum.levelNames[up.level]).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                LevelDots(level: up.level, size: 8)
                Spacer(minLength: 8)
                if up.weakSpot { Chip(text: "Weak spot", color: Theme.warning) }
            }
            Text(nextStepHint(up)).font(.subheadline).foregroundStyle(Theme.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
        .row()
        .overlay(alignment: .top) { Hairline() }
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
        if unit.isRulesUnit, up.lessonDone { return "Replay the drills" }
        if !up.lessonDone { return store.state.lessonSteps[unit.id] == nil ? "Start lesson" : "Continue lesson" }
        if up.level >= 3 && !up.weakSpot { return "Review" }
        return "Continue practice"
    }

    private func primaryFlow(_ up: UnitProgress) -> LearnFlow {
        if unit.isRulesUnit || !up.lessonDone { return .lesson(unit) }
        return .practice(unit)
    }
}
