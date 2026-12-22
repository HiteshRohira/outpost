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
                    Text(stage.title).font(.note(.headline, .semibold)).foregroundStyle(Theme.ink)
                    Text(stage.subtitle).font(.subheadline).foregroundStyle(Theme.pencil)
                }
                Spacer()
                if doneCount > 0 {
                    Text("\(doneCount) of \(totalCount) done").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 6)
            VStack(spacing: 0) {
                ForEach(Array(units.enumerated()), id: \.element.id) { i, unit in
                    NavigationLink(value: unit.id) {
                        PathNode(unit: unit, isFirst: i == 0, isLast: i == units.count - 1)
                    }
                    .buttonStyle(PressableStyle())
                    .id(unit.id)
                }
            }
        }
        .card()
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
        VStack(alignment: .leading, spacing: 14) {
            Button {
                Haptics.tap()
                withAnimation(.smooth(duration: 0.3)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        Text(subtitle)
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

struct PathNode: View {
    let unit: Unit
    let isFirst: Bool
    let isLast: Bool
    @EnvironmentObject private var store: Store

    var body: some View {
        let state = store.unitState(unit)
        let up = store.progress(unit)
        HStack(spacing: 14) {
            UnitIcon(unit: unit, state: state, size: 40)
                // A gap between the icon and the path line.
                .background(Circle().fill(Theme.page).padding(-5))
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(unit.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.ink)
                HStack(spacing: 8) {
                    if unit.isRulesUnit {
                        Text(up.level >= 3 ? "Done" : unit.subtitle).font(.caption).foregroundStyle(.secondary)
                    } else if up.level == 0 {
                        Text(unit.subtitle).font(.caption).foregroundStyle(.secondary)
                    } else {
                        LevelDots(level: up.level, size: 6)
                        if up.weakSpot {
                            Text("Weak spot").font(.caption2.weight(.bold)).foregroundStyle(Theme.warning)
                        } else if Mastery.isCheckDue(up, now: Date()) {
                            Text("Check-up due").font(.caption2.weight(.bold)).foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
            Spacer()
            if state == .next {
                Text("Next").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            } else {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 6)
        .frame(minHeight: 66)
        // Behind the row, so the line always runs its full height even when large text makes it taller.
        .background(alignment: .leading) {
            VStack(spacing: 0) {
                Rectangle().fill(isFirst ? .clear : Theme.rule).frame(width: 1.5)
                Rectangle().fill(isLast ? .clear : Theme.rule).frame(width: 1.5)
            }
            .frame(width: 44)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    UnitIcon(unit: unit, state: .next, size: 72)
                        .padding(.top, 8)
                    Text(unit.title).font(.system(.title, design: .serif).bold())
                    Text(unit.subtitle).foregroundStyle(Theme.pencil)
                }

                CoachBubble(text: unit.keyIdea).padding(.vertical, 6)

                if !unit.isRulesUnit {
                    levelCard(up)
                }

                VStack(spacing: 10) {
                    Button(primaryTitle(up)) { start(primaryFlow(up)) }
                        .buttonStyle(PrimaryButtonStyle())
                    if !unit.isRulesUnit, up.level < 3 {
                        Button("I know this already") { start(.testOut(unit)) }.buttonStyle(SecondaryButtonStyle())
                        Text("Solve 3 puzzles cleanly to mark it as solid.").font(.footnote).foregroundStyle(Theme.pencil)
                    }
                    if up.lessonDone, !unit.isRulesUnit {
                        Button("Replay lesson") { start(.lesson(unit)) }.buttonStyle(QuietButtonStyle())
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
        .paper()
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
