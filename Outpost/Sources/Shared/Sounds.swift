import AVFoundation

/// The Marble sound set (marble pieces on a felt board), rendered from the sound lab in design/sounds.
enum SoundEffect: String, CaseIterable {
    case move, capture, castle, check, promotion, illegal, start, checkmate, draw, correct, wrong, solved

    /// Piece-on-board sounds get a slight random pitch so repeated moves don't sound mechanical.
    var isPhysical: Bool { [.move, .capture, .castle, .promotion].contains(self) }
}

enum Sounds {
    static var enabled = true

    /// A few players per sound so quick moves can overlap instead of cutting each other off.
    private static var pools: [SoundEffect: [AVAudioPlayer]] = [:]
    private static var next: [SoundEffect: Int] = [:]
    private static var prepared = false
    private static let voices = 3

    /// Loads every sound once. Ambient: respects the silent switch and mixes with music.
    static func prepare() {
        guard !prepared else { return }
        prepared = true
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        for s in SoundEffect.allCases {
            guard let url = Bundle.main.url(forResource: s.rawValue, withExtension: "caf") else { continue }
            pools[s] = (0..<voices).compactMap { _ in
                guard let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
                p.enableRate = s.isPhysical
                p.prepareToPlay()
                return p
            }
        }
    }

    /// Plays `effect`, optionally `delay` seconds from now (scheduled on the audio clock, not a timer).
    static func play(_ effect: SoundEffect, after delay: TimeInterval = 0) {
        guard enabled else { return }
        prepare()
        guard let pool = pools[effect], !pool.isEmpty else { return }
        let i = next[effect, default: 0]
        next[effect] = (i + 1) % pool.count
        let p = pool[i]
        p.stop()
        p.currentTime = 0
        if effect.isPhysical { p.rate = Float.random(in: 0.97...1.03) }
        if delay > 0 { p.play(atTime: p.deviceCurrentTime + delay) } else { p.play() }
    }

    /// The sound for a move itself: promotion, castle, capture or a plain move.
    static func moveEffect(_ m: Move, in before: Position) -> SoundEffect {
        if m.promotion != nil { return .promotion }
        if before.isCastling(m) { return .castle }
        if before.isCapture(m) { return .capture }
        return .move
    }

    /// The move sound plus what the move leads to (check, mate or a drawn position), layered like the lab.
    static func playMove(_ m: Move, from before: Position, to after: Position) {
        play(moveEffect(m, in: before))
        if after.isCheckmate { play(.checkmate, after: 0.3) }
        else if after.isInCheck { play(.check, after: 0.07) }
        else if after.legalMoves.isEmpty || after.hasInsufficientMaterial { play(.draw, after: 0.3) }
    }
}
