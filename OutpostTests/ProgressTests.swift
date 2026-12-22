import XCTest
@testable import Outpost

@MainActor
final class ProgressTests: XCTestCase {
    private var store: Store!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        PuzzleBank.shared.load()
        store = Store(inMemory: true)
        store.now = { [unowned self] in clock }
        store.applyOnboarding(experience: 1, username: "")
    }

    private var unit: Outpost.Unit { Curriculum.unit("mateIn1")! }
    private func solve(_ score: SolveScore, _ context: PuzzleContext? = nil) -> Puzzle {
        let p = store.nextPracticePuzzle(for: unit)!
        store.record(p, context: context ?? .practice(unit.id), score: score)
        return p
    }

    func testTwelveCleanSolvesReachSolidAndUnlockTheNextUnit() {
        store.completeLesson(unit)
        XCTAssertEqual(Mastery.cleanSolvesToSolid(store.progress(unit)), 12)
        for _ in 0..<11 { _ = solve(.clean) }
        XCTAssertEqual(store.progress(unit).level, 2)
        XCTAssertEqual(Mastery.towardSolid(store.progress(unit)), "1 more clean solve to Solid")
        _ = solve(.clean)
        XCTAssertEqual(store.progress(unit).level, 3)
        XCTAssertNil(Mastery.towardSolid(store.progress(unit)))
        let next = Curriculum.units[Curriculum.index(of: unit.id)! + 1]
        XCTAssertTrue(store.isUnlocked(next))
        XCTAssertEqual(store.nextStep(after: .practice(unit, count: 10))?.flow, .lesson(next))
    }

    func testSlippingAfterSolidBecomesAWeakSpot() {
        store.completeLesson(unit)
        for _ in 0..<12 { _ = solve(.clean) }
        for _ in 0..<6 { _ = solve(.failed) }
        XCTAssertTrue(store.progress(unit).weakSpot)
        XCTAssertEqual(store.nextUnit?.id, unit.id)
    }

    func testAMissedPuzzleComesBackAtGrowingIntervals() {
        let p = solve(.failed)
        XCTAssertTrue(store.dueReviews().isEmpty)
        for days in Mastery.reviewIntervals {
            clock += days * 86400 - 60
            XCTAssertTrue(store.dueReviews().isEmpty, "due too early, before day \(days)")
            clock += 120
            XCTAssertEqual(store.dueReviews().map(\.puzzleId), [p.id])
            store.record(p, context: .review, score: .clean)
        }
        XCTAssertNil(store.state.reviews[p.id], "five clean recalls retire it")
    }

    func testDailyChecksAreSpacedOut() {
        var up = UnitProgress(rating: 800)
        up.level = 3
        up.reachedL3 = clock
        XCTAssertFalse(Mastery.isCheckDue(up, now: clock + 19 * 3600))
        XCTAssertTrue(Mastery.isCheckDue(up, now: clock + 20 * 3600))
        for clean in [true, true, false, true] { Mastery.applyCheck(&up, clean: clean, expertRating: 1400, now: clock) }
        XCTAssertEqual(up.level, 4)
    }

    func testEloMovesTowardsTheResult() {
        XCTAssertEqual(Elo.expected(player: 1000, puzzle: 1000), 0.5)
        XCTAssertEqual(Elo.updated(1000, puzzle: 1000, score: 1, k: 32), 1016)
        XCTAssertLessThan(Elo.updated(1000, puzzle: 600, score: 0, k: 32), 1000 - 28)
    }

    func testFailedTestOutLeadsToTheLesson() {
        let u = Curriculum.units.first { !store.isUnlocked($0) }!
        store.applyTestOut(u, allClean: false)
        XCTAssertEqual(store.nextStep(after: .testOut(u))?.flow, .lesson(u))
        store.completeLesson(u)
        XCTAssertTrue(store.isUnlocked(u), "a lesson you finished stays open")
        XCTAssertTrue(store.practicedUnits.contains { $0.id == u.id })
    }

    func testTheMixStartsWithYourNewestGameButKeepsRoomForReviews() {
        store.completeLesson(unit)
        for _ in 0..<8 { _ = solve(.failed) }
        clock += 3 * 86400
        for i in 0..<5 {
            clock += 60
            store.addPersonal(Puzzle(id: "game-x-\(i)", fen: Position.start.fen, moves: ["e2e4"], rating: 800, themes: [], hasSetupMove: false), gameId: "x")
        }
        let reviews = store.buildMix().filter { $0.context == .personal || $0.context == .review }
        XCTAssertEqual(reviews.count, 6)
        XCTAssertEqual(Set(reviews.filter { $0.context == .personal }.map(\.puzzle.id)), ["game-x-4", "game-x-3", "game-x-2"])
    }

    /// Positions from games are due from when the game ended, which can be long before other reviews.
    func testOlderGamesDoNotSqueezeOutReviews() {
        store.completeLesson(unit)
        for i in 0..<6 {
            store.addPersonal(Puzzle(id: "game-old-\(i)", fen: Position.start.fen, moves: ["e2e4"], rating: 800, themes: [], hasSetupMove: false),
                              gameId: "old", due: clock - 86400 + Double(i))
        }
        XCTAssertEqual(store.buildMix().filter { $0.context == .personal }.count, 6, "nothing else is due yet")
        for _ in 0..<2 { _ = solve(.failed) }
        clock += 86400 + 60
        let mix = store.buildMix()
        XCTAssertEqual(mix.filter { $0.context == .review }.count, 2)
        XCTAssertEqual(mix.filter { $0.context == .personal }.count, 4, "the rest still fill the free places")
    }

    // MARK: Today

    func testUnitsBelowTheStartingLevelAreSkippedUntilOpened() {
        store = Store(inMemory: true)
        store.now = { [unowned self] in clock }
        store.applyOnboarding(experience: 3, username: "")
        let skipped = { Curriculum.units.filter(self.store.isSkipped).map(\.id) }
        let below = Curriculum.units.filter { [1, 2].contains($0.stage) }.map(\.id)
        XCTAssertEqual(skipped(), below, "the rules count as done, and the starting stage is the path")
        store.completeLesson(Curriculum.unit("fork")!)
        XCTAssertEqual(skipped(), below.filter { $0 != "fork" })
    }

    func testANewPlayerHasSkippedNothing() {
        XCTAssertTrue(Curriculum.units.filter(store.isSkipped).isEmpty)
    }

    private func plan(_ games: [ChessGame] = [], unfinished: SavedSparringGame? = nil) -> DailyPlan {
        DailyPlan.make(store: store, games: games, unfinished: unfinished)
    }

    func testANewLearnerStartsWithTheLesson() {
        XCTAssertEqual(plan().steps.map(\.kind), [.learn, .play])
        XCTAssertEqual(plan().next?.action, .learn(.lesson(unit)))
        store.completeLesson(unit)
        XCTAssertEqual(plan().next?.kind, .play, "the lesson is done, so the opening is next")
        XCTAssertEqual(plan().steps.map(\.kind), [.learn, .play, .fresh])
    }

    func testSomeoneWhoNeverPlayedOnlySeesTheRules() {
        store = Store(inMemory: true)
        store.applyOnboarding(experience: 0, username: "")
        XCTAssertEqual(plan().steps.map(\.kind), [.learn])
        store.completeLesson(Curriculum.unit("rules")!)
        XCTAssertEqual(plan().steps.map(\.kind), [.learn, .play])
    }

    func testOpeningsLeadForEveryoneElse() {
        store = Store(inMemory: true)
        store.now = { [unowned self] in clock }
        store.applyOnboarding(experience: 2, username: "")
        XCTAssertEqual(plan().steps.map(\.kind), [.play, .learn])
        XCTAssertEqual(plan().next?.action, .chooseOpening(.white))
        store.startCourse(OpeningCourse.course("london")!, band: 1200)
        XCTAssertEqual(plan().next?.action, .course("london"))
    }

    func testPlanTicksOffAndStartsOverTomorrow() {
        store.completeLesson(unit)
        store.markPlan(.fresh)
        XCTAssertTrue(plan().isFullDay)
        XCTAssertEqual(plan().next?.kind, .play)
        store.markPlan(.play)
        XCTAssertNil(plan().next)
        clock += 86400
        XCTAssertEqual(plan().doneCount, 0)
        XCTAssertEqual(plan().next?.kind, .learn)
    }

    func testLastGameIsOfferedOnceWhileItIsFresh() {
        let review = { (games: [ChessGame]) in self.plan(games).steps.first { $0.kind == .review }?.action }
        let recent = Fixtures.game(source: .chesscom, endTime: clock - 3600)
        XCTAssertEqual(review([recent]), .review(recent.id))
        store.state.lastReviewed = recent.id
        XCTAssertNil(review([recent]), "already looked at")
        XCTAssertNil(review([Fixtures.game(source: .chesscom, endTime: clock - 9 * 86400)]))
        XCTAssertNil(review([Fixtures.game(source: .sparring, endTime: clock - 3600)]))
    }

    func testAnUnfinishedGameComesFirst() {
        let open = SavedSparringGame(startedAt: clock, userColor: .white, band: 1200, userElo: 1200, moves: ["e2e4"])
        XCTAssertEqual(plan(unfinished: open).next?.action, .resumeSparring)
        store.markPlan(.play)
        XCTAssertEqual(plan(unfinished: open).next?.action, .resumeSparring, "even when you already played today")
    }

    func testALessonKeepsItsPlace() {
        store.saveLessonStep(3, for: unit)
        XCTAssertEqual(store.state.lessonSteps[unit.id], 3)
        XCTAssertEqual(plan().next?.cta, "Continue lesson")
        store.completeLesson(unit)
        XCTAssertNil(store.state.lessonSteps[unit.id])
    }

    func testYourOwnMistakesDoNotGiveAwayTheTheme() {
        XCTAssertTrue(PuzzleContext.personal.themeHidden)
        XCTAssertFalse(PuzzleContext.practice(unit.id).themeHidden)
    }
}
