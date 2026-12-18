import Foundation

struct UnitProgress: Codable, Hashable {
    var level = 0
    var lessonDone = false
    var rating: Double
    var ratingAttempts = 0
    /// All practice attempts, ever.
    var attempts = 0
    /// Practice attempts since the unit was (re)started or flagged weak.
    var attemptsSinceReset = 0
    var cleanSolves = 0
    /// Last practice scores (1 clean, 0.25 assisted, 0 failed), newest last, max 10.
    var recent: [Double] = []
    var reachedL3: Date?
    var reachedL4: Date?
    /// Clean flags for the delayed check in progress.
    var checkResults: [Bool] = []
    var weakSpot = false
    var lastPractised: Date?
    var testedOut = false

    init(rating: Double) { self.rating = rating }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        rating = v(.rating, 800)
        level = min(5, max(0, v(.level, 0)))
        lessonDone = v(.lessonDone, false)
        ratingAttempts = v(.ratingAttempts, 0)
        attempts = v(.attempts, 0)
        attemptsSinceReset = v(.attemptsSinceReset, 0)
        cleanSolves = v(.cleanSolves, 0)
        recent = v(.recent, [])
        reachedL3 = v(.reachedL3, nil)
        reachedL4 = v(.reachedL4, nil)
        checkResults = v(.checkResults, [])
        weakSpot = v(.weakSpot, false)
        lastPractised = v(.lastPractised, nil)
        testedOut = v(.testedOut, false)
    }

    var recentCleanCount: Int { recent.suffix(10).filter { $0 >= 1 }.count }
    var cleanStreak: Int {
        var n = 0
        for s in recent.reversed() { if s >= 1 { n += 1 } else { break } }
        return n
    }
}

struct ReviewItem: Codable, Hashable {
    let puzzleId: String
    var stage: Int
    var due: Date
}

struct RatingPoint: Codable, Hashable {
    let date: Date
    let rating: Double
}

struct Settings: Codable, Hashable {
    var username = ""
    var showCoordinates = true
    var haptics = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        username = (try? c.decodeIfPresent(String.self, forKey: .username)) ?? ""
        showCoordinates = (try? c.decodeIfPresent(Bool.self, forKey: .showCoordinates)) ?? true
        haptics = (try? c.decodeIfPresent(Bool.self, forKey: .haptics)) ?? true
    }
}

struct AppState: Codable {
    var onboarded = false
    var experience = 0
    var rating: Double = 800
    var ratingAttempts = 0
    var units: [String: UnitProgress] = [:]
    var unlocked: Set<String> = ["rules"]
    var seen: Set<String> = []
    var reviews: [String: ReviewItem] = [:]
    var personal: [Puzzle] = []
    /// Personal puzzle id → source game id, for linking back.
    var personalSource: [String: String] = [:]
    var dailyLog: [String: Int] = [:]
    var mixDay = ""
    var mixDone = 0
    var ratingHistory: [RatingPoint] = []
    var settings = Settings()
    var drillsDone: Set<String> = []
    var puzzleLog: [String: Int] = [:]

    init() {}

    // Tolerant decoding: missing keys keep their defaults, so new fields never wipe saved progress.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        let base = AppState()
        onboarded = v(.onboarded, base.onboarded)
        experience = v(.experience, base.experience)
        rating = v(.rating, base.rating)
        ratingAttempts = v(.ratingAttempts, base.ratingAttempts)
        units = v(.units, base.units)
        unlocked = v(.unlocked, base.unlocked)
        seen = v(.seen, base.seen)
        reviews = v(.reviews, base.reviews)
        personal = ((try? c.decodeIfPresent([LossyPuzzle].self, forKey: .personal)) ?? nil)?.compactMap(\.value) ?? base.personal
        personalSource = v(.personalSource, base.personalSource)
        dailyLog = v(.dailyLog, base.dailyLog)
        mixDay = v(.mixDay, base.mixDay)
        mixDone = v(.mixDone, base.mixDone)
        ratingHistory = v(.ratingHistory, base.ratingHistory)
        settings = v(.settings, base.settings)
        drillsDone = v(.drillsDone, base.drillsDone)
        puzzleLog = v(.puzzleLog, base.puzzleLog)
    }
}

enum PuzzleContext: Hashable {
    case practice(String)      // unit id
    case mixed(String)         // unit id, theme hidden
    case check(String)         // delayed mastery check, theme hidden
    case review                // spaced review
    case guided(String)        // lesson, not counted
    case testOut(String)
    case personal              // from your games

    var themeHidden: Bool {
        switch self {
        case .mixed, .check, .review: true
        default: false
        }
    }

    var unitId: String? {
        switch self {
        case .practice(let u), .mixed(let u), .check(let u), .guided(let u), .testOut(let u): u
        default: nil
        }
    }
}

enum SolveScore: Double {
    case clean = 1
    case assisted = 0.25
    case failed = 0
}

/// What changed after a result, for feedback.
struct ResultOutcome {
    var ratingDelta: Double = 0
    var levelBefore = 0
    var levelAfter = 0
    var unitId: String?
    var becameWeak = false
    var unlockedUnit: String?
}

/// Decodes one puzzle, or nil if it's malformed, so one bad entry never drops the rest.
private struct LossyPuzzle: Decodable {
    let value: Puzzle?
    init(from decoder: Decoder) throws {
        value = try? Puzzle(from: decoder)
    }
}
