import SwiftUI
import Combine

/// Shared with the Share Extension (keep in sync with ShareViewController).
enum ShareInbox {
    static let key = "shareInbox"

    static let maxItems = 10

    /// Items waiting to be imported (left in place until `remove`).
    static func pending() -> [String] {
        AppGroup.defaults?.stringArray(forKey: key) ?? []
    }

    /// Takes chess.com profile links out of the inbox; returns the newest username.
    /// Short share links (link.chess.com/…) are followed to see whether they point at a profile.
    static func takeProfile() async -> String? {
        var profiles: [(String, String)] = []
        for item in pending() {
            if let u = ChessComProfile.username(inLinksOf: item) {
                profiles.append((item, u))
            } else if !ChessComProfile.unresolvedLinks(in: item).isEmpty, let u = await ChessComProfile.resolve(item) {
                profiles.append((item, u))
            }
        }
        guard let last = profiles.last else { return nil }
        remove(profiles.map(\.0))
        return last.1
    }

    /// Removes handled items, keeping anything the extension added meanwhile.
    static func remove(_ handled: [String]) {
        guard !handled.isEmpty, let d = AppGroup.defaults else { return }
        var items = d.stringArray(forKey: key) ?? []
        for h in handled { if let i = items.firstIndex(of: h) { items.remove(at: i) } }
        if items.isEmpty { d.removeObject(forKey: key) } else { d.set(Array(items.suffix(maxItems)), forKey: key) }
    }
}

enum ImportError: LocalizedError {
    case needUsername, notFound, invalid, chessCom(ChessComError)

    /// Worth retrying later (network, missing username) rather than dropping.
    var isTransient: Bool {
        switch self {
        case .needUsername: true
        case .chessCom(let e): e == .network || e == .rateLimited
        case .notFound, .invalid: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .needUsername: "Add your chess.com username to import links."
        case .notFound: "Couldn't find that game in your last 3 months."
        case .invalid: "That doesn't look like a game link or PGN."
        case .chessCom(let e): e.errorDescription
        }
    }
}

private struct GamesFile: Codable {
    var games: [ChessGame] = []
    var etags: [String: String] = [:]
    var archives: [String: [String]] = [:]
    /// Latest end time seen per username (lowercased), for new-game detection.
    var lastSeen: [String: Date] = [:]
    /// Games removed by hand, so the next refresh doesn't bring them back.
    var deleted: Set<String> = []

    init() {}

    /// Missing keys fall back to defaults; a corrupt game is skipped, not fatal.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        games = (try? c.decodeIfPresent([Lossy<ChessGame>].self, forKey: .games))?.compactMap(\.value) ?? []
        etags = (try? c.decodeIfPresent([String: String].self, forKey: .etags)) ?? [:]
        archives = (try? c.decodeIfPresent([String: [String]].self, forKey: .archives)) ?? [:]
        lastSeen = (try? c.decodeIfPresent([String: Date].self, forKey: .lastSeen)) ?? [:]
        deleted = (try? c.decodeIfPresent(Set<String>.self, forKey: .deleted)) ?? []
    }
}

/// Decodes an element if it can, else nil, so one bad element doesn't fail the array.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

@MainActor
final class GamesStore: ObservableObject {
    struct Banner: Equatable { let gameId: String; let text: String }
    struct BatchProgress: Equatable {
        let currentGameId: String
        let level: AnalysisLevel
        let currentIndex: Int
        let totalCount: Int
        let currentOpponent: String
        let gameProgress: Double
        let estimatedRemainingSeconds: Double?

        var overallProgress: Double {
            (Double(max(0, currentIndex - 1)) + gameProgress) / Double(max(1, totalCount))
        }
    }

