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
        a.startCourse(OpeningCourse.all[1], band: 1300)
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
}
