import Foundation

/// The one answer to "what should I do now?". Up to three steps a day: keep old ideas fresh,
/// learn something, and use it in a game.
struct DailyPlan: Equatable {
    enum Kind: String, CaseIterable { case fresh, learn, play }

    enum Action: Equatable {
        case mix
        case learn(LearnFlow)
        case resumeSparring
        case course(String)
        case review(String)
        case spar
    }

    struct Step: Identifiable, Equatable {
        var id: Kind { kind }
        let kind: Kind
        let title: String
        let subtitle: String
        let symbol: String
        /// Button text when this is the next step.
        let cta: String
        let action: Action
        let isDone: Bool
    }

    let steps: [Step]

    var next: Step? { steps.first { !$0.isDone } }
    var doneCount: Int { steps.filter(\.isDone).count }
    /// Two of three is a full day. Anything more is extra.
    var isFullDay: Bool { !steps.isEmpty && doneCount >= min(2, steps.count) }

    /// Games newer than this are worth suggesting for review.
    static let freshGameAge: TimeInterval = 3 * 86400

    @MainActor
    static func make(store: Store, games: [ChessGame], unfinished: SavedSparringGame?) -> DailyPlan {
        let done = store.planDoneToday
        var steps: [Step] = []

        let personal = store.state.personal.reduce(into: Set<String>()) { $0.insert($1.id) }
        let due = store.dueReviews()
        let fromGames = due.filter { personal.contains($0.puzzleId) }.count
        let reviews = due.count - fromGames
        let checks = store.dueCheckUnits().count
        if done.contains(.fresh) || !due.isEmpty || checks > 0 || !store.practicedUnits.isEmpty {
            var parts: [String] = []
            if fromGames > 0 { parts.append("\(fromGames) from your games") }
            if reviews > 0 { parts.append("\(reviews) review\(reviews == 1 ? "" : "s")") }
            if checks > 0 { parts.append("\(checks) check-up\(checks == 1 ? "" : "s")") }
            steps.append(Step(kind: .fresh, title: "Daily mix",
                              subtitle: parts.isEmpty ? "Mixed puzzles from what you've learned" : parts.joined(separator: " · "),
                              symbol: "shuffle", cta: store.mixDoneToday > 0 ? "Continue" : "Start",
                              action: .mix, isDone: done.contains(.fresh)))
        }

        if let unit = store.nextUnit {
            let up = store.progress(unit)
            let subtitle = up.weakSpot ? "This slipped. A few puzzles will rebuild it."
                : !up.lessonDone ? unit.subtitle
                : Mastery.towardSolid(up) ?? "Keep practicing"
            steps.append(Step(kind: .learn, title: unit.title, subtitle: subtitle, symbol: unit.symbol,
                              cta: up.weakSpot ? "Fix it" : up.lessonDone ? "Practice" : "Start lesson",
                              action: .learn(store.flow(for: unit)), isDone: done.contains(.learn)))
        }

        steps.append(play(store: store, games: games, unfinished: unfinished, isDone: done.contains(.play)))
        return DailyPlan(steps: steps)
    }

    @MainActor
    private static func play(store: Store, games: [ChessGame], unfinished: SavedSparringGame?, isDone: Bool) -> Step {
        if let unfinished {
            return Step(kind: .play, title: "Finish your game", subtitle: unfinished.summary, symbol: "person.2.fill",
                        cta: "Resume", action: .resumeSparring, isDone: isDone)
        }
        if let course = OpeningCourse.course(store.state.activeCourse), let p = store.state.courses[course.id] {
            return Step(kind: .play, title: "Play the \(course.name)",
                        subtitle: "Level \(p.level) · Partner \(SparringLevel.label(p.band))", symbol: course.symbol,
                        cta: "Play", action: .course(course.id), isDone: isDone)
        }
        if let g = games.first(where: { $0.source == .chesscom && $0.userColorKnown }),
           store.now().timeIntervalSince(g.endTime) < freshGameAge {
            return Step(kind: .play, title: "Review your last game", subtitle: "vs \(g.opponent.username) · \(g.result.word)",
                        symbol: "magnifyingglass", cta: "Review", action: .review(g.id), isDone: isDone)
        }
        return Step(kind: .play, title: "Play a game", subtitle: "Against a human-like partner at your level",
                    symbol: "person.2.fill", cta: "Play", action: .spar, isDone: isDone)
    }
}

// MARK: - What comes after a session

struct NextStep {
    let title: String
    let flow: LearnFlow
}

extension Store {
    /// Lesson first, then practice.
    func flow(for unit: Unit) -> LearnFlow {
        progress(unit).lessonDone && !unit.isRulesUnit ? .practice(unit) : .lesson(unit)
    }

    private func step(to unit: Unit) -> NextStep {
        let up = progress(unit)
        let verb = up.weakSpot ? "Fix" : up.lessonDone ? "Practice" : "Learn"
        return NextStep(title: "\(verb): \(unit.title)", flow: flow(for: unit))
    }

    /// The most useful thing to do after a session, or nil when "keep going" or "done" says it all.
    func nextStep(after source: SessionSource) -> NextStep? {
        switch source {
        case .practice(let unit, _):
            guard progress(unit).level >= 3, let next = nextUnit, next.id != unit.id else { return nil }
            return step(to: next)
        case .testOut(let unit):
            if progress(unit).level >= 3 { return nextUnit.map(step) }
            return step(to: unit)
        case .list(_, let title):
            guard title == SessionSource.mixTitle, !planDoneToday.contains(.learn), let next = nextUnit else { return nil }
            return step(to: next)
        }
    }
}

extension Mastery {
    /// How many clean solves in a row would reach Solid from here. Nil once there, or before the lesson.
    static func cleanSolvesToSolid(_ up: UnitProgress) -> Int? {
        guard up.level < 3, up.lessonDone else { return nil }
        var copy = up
        for n in 1...30 {
            applyPractice(&copy, score: 1, now: .distantPast)
            if copy.level >= 3 { return n }
        }
        return nil
    }

    static func towardSolid(_ up: UnitProgress) -> String? {
        cleanSolvesToSolid(up).map { "\($0) more clean solve\($0 == 1 ? "" : "s") to Solid" }
    }
}