    @Published var banner: Banner?
    @Published private(set) var games: [ChessGame] = []
    @Published private(set) var isRefreshing = false
    @Published var lastError: String?
    @Published private(set) var batchProgress: BatchProgress?
    /// Games being analyzed on their own right after they ended, with progress 0...1.
    @Published private(set) var soloProgress: [String: Double] = [:]
    /// Called with every game whose analysis just finished.
    var onAnalyzed: ((ChessGame) -> Void)?
    /// Called after games were fetched, once no batch is running.
    var onRefreshed: (() -> Void)?
    private var refreshedDuringBatch = false
    /// True while a batch nobody asked for is running.
    private(set) var batchIsQuiet = false
    /// Games the engine couldn't analyze since launch, so they aren't tried over and over.
    private(set) var failedAnalyses: Set<String> = []

    private var file = GamesFile()
    private let client = ChessComClient()
    private let url: URL
    /// False while the saved file exists but can't be opened, so an empty list never replaces it.
    private var canSave = true
    /// For tests: never reads or writes a file.
    private let inMemory: Bool
    private var lastFetch: Date?
    private var lastFetchUser = ""
    private var saveTask: Task<Void, Never>?
    private var foregroundTask: Task<Void, Never>?
    private var batchTask: Task<Void, Never>?
    /// Bumped per batch, so a cancelled batch that unwinds late can't clear a newer batch's state.
    private var batchRunId = 0
    /// Games a review screen is analyzing itself; the batch leaves these alone.
    /// How many screens or tasks are analyzing each game; a cancelled run can overlap with the next one.
    private var reviewAnalyzing: [String: Int] = [:]
    private static let saveQueue = DispatchQueue(label: "games-save", qos: .utility)

    static let maxStoredGames = 150
    static let throttle: TimeInterval = 60

    init(inMemory: Bool = false, directory: URL? = nil) {
        self.inMemory = inMemory
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("games.json")
        guard !inMemory else { return }
        load()
    }

    private func load() {
        switch SavedFile.read(GamesFile.self, at: url) {
        case .loaded(let f):
            file = f
            // Keep anything that arrived while the file couldn't be opened.
            let known = Set(f.games.map(\.id))
            // An analysis from an older version of the app can't be used, so those games count as not read yet.
            for i in file.games.indices where file.games[i].analysis?.version != GameAnalysis.currentVersion { file.games[i].analysis = nil }
            games = (file.games + games.filter { !known.contains($0.id) }).sorted { $0.endTime > $1.endTime }
            client.etags = f.etags
            canSave = true
        case .missing, .setAside: canSave = true
        case .unavailable: canSave = false
        }
    }

    /// Tries again if the saved file couldn't be opened at launch (e.g. before the first unlock).
    func reloadIfNeeded() {
        if !canSave, !inMemory { load() }
    }

    // MARK: Public

    /// Imports shared items, then refreshes (throttled), one after the other.
    func onForeground(username: String, then done: (@MainActor () -> Void)? = nil) {
        guard foregroundTask == nil else { return }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        foregroundTask = Task {
            let items = ShareInbox.pending()
            if !items.isEmpty { await consumeInbox(items, username: user) }
            // A successful refresh clears the error line; keep a failed share visible.
            let shareError = lastError
            await refreshIfStale(username: user, announce: true)
            if lastError == nil { lastError = shareError }
            foregroundTask = nil
            done?()
        }
    }

    /// Refreshes unless this user was fetched within the throttle window.
    func refreshIfStale(username: String, announce: Bool = false) async {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty else { return }
        if let lastFetch, lastFetchUser == user.lowercased(), Date().timeIntervalSince(lastFetch) < Self.throttle { return }
        await refresh(username: user, announce: announce)
    }

    /// Writes synchronously (called when the app goes to the background). True once everything is on disk.
    @discardableResult
    func flush() -> Bool {
        saveTask?.cancel()
        saveTask = nil
        guard canSave, !inMemory else { return false }
        let snapshot = currentFile()
        let url = url
        return Self.saveQueue.sync { Self.write(snapshot, to: url) }
    }

    /// A finished game whose write failed at the time stays listed as unfinished. Save it now, then let go of that copy.
    func settleFinishedGame(_ save: SparringSave = .shared) {
        guard let open = save.current, game(ChessGame.sparringId(startedAt: open.startedAt)) != nil, flush() else { return }
        save.clear(startedAt: open.startedAt)
    }

