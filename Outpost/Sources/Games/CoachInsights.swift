import Foundation
import SwiftUI

// MARK: - Coach Insights models

struct PhaseSummary: Identifiable, Hashable {
    var id: GamePhase { phase }
    let phase: GamePhase
    let moveCount: Int
    let gamesReached: Int
    let averageAccuracy: Double
    let mistakes: Int
    let blunders: Int

    var errors: Int { mistakes + blunders }
    var errorsPerGame: Double { gamesReached > 0 ? Double(errors) / Double(gamesReached) : 0 }
}

struct OpeningReport: Identifiable, Hashable {
    var id: String { "\(color.rawValue)-\(name)" }
    let name: String
    let eco: String?
    let color: PieceColor
    let gamesCount: Int
    let wins: Int
    let draws: Int
    let losses: Int
    let openingAccuracy: Double
    let earlyErrors: Int
    /// Playable opening rehearsal puzzles from the user's own games in this opening.
    let practicePuzzles: [Puzzle]
}

struct BlindSpot: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let count: Int
    let symbol: String
    let tint: Color
    let recommendedUnitId: String?
    let openingToPractice: OpeningReport?
}

enum CoachRecommendationAction: Hashable {
    case openingPractice(OpeningReport)
    case learnUnit(String)
    case personalPuzzles
}

struct CoachRecommendation: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let cta: String
    let symbol: String
    let tint: Color
    let action: CoachRecommendationAction
}

struct CoachProfile {
    let analyzedCount: Int
    let phases: [PhaseSummary]
    let weakestPhase: GamePhase?
    let weakestTakeaway: String
    let whiteOpenings: [OpeningReport]
    let blackOpenings: [OpeningReport]
    let blindSpots: [BlindSpot]
    let mistakePuzzles: [Puzzle]
    let topRecommendation: CoachRecommendation?

    static let empty = CoachProfile(
        analyzedCount: 0,
        phases: [],
        weakestPhase: nil,
        weakestTakeaway: "",
        whiteOpenings: [],
        blackOpenings: [],
        blindSpots: [],
        mistakePuzzles: [],
        topRecommendation: nil
    )

    var allOpenings: [OpeningReport] {
        (whiteOpenings + blackOpenings).sorted {
            ($0.earlyErrors, $0.gamesCount, -$0.openingAccuracy) > ($1.earlyErrors, $1.gamesCount, -$1.openingAccuracy)
        }
    }
}

// MARK: - Aggregation engine

@MainActor
enum CoachInsightsEngine {
    /// Lightweight per-game cached digest so rebuilding the profile across many games stays instant.
    private struct DigestKey: Hashable {
        let gameId: String
        let userColor: PieceColor
        let depth: Int
        let keyMomentCount: Int
    }

    private struct OpeningCandidate {
        let puzzle: Puzzle
        let priority: Int // 3 = blunder, 2 = mistake, 1 = inaccuracy, 0 = turning point
        let drop: Double
        let endTime: Date
    }

    private struct GameDigest {
        let gameId: String
        let endTime: Date
        let userColor: PieceColor
        let result: GameResult
        let opening: OpeningMatch?
        /// Played on from another game, so it says nothing new about how you open.
        let isReplay: Bool
        let phaseStats: [GamePhase: PhaseStats]
        let motifs: [Motif]
        let endgameHadRooks: Bool
        let endgameHadAdvancedPawn: Bool
        let openingCandidates: [OpeningCandidate]
        let keyMomentPuzzles: [Puzzle]
    }

    private static var cache: [DigestKey: GameDigest] = [:]
    private static var memo: (key: Int, profile: CoachProfile)?

    static func build(from games: [ChessGame], userRating: Int, removed: Set<String> = []) -> CoachProfile {
        let analyzed = games.filter { $0.analysis != nil }
        guard !analyzed.isEmpty else { return .empty }

        let roundedRating = max(400, Int((Double(userRating) / 50.0).rounded() * 50.0))

        // Views rebuild often (e.g. on every batch-progress tick); skip work when inputs are unchanged.
        var hasher = Hasher()
        hasher.combine(roundedRating)
        hasher.combine(removed)
        for g in analyzed {
            hasher.combine(g.id)
            hasher.combine(g.userColor)
            hasher.combine(g.analysis?.depth)
            hasher.combine(g.analysis?.keyMoments.count)
        }
        let memoKey = hasher.finalize()
        if let memo, memo.key == memoKey { return memo.profile }
        let profile = assemble(analyzed: analyzed, roundedRating: roundedRating, removed: removed)
        memo = (memoKey, profile)
        return profile
    }

