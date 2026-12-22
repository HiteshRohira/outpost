import CoreML
import Foundation

/// On-device Maia-2 (rapid): predicts the move a human of a given rating would play.
/// Spec: board is always encoded from the mover's side (Black-to-move positions are mirrored),
/// Elo is bucketed, and moves are sampled from the legal-masked policy, not argmaxed.
actor MaiaEngine {
    static let shared = MaiaEngine()

    struct Prediction {
        /// Legal moves with their probabilities, most likely first.
        let moves: [(move: Move, probability: Double)]
        /// Win probability for the side to move (draws count as half).
        let moverWinProbability: Double
    }

    private var model: MLModel?
    private var vocabulary: [String: Int] = [:]
    private var loadFailed = false

    /// True when the compiled model ships in the app bundle (it is rebuilt locally by tools/convert_maia2.py).
    nonisolated static var isBundled: Bool {
        Bundle.main.url(forResource: "Maia2Rapid", withExtension: "mlmodelc") != nil
    }

    /// Loads the model and vocabulary once. Returns false when they are missing from the bundle.
    @discardableResult
    func load() -> Bool {
        if model != nil { return true }
        if loadFailed { return false }
        guard let modelURL = Bundle.main.url(forResource: "Maia2Rapid", withExtension: "mlmodelc"),
              let vocabURL = Bundle.main.url(forResource: "maia2_moves", withExtension: "json") else {
            loadFailed = true
            return false
        }
        return load(modelURL: modelURL, vocabURL: vocabURL)
    }

    /// Loads from explicit locations (used by the bundle loader and by offline parity tests).
    @discardableResult
    func load(modelURL: URL, vocabURL: URL) -> Bool {
        if model != nil { return true }
        guard let data = try? Data(contentsOf: vocabURL),
              let list = try? JSONDecoder().decode([String].self, from: data) else {
            loadFailed = true
            return false
        }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        guard let m = try? MLModel(contentsOf: modelURL, configuration: config) else {
            loadFailed = true
            return false
        }
        model = m
        vocabulary = Dictionary(uniqueKeysWithValues: list.enumerated().map { ($1, $0) })
        return true
    }

    /// Human move distribution for `position`, where the side to move plays at `moverElo`
    /// against an opponent rated `opponentElo`.
    func predict(_ position: Position, moverElo: Int, opponentElo: Int) -> Prediction? {
        guard load(), let model else { return nil }
        let legal = position.legalMoves
        guard !legal.isEmpty else { return nil }
        let mirrored = position.turn == .black

        guard let board = try? MLMultiArray(shape: [1, 18, 8, 8], dataType: .float32),
              let eloSelf = try? MLMultiArray(shape: [1], dataType: .int32),
              let eloOppo = try? MLMultiArray(shape: [1], dataType: .int32) else { return nil }
        Self.encode(position, mirrored: mirrored, into: board)
        eloSelf[0] = NSNumber(value: Self.eloBucket(moverElo))
        eloOppo[0] = NSNumber(value: Self.eloBucket(opponentElo))

        guard let input = try? MLDictionaryFeatureProvider(dictionary: [
            "board": MLFeatureValue(multiArray: board),
            "elo_self": MLFeatureValue(multiArray: eloSelf),
            "elo_oppo": MLFeatureValue(multiArray: eloOppo),
        ]),
              let out = try? model.prediction(from: input),
              let logits = out.featureValue(for: "policy_logits")?.multiArrayValue else { return nil }

        // Masked softmax over legal moves only, in Double.
        var scored: [(Move, Double)] = []
        for m in legal {
            let key = mirrored ? Self.mirror(m).uci : m.uci
            guard let i = vocabulary[key] else { continue }
            scored.append((m, logits[i].doubleValue))
        }
        guard let maxLogit = scored.map(\.1).max() else { return nil }
        let exps = scored.map { ($0.0, exp($0.1 - maxLogit)) }
        let sum = exps.reduce(0) { $0 + $1.1 }
        let probs = exps.map { (move: $0.0, probability: $0.1 / sum) }.sorted { $0.probability > $1.probability }

        let valueLogit = out.featureValue(for: "value_logit")?.multiArrayValue?[0].doubleValue ?? 0
        let win = min(1, max(0, valueLogit / 2 + 0.5))
        return Prediction(moves: probs, moverWinProbability: win)
    }

    /// Samples a human-like move. Nucleus sampling (top-p) trims freak one-in-a-hundred moves
    /// while keeping the natural spread of human choices at that rating.
    func chooseMove(_ position: Position, moverElo: Int, opponentElo: Int, topP: Double = 0.95) -> Move? {
        guard let p = predict(position, moverElo: moverElo, opponentElo: opponentElo) else { return nil }
        var nucleus: [(move: Move, probability: Double)] = []
        var mass = 0.0
        for item in p.moves {
            nucleus.append(item)
            mass += item.probability
            if mass >= topP { break }
        }
        var r = Double.random(in: 0..<mass)
        for item in nucleus {
            r -= item.probability
            if r < 0 { return item.move }
        }
        return nucleus.first?.move
    }

    /// The partner's next move: real games while the opening is a common one, then Maia.
    func reply(in position: Position, ply: Int, elo: Int, opponentElo: Int, style: OpeningPartner.Style,
               mistakeMade: Bool) async -> OpeningPartner.Choice? {
        if let c = OpeningPartner.choose(position, rating: elo, style: style, mistakeMade: mistakeMade) { return c }
        if ply < OpeningPartner.maiaBlindPlies, let p = predict(position, moverElo: elo, opponentElo: opponentElo) {
            let lines = await StockfishService.shared.analyse(position, depth: 8, multipv: 8, maxMillis: 600)
            let best = lines.map { $0.eval.win(for: position.turn) }.max() ?? 50
            var drops: [Move: Double] = [:]
            for l in lines { if let m = l.move.flatMap({ Move(uci: $0) }) { drops[m] = best - l.eval.win(for: position.turn) } }
            if !drops.isEmpty {
                let weighed = OpeningPartner.reweigh(p.moves, drops: drops)
                var r = Double.random(in: 0..<1) * weighed.reduce(0) { $0 + $1.weight }
                for w in weighed {
                    r -= w.weight
                    if r < 0 { return .init(move: w.move, isMistake: false) }
                }
            }
        }
        return chooseMove(position, moverElo: elo, opponentElo: opponentElo).map { .init(move: $0, isMistake: false) }
    }

    // MARK: Encoding

    static func eloBucket(_ elo: Int) -> Int32 {
        if elo < 1100 { return 0 }
        if elo >= 2000 { return 10 }
        return Int32((elo - 1100) / 100 + 1)
    }

    private static func kindIndex(_ k: PieceKind) -> Int {
        switch k {
        case .pawn: 0
        case .knight: 1
        case .bishop: 2
        case .rook: 3
        case .queen: 4
        case .king: 5
        }
    }

    static func mirror(_ sq: Square) -> Square { Square(file: sq.file, rank: 7 - sq.rank)! }

    static func mirror(_ m: Move) -> Move {
        Move(from: mirror(m.from), to: mirror(m.to), promotion: m.promotion)
    }

    /// Fills the [1,18,8,8] tensor (flat order channel, row = rank, col = file) from the mover's side.
    static func encode(_ position: Position, mirrored: Bool, into array: MLMultiArray) {
        let count = 18 * 64
        let ptr = array.dataPointer.bindMemory(to: Float32.self, capacity: count)
        ptr.initialize(repeating: 0, count: count)

        let mover: PieceColor = mirrored ? .black : .white
        for sq in Square.all {
            guard let p = position[sq] else { continue }
            let target = mirrored ? mirror(sq) : sq
            let channel = (p.color == mover ? 0 : 6) + kindIndex(p.kind)
            ptr[channel * 64 + target.index] = 1
        }

        let c = position.castling
        let flags: [Bool] = [
            true, // side to move is "White" after mirroring
            mirrored ? c.blackKing : c.whiteKing,
            mirrored ? c.blackQueen : c.whiteQueen,
            mirrored ? c.whiteKing : c.blackKing,
            mirrored ? c.whiteQueen : c.blackQueen,
        ]
        for (offset, on) in flags.enumerated() where on {
            let base = (12 + offset) * 64
            for i in 0..<64 { ptr[base + i] = 1 }
        }

        if let ep = position.enPassant {
            let target = mirrored ? mirror(ep) : ep
            ptr[17 * 64 + target.index] = 1
        }
    }
}