    func game(_ id: String) -> ChessGame? { games.first { $0.id == id } }

    /// Saves a game played inside the app (sparring) so it can be reviewed like any other.
    /// Written right away: this is the only copy, unlike imported games.
    /// `then` runs once it is on disk, and never if that fails.
    func addLocalGame(_ g: ChessGame, then: (@MainActor () -> Void)? = nil) {
        upsert(g)
        writeNow(then: then)
    }

    /// Games to show for this username: theirs plus anything pasted or played here.
    func visibleGames(username: String) -> [ChessGame] {
        let u = username.lowercased()
        return games.filter { g in
            g.source != .chesscom || u.isEmpty
                || g.white.username.lowercased() == u || g.black.username.lowercased() == u
        }
        .sorted { $0.endTime > $1.endTime }
    }

    /// Fetches the last two monthly archives. `announce` shows a banner for new games.
    func refresh(username: String, announce: Bool = false) async {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !isRefreshing else { return }
        isRefreshing = true
        lastFetch = Date()
        lastFetchUser = user.lowercased()
        defer { isRefreshing = false }
        do {
            let archives = try await archiveList(user: user)
            for month in archives.suffix(2) {
                if let list = try await client.games(archive: month) { merge(list, username: user) }
            }
            lastError = nil
            detectNew(username: user, announce: announce)
            if isBatchAnalyzing { refreshedDuringBatch = true } else { onRefreshed?() }
        } catch let e as ChessComError {
            lastError = e.errorDescription
        } catch {
            lastError = ChessComError.network.errorDescription
        }
        file.etags = client.etags
        scheduleSave()
    }

    /// Imports a link or PGN text. Returns the game.
    @discardableResult
    func importText(_ raw: String, username: String) async throws -> ChessGame {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ImportError.invalid }

