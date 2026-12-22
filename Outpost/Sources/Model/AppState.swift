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

enum AnalysisLevel: String, Codable, CaseIterable, Identifiable, Hashable {
    case quick
    case balanced
    case deep
    case maximum = "max"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quick: "Quick"
        case .balanced: "Balanced"
        case .deep: "Deep"
        case .maximum: "Maximum"
        }
    }

    var depth: Int {
        switch self {
        case .quick: 10
        case .balanced: 12
        case .deep: 16
        case .maximum: 20
        }
    }

    /// Per-move time cap in milliseconds, scaled so deeper settings can actually reach their target depth.
    var maxMillisPerMove: Int {
        switch self {
        case .quick: 1_000
        case .balanced: 1_800
        case .deep: 4_500
        case .maximum: 10_000
        }
    }

    /// Mistakes are looked at again this deep before they become puzzles.
    var checkDepth: Int { min(22, max(16, depth + 4)) }
    var checkMillis: Int { min(12_000, max(4_000, maxMillisPerMove * 2)) }

    /// Relative search time per position compared to depth 12 (accounting for exponential branching).
    var depthFactor: Double {
        switch self {
        case .quick: 0.45
        case .balanced: 1.0
        case .deep: 3.2
        case .maximum: 9.5
        }
    }

    var catches: String {
        switch self {
        case .quick: "Hanging pieces, simple forks, mates in 1–2, and big blunders."
        case .balanced: "Most 2–3 move tactics, pins, traps, and positional slips."
        case .deep: "Multi-move combinations, quiet refutations, and endgame nuances."
        case .maximum: "Deep sacrifices, subtle endgame technique, and near-engine truth."
        }
    }

    var mayMiss: String {
        switch self {
        case .quick: "Quiet moves, 3-move combos, and subtle endgame mistakes."
        case .balanced: "Deep tactical sacrifices and complex pawn or rook endgames."
        case .deep: "Very long forced sequences in sharp, tactical positions."
        case .maximum: "Almost nothing. Takes longer and warms the phone on long games."
        }
    }

    /// Conservative depth-12 baseline (ms per move) used before the device is benchmarked.
    static let defaultBenchmarkMsPerMove: Double = 150

    /// Estimated total seconds to analyze a game with `plies` half-moves (40-move game = 80 plies).
    func estimatedSeconds(plies: Int = 80, benchmarkMsPerMove: Double?) -> Double {
        let baseMs = max(20, benchmarkMsPerMove ?? Self.defaultBenchmarkMsPerMove)
        let cap = Double(maxMillisPerMove)
        // Average game positions (opening/endgame) search ~20% faster than a dense middlegame benchmark.
        let avgMoveMs = min(cap, max(15, baseMs * depthFactor * 0.8))
        let positions = Double(max(1, plies + 1))
        let mainPassMs = positions * avgMoveMs
        // A closer look at up to ~4 key moments: three deeper searches each.
        let keyMoments = min(4.0, max(1.0, Double(plies) / 20.0))
        let checkMs = min(Double(checkMillis), baseMs * depthFactor * 7) + min(Double(checkMillis), baseMs * depthFactor * 3.2) + avgMoveMs
        let totalMs = mainPassMs + keyMoments * checkMs
        return max(2.0, totalMs / 1000.0)
    }

    /// Concise formatted estimate for UI display, e.g. "~12 sec" or "~1m 40s".
    static func formatDuration(_ seconds: Double, prefix: String = "~") -> String {
        let s = max(1, Int(seconds.rounded()))
        if s < 60 { return "\(prefix)\(s) sec" }
        let m = s / 60
        let rem = s % 60
        if m >= 5 || rem < 5 { return "\(prefix)\(m) min" }
        return "\(prefix)\(m)m \(rem)s"
    }

    /// Compact remaining time label during active analysis, e.g. "~14s left".
    static func formatRemaining(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s <= 3 { return "Almost done" }
        if s < 60 { return "~\(s)s left" }
        let m = s / 60
        let rem = s % 60
        if rem < 5 { return "~\(m)m left" }
        return "~\(m)m \(rem)s left"
    }
}

enum DeviceSpeedTier: String {
    case veryFast = "Very Fast"
    case fast = "Fast"
    case standard = "Standard"
    case steady = "Steady"