    private static func assemble(analyzed: [ChessGame], roundedRating: Int, removed: Set<String>) -> CoachProfile {
        var digests: [GameDigest] = []
        digests.reserveCapacity(analyzed.count)

        for game in analyzed {
            guard let analysis = game.analysis else { continue }
            let key = DigestKey(gameId: game.id, userColor: game.userColor, depth: analysis.depth,
                                keyMomentCount: analysis.keyMoments.count)
            if let hit = cache[key] {
                digests.append(hit)
                continue
            }
            if let digest = makeDigest(game: game, analysis: analysis, rating: roundedRating) {
                cache[key] = digest
                digests.append(digest)
            }
        }

        guard !digests.isEmpty else { return .empty }

        // 1. Phase aggregation
        var moveCounts: [GamePhase: Int] = [.opening: 0, .middlegame: 0, .endgame: 0]
        var gamesReached: [GamePhase: Int] = [.opening: 0, .middlegame: 0, .endgame: 0]
        var accSums: [GamePhase: Double] = [.opening: 0, .middlegame: 0, .endgame: 0]
        var mistakes: [GamePhase: Int] = [.opening: 0, .middlegame: 0, .endgame: 0]
        var blunders: [GamePhase: Int] = [.opening: 0, .middlegame: 0, .endgame: 0]

        for d in digests {
            for ph in GamePhase.allCases {
                let s = d.phaseStats[ph] ?? PhaseStats()
                if s.moveCount > 0 {
                    gamesReached[ph, default: 0] += 1
                    moveCounts[ph, default: 0] += s.moveCount
                    accSums[ph, default: 0] += s.accuracySum
                    mistakes[ph, default: 0] += s.mistakes
                    blunders[ph, default: 0] += s.blunders
                }
            }
        }

        let phaseSummaries: [PhaseSummary] = GamePhase.allCases.map { ph in
            let moves = moveCounts[ph, default: 0]
            let avg = moves > 0 ? accSums[ph, default: 0] / Double(moves) : 0
            return PhaseSummary(
                phase: ph,
                moveCount: moves,
                gamesReached: gamesReached[ph, default: 0],
                averageAccuracy: avg,
                mistakes: mistakes[ph, default: 0],
                blunders: blunders[ph, default: 0]
            )
        }

        let eligiblePhases = phaseSummaries.filter { $0.moveCount >= 3 }
        let weakestSummary = (eligiblePhases.isEmpty ? phaseSummaries.filter { $0.moveCount > 0 } : eligiblePhases)
            .min { a, b in
                if abs(a.averageAccuracy - b.averageAccuracy) > 1.5 {
                    return a.averageAccuracy < b.averageAccuracy
                }
                return a.errorsPerGame > b.errorsPerGame
            }
        // Only call out a phase when there's something to fix; clean, accurate play has no "focus".
        let weakestPhase = weakestSummary.flatMap { $0.errors == 0 && $0.averageAccuracy >= 85 ? nil : $0.phase }
        let takeaway = makeTakeaway(weakest: weakestSummary, all: phaseSummaries)

        // 2. Openings breakdown (White & Black)
        let whiteOpenings = buildOpeningReports(from: digests, color: .white)
        let blackOpenings = buildOpeningReports(from: digests, color: .black)

        // 3. Collect all key-moment puzzles across analyzed games (newest first, deduplicated)
        var seenMistakeIds = Set<String>()
        var mistakePuzzles: [Puzzle] = []
        for d in digests.sorted(by: { $0.endTime > $1.endTime }) {
            for p in d.keyMomentPuzzles where !removed.contains(p.id) && seenMistakeIds.insert(p.id).inserted {
                mistakePuzzles.append(p)
            }
        }

        // 4. Recurring blind spots (missed motifs + phase weaknesses)
        let blindSpots = buildBlindSpots(
            digests: digests,
            phases: phaseSummaries,
            weakestPhase: weakestPhase,
            openings: whiteOpenings + blackOpenings
        )

        // 5. Top actionable recommendation
        let topRec = buildTopRecommendation(
            weakestPhase: weakestPhase,
            phases: phaseSummaries,
            openings: whiteOpenings + blackOpenings,
            blindSpots: blindSpots,
            mistakePuzzles: mistakePuzzles
        )

        return CoachProfile(
            analyzedCount: digests.count,
            phases: phaseSummaries,
            weakestPhase: weakestPhase,
            weakestTakeaway: takeaway,
            whiteOpenings: whiteOpenings,
            blackOpenings: blackOpenings,
            blindSpots: blindSpots,
            mistakePuzzles: mistakePuzzles,
            topRecommendation: topRec
        )
    }

