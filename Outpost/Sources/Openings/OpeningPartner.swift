import Foundation

/// Picks the sparring partner's opening moves from real games.
///
/// Maia-2 was trained without the first five moves of every game, so on its own it plays odd openings
/// (1...Nh6 and back again). Real games cover exactly that gap.
enum OpeningPartner {
    /// What the partner is trying to teach in this game.
    enum Style: String, Codable, CaseIterable {
        /// Whatever people at this rating usually play.
        case common
        /// The best replies people really choose.
        case strong
        /// Goes along normally, then makes one mistake that people often make here.
        case mistake
    }

    /// A move giving up this much (in winning chances) is a mistake worth punishing.
    static let mistakeDrop = 8.0
    /// How often a mistake game takes a chance to go wrong. Always taking the first one would repeat the same
    /// early mistake (3. d4 in half of all Caro-Kann games), so the first moves often pass. After that chances
    /// are rare enough to take every one.
    static func mistakeChance(move: Int) -> Double { move <= 3 ? 0.4 : 1 }
    /// Moves within this much of the best count as strong.
    static let strongDrop = 3.0
    /// Rarer than this and it's a slip of the mouse, not something to prepare for.
    static let realShare = 0.01

    struct Choice: Equatable {
        let move: Move
        let isMistake: Bool
    }

    /// Nil once the game leaves what people commonly play; Maia takes over from there.
    static func choose(_ position: Position, rating: Int, style: Style, mistakeMade: Bool = false,
                       data: OpeningData? = .shared, roll: () -> Double = { .random(in: 0..<1) }) -> Choice? {
        guard let entry = data?.entry(for: position), let all = entry.popularity(at: rating) else { return nil }
        let real = all.filter { $0.share >= realShare }
        guard !real.isEmpty else { return nil }

        switch style {
        case .common:
            return pick(real.map { ($0.reply, $0.share) }, roll())
        case .strong:
            let good = real.filter { $0.reply.drop <= strongDrop }
            // If everyone here goes wrong, play the best move anyway.
            return pick(good.isEmpty ? [(entry.replies.min { $0.drop < $1.drop }!, 1)] : good.map { ($0.reply, $0.share) }, roll())
        case .mistake:
            let mistakes = real.filter { $0.reply.drop >= mistakeDrop }
            // Not at the first chance every time, or every game would go wrong on the same move.
            if !mistakeMade, !mistakes.isEmpty, roll() < mistakeChance(move: position.fullmoveNumber) {
                // Mistakes that often work in practice are the ones most worth learning to punish.
                return pick(mistakes.map { ($0.reply, $0.share * ($0.reply.score >= 50 ? 2 : 1)) }, roll())
            }
            let sound = real.filter { $0.reply.drop < mistakeDrop }
            return pick((sound.isEmpty ? real : sound).map { ($0.reply, $0.share) }, roll())
        }
    }

    private static func pick(_ options: [(reply: OpeningData.Reply, weight: Double)], _ roll: Double) -> Choice? {
        var r = roll * options.reduce(0) { $0 + $1.weight }
        for o in options {
            r -= o.weight
            if r < 0 { return Choice(move: o.reply.move, isMistake: o.reply.drop >= mistakeDrop) }
        }
        return options.last.map { Choice(move: $0.reply.move, isMistake: $0.reply.drop >= mistakeDrop) }
    }

    /// Half-moves Maia never saw in training. Past the common lines but still inside these, its choices
    /// are weighed against Stockfish so it doesn't play nonsense.
    static let maiaBlindPlies = 10

    /// Scales Maia's move chances down by how much each move gives up (`drops`, in winning chances).
    static func reweigh(_ moves: [(move: Move, probability: Double)], drops: [Move: Double]) -> [(move: Move, weight: Double)] {
        // Moves outside Stockfish's list are at least as bad as the worst one on it.
        let worst = max(12, drops.values.max() ?? 0)
        return moves.map { ($0.move, $0.probability * exp(-(drops[$0.move] ?? worst) / 5)) }
    }
}
