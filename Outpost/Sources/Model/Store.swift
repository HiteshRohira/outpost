import Foundation
import Combine
import SwiftUI

/// Every unit can be opened any time. The path only suggests an order.
enum UnitState { case available, next, done }

struct MixItem: Identifiable, Hashable {
    var id: String = UUID().uuidString
    let puzzle: Puzzle
    let context: PuzzleContext
}

enum Elo {
    static func expected(player: Double, puzzle: Double) -> Double {
        1 / (1 + pow(10, (puzzle - player) / 400))
    }
    static func kFactor(attempts: Int, high: Double, low: Double, decay: Double) -> Double {
        max(low, high - decay * Double(attempts))
    }
    static func updated(_ r: Double, puzzle: Double, score: Double, k: Double) -> Double {
        r + k * (score - expected(player: r, puzzle: puzzle))
    }
}

enum Mastery {
    static let checkDelayL3: TimeInterval = 20 * 3600
    static let checkDelayL4: TimeInterval = 3 * 24 * 3600
    static let checkSize = 4
    static let reviewIntervals: [Double] = [1, 3, 7, 16, 35] // days

    /// Applies a practice result to a unit's progress. Returns whether it became weak.
    @discardableResult
    static func applyPractice(_ up: inout UnitProgress, score: Double, now: Date) -> Bool {
        up.attempts += 1
        up.attemptsSinceReset += 1
        if score >= 1 { up.cleanSolves += 1 }
        up.recent.append(score)
        if up.recent.count > 10 { up.recent.removeFirst(up.recent.count - 10) }
        up.lastPractised = now

        if up.level < 2, up.lessonDone, up.cleanSolves >= 3 { up.level = 2 }
        if up.level == 2, up.attemptsSinceReset >= 12, up.recent.count >= 10, up.recentCleanCount >= 8 {
            up.level = 3
            up.reachedL3 = now
            up.weakSpot = false
            up.checkResults = []
        }
        if up.level >= 3, up.recent.count >= 10, Double(up.recentCleanCount) / 10 < 0.5 {
            makeWeak(&up)
            return true
        }
        return false
    }

    static func makeWeak(_ up: inout UnitProgress) {
        up.level = 2
        up.weakSpot = true
        up.attemptsSinceReset = 0
        up.recent = []
        up.reachedL3 = nil
        up.reachedL4 = nil
        up.checkResults = []
    }

    static func isCheckDue(_ up: UnitProgress, now: Date) -> Bool {
        if up.level == 3, let t = up.reachedL3 { return now.timeIntervalSince(t) >= checkDelayL3 }
        if up.level == 4, let t = up.reachedL4 { return now.timeIntervalSince(t) >= checkDelayL4 }
        return false
    }

    /// Applies one delayed-check result. Returns true if the unit became weak.
    @discardableResult
    static func applyCheck(_ up: inout UnitProgress, clean: Bool, expertRating: Int, now: Date) -> Bool {
        up.checkResults.append(clean)
        guard up.checkResults.count >= checkSize else { return false }
        let passed = up.checkResults.filter { $0 }.count
        up.checkResults = []
        if passed >= 3 {
            if up.level == 3 {
                up.level = 4
                up.reachedL4 = now
            } else if up.level == 4 {
                if up.rating >= Double(expertRating) { up.level = 5 } else { up.reachedL4 = now }
            }
        } else if Double(passed) / Double(checkSize) < 0.5 {
            makeWeak(&up)
            return true
        } else {
            // Borderline: try again later.
            if up.level == 3 { up.reachedL3 = now } else { up.reachedL4 = now }
        }
        return false
    }