    // MARK: - Per-game digest

    private static func makeDigest(game: ChessGame, analysis: GameAnalysis, rating: Int) -> GameDigest? {
        guard let pgn = game.parsed, !pgn.moves.isEmpty, analysis.fits(moves: pgn.moves) else { return nil }
        let positions = pgn.positions
        let moves = pgn.moves
        let opening = OpeningBook.detect(pgn: pgn)
        let bookPlies = opening?.bookPlyCount ?? 0
        // A game played on from an earlier one repeats its first moves; count only the new ones.
        let from = game.fromPly ?? 0
        let keyMoments = analysis.keyMoments.filter { $0.ply >= from }

        let stats = PhaseAnalyzer.stats(
            moves: moves,
            positions: positions,
            analysis: analysis,
            userColor: game.userColor,
            bookPlyCount: bookPlies,
            fromPly: from
        )

        let motifs = keyMoments.map(\.motif)

        // Inspect endgame error positions to pick the most relevant endgame curriculum unit.
        var endgameHadRooks = false
        var endgameHadAdvancedPawn = false
        let phases = PhaseAnalyzer.phases(positions: positions, moveCount: moves.count, bookPlyCount: bookPlies)

        for i in 0..<moves.count where i >= from && positions[i].turn == game.userColor && phases[i] == .endgame {
            if analysis.classes[i].isError {
                let pos = positions[i]
                if pos.board.contains(where: { $0?.kind == .rook }) {
                    endgameHadRooks = true
                }
                for sq in Square.all {
                    if let p = pos[sq], p.kind == .pawn {
                        if (p.color == .white && sq.rank >= 5) || (p.color == .black && sq.rank <= 2) {
                            endgameHadAdvancedPawn = true
                        }
                    }
                }
            }
        }

        // Opening practice candidates from this game
        let momentByPly = Dictionary(uniqueKeysWithValues: keyMoments.map { ($0.ply, $0) })
        var openingCandidates: [OpeningCandidate] = []
        for ply in 0..<moves.count where ply >= from && phases[ply] == .opening && positions[ply].turn == game.userColor {
            guard ply < analysis.best.count, let bestUCI = analysis.best[ply],
                  let bestMove = Move(uci: bestUCI), positions[ply].isLegal(bestMove) else { continue }
            let cls = analysis.classes[ply]
            let before = analysis.evals[ply].win(for: game.userColor)
            let after = ply + 1 < analysis.evals.count ? analysis.evals[ply + 1].win(for: game.userColor) : before
            let drop = max(0, before - after)

            let priority: Int
            if cls == .blunder { priority = 3 }
            else if cls == .mistake { priority = 2 }
            else if cls == .inaccuracy { priority = 1 }
            else if ply >= max(2, bookPlies - 2) && ply <= 16 { priority = 0 }
            else { continue }

            let puzzle: Puzzle?
            if let km = momentByPly[ply] {
                puzzle = PersonalPuzzle.make(from: km, game: game, positions: positions, moves: moves, rating: rating)
            } else {
                let id = "open-\(game.id)-\(ply)"
                // At a turning point that wasn't an error, the move actually played was fine too.
                let playedWasFine = priority == 0 && moves[ply].uci != bestUCI ? [moves[ply].uci] : []
                if ply >= 1 {
                    puzzle = Puzzle(id: id, fen: positions[ply - 1].fen, moves: [moves[ply - 1].uci, bestUCI],
                                    rating: rating, themes: [], hasSetupMove: true, alternatives: playedWasFine)
                } else {
                    puzzle = Puzzle(id: id, fen: positions[ply].fen, moves: [bestUCI],
                                    rating: rating, themes: [], hasSetupMove: false, alternatives: playedWasFine)
                }
            }
            if let puzzle {
                openingCandidates.append(OpeningCandidate(puzzle: puzzle, priority: priority, drop: drop, endTime: game.endTime))
            }
        }

        // Key-moment puzzles for personal mistake drills
        let kmPuzzles = keyMoments.compactMap {
            PersonalPuzzle.make(from: $0, game: game, positions: positions, moves: moves, rating: rating)
        }

        return GameDigest(
            gameId: game.id,
            endTime: game.endTime,
            userColor: game.userColor,
            result: game.result,
            opening: opening,
            isReplay: game.fromPly != nil,
            phaseStats: stats,
            motifs: motifs,
            endgameHadRooks: endgameHadRooks,
            endgameHadAdvancedPawn: endgameHadAdvancedPawn,
            openingCandidates: openingCandidates,
            keyMomentPuzzles: kmPuzzles
        )
    }

