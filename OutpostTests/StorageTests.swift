import XCTest
@testable import Outpost

@MainActor
final class StorageTests: XCTestCase {
    private func copies(in dir: URL, of name: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("\(name).unreadable-") }
    }

    func testProgressSurvivesARelaunch() throws {
        let dir = try Fixtures.temporaryFolder()
        let a = Store(directory: dir)
        a.state.rating = 1234
        a.state.settings.autoPractice = false
        a.startCourse(OpeningCourse.course("carokann")!, band: 1300)
        a.flush()
        let b = Store(directory: dir)
        XCTAssertEqual(b.state.rating, 1234)
        XCTAssertFalse(b.state.settings.autoPractice)
        XCTAssertEqual(b.state.courses["carokann"]?.band, 1300)
    }

    func testUnreadableProgressIsKeptAside() throws {
        let dir = try Fixtures.temporaryFolder()
        let file = dir.appendingPathComponent("state.json")
        try Data("{\"rating\": 12".utf8).write(to: file)
        let store = Store(directory: dir)
        store.state.rating = 900
        store.flush()
        let kept = try XCTUnwrap(copies(in: dir, of: "state").first)
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), "{\"rating\": 12")
        XCTAssertEqual(Store(directory: dir).state.rating, 900)
    }

    func testAFileThatCannotBeOpenedIsNeverReplaced() throws {
        let dir = try Fixtures.temporaryFolder()
        let first = Store(directory: dir)
        first.state.rating = 1500
        first.flush()
        let file = dir.appendingPathComponent("state.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        let locked = Store(directory: dir)
        XCTAssertFalse(locked.canSave)
        locked.state.rating = 1
        locked.flush()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
        locked.reloadIfNeeded()
        XCTAssertEqual(locked.state.rating, 1500)
        XCTAssertTrue(locked.canSave)
    }

    func testUnreadableGamesAreKeptAside() throws {
        let dir = try Fixtures.temporaryFolder()
        try Data("nonsense".utf8).write(to: dir.appendingPathComponent("games.json"))
        let games = GamesStore(directory: dir)
        games.addLocalGame(Fixtures.game())
        games.flush()
        XCTAssertEqual(try copies(in: dir, of: "games").count, 1)
        XCTAssertEqual(GamesStore(directory: dir).games.map(\.id), ["g1"])
    }

    func testAGameIsOnDiskBeforeItsUnfinishedCopyGoes() async throws {
        let dir = try Fixtures.temporaryFolder()
        let games = GamesStore(directory: dir)
        await withCheckedContinuation { done in games.addLocalGame(Fixtures.game()) { done.resume() } }
        XCTAssertEqual(GamesStore(directory: dir).games.map(\.id), ["g1"])
    }

    /// Tests run inside the app, so one that saved would replace the real games.
    func testInMemoryStoresNeverTouchTheDisk() async throws {
        let dir = try Fixtures.temporaryFolder()
        let games = GamesStore(inMemory: true, directory: dir), store = Store(inMemory: true, directory: dir)
        games.addLocalGame(Fixtures.game())
        games.flush()
        store.state.rating = 1
        store.flush()
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }

    func testAFinishedGameIsNoLongerOfferedAsUnfinished() throws {
        let name = "sparring-tests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        let save = SparringSave(defaults: defaults), dir = try Fixtures.temporaryFolder()
        save.store(SavedSparringGame(startedAt: started, userColor: .white, band: 1200, userElo: 1200, moves: ["e2e4", "e7e5"]))
        let games = GamesStore(directory: dir)
        games.settleFinishedGame(save)
        XCTAssertNotNil(save.current, "still being played")
        games.addLocalGame(Fixtures.game(id: ChessGame.sparringId(startedAt: started)))
        games.settleFinishedGame(save)
        XCTAssertNil(save.current)
        XCTAssertNil(SparringSave(defaults: defaults).current)
        XCTAssertEqual(GamesStore(directory: dir).games.count, 1)
        save.store(SavedSparringGame(startedAt: started + 60, userColor: .white, band: 1200, userElo: 1200, moves: ["e2e4"]))
        save.clear(startedAt: started)
        XCTAssertNotNil(save.current, "a newer game is left alone")
    }

    /// The batch was handed the game before its side was corrected.
    func testSwitchingSidesDuringABatchAnalyzesTheRightSide() async throws {
        let games = GamesStore(inMemory: true), stale = Fixtures.game(source: .pasted)
        games.addLocalGame(stale)
        games.setUserColor(.black, for: stale.id)
        games.startBatchAnalysis(from: [stale], level: .quick, benchmarkMsPerMove: nil)
        for _ in 0..<300 where games.game(stale.id)?.analysis == nil { try await Task.sleep(for: .milliseconds(100)) }
        let moments = try XCTUnwrap(games.game(stale.id)?.analysis).keyMoments
        XCTAssertFalse(moments.isEmpty)
        XCTAssertTrue(moments.allSatisfy { $0.ply % 2 == 1 }, "3...Nf6 lost the game, and it was Black's move")
    }

    func testARemovedGameStaysAway() {
        let games = GamesStore(inMemory: true)
        let side = { (n: String) in ChessComGame.Side(username: n, rating: 900, result: "win") }
        let raw = ChessComGame(url: "https://www.chess.com/game/live/42", pgn: Fixtures.scholars, end_time: 1_800_000_000, time_class: "rapid",
                               rules: "chess", uuid: nil, white: side("me"), black: side("them"))
        games.merge([raw], username: "me")
        XCTAssertEqual(games.games.count, 1)
        games.delete(games.games[0].id)
        games.merge([raw], username: "me")
        XCTAssertTrue(games.games.isEmpty)
    }

    func testCourseProgressReadsFilesWithMissingFields() throws {
        let p = try JSONDecoder().decode(CourseProgress.self, from: Data(#"{"band":1300,"level":3}"#.utf8))
        XCTAssertEqual([p.band, p.level, p.gamesPlayed], [1300, 3, 0])
    }

    /// Settings saved before the toggle existed must turn it on.
    func testAutoPracticeIsOnByDefault() throws {
        let old = try JSONDecoder().decode(AppState.self, from: Data(#"{"onboarded":true,"settings":{"username":"x"}}"#.utf8))
        XCTAssertTrue(old.settings.autoPractice)
        XCTAssertTrue(Settings().autoPractice)
    }

    /// Settings saved before the switch existed stay dark, and turning light mode on lasts.
    func testDarkUnlessLightModeIsTurnedOn() throws {
        let old = try JSONDecoder().decode(AppState.self, from: Data(#"{"onboarded":true,"settings":{"username":"x"}}"#.utf8))
        XCTAssertFalse(old.settings.lightMode)
        XCTAssertFalse(Settings().lightMode)

        let dir = try Fixtures.temporaryFolder()
        let store = Store(directory: dir)
        store.state.settings.lightMode = true
        store.flush()
        XCTAssertTrue(Store(directory: dir).state.settings.lightMode)
    }
}