    init(benchmarkMsPerMove ms: Double) {
        if ms < 85 { self = .veryFast }
        else if ms < 180 { self = .fast }
        else if ms < 360 { self = .standard }
        else { self = .steady }
    }
}

struct Settings: Codable, Hashable {
    var username = ""
    var showCoordinates = true
    var haptics = true
    var sounds = true
    var analysisLevel: AnalysisLevel = .balanced
    /// Measured Stockfish depth-12 speed in milliseconds per move on this device.
    var benchmarkMsPerMove: Double? = nil
    /// Analyze new games by themselves and turn the mistakes into practice.
    var autoPractice = true
    /// The app is dark unless this is on. It doesn't follow the phone.
    var lightMode = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        username = (try? c.decodeIfPresent(String.self, forKey: .username)) ?? ""
        showCoordinates = (try? c.decodeIfPresent(Bool.self, forKey: .showCoordinates)) ?? true
        haptics = (try? c.decodeIfPresent(Bool.self, forKey: .haptics)) ?? true
        sounds = (try? c.decodeIfPresent(Bool.self, forKey: .sounds)) ?? true
        analysisLevel = (try? c.decodeIfPresent(AnalysisLevel.self, forKey: .analysisLevel)) ?? .balanced
        benchmarkMsPerMove = try? c.decodeIfPresent(Double.self, forKey: .benchmarkMsPerMove)
        autoPractice = (try? c.decodeIfPresent(Bool.self, forKey: .autoPractice)) ?? true
        lightMode = (try? c.decodeIfPresent(Bool.self, forKey: .lightMode)) ?? false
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
    /// Parts of today's plan that are done (`DailyPlan.Kind`), for the day in `planDay`.
    var planDay = ""
    var planDone: Set<String> = []
    /// Positions added from games without being asked, for the day in `autoAddedDay`.
    var autoAddedDay = ""
    var autoAdded = 0
    /// Game positions the user took out of practice, so analyzing again doesn't bring them back.
    var removedPersonal: Set<String> = []
    /// The game whose review was opened last, so Today doesn't suggest it again.
    var lastReviewed: String?
    /// Opening course id → progress.
    var courses: [String: CourseProgress] = [:]
    /// The course played last.
    var activeCourse: String?
    /// The opening you chose to learn with each color (`PieceColor.rawValue` → course id).
    var openings: [String: String] = [:]
    /// Unit id → the step to pick an unfinished lesson up from.
    var lessonSteps: [String: Int] = [:]
    /// Games whose mistakes the review has already asked about, so it opens on the report next time.
    var askedGames: Set<String> = []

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
        planDay = v(.planDay, base.planDay)
        planDone = v(.planDone, base.planDone)
        autoAddedDay = v(.autoAddedDay, base.autoAddedDay)
        autoAdded = v(.autoAdded, base.autoAdded)
        removedPersonal = v(.removedPersonal, base.removedPersonal)
        lastReviewed = v(.lastReviewed, base.lastReviewed)
        courses = v(.courses, base.courses)
        activeCourse = v(.activeCourse, base.activeCourse)
        openings = v(.openings, base.openings)
        lessonSteps = v(.lessonSteps, base.lessonSteps)
        askedGames = v(.askedGames, base.askedGames)
        // Before you could choose, playing an opening was choosing it.
        if !c.contains(.openings) {
            for (id, _) in courses.sorted(by: { ($0.key == activeCourse ? 1 : 0, $0.value.gamesPlayed) < ($1.key == activeCourse ? 1 : 0, $1.value.gamesPlayed) }) {
                if let course = OpeningCourse.course(id) { openings[course.side.rawValue] = id }
            }
        }
    }
}

enum PuzzleContext: Hashable {
    case practice(String)          // unit id
    case mixed(String)             // unit id, theme hidden
    case check(String)             // delayed mastery check, theme hidden
    case review                    // spaced review
    case guided(String)            // lesson, not counted
    case testOut(String)
    case personal                  // from your games
    case openingPractice(String)   // opening name, from your games

    var themeHidden: Bool {
        switch self {
        case .mixed, .check, .review, .personal: true
        default: false
        }
    }

    var isFromUserGame: Bool {
        switch self {
        case .personal, .openingPractice: true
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