    // MARK: - Openings

    private static func buildOpeningReports(from digests: [GameDigest], color: PieceColor) -> [OpeningReport] {
        struct Bucket {
            var eco: String?
            var games = 0
            var wins = 0
            var draws = 0
            var losses = 0
            var accSum = 0.0
            var moveCount = 0
            var earlyErrors = 0
            var candidates: [OpeningCandidate] = []
        }

        var buckets: [String: Bucket] = [:]
        for d in digests where d.userColor == color && !d.isReplay {
            guard let opening = d.opening else { continue }
            var b = buckets[opening.name] ?? Bucket(eco: opening.eco)
            if b.eco == nil { b.eco = opening.eco }
            b.games += 1
            switch d.result {
            case .win: b.wins += 1
            case .draw: b.draws += 1
            case .loss: b.losses += 1
            case .unknown: break
            }
            if let opStats = d.phaseStats[.opening] {
                b.accSum += opStats.accuracySum
                b.moveCount += opStats.moveCount
                b.earlyErrors += opStats.errors
            }
            b.candidates.append(contentsOf: d.openingCandidates)
            buckets[opening.name] = b
        }

        return buckets.map { name, b in
            let sorted = b.candidates.sorted {
                if $0.priority != $1.priority { return $0.priority > $1.priority }
                if abs($0.drop - $1.drop) > 1.0 { return $0.drop > $1.drop }
                return $0.endTime > $1.endTime
            }
            // Prefer real mistakes/inaccuracies; only include non-error turning points if fewer than 3 errors exist.
            let errorOrInacc = sorted.filter { $0.priority >= 1 }
            let pool = errorOrInacc.count >= 3 ? errorOrInacc : sorted

            var seenFens = Set<String>()
            var puzzles: [Puzzle] = []
            for c in pool {
                guard seenFens.insert(c.puzzle.fen).inserted else { continue }
                puzzles.append(c.puzzle)
                if puzzles.count >= 8 { break }
            }

            let avgAcc = b.moveCount > 0 ? b.accSum / Double(b.moveCount) : 0
            return OpeningReport(
                name: name,
                eco: b.eco,
                color: color,
                gamesCount: b.games,
                wins: b.wins,
                draws: b.draws,
                losses: b.losses,
                openingAccuracy: avgAcc,
                earlyErrors: b.earlyErrors,
                practicePuzzles: puzzles
            )
        }
        .sorted {
            if $0.gamesCount != $1.gamesCount { return $0.gamesCount > $1.gamesCount }
            if $0.earlyErrors != $1.earlyErrors { return $0.earlyErrors > $1.earlyErrors }
            return $0.name < $1.name
        }
    }

    // MARK: - Blind spots & Takeaways