        // PGN first: it may contain a chess.com link in its headers.
        if let g = Self.gameFromPGN(text, username: user) {
            if let existing = game(g.id) { return existing }
            upsert(g)
            scheduleSave()
            return g
        }
        guard let id = ChessComLinks.gameId(in: text) else { throw ImportError.invalid }
        if let existing = game(id) { return existing }
        guard !user.isEmpty else { throw ImportError.needUsername }
        do {
            let archives = try await archiveList(user: user)
            for month in archives.suffix(3).reversed() {
                // Ignore ETags here: we need the body even if unchanged.
                guard let list = try await client.games(archive: month, useETag: false) else { continue }
                // The ETag was refreshed, so merge now or a later 304 would skip these games.
                merge(list, username: user)
                if let hit = list.first(where: { $0.matches(id) }) {
                    if let existing = game(hit.gameId) { file.etags = client.etags; scheduleSave(); return existing }
                    guard let g = Self.game(from: hit, username: user) else { throw ImportError.invalid }
                    upsert(g)
                    file.etags = client.etags
                    scheduleSave()
                    return g
                }
            }
        } catch let e as ChessComError {
            file.etags = client.etags
            scheduleSave()
            throw ImportError.chessCom(e)
        }
        // Archives fetched above may have updated ETags and merged games: keep them.
        file.etags = client.etags
        scheduleSave()
        throw ImportError.notFound
    }

    func setAnalysis(_ a: GameAnalysis?, for id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        games[i].analysis = a
        scheduleSave()
        if a != nil { onAnalyzed?(games[i]) }
    }

    /// Fills in what the other side had after a mistake, for games read before that was kept.
    func setReply(_ line: EngineLine, forMoveAt ply: Int, in id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }), let pgn = games[i].parsed, pgn.moves.indices.contains(ply),
              let k = games[i].analysis?.keyMoments.firstIndex(where: { $0.ply == ply }) else { return }
        games[i].analysis?.keyMoments[k].reply = line.pv
        games[i].analysis?.keyMoments[k].refutation = LineReader.refutation(pgn.moves[ply], in: pgn.positions[ply], answer: line)
        scheduleSave()
    }

    /// Analyzes one game straight away, whether or not a screen stays open for it.
    func analyzeNow(_ id: String, level: AnalysisLevel) {
        guard soloProgress[id] == nil, reviewAnalyzing[id] == nil, batchProgress?.currentGameId != id,
              let g = game(id), g.analysis == nil, let pgn = g.parsed, !pgn.moves.isEmpty else { return }
        soloProgress[id] = 0
        beginReviewAnalysis(id)
        Task {
            let result = await GameAnalyzer.analyze(moves: pgn.moves, positions: pgn.positions, userColor: g.userColor,
                                                    fromPly: g.fromPly ?? 0, elo: g.lichessElo, level: level) {
                [weak self] p in self?.soloProgress[id] = p
            }
            endReviewAnalysis(id)
            // The side may have been switched meanwhile, which changes the key moments.
            if let result, game(id)?.userColor == g.userColor { setAnalysis(result, for: id) }
            soloProgress[id] = nil
        }
    }

    func setUserColor(_ c: PieceColor, for id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }), games[i].userColor != c || !games[i].userColorKnown else { return }
        games[i].userColorKnown = true
        guard games[i].userColor != c else { scheduleSave(); return }
        games[i].userColor = c
        games[i].analysis = nil // key moments depend on the side
        scheduleSave()
    }

    func delete(_ id: String) {
        games.removeAll { $0.id == id }
        file.deleted.insert(id)
        scheduleSave()
    }

    // MARK: Batch analysis

    /// Analyzes up to `maxCount` recent unanalyzed games sequentially, saving each as it completes.
    func startBatchAnalysis(from list: [ChessGame], level: AnalysisLevel, benchmarkMsPerMove: Double?, maxCount: Int = 5,
                            quiet: Bool = false) {
        guard batchTask == nil else { return }
        let queue: [(game: ChessGame, pgn: PGNGame)] = Array(list.lazy.compactMap { g in
            guard g.analysis == nil, let pgn = g.parsed, pgn.moves.count >= 2 else { return nil }
            return (g, pgn)
        }.prefix(maxCount))

        guard !queue.isEmpty else { return }
        batchIsQuiet = quiet
        batchRunId += 1
        let myRun = batchRunId

        let totalCount = queue.count
        let totalPlies = queue.reduce(0) { $0 + $1.pgn.moves.count }
        let initialTotalSec = queue.reduce(0.0) { $0 + level.estimatedSeconds(plies: $1.pgn.moves.count, benchmarkMsPerMove: benchmarkMsPerMove) }

        batchProgress = BatchProgress(
            currentGameId: queue[0].game.id,
            level: level,
            currentIndex: 1,
            totalCount: totalCount,
            currentOpponent: queue[0].game.opponent.username,
            gameProgress: 0,
            estimatedRemainingSeconds: initialTotalSec
        )

        batchTask = Task { [weak self] in
            let startedAt = ContinuousClock.now
            var completedPlies = 0
            var finishedAny = false

            // A game open in a review screen is analyzed there; come back to it once at the end
            // in case that screen was closed before it finished.
            var work = queue.map { (item: $0, deferred: false) }
            var processed = 0
            while !work.isEmpty {
                let (item, wasDeferred) = work.removeFirst()
                if Task.isCancelled { break }
                guard let self, self.batchRunId == myRun else { break }
                if quiet, !AutoPractice.phoneIsReady { break }
                let gamePlies = item.pgn.moves.count
                // Read the game again: its side may have been switched, or it may be gone.
                guard let current = self.game(item.game.id), current.analysis == nil else {
                    completedPlies += gamePlies
                    processed += 1
                    continue
                }
                if self.reviewAnalyzing[item.game.id] != nil {
                    if !wasDeferred {
                        work.append((item, true))
                    } else {
                        completedPlies += gamePlies
                        processed += 1
                    }
                    continue
                }

                self.batchProgress = BatchProgress(
                    currentGameId: item.game.id,
                    level: level,
                    currentIndex: processed + 1,
                    totalCount: totalCount,
                    currentOpponent: item.game.opponent.username,
                    gameProgress: 0,
                    estimatedRemainingSeconds: Self.estimateBatchRemaining(
                        startedAt: startedAt,
                        donePlies: Double(completedPlies),
                        totalPlies: Double(max(1, totalPlies)),
                        initialTotalSec: initialTotalSec
                    )
                )

                let result = await GameAnalyzer.analyze(
                    moves: item.pgn.moves,
                    positions: item.pgn.positions,
                    userColor: current.userColor,
                    fromPly: current.fromPly ?? 0,
                    elo: current.lichessElo,
                    level: level,
                    // The game on your screen goes first.
                    gate: { [weak self] in
                        while quiet, self?.reviewAnalyzing.isEmpty == false, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                    }
                ) { [weak self] p in
                    guard let self, self.batchRunId == myRun else { return }
                    if quiet, !AutoPractice.phoneIsReady { self.batchTask?.cancel() }
                    let donePlies = Double(completedPlies) + p * Double(gamePlies)
                    let rem = Self.estimateBatchRemaining(
                        startedAt: startedAt,
                        donePlies: donePlies,
                        totalPlies: Double(max(1, totalPlies)),
                        initialTotalSec: initialTotalSec
                    )
                    self.batchProgress = BatchProgress(
                        currentGameId: item.game.id,
                        level: level,
                        currentIndex: processed + 1,
                        totalCount: totalCount,
                        currentOpponent: item.game.opponent.username,
                        gameProgress: p,
                        estimatedRemainingSeconds: rem
                    )
                }

                if Task.isCancelled { break }
                if let result, self.game(current.id)?.userColor == current.userColor {
                    self.setAnalysis(result, for: current.id)
                    finishedAny = true
                } else if result == nil { self.failedAnalyses.insert(current.id) }
                completedPlies += gamePlies
                processed += 1
            }

            guard let self, self.batchRunId == myRun else { return }
            self.batchProgress = nil
            self.batchTask = nil
            self.batchIsQuiet = false
            if finishedAny && !Task.isCancelled && !quiet {
                Haptics.success()
            }
            if self.refreshedDuringBatch {
                self.refreshedDuringBatch = false
                self.onRefreshed?()
            }
        }
    }

    var isBatchAnalyzing: Bool { batchTask != nil }
    /// Stockfish is working on a game somewhere, so a speed test now would measure the wrong thing.
    var isEngineBusy: Bool { batchTask != nil || !soloProgress.isEmpty || !reviewAnalyzing.isEmpty }

    /// Games worth listing. Opening rounds live on the opening's own page.
    func listedGames(username: String) -> [ChessGame] { visibleGames(username: username).filter { !$0.isRound } }
    func rounds(of course: String) -> [ChessGame] { games.filter { $0.isRound && $0.course == course }.sorted { $0.endTime > $1.endTime } }

    /// Marks a game as being analyzed by its review screen, so the batch doesn't repeat the work.
    func beginReviewAnalysis(_ id: String) { reviewAnalyzing[id, default: 0] += 1 }
    func endReviewAnalysis(_ id: String) {
        let left = (reviewAnalyzing[id] ?? 0) - 1
        reviewAnalyzing[id] = left > 0 ? left : nil
    }

    func cancelBatchAnalysis() {
        batchRunId += 1
        batchTask?.cancel()
        batchTask = nil
        batchProgress = nil
        batchIsQuiet = false
        refreshedDuringBatch = false
    }

    private static func estimateBatchRemaining(
        startedAt: ContinuousClock.Instant,
        donePlies: Double,
        totalPlies: Double,
        initialTotalSec: Double
    ) -> Double {
        let fraction = min(1.0, max(0.0, donePlies / max(1.0, totalPlies)))
        let elapsed = startedAt.duration(to: .now)
        let elapsedSec = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        if fraction >= 0.04, elapsedSec >= 0.8 {
            let measured = elapsedSec * (1.0 - fraction) / fraction
            let prior = initialTotalSec * (1.0 - fraction)
            let weight = min(1.0, fraction / 0.18)
            return weight * measured + (1.0 - weight) * prior
        }
        return initialTotalSec * (1.0 - fraction)
    }

    // MARK: Internals

    private func consumeInbox(_ items: [String], username: String) async {
        var last: ChessGame?
        var handled: [String] = []
        var failure: ImportError?
        for item in items {
            do {
                last = try await importText(item, username: username)
                handled.append(item)
            } catch let e as ImportError {
                failure = e
                // Keep transient failures in the inbox to retry next time.
                if !e.isTransient { handled.append(item) }
            } catch {
                handled.append(item)
            }
        }
        ShareInbox.remove(handled)
        if let g = last {
            banner = Banner(gameId: g.id, text: "Game added vs \(g.opponent.username)")
        } else if let failure {
            lastError = failure.errorDescription
        }
    }

    private func archiveList(user: String) async throws -> [String] {
        let key = user.lowercased()
        if let fresh = try await client.archives(user: user) {
            file.archives[key] = fresh
            return fresh
        }
        if let cached = file.archives[key] { return cached }
        // Not modified but nothing cached: refetch without the ETag.
        client.etags[ChessComClient.archivesURL(user)] = nil
        let fresh = try await client.archives(user: user) ?? []
        file.archives[key] = fresh
        return fresh
    }

    func merge(_ list: [ChessComGame], username: String) {
        // Months can hold thousands of games: collect first, then publish once.
        var known = Set(games.map(\.id)).union(file.deleted)
        let added = list.compactMap { Self.game(from: $0, username: username) }.filter { known.insert($0.id).inserted }
        guard !added.isEmpty else { return }
        games = (games + added).sorted { $0.endTime > $1.endTime }
        prune()
    }

    private func upsert(_ g: ChessGame) {
        file.deleted.remove(g.id)
        if let i = games.firstIndex(where: { $0.id == g.id }) { games[i] = g } else { games.append(g) }
        games.sort { $0.endTime > $1.endTime }
        prune()
    }

    private func prune() {
        guard games.count > Self.maxStoredGames else { return }
        var kept: [ChessGame] = []
        var plain = 0
        for g in games {
            if g.analysis != nil || g.source != .chesscom { kept.append(g); continue }
            plain += 1
            if plain <= Self.maxStoredGames { kept.append(g) }
        }
        games = kept
    }

    private func detectNew(username: String, announce: Bool) {
        let key = username.lowercased()
        let mine = games.filter { $0.source == .chesscom && $0.user.username.lowercased() == key }
        guard let newest = mine.max(by: { $0.endTime < $1.endTime }) else { return }
        defer { file.lastSeen[key] = max(newest.endTime, file.lastSeen[key] ?? .distantPast) }
        // First import: no banner.
        guard let seen = file.lastSeen[key] else { return }
        // Don't replace a banner that's already showing (e.g. a shared game).
        if announce, banner == nil, newest.endTime > seen, newest.analysis == nil {
            banner = Banner(gameId: newest.id, text: "New game vs \(newest.opponent.username)")
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.writeNow()
        }
    }

    private func currentFile() -> GamesFile {
        file.games = games
        file.etags = client.etags
        return file
    }

    /// Serial queue: saves land in the order they were made.
    private func writeNow(then: (@MainActor () -> Void)? = nil) {
        guard canSave, !inMemory else { return }
        let snapshot = currentFile(), url = url
        Self.saveQueue.async {
            guard Self.write(snapshot, to: url), let then else { return }
            Task { @MainActor in then() }
        }
    }

    @discardableResult
    nonisolated private static func write(_ f: GamesFile, to url: URL) -> Bool {
        do {
            try JSONEncoder().encode(f).write(to: url, options: .atomic)
            return true
        } catch {
            Log.storage.error("Games not saved: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: Building games

    nonisolated static func game(from raw: ChessComGame, username: String) -> ChessGame? {
        guard let pgn = raw.pgn, !pgn.isEmpty else { return nil }
        let u = username.lowercased()
        let isBlack = raw.black.username.lowercased() == u
        let isWhite = raw.white.username.lowercased() == u
        return ChessGame(
            id: raw.gameId, url: raw.url, pgn: pgn,
            endTime: Date(timeIntervalSince1970: TimeInterval(raw.end_time ?? Int(Date().timeIntervalSince1970))),
            timeClass: raw.time_class ?? "",
            white: GamePlayer(username: raw.white.username, rating: raw.white.rating, result: raw.white.result ?? ""),
            black: GamePlayer(username: raw.black.username, rating: raw.black.rating, result: raw.black.result ?? ""),
            userColor: isBlack ? .black : .white, userColorKnown: isBlack || isWhite,
            source: .chesscom, analysis: nil)
    }

    nonisolated static func gameFromPGN(_ text: String, username: String) -> ChessGame? {
        // Must look like PGN: headers or numbered moves.
        let looksLikePGN = text.contains("[") || text.range(of: #"(^|\s)1\.\s*\S"#, options: .regularExpression) != nil
        guard looksLikePGN, let pgn = PGNGame.parse(text), pgn.moves.count >= 2 else { return nil }
        let h = pgn.headers
        let whiteName = h["White"].flatMap { $0 == "?" ? nil : $0 } ?? "White"
        let blackName = h["Black"].flatMap { $0 == "?" ? nil : $0 } ?? "Black"
        let u = username.lowercased()
        let isBlack = !u.isEmpty && blackName.lowercased() == u
        let isWhite = !u.isEmpty && whiteName.lowercased() == u
        let (wr, br): (String, String) = switch h["Result"] {
        case "1-0": ("win", "lose")
        case "0-1": ("lose", "win")
        case "1/2-1/2": ("draw", "draw")
        default: ("", "")
        }
        let link = h["Link"] ?? h["Site"] ?? ""
        // Numeric ids match API imports; UUID links don't, so hash those.
        let linkId = ChessComLinks.gameId(in: link).flatMap { $0.allSatisfy(\.isNumber) ? $0 : nil }
        let id = linkId ?? "pgn-" + stableHash(pgn.moves.map(\.uci).joined() + whiteName + blackName + (h["Date"] ?? ""))
        return ChessGame(
            id: id, url: ChessComLinks.gameId(in: link) != nil ? link : nil, pgn: text,
            endTime: date(from: h) ?? Date(),
            timeClass: timeClass(h["TimeControl"]),
            white: GamePlayer(username: whiteName, rating: h["WhiteElo"].flatMap { Int($0) }, result: wr),
            black: GamePlayer(username: blackName, rating: h["BlackElo"].flatMap { Int($0) }, result: br),
            userColor: isBlack ? .black : .white, userColorKnown: isBlack || isWhite,
            source: .pasted, analysis: nil)
    }

    nonisolated static func timeClass(_ tc: String?) -> String {
        guard let tc, !tc.isEmpty, tc != "-", tc != "?" else { return "" }
        if tc.contains("/") { return "daily" }
        let parts = tc.split(separator: "+").compactMap { Double($0) }
        guard let base = parts.first else { return "" }
        let est = base + 40 * (parts.count > 1 ? parts[1] : 0)
        if est < 180 { return "bullet" }
        if est < 600 { return "blitz" }
        return "rapid"
    }

    nonisolated static func date(from h: [String: String]) -> Date? {
        let day = h["UTCDate"] ?? h["EndDate"] ?? h["Date"]
        guard let day, !day.contains("?") else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        if let t = h["UTCTime"] ?? h["EndTime"], !t.contains("?") {
            f.dateFormat = "yyyy.MM.dd HH:mm:ss"
            if let d = f.date(from: "\(day) \(t.prefix(8))") { return d }
        }
        f.dateFormat = "yyyy.MM.dd"
        return f.date(from: day)
    }

    /// FNV-1a, stable across launches (unlike `hashValue`).
    nonisolated static func stableHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 36)
    }
}