    /// Target puzzle rating aiming at ~85% success.
    static func targetRating(for up: UnitProgress, roll: Double = .random(in: 0..<1)) -> Int {
        var offset: Double = roll < 0.40 ? -400 : (roll < 0.85 ? -250 : 0)
        let last8 = up.recent.suffix(8)
        if last8.count >= 4 {
            let rate = last8.reduce(0, +) / Double(last8.count)
            if rate < 0.70 { offset -= 100 } else if rate > 0.92 { offset += 100 }
        }
        if up.weakSpot {
            // Easier first, then ramp up with each clean solve.
            offset = -550 + 100 * Double(min(up.cleanStreak, 4))
        }
        return Int(up.rating + offset)
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var state = AppState()
    private var bag = Set<AnyCancellable>()
    private let url: URL
    /// False while the saved file exists but can't be opened, so a fresh state never replaces it.
    private(set) var canSave = true
    /// For tests: never reads or writes a file.
    private let inMemory: Bool
    var now: () -> Date = Date.init

    init(inMemory: Bool = false, directory: URL? = nil) {
        self.inMemory = inMemory
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("state.json")
        guard !inMemory else { return }
        load()
        Haptics.enabled = state.settings.haptics
        Sounds.enabled = state.settings.sounds
        Sounds.prepare()
        $state.dropFirst()
            .debounce(for: .seconds(0.6), scheduler: DispatchQueue.main)
            .sink { [weak self] s in self?.save(s) }
            .store(in: &bag)
    }

    private func load() {
        switch SavedFile.read(AppState.self, at: url) {
        case .loaded(let s): state = s; canSave = true
        case .missing, .setAside: canSave = true
        case .unavailable: canSave = false
        }
    }

    /// Tries again if the saved file couldn't be opened at launch (e.g. before the first unlock).
    func reloadIfNeeded() {
        if !canSave, !inMemory { load() }
    }

    private static let saveQueue = DispatchQueue(label: "outpost.state-save")

    private func save(_ s: AppState) {
        guard canSave, !inMemory else { return }
        let url = url
        // Serial queue: saves land in order, never an older snapshot over a newer one.
        Self.saveQueue.async {
            if let data = try? JSONEncoder().encode(s) { try? data.write(to: url, options: .atomic) }
        }
    }

    /// Writes synchronously (called when the app goes to the background).
    func flush() {
        guard canSave, !inMemory else { return }
        let s = state, url = url
        Self.saveQueue.sync {
            if let data = try? JSONEncoder().encode(s) { try? data.write(to: url, options: .atomic) }
        }
    }


    // MARK: Units

    func progress(_ unit: Unit) -> UnitProgress {
        state.units[unit.id] ?? UnitProgress(rating: initialRating(for: unit))
    }

    func initialRating(for unit: Unit) -> Double {
        max(Double(unit.startRating), state.rating - 200)
    }

    private func mutateUnit(_ unit: Unit, _ body: (inout UnitProgress) -> Void) {
        var up = progress(unit)
        body(&up)
        state.units[unit.id] = up
    }

    func isUnlocked(_ unit: Unit) -> Bool {
        guard let i = Curriculum.index(of: unit.id) else { return false }
        if i == 0 || state.unlocked.contains(unit.id) { return true }
        return progress(Curriculum.units[i - 1]).level >= 3
    }

    var nextUnit: Unit? {
        if let weak = Curriculum.units.first(where: { isUnlocked($0) && progress($0).weakSpot }) { return weak }
        // Experienced players start further along; earlier units stay open but optional.
        let start = Self.startIndex(experience: state.experience)
        let open = { (u: Unit) in self.isUnlocked(u) && self.progress(u).level < 3 }
        return Curriculum.units.dropFirst(start).first(where: open) ?? Curriculum.units.first(where: open)
    }

    static func startIndex(experience: Int) -> Int {
        switch experience {
        case 2: return Curriculum.units.firstIndex { $0.stage == 2 } ?? 0
        case 3: return Curriculum.units.firstIndex { $0.stage == 3 } ?? 0
        default: return 0
        }
    }

    func unitState(_ unit: Unit) -> UnitState {
        if unit.id == nextUnit?.id { return .next }
        return progress(unit).level >= 3 ? .done : .available
    }

    /// A unit below the level you started at that you've never opened. It stays open, but isn't part of your path.
    func isSkipped(_ unit: Unit) -> Bool {
        guard let i = Curriculum.index(of: unit.id), i < Self.startIndex(experience: state.experience) else { return false }
        let up = progress(unit)
        return unitState(unit) == .available && up.level == 0 && !up.lessonDone && up.attempts == 0
    }

    var weakUnits: [Unit] { Curriculum.units.filter { progress($0).weakSpot } }

    var practicedUnits: [Unit] {
        Curriculum.units.filter { !$0.isRulesUnit && progress($0).level >= 1 && isUnlocked($0) }
    }

    func completeLesson(_ unit: Unit) {
        mutateUnit(unit) { up in
            up.lessonDone = true
            if unit.isRulesUnit { up.level = max(up.level, 3); up.reachedL3 = up.reachedL3 ?? now() }
            else { up.level = max(up.level, 1) }
        }
        // A lesson can be opened early, from a game review or a failed test-out. Once learned, it's part of your path.
        state.unlocked.insert(unit.id)
        saveLessonStep(nil, for: unit)
        if unit.isRulesUnit { unlockAfter(unit) }
        logActivity()
        markPlan(.learn)
    }

    /// Keeps the place in a lesson that was left halfway. Nil forgets it.
    func saveLessonStep(_ step: Int?, for unit: Unit) {
        guard state.lessonSteps[unit.id] != step else { return }
        state.lessonSteps[unit.id] = step
    }

    private func unlockAfter(_ unit: Unit) {
        guard let i = Curriculum.index(of: unit.id), i + 1 < Curriculum.units.count else { return }
        state.unlocked.insert(Curriculum.units[i + 1].id)
    }

    func applyTestOut(_ unit: Unit, allClean: Bool) {
        guard allClean else { return }
        state.unlocked.insert(unit.id)
        mutateUnit(unit) { up in
            up.lessonDone = true
            up.testedOut = true
            if up.level < 3 {
                up.level = 3
                up.reachedL3 = now()
                up.weakSpot = false
                // Start level 3 with a clean slate, or old misses would demote it on the next puzzle.
                up.recent = []
                up.attemptsSinceReset = 0
                up.checkResults = []
            }
        }
        unlockAfter(unit)
    }

    func applyOnboarding(experience: Int, username: String) {
        state.experience = experience
        let ratings = [600.0, 800, 1100, 1400]
        state.rating = ratings[min(max(experience, 0), 3)]
        state.ratingHistory = [RatingPoint(date: now(), rating: state.rating)]
        switch experience {
        case 0: break
        case 1:
            state.unlocked.formUnion(["mateIn1"])
            mutateUnit(Curriculum.units[0]) { $0.lessonDone = true; $0.level = 3; $0.reachedL3 = now() }
        case 2:
            let stage1 = Curriculum.units.filter { $0.stage <= 1 }.map(\.id)
            state.unlocked.formUnion(stage1)
            if let firstStage2 = Curriculum.units.first(where: { $0.stage == 2 }) { state.unlocked.insert(firstStage2.id) }
            mutateUnit(Curriculum.units[0]) { $0.lessonDone = true; $0.level = 3; $0.reachedL3 = now() }
        default:
            let upTo2 = Curriculum.units.filter { $0.stage <= 2 }.map(\.id)
            state.unlocked.formUnion(upTo2)
            if let firstStage3 = Curriculum.units.first(where: { $0.stage == 3 }) { state.unlocked.insert(firstStage3.id) }
            mutateUnit(Curriculum.units[0]) { $0.lessonDone = true; $0.level = 3; $0.reachedL3 = now() }
        }
        state.settings.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        state.onboarded = true
    }

    // MARK: Puzzle selection

    func nextPracticePuzzle(for unit: Unit, exclude: Set<String> = []) -> Puzzle? {
        let pool = PuzzleBank.shared.puzzles(for: unit)
        let target = Mastery.targetRating(for: progress(unit))
        return PuzzleBank.shared.pick(from: pool, target: target, exclude: state.seen.union(exclude))
    }

    func testOutPuzzles(for unit: Unit) -> [Puzzle] {
        let pool = PuzzleBank.shared.puzzles(for: unit)
        let target = Int(progress(unit).rating) + 100
        var picked: [Puzzle] = []
        var ex = state.seen
        for _ in 0..<3 {
            if let p = PuzzleBank.shared.pick(from: pool, target: target, exclude: ex) { picked.append(p); ex.insert(p.id) }
        }
        return picked
    }

    func dueReviews() -> [ReviewItem] {
        let t = now()
        return state.reviews.values.filter { $0.due <= t }.sorted { $0.due < $1.due }
    }

    func dueCheckUnits() -> [Unit] {
        Curriculum.units.filter { !$0.isRulesUnit && Mastery.isCheckDue(progress($0), now: now()) }
    }

    func puzzleForId(_ id: String) -> Puzzle? {
        PuzzleBank.shared.puzzle(id: id) ?? state.personal.first { $0.id == id }
    }

    /// Builds a daily mix: due reviews, then delayed checks interleaved with mixed practice.
    func buildMix(count: Int = 12) -> [MixItem] {
        var items: [MixItem] = []
        var used = Set<String>()
        // The newest positions from your own games first, then other reviews. The rest of your own only fill
        // what's left, so they never squeeze the others out.
        let due = dueReviews()
        let own = Set(state.personal.map(\.id))
        let mine = Array(due.filter { own.contains($0.puzzleId) }.reversed())
        let others = due.filter { !own.contains($0.puzzleId) }
        for r in mine.prefix(count / 4) + others + mine.dropFirst(count / 4) where items.count < count / 2 {
            if let p = puzzleForId(r.puzzleId), used.insert(p.id).inserted {
                items.append(MixItem(puzzle: p, context: own.contains(p.id) ? .personal : .review))
            }
        }
        var checks: [MixItem] = []
        for u in dueCheckUnits() {
            let needed = Mastery.checkSize - progress(u).checkResults.count
            let pool = PuzzleBank.shared.puzzles(for: u)
            let target = Int(progress(u).rating) - 150
            for _ in 0..<needed {
                if let p = PuzzleBank.shared.pick(from: pool, target: target, exclude: state.seen.union(used)) {
                    used.insert(p.id)
                    checks.append(MixItem(puzzle: p, context: .check(u.id)))
                }
            }
        }
        var mixed: [MixItem] = []
        let units = practicedUnits
        if !units.isEmpty {
            var guardCount = 0
            while items.count + checks.count + mixed.count < count, guardCount < 60 {
                guardCount += 1
                // Favor weaker, less-practised units slightly.
                let u = units.randomElement()!
                let pool = PuzzleBank.shared.puzzles(for: u)
                let target = Mastery.targetRating(for: progress(u))
                if let p = PuzzleBank.shared.pick(from: pool, target: target, exclude: state.seen.union(used)) {
                    used.insert(p.id)
                    mixed.append(MixItem(puzzle: p, context: .mixed(u.id)))
                }
            }
        }
        // Interleave checks among mixed items so they stay unprompted.
        var rest = mixed
        for (i, c) in checks.enumerated() {
            let pos = min(rest.count, i * 2 + Int.random(in: 0...1))
            rest.insert(c, at: pos)
        }
        items += rest
        return Array(items.prefix(count))
    }

    static let mixGoal = 12

    var mixDoneToday: Int { state.mixDay == Self.dayKey(now()) ? state.mixDone : 0 }

    func noteMixProgress() {
        let key = Self.dayKey(now())
        if state.mixDay != key { state.mixDay = key; state.mixDone = 0 }
        state.mixDone += 1
        if state.mixDone >= Self.mixGoal { markPlan(.fresh) }
    }

    // MARK: Recording results

    @discardableResult
    func record(_ puzzle: Puzzle, context: PuzzleContext, score: SolveScore) -> ResultOutcome {
        var out = ResultOutcome()
        let t = now()
        state.seen.insert(puzzle.id)
        if case .guided = context { return out }
        logActivity()
        state.puzzleLog[Self.dayKey(t), default: 0] += 1

        let unit = context.unitId.flatMap { Curriculum.unit($0) } ?? puzzle.unit
        out.unitId = unit?.id
        let before = unit.map { progress($0) }
        out.levelBefore = before?.level ?? 0

        // Ratings (not for personal or opening practice puzzles, whose rating is a guess).
        if !context.isFromUserGame {
            let k = Elo.kFactor(attempts: state.ratingAttempts, high: 48, low: 16, decay: 1)
            let old = state.rating
            state.rating = max(100, Elo.updated(old, puzzle: Double(puzzle.rating), score: score.rawValue, k: k))
            state.ratingAttempts += 1
            out.ratingDelta = state.rating - old
            state.ratingHistory.append(RatingPoint(date: t, rating: state.rating))
            if state.ratingHistory.count > 400 { state.ratingHistory.removeFirst(state.ratingHistory.count - 400) }
            if let unit {
                mutateUnit(unit) { up in
                    let uk = Elo.kFactor(attempts: up.ratingAttempts, high: 56, low: 20, decay: 2)
                    up.rating = max(100, Elo.updated(up.rating, puzzle: Double(puzzle.rating), score: score.rawValue, k: uk))
                    up.ratingAttempts += 1
                }
            }
        }

        // Mastery
        if let unit {
            switch context {
            case .practice, .mixed:
                var weak = false
                mutateUnit(unit) { weak = Mastery.applyPractice(&$0, score: score.rawValue, now: t) }
                out.becameWeak = weak
            case .check:
                var weak = false
                mutateUnit(unit) { weak = Mastery.applyCheck(&$0, clean: score == .clean, expertRating: unit.expertRating, now: t) }
                out.becameWeak = weak
            default: break
            }
            let after = progress(unit)
            out.levelAfter = after.level
            if after.level >= 3, (before?.level ?? 0) < 3 {
                unlockAfter(unit)
                if let i = Curriculum.index(of: unit.id), i + 1 < Curriculum.units.count { out.unlockedUnit = Curriculum.units[i + 1].id }
            }
        }

        // Spaced review
        switch context {
        case .review, .personal:
            if var item = state.reviews[puzzle.id] {
                if score == .clean {
                    item.stage += 1
                    if item.stage >= Mastery.reviewIntervals.count {
                        state.reviews[puzzle.id] = nil
                    } else {
                        item.due = t.addingTimeInterval(Mastery.reviewIntervals[item.stage] * 86400)
                        state.reviews[puzzle.id] = item
                    }
                } else {
                    item.stage = 0
                    item.due = t.addingTimeInterval(86400)
                    state.reviews[puzzle.id] = item
                }
            } else if score != .clean {
                scheduleReview(puzzle.id, at: t)
            }
        case .testOut, .openingPractice:
            break // probe or ephemeral opening rehearsal: don't schedule in spaced review
        default:
            if score != .clean { scheduleReview(puzzle.id, at: t) }
        }
        return out
    }

    /// Keeps puzzles already shown elsewhere (e.g. as lesson examples) out of practice picks.
    func markSeen(_ puzzles: some Sequence<Puzzle>) {
        state.seen.formUnion(puzzles.map(\.id))
    }

    private func scheduleReview(_ id: String, at t: Date) {
        state.reviews[id] = ReviewItem(puzzleId: id, stage: 0, due: t.addingTimeInterval(Mastery.reviewIntervals[0] * 86400))
    }

    // MARK: Activity

    static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func logActivity() {
        state.dailyLog[Self.dayKey(now()), default: 0] += 1
    }

    var solvedToday: Int { state.puzzleLog[Self.dayKey(now())] ?? 0 }

    var streak: Int {
        var d = now()
        var n = 0
        if (state.dailyLog[Self.dayKey(d)] ?? 0) == 0 {
            d = Calendar.current.date(byAdding: .day, value: -1, to: d)!
        }
        while (state.dailyLog[Self.dayKey(d)] ?? 0) > 0 {
            n += 1
            d = Calendar.current.date(byAdding: .day, value: -1, to: d)!
        }
        return n
    }

    // MARK: Personal puzzles

    func addPersonal(_ p: Puzzle, gameId: String, due: Date? = nil) {
        guard !state.personal.contains(where: { $0.id == p.id }) else { return }
        state.personal.insert(p, at: 0)
        state.personalSource[p.id] = gameId
        // Due right away so it appears in the next mix.
        state.reviews[p.id] = ReviewItem(puzzleId: p.id, stage: 0, due: min(due ?? now(), now()))
        state.removedPersonal.remove(p.id)
    }

    func hasPersonal(_ id: String) -> Bool { state.personal.contains { $0.id == id } }

    /// Takes a position back out of practice for good.
    func removePersonal(_ id: String) {
        state.personal.removeAll { $0.id == id }
        state.personalSource[id] = nil
        state.reviews[id] = nil
        state.removedPersonal.insert(id)
    }

    /// Drops everything saved from one game (its side was wrong, so the puzzles are too).
    func forgetPersonal(gameId: String) {
        for (id, source) in state.personalSource where source == gameId {
            state.personal.removeAll { $0.id == id }
            state.personalSource[id] = nil
            state.reviews[id] = nil
        }
    }

    // MARK: Today

    var planDoneToday: Set<DailyPlan.Kind> {
        guard state.planDay == Self.dayKey(now()) else { return [] }
        return Set(state.planDone.compactMap(DailyPlan.Kind.init(rawValue:)))
    }

    func markPlan(_ kind: DailyPlan.Kind) {
        let key = Self.dayKey(now())
        if state.planDay != key { state.planDay = key; state.planDone = [] }
        state.planDone.insert(kind.rawValue)
    }

    // MARK: Settings

    func resetProgress() {
        let settings = state.settings
        state = AppState()
        state.settings = settings
        state.onboarded = false
    }

    func setHaptics(_ on: Bool) {
        state.settings.haptics = on
        Haptics.enabled = on
    }

    func setSounds(_ on: Bool) {
        state.settings.sounds = on
        Sounds.enabled = on
        if on { Sounds.play(.move) }
    }

    func setAnalysisLevel(_ level: AnalysisLevel) {
        state.settings.analysisLevel = level
    }

    func setBenchmarkMsPerMove(_ ms: Double) {
        state.settings.benchmarkMsPerMove = ms
    }

    func difficulty(of puzzle: Puzzle, context: PuzzleContext) -> Difficulty {
        let unit = context.unitId.flatMap { Curriculum.unit($0) } ?? puzzle.unit
        let r = unit.map { progress($0).rating } ?? state.rating
        // The very easiest puzzles of a unit always read as easy, even for a fresh rating.
        if let unit {
            let pool = PuzzleBank.shared.puzzles(for: unit)
            if !pool.isEmpty, puzzle.rating <= pool[min(pool.count - 1, pool.count / 6)].rating { return .easy }
        }
        let e = Elo.expected(player: r, puzzle: Double(puzzle.rating))
        if e >= 0.8 { return .easy }
        if e >= 0.6 { return .medium }
        return .hard
    }
}

enum Difficulty: String {
    case easy = "Easy", medium = "Medium", hard = "Hard"
    var color: Color {
        switch self {
        case .easy: Theme.success
        case .medium: Theme.warning
        case .hard: Theme.failure
        }
    }
}
