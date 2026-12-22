import Foundation

/// The one answer to "what should I do now?". Up to four short steps a day: play your opening, look back at
/// your last game, keep old ideas fresh, and learn something.
struct DailyPlan: Equatable {
    enum Kind: String, CaseIterable { case play, review, fresh, learn }

    enum Action: Equatable {
        case mix
        case learn(LearnFlow)
        case resumeSparring
        case course(String)
        case chooseOpening(PieceColor)
        case review(String)
    }

    struct Step: Identifiable, Equatable {
        var id: Kind { kind }
        let kind: Kind
        let title: String
        /// One line on why, or what's waiting.
        let subtitle: String
        /// Button text when this is the next step.
        let cta: String
        let action: Action
        let isDone: Bool
    }

    let steps: [Step]

    var next: Step? { steps.first { !$0.isDone } }
    var doneCount: Int { steps.filter(\.isDone).count }
    /// Two steps is a full day. Anything more is extra.
    var isFullDay: Bool { !steps.isEmpty && doneCount >= min(2, steps.count) }

    /// Games newer than this are worth suggesting for review.
    static let freshGameAge: TimeInterval = 3 * 86400

    @MainActor
    static func make(store: Store, games: [ChessGame], unfinished: SavedSparringGame?) -> DailyPlan {
        let done = store.planDoneToday
        let learn = learn(store: store, isDone: done.contains(.learn))
        // Nobody can play a round before they know how the pieces move.
        if let unit = store.nextUnit, unit.isRulesUnit, let learn { return DailyPlan(steps: [learn]) }

        let play = play(store: store, unfinished: unfinished, isDone: done.contains(.play))
        let rest = [review(store: store, games: games, isDone: done.contains(.review)), fresh(store: store, isDone: done.contains(.fresh))]
        // Openings lead, except for beginners who don't know the basic ideas yet.
        let learnFirst = unfinished == nil && store.state.experience <= 1 && (store.nextUnit?.stage ?? 9) <= 1
        return DailyPlan(steps: (learnFirst ? [learn, play] + rest : [play] + rest + [learn]).compactMap { $0 })
    }

    @MainActor
    private static func learn(store: Store, isDone: Bool) -> Step? {
        guard let unit = store.nextUnit else { return nil }
        let up = store.progress(unit)
        let started = store.state.lessonSteps[unit.id] != nil
        let subtitle = up.weakSpot ? "This slipped. A few puzzles will rebuild it."
            : started ? "You're partway through this lesson."
            : !up.lessonDone ? unit.subtitle + "."
            : (Mastery.towardSolid(up) ?? "Keep practicing") + "."
        return Step(kind: .learn, title: unit.title, subtitle: subtitle,
                    cta: up.weakSpot ? "Fix it" : up.lessonDone ? "Practice" : started ? "Continue lesson" : "Start lesson",
                    action: .learn(store.flow(for: unit)), isDone: isDone)
    }

    @MainActor
    private static func fresh(store: Store, isDone: Bool) -> Step? {
        let personal = Set(store.state.personal.map(\.id))
        let due = store.dueReviews()
        let fromGames = due.filter { personal.contains($0.puzzleId) }.count
        let reviews = due.count - fromGames
        let checks = store.dueCheckUnits().count
        guard isDone || !due.isEmpty || checks > 0 || !store.practicedUnits.isEmpty else { return nil }
        var parts: [String] = []
        if fromGames > 0 { parts.append("\(fromGames) from your own games") }
        if reviews > 0 { parts.append("\(reviews) you missed before") }
        if checks > 0 { parts.append("\(checks) check-up\(checks == 1 ? "" : "s")") }
        let doneToday = store.mixDoneToday, left = max(0, Store.mixGoal - doneToday)
        let why = parts.isEmpty ? "Mixed from what you've learned." : "With " + parts.formatted(.list(type: .and).locale(Locale(identifier: "en"))) + "."
        return Step(kind: .fresh, title: doneToday > 0 && left > 0 ? "\(left) puzzle\(left == 1 ? "" : "s") left today" : "Daily mix, \(Store.mixGoal) puzzles",
                    subtitle: why, cta: doneToday > 0 ? "Continue" : "Start", action: .mix, isDone: isDone)
    }

    @MainActor
    private static func review(store: Store, games: [ChessGame], isDone: Bool) -> Step? {
        guard let g = games.first(where: { $0.source == .chesscom && $0.userColorKnown }),
              store.now().timeIntervalSince(g.endTime) < freshGameAge, isDone || g.id != store.state.lastReviewed,
              // Nothing to look back at when it went without a mistake.
              isDone || g.analysis?.keyMoments.isEmpty != true else { return nil }
        let how = switch g.result { case .win: "You won."; case .loss: "You lost."; case .draw: "A draw."; case .unknown: "" }
        return Step(kind: .review, title: "Your game against \(g.opponent.username)",
                    subtitle: (how + " Find the moves you missed.").trimmingCharacters(in: .whitespaces),
                    cta: "Look back", action: .review(g.id), isDone: isDone)
    }

    @MainActor
    private static func play(store: Store, unfinished: SavedSparringGame?, isDone: Bool) -> Step {
        if let unfinished {
            let course = OpeningCourse.course(unfinished.course)
            return Step(kind: .play, title: course.map { "Finish your \($0.name) round" } ?? "Finish your game",
                        subtitle: "Move \(unfinished.moveNumber). You play \(unfinished.userColor.name).",
                        cta: "Resume", action: .resumeSparring, isDone: false)
        }
        if let course = store.nextOpening {
            let p = store.state.courses[course.id]
            let subtitle = if let p, p.gamesPlayed > 0 { p.standing } else { "Twelve moves as \(course.side.name), then a verdict." }
            return Step(kind: .play, title: "Play the \(course.name)", subtitle: subtitle,
                        cta: "Play a round", action: .course(course.id), isDone: isDone)
        }
        return Step(kind: .play, title: "Learn an opening with White",
                    subtitle: "Pick one and play short rounds until it feels like yours.",
                    cta: "Pick an opening", action: .chooseOpening(.white), isDone: isDone)
    }
}

extension CourseProgress {
    /// Where you stand, in one sentence.
    var standing: String {
        let left = Double(Self.goodNeeded) - credit
        if recent.isEmpty { return "Level \(level). \(Self.goodNeeded) good rounds out of \(Self.window) move you up." }
        if left <= 0 { return "Level \(level). Finish one more round to move up." }
        if left <= 1 { return "Level \(level). One more good round could move you up." }
        let n = Int(left.rounded(.up))
        return "Level \(level). \(n) more good rounds to move up."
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
        case .list:
            return nextUnit.map(step)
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
