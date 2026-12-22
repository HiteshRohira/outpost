import Foundation

/// What people really play in the opening, counted from Lichess games and graded by Stockfish.
/// Built by tools/openings/build.py, which also documents the file layout.
struct OpeningData {
    /// Lichess ratings. Must match FLOORS in tools/openings/counter.
    static let bandFloors = [0, 1100, 1300, 1500, 1700, 2000]

    struct Reply: Hashable {
        let move: Move
        /// Share of games at each rating band, 0...1.
        let shares: [Double]
        /// Winning chances given up compared with the best move, in percentage points.
        let drop: Double
        /// How well the move does in practice for the side playing it, 0...100.
        let score: Double
    }

    struct Entry {
        /// Winning chances of the side to move, 0...100, with best play.
        let win: Double
        /// Roughly how many games reached this position at each rating band.
        let games: [Double]
        let replies: [Reply]
    }

    static let shared: OpeningData? = {
        guard let url = Bundle.main.url(forResource: "openings", withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return OpeningData(data)
    }()

    private let data: Data
    let positionCount: Int
    let moveCount: Int
    private let bands: Int
    private var firstAt: Int { 16 + positionCount * 8 }
    private var infoAt: Int { firstAt + positionCount * 4 }
    private var movesAt: Int { infoAt + positionCount * infoSize }
    private var infoSize: Int { bands + 2 }
    private var moveSize: Int { bands + 4 }

    init?(_ raw: Data) {
        let raw = raw.startIndex == 0 ? raw : Data(raw)
        guard raw.count >= 16, raw.prefix(4) == Data("OPN2".utf8), Int(raw[4]) == Self.bandFloors.count else { return nil }
        data = raw
        bands = Int(raw[4])
        positionCount = Int(Self.read(UInt32.self, raw, 8))
        moveCount = Int(Self.read(UInt32.self, raw, 12))
        guard raw.count == movesAt + moveCount * moveSize else { return nil }
    }

    private static func read<T: FixedWidthInteger>(_: T.Type, _ d: Data, _ at: Int) -> T {
        T(littleEndian: d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: T.self) })
    }

    static func bandIndex(_ rating: Int) -> Int { bandFloors.lastIndex { rating >= $0 } ?? 0 }

    /// FNV-1a of "pieces turn castling", the same as key() in build.py.
    static func key(for p: Position) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in p.fen.split(separator: " ").prefix(3).joined(separator: " ").utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }

    func entry(for p: Position) -> Entry? {
        let wanted = Self.key(for: p)
        var lo = 0, hi = positionCount
        while lo < hi {
            let mid = (lo + hi) / 2
            if Self.read(UInt64.self, data, 16 + mid * 8) < wanted { lo = mid + 1 } else { hi = mid }
        }
        guard lo < positionCount, Self.read(UInt64.self, data, 16 + lo * 8) == wanted else { return nil }
        let info = infoAt + lo * infoSize
        let first = Int(Self.read(UInt32.self, data, firstAt + lo * 4))
        let count = Int(data[info + bands + 1])
        guard first + count <= moveCount else { return nil }
        let legal = Set(p.legalMoves)
        let replies: [Reply] = (0..<count).compactMap { i in
            let at = movesAt + (first + i) * moveSize
            let m = Self.read(UInt16.self, data, at)
            let kinds: [PieceKind?] = [nil, .knight, .bishop, .rook, .queen]
            let promotion = Int(m >> 12)
            guard promotion < kinds.count else { return nil }
            let move = Move(from: Square.all[Int(m & 63)], to: Square.all[Int(m >> 6 & 63)], promotion: kinds[promotion])
            // Also rejects the odd key clash and en passant rights that no longer apply.
            guard legal.contains(move) else { return nil }
            return Reply(move: move, shares: (0..<bands).map { Double(data[at + 2 + $0]) / 255 },
                         drop: Double(data[at + 2 + bands]) / 2, score: Double(data[at + 3 + bands]))
        }
        guard !replies.isEmpty else { return nil }
        return Entry(win: Double(data[info]) / 2,
                     games: (0..<bands).map { pow(2, Double(data[info + 1 + $0]) / 8) - 1 }, replies: replies)
    }
}

extension OpeningData.Entry {
    /// How often each reply is played around `rating`, most common first, leaning on neighboring
    /// rating bands when the exact one has few games. Nil when too few games got here to say.
    func popularity(at rating: Int, minimumGames: Double = 12) -> [(reply: OpeningData.Reply, share: Double)]? {
        let own = OpeningData.bandIndex(rating)
        let weights = games.indices.map { b in games[b] * [1.0, 0.25, 0.05][min(2, abs(b - own))] }
        let total = weights.reduce(0, +)
        guard total >= minimumGames else { return nil }
        let scored = replies.map { r in (reply: r, share: zip(r.shares, weights).reduce(0) { $0 + $1.0 * $1.1 } / total) }
        return scored.sorted { $0.share > $1.share }
    }
}