    private static func makeTakeaway(weakest: PhaseSummary?, all: [PhaseSummary]) -> String {
        guard let weakest else {
            return "Analyze more games to see where you gain and lose ground."
        }
        let acc = Int(weakest.averageAccuracy.rounded())
        if weakest.errors == 0 && acc >= 85 {
            return "Balanced play across all phases. Keep analyzing games to track sharper patterns."
        }
        switch weakest.phase {
        case .opening:
            return "Your biggest drops happen in the opening (\(acc)% avg). Rehearsing your first 10 moves will give you smoother positions."
        case .middlegame:
            return "Most slips show up in the middlegame (\(acc)% avg). Scanning for tactical threats before each move will help most."
        case .endgame:
            return "You lose the most ground in the endgame (\(acc)% avg). Sharpening king and rook technique will convert more wins."
        }
    }

    private static func buildBlindSpots(
        digests: [GameDigest],
        phases: [PhaseSummary],
        weakestPhase: GamePhase?,
        openings: [OpeningReport]
    ) -> [BlindSpot] {
        var spots: [BlindSpot] = []

        // 1. Tactical motifs missed in Key Moments
        var motifCounts: [Motif: Int] = [:]
        for d in digests {
            for m in d.motifs where m != .generic {
                let normalized: Motif = (m == .mate) ? .mateIn2 : m
                motifCounts[normalized, default: 0] += 1
            }
        }

        for (motif, count) in motifCounts.sorted(by: { $0.value > $1.value }) {
            guard let unit = motif.unit else { continue }
            let detail: String
            switch motif {
            case .hangingPiece:
                detail = "Missed \(count) undefended piece\(count == 1 ? "" : "s") in your games."
            case .fork:
                detail = "Missed \(count) double attack\(count == 1 ? "" : "s") or fork\(count == 1 ? "" : "s")."
            case .discoveredAttack:
                detail = "Missed \(count) discovered attack\(count == 1 ? "" : "s")."
            case .mateIn1:
                detail = "Missed \(count) checkmate\(count == 1 ? "" : "s") in one."
            case .mateIn2, .mate:
                detail = "Missed \(count) forced mating sequence\(count == 1 ? "" : "s")."
            case .generic:
                detail = "Missed tactical opportunity."
            }
            spots.append(BlindSpot(
                id: "motif-\(motif.rawValue)",
                title: unit.title,
                detail: detail,
                count: count,
                symbol: unit.symbol,
                tint: Theme.warning,
                recommendedUnitId: unit.id,
                openingToPractice: nil
            ))
        }

        // 2. Endgame phase errors -> Endgame curriculum unit
        if let eg = phases.first(where: { $0.phase == .endgame }), eg.errors > 0 {
            let rookGames = digests.filter(\.endgameHadRooks).count
            let pawnPromoGames = digests.filter(\.endgameHadAdvancedPawn).count
            let unitId: String
            if rookGames > 0 { unitId = "rookEndgame" }
            else if pawnPromoGames > 0 { unitId = "promotion" }
            else { unitId = "pawnEndgame" }
            let unit = Curriculum.unit(unitId)
            spots.append(BlindSpot(
                id: "phase-endgame",
                title: unit?.title ?? "Endgame technique",
                detail: "\(eg.errors) endgame mistake\(eg.errors == 1 ? "" : "s") (\(Int(eg.averageAccuracy.rounded()))% accuracy).",
                count: eg.errors,
                symbol: unit?.symbol ?? GamePhase.endgame.symbol,
                tint: weakestPhase == .endgame ? Theme.failure : Theme.warning,
                recommendedUnitId: unitId,
                openingToPractice: nil
            ))
        }

        // 3. Opening phase errors -> Opening practice
        if let op = phases.first(where: { $0.phase == .opening }), op.errors > 0,
           let topTroubled = openings.filter({ !$0.practicePuzzles.isEmpty }).max(by: {
               ($0.earlyErrors, -$0.openingAccuracy) < ($1.earlyErrors, -$1.openingAccuracy)
           }) {
            spots.append(BlindSpot(
                id: "phase-opening",
                title: "\(topTroubled.name) opening",
                detail: "\(op.errors) early-game mistake\(op.errors == 1 ? "" : "s") across your openings.",
                count: op.errors,
                symbol: "book",
                tint: weakestPhase == .opening ? Theme.failure : Theme.accent,
                recommendedUnitId: nil,
                openingToPractice: topTroubled
            ))
        }

        // 4. Fallback if user had middlegame errors but none matched specific tactical motifs
        if spots.isEmpty, let mg = phases.first(where: { $0.phase == .middlegame }), mg.errors > 0 {
            let unit = Curriculum.unit("quietMove")
            spots.append(BlindSpot(
                id: "phase-middlegame",
                title: unit?.title ?? "Middlegame defense",
                detail: "\(mg.errors) middlegame slip\(mg.errors == 1 ? "" : "s") across your analyzed games.",
                count: mg.errors,
                symbol: unit?.symbol ?? GamePhase.middlegame.symbol,
                tint: Theme.warning,
                recommendedUnitId: unit?.id,
                openingToPractice: nil
            ))
        }

        return Array(spots.sorted { $0.count > $1.count }.prefix(4))
    }

    private static func buildTopRecommendation(
        weakestPhase: GamePhase?,
        phases: [PhaseSummary],
        openings: [OpeningReport],
        blindSpots: [BlindSpot],
        mistakePuzzles: [Puzzle]
    ) -> CoachRecommendation? {
        // 1. Weakest phase is opening with troubled opening to rehearse
        if weakestPhase == .opening,
           let target = openings.filter({ $0.earlyErrors > 0 && !$0.practicePuzzles.isEmpty })
               .max(by: { ($0.earlyErrors, $0.gamesCount) < ($1.earlyErrors, $1.gamesCount) }) {
            return CoachRecommendation(
                id: "rec-opening-\(target.id)",
                title: "Practice \(target.name)",
                subtitle: "Your opening phase is your softest spot (\(target.earlyErrors) early slip\(target.earlyErrors == 1 ? "" : "s"))",
                cta: "Practice",
                symbol: "book",
                tint: Theme.accent,
                action: .openingPractice(target)
            )
        }

        // 2. Weakest phase is endgame with endgame errors
        if weakestPhase == .endgame,
           let egSpot = blindSpots.first(where: { $0.id == "phase-endgame" }),
           let unitId = egSpot.recommendedUnitId,
           let unit = Curriculum.unit(unitId) {
            return CoachRecommendation(
                id: "rec-endgame-\(unit.id)",
                title: unit.title,
                subtitle: egSpot.detail,
                cta: "Train",
                symbol: unit.symbol,
                tint: Theme.warning,
                action: .learnUnit(unit.id)
            )
        }

        // 3. Top recurring tactical blind spot
        if let topMotif = blindSpots.first(where: { $0.recommendedUnitId != nil && $0.count >= 2 }),
           let unitId = topMotif.recommendedUnitId,
           let unit = Curriculum.unit(unitId) {
            return CoachRecommendation(
                id: "rec-motif-\(unit.id)",
                title: unit.title,
                subtitle: topMotif.detail,
                cta: "Train",
                symbol: unit.symbol,
                tint: Theme.warning,
                action: .learnUnit(unit.id)
            )
        }

        // 4. Any recurring blind spot with a unit
        if let firstSpot = blindSpots.first, let unitId = firstSpot.recommendedUnitId,
           let unit = Curriculum.unit(unitId) {
            return CoachRecommendation(
                id: "rec-spot-\(unit.id)",
                title: unit.title,
                subtitle: firstSpot.detail,
                cta: "Train",
                symbol: unit.symbol,
                tint: firstSpot.tint,
                action: .learnUnit(unit.id)
            )
        }

        // 5. Personal mistakes from analyzed games
        if !mistakePuzzles.isEmpty {
            return CoachRecommendation(
                id: "rec-mistakes",
                title: "Review your mistakes",
                subtitle: "\(mistakePuzzles.count) key position\(mistakePuzzles.count == 1 ? "" : "s") from your analyzed games",
                cta: "Practice",
                symbol: "scope",
                tint: Theme.accent,
                action: .personalPuzzles
            )
        }

        // 6. Rehearse most-played opening
        if let fav = openings.first(where: { !$0.practicePuzzles.isEmpty }) {
            return CoachRecommendation(
                id: "rec-fav-\(fav.id)",
                title: "Rehearse \(fav.name)",
                subtitle: "Sharpen your lines from \(fav.gamesCount) analyzed game\(fav.gamesCount == 1 ? "" : "s")",
                cta: "Practice",
                symbol: "book",
                tint: Theme.accent,
                action: .openingPractice(fav)
            )
        }

        return nil
    }
}
