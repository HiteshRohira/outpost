import Foundation

struct OpeningMatch: Hashable, Codable {
    let name: String
    let eco: String?
    /// Number of half-moves matched in standard opening theory (0 if matched only from PGN headers).
    let bookPlyCount: Int
}

/// Offline chess opening recognizer matching longest UCI move prefixes,
/// enriched with PGN ECO / Opening / ECOUrl headers when present.
enum OpeningBook {
    private struct Entry {
        let eco: String
        let name: String
        let moves: [String]
        /// True for very broad 1-2 ply umbrellas that a PGN Opening/ECOUrl header can refine.
        let isGeneric: Bool

        init(_ eco: String, _ name: String, _ uci: String, generic: Bool = false) {
            self.eco = eco
            self.name = name
            self.moves = uci.split(separator: " ").map(String.init)
            self.isGeneric = generic
        }
    }

    /// Detects the opening for a parsed PGN game.
    static func detect(pgn: PGNGame) -> OpeningMatch? {
        guard pgn.startPosition == .start, !pgn.moves.isEmpty else {
            return headerFallback(headers: pgn.headers, moveCount: pgn.moves.count)
        }
        return detect(uciMoves: pgn.moves.map(\.uci), headers: pgn.headers)
    }

    static func detect(uciMoves: [String], headers: [String: String] = [:]) -> OpeningMatch? {
        var best: Entry?
        for entry in entries {
            let len = entry.moves.count
            guard len <= uciMoves.count else { continue }
            if let current = best, len <= current.moves.count { continue }
            var matched = true
            for i in 0..<len {
                if uciMoves[i] != entry.moves[i] { matched = false; break }
            }
            if matched { best = entry }
        }

        let headerOpening = headerName(from: headers)
        let headerECO = headers["ECO"].flatMap { $0.isEmpty || $0 == "?" ? nil : $0 }

        if let best {
            // If we only matched a generic 1-2 ply umbrella, prefer a richer PGN header name if available.
            if best.isGeneric, let richName = headerOpening, !richName.isEmpty {
                return OpeningMatch(name: richName, eco: headerECO ?? best.eco, bookPlyCount: best.moves.count)
            }
            return OpeningMatch(name: best.name, eco: best.eco, bookPlyCount: best.moves.count)
        }

        if let richName = headerOpening, !richName.isEmpty {
            return OpeningMatch(name: richName, eco: headerECO, bookPlyCount: 0)
        }
        return nil
    }

    private static func headerFallback(headers: [String: String], moveCount: Int) -> OpeningMatch? {
        guard let name = headerName(from: headers), !name.isEmpty else { return nil }
        let eco = headers["ECO"].flatMap { $0.isEmpty || $0 == "?" ? nil : $0 }
        return OpeningMatch(name: name, eco: eco, bookPlyCount: 0)
    }

    /// Extracts a clean opening name from PGN `Opening` or chess.com `ECOUrl` headers.
    private static func headerName(from headers: [String: String]) -> String? {
        if let raw = headers["Opening"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty, raw != "?" {
            return cleanOpeningTitle(raw)
        }
        if let urlStr = headers["ECOUrl"],
           let url = URL(string: urlStr) {
            let slug = url.lastPathComponent
            if !slug.isEmpty, slug != "openings" {
                let decoded = slug.removingPercentEncoding ?? slug
                let spaced = decoded.replacingOccurrences(of: "-", with: " ")
                return cleanOpeningTitle(spaced)
            }
        }
        return nil
    }

    private static func cleanOpeningTitle(_ raw: String) -> String {
        // Strip trailing move sequences like "Italian Game 1.e4 e5 2.Nf3..." or "...3.Bc4 Bc5"
        var s = raw
        if let range = s.range(of: #"\s+\d+\.+"#, options: .regularExpression) {
            s = String(s[..<range.lowerBound])
        }
        // Keep main opening + primary variation without long colon chains
        let parts = s.split(separator: ":").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if parts.count >= 2 {
            let main = parts[0]
            let sub = parts[1].split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            if !sub.isEmpty, main.count + sub.count < 36 {
                return "\(main): \(sub)"
            }
            return main
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Curated Opening Book (~110 common lines)

    private static let entries: [Entry] = [
        // 1. e4 umbrellas
        Entry("B00", "King's Pawn Opening", "e2e4", generic: true),
        Entry("C20", "King's Pawn Game", "e2e4 e7e5", generic: true),

        // Italian Game
        Entry("C50", "Italian Game", "e2e4 e7e5 g1f3 b8c6 f1c4"),
        Entry("C50", "Giuoco Piano", "e2e4 e7e5 g1f3 b8c6 f1c4 f8c5"),
        Entry("C53", "Giuoco Piano", "e2e4 e7e5 g1f3 b8c6 f1c4 f8c5 c2c3 g8f6 d2d4"),
        Entry("C50", "Giuoco Pianissimo", "e2e4 e7e5 g1f3 b8c6 f1c4 f8c5 c2c3 g8f6 d2d3"),
        Entry("C50", "Giuoco Pianissimo", "e2e4 e7e5 g1f3 b8c6 f1c4 f8c5 d2d3"),
        Entry("C51", "Evans Gambit", "e2e4 e7e5 g1f3 b8c6 f1c4 f8c5 b2b4"),
        Entry("C55", "Two Knights Defense", "e2e4 e7e5 g1f3 b8c6 f1c4 g8f6"),
        Entry("C57", "Fried Liver Attack", "e2e4 e7e5 g1f3 b8c6 f1c4 g8f6 f3g5 d7d5 e4d5 f6d5 g5f7"),
        Entry("C57", "Italian Knight Attack", "e2e4 e7e5 g1f3 b8c6 f1c4 g8f6 f3g5"),
        Entry("C50", "Hungarian Defense", "e2e4 e7e5 g1f3 b8c6 f1c4 f8e7"),

        // Ruy Lopez
        Entry("C60", "Ruy Lopez", "e2e4 e7e5 g1f3 b8c6 f1b5"),
        Entry("C70", "Ruy Lopez: Morphy Defense", "e2e4 e7e5 g1f3 b8c6 f1b5 a7a6"),
        Entry("C78", "Ruy Lopez: Closed", "e2e4 e7e5 g1f3 b8c6 f1b5 a7a6 b5a4 g8f6 e1g1 f8e7"),
        Entry("C80", "Ruy Lopez: Open", "e2e4 e7e5 g1f3 b8c6 f1b5 a7a6 b5a4 g8f6 e1g1 f6e4"),
        Entry("C68", "Ruy Lopez: Exchange", "e2e4 e7e5 g1f3 b8c6 f1b5 a7a6 b5c6"),
        Entry("C65", "Ruy Lopez: Berlin Defense", "e2e4 e7e5 g1f3 b8c6 f1b5 g8f6"),
        Entry("C64", "Ruy Lopez: Classical", "e2e4 e7e5 g1f3 b8c6 f1b5 f8c5"),
        Entry("C63", "Ruy Lopez: Schliemann", "e2e4 e7e5 g1f3 b8c6 f1b5 f7f5"),

        // Scotch, Four Knights & other 1.e4 e5
        Entry("C45", "Scotch Game", "e2e4 e7e5 g1f3 b8c6 d2d4"),
        Entry("C44", "Scotch Gambit", "e2e4 e7e5 g1f3 b8c6 d2d4 e5d4 f1c4"),
        Entry("C47", "Four Knights Game", "e2e4 e7e5 g1f3 b8c6 b1c3 g8f6"),
        Entry("C47", "Four Knights Scotch", "e2e4 e7e5 g1f3 b8c6 b1c3 g8f6 d2d4"),
        Entry("C48", "Four Knights Spanish", "e2e4 e7e5 g1f3 b8c6 b1c3 g8f6 f1b5"),
        Entry("C46", "Three Knights Opening", "e2e4 e7e5 g1f3 b8c6 b1c3"),
        Entry("C44", "Ponziani Opening", "e2e4 e7e5 g1f3 b8c6 c2c3"),
        Entry("C42", "Petrov's Defense", "e2e4 e7e5 g1f3 g8f6"),
        Entry("C42", "Stafford Gambit", "e2e4 e7e5 g1f3 g8f6 f3e5 b8c6"),
        Entry("C41", "Philidor Defense", "e2e4 e7e5 g1f3 d7d6"),
        Entry("C25", "Vienna Game", "e2e4 e7e5 b1c3"),
        Entry("C29", "Vienna Gambit", "e2e4 e7e5 b1c3 g8f6 f2f4"),
        Entry("C23", "Bishop's Opening", "e2e4 e7e5 f1c4"),
        Entry("C30", "King's Gambit", "e2e4 e7e5 f2f4"),
        Entry("C33", "King's Gambit Accepted", "e2e4 e7e5 f2f4 e5f4"),
        Entry("C31", "Falkbeer Countergambit", "e2e4 e7e5 f2f4 d7d5"),
        Entry("C21", "Center Game", "e2e4 e7e5 d2d4"),
        Entry("C21", "Danish Gambit", "e2e4 e7e5 d2d4 e5d4 c2c3"),
        Entry("C20", "Wayward Queen Attack", "e2e4 e7e5 d1h5"),
        Entry("C40", "Latvian Gambit", "e2e4 e7e5 g1f3 f7f5"),
        Entry("C40", "Elephant Gambit", "e2e4 e7e5 g1f3 d7d5"),

        // Sicilian Defense
        Entry("B20", "Sicilian Defense", "e2e4 c7c5"),
        Entry("B54", "Open Sicilian", "e2e4 c7c5 g1f3 d7d6 d2d4 c5d4 f3d4"),
        Entry("B90", "Sicilian Najdorf", "e2e4 c7c5 g1f3 d7d6 d2d4 c5d4 f3d4 g8f6 b1c3 a7a6"),
        Entry("B70", "Sicilian Dragon", "e2e4 c7c5 g1f3 d7d6 d2d4 c5d4 f3d4 g8f6 b1c3 g7g6"),
        Entry("B56", "Sicilian Classical", "e2e4 c7c5 g1f3 d7d6 d2d4 c5d4 f3d4 g8f6 b1c3 b8c6"),
        Entry("B80", "Sicilian Scheveningen", "e2e4 c7c5 g1f3 d7d6 d2d4 c5d4 f3d4 g8f6 b1c3 e7e6"),
        Entry("B35", "Sicilian Accelerated Dragon", "e2e4 c7c5 g1f3 b8c6 d2d4 c5d4 f3d4 g7g6"),
        Entry("B33", "Sicilian Sveshnikov", "e2e4 c7c5 g1f3 b8c6 d2d4 c5d4 f3d4 g8f6 b1c3 e7e5"),
        Entry("B42", "Sicilian Kan", "e2e4 c7c5 g1f3 e7e6 d2d4 c5d4 f3d4 a7a6"),
        Entry("B46", "Sicilian Taimanov", "e2e4 c7c5 g1f3 e7e6 d2d4 c5d4 f3d4 b8c6"),
        Entry("B22", "Sicilian Alapin", "e2e4 c7c5 c2c3"),
        Entry("B23", "Closed Sicilian", "e2e4 c7c5 b1c3"),
        Entry("B23", "Sicilian Grand Prix", "e2e4 c7c5 b1c3 b8c6 f2f4"),
        Entry("B30", "Sicilian Rossolimo", "e2e4 c7c5 g1f3 b8c6 f1b5"),
        Entry("B51", "Sicilian Moscow", "e2e4 c7c5 g1f3 d7d6 f1b5"),
        Entry("B21", "Smith-Morra Gambit", "e2e4 c7c5 d2d4 c5d4 c2c3"),
        Entry("B20", "Sicilian Bowdler Attack", "e2e4 c7c5 f1c4"),

        // French Defense
        Entry("C00", "French Defense", "e2e4 e7e6"),
        Entry("C02", "French Advance", "e2e4 e7e6 d2d4 d7d5 e4e5"),
        Entry("C01", "French Exchange", "e2e4 e7e6 d2d4 d7d5 e4d5"),
        Entry("C03", "French Tarrasch", "e2e4 e7e6 d2d4 d7d5 b1d2"),
        Entry("C15", "French Winawer", "e2e4 e7e6 d2d4 d7d5 b1c3 f8b4"),
        Entry("C11", "French Classical", "e2e4 e7e6 d2d4 d7d5 b1c3 g8f6"),

        // Caro-Kann Defense
        Entry("B10", "Caro-Kann Defense", "e2e4 c7c6"),
        Entry("B12", "Caro-Kann Advance", "e2e4 c7c6 d2d4 d7d5 e4e5"),
        Entry("B13", "Caro-Kann Exchange", "e2e4 c7c6 d2d4 d7d5 e4d5"),
        Entry("B18", "Caro-Kann Classical", "e2e4 c7c6 d2d4 d7d5 b1c3 d5e4 c3e4 c8f5"),
        Entry("B11", "Caro-Kann Two Knights", "e2e4 c7c6 b1c3 d7d5 g1f3"),
        Entry("B12", "Caro-Kann Fantasy", "e2e4 c7c6 d2d4 d7d5 f2f3"),

        // Other 1.e4 defenses
        Entry("B01", "Scandinavian Defense", "e2e4 d7d5"),
        Entry("B01", "Scandinavian Main Line", "e2e4 d7d5 e4d5 d8d5"),
        Entry("B01", "Scandinavian Modern", "e2e4 d7d5 e4d5 g8f6"),
        Entry("B07", "Pirc Defense", "e2e4 d7d6 d2d4 g8f6"),
        Entry("B07", "Pirc Defense", "e2e4 d7d6 d2d4 g8f6 b1c3 g7g6"),
        Entry("B06", "Modern Defense", "e2e4 g7g6"),
        Entry("B02", "Alekhine's Defense", "e2e4 g8f6"),
        Entry("B00", "Owen's Defense", "e2e4 b7b6"),
        Entry("B00", "Nimzowitsch Defense", "e2e4 b8c6"),

        // 1. d4 d5 — Queen's Gambit, London, Colle
        Entry("A40", "Queen's Pawn Opening", "d2d4", generic: true),
        Entry("D00", "Queen's Pawn Game", "d2d4 d7d5", generic: true),
        Entry("D06", "Queen's Gambit", "d2d4 d7d5 c2c4"),
        Entry("D30", "Queen's Gambit Declined", "d2d4 d7d5 c2c4 e7e6"),
        Entry("D20", "Queen's Gambit Accepted", "d2d4 d7d5 c2c4 d5c4"),
        Entry("D10", "Slav Defense", "d2d4 d7d5 c2c4 c7c6"),
        Entry("D43", "Semi-Slav Defense", "d2d4 d7d5 c2c4 c7c6 g1f3 g8f6 b1c3 e7e6"),
        Entry("D43", "Semi-Slav Defense", "d2d4 d7d5 c2c4 e7e6 b1c3 g8f6 g1f3 c7c6"),
        Entry("D08", "Albin Countergambit", "d2d4 d7d5 c2c4 e7e5"),
        Entry("D07", "Chigorin Defense", "d2d4 d7d5 c2c4 b8c6"),
        Entry("D32", "Tarrasch Defense", "d2d4 d7d5 c2c4 e7e6 b1c3 c7c5"),

        Entry("D02", "London System", "d2d4 d7d5 c1f4"),
        Entry("A45", "London System", "d2d4 g8f6 c1f4"),
        Entry("D02", "London System", "d2d4 d7d5 g1f3 g8f6 c1f4"),
        Entry("D02", "London System", "d2d4 g8f6 g1f3 d7d5 c1f4"),
        Entry("A46", "London System", "d2d4 g8f6 g1f3 e7e6 c1f4"),
        Entry("A48", "London System", "d2d4 g8f6 g1f3 g7g6 c1f4"),
        Entry("D02", "London System", "d2d4 d7d5 g1f3 e7e6 c1f4"),
        Entry("D02", "London System", "d2d4 d7d5 g1f3 c7c5 c1f4"),
        Entry("D01", "Jobava London", "d2d4 d7d5 b1c3 g8f6 c1f4"),
        Entry("A45", "Jobava London", "d2d4 g8f6 b1c3 d7d5 c1f4"),
        Entry("D05", "Colle System", "d2d4 d7d5 g1f3 g8f6 e2e3"),
        Entry("D04", "Colle System", "d2d4 d7d5 e2e3"),
        Entry("D00", "Blackmar-Diemer Gambit", "d2d4 d7d5 e2e4"),
        Entry("D00", "Stonewall Attack", "d2d4 d7d5 e2e3 g8f6 f1d3 c7c5 c2c3 b8c6 f2f4"),
        Entry("A46", "Torre Attack", "d2d4 g8f6 g1f3 e7e6 c1g5"),
        Entry("D03", "Torre Attack", "d2d4 d7d5 g1f3 g8f6 c1g5"),

        // 1. d4 Nf6 — Indian Defenses
        Entry("A45", "Indian Defense", "d2d4 g8f6", generic: true),
        Entry("A45", "Trompowsky Attack", "d2d4 g8f6 c1g5"),
        Entry("E60", "King's Indian Defense", "d2d4 g8f6 c2c4 g7g6"),
        Entry("E61", "King's Indian Defense", "d2d4 g8f6 c2c4 g7g6 b1c3 f8g7"),
        Entry("D80", "Grünfeld Defense", "d2d4 g8f6 c2c4 g7g6 b1c3 d7d5"),
        Entry("E20", "Nimzo-Indian Defense", "d2d4 g8f6 c2c4 e7e6 b1c3 f8b4"),
        Entry("E12", "Queen's Indian Defense", "d2d4 g8f6 c2c4 e7e6 g1f3 b7b6"),
        Entry("E11", "Bogo-Indian Defense", "d2d4 g8f6 c2c4 e7e6 g1f3 f8b4"),
        Entry("E00", "Catalan Opening", "d2d4 g8f6 c2c4 e7e6 g2g3"),
        Entry("E01", "Catalan Opening", "d2d4 d7d5 c2c4 e7e6 g2g3"),
        Entry("A60", "Benoni Defense", "d2d4 g8f6 c2c4 c7c5 d4d5"),
        Entry("A57", "Benko Gambit", "d2d4 g8f6 c2c4 c7c5 d4d5 b7b5"),
        Entry("A51", "Budapest Gambit", "d2d4 g8f6 c2c4 e7e5"),
        Entry("A53", "Old Indian Defense", "d2d4 g8f6 c2c4 d7d6"),

        // Other 1. d4 defenses
        Entry("A80", "Dutch Defense", "d2d4 f7f5"),
        Entry("A40", "Englund Gambit", "d2d4 e7e5"),
        Entry("A43", "Old Benoni", "d2d4 c7c5"),

        // Flank Openings
        Entry("A10", "English Opening", "c2c4"),
        Entry("A30", "Symmetrical English", "c2c4 c7c5"),
        Entry("A20", "English: Reversed Sicilian", "c2c4 e7e5"),
        Entry("A15", "English: Anglo-Indian", "c2c4 g8f6"),
        Entry("A04", "Réti Opening", "g1f3"),
        Entry("A09", "Réti Opening", "g1f3 d7d5"),
        Entry("A07", "King's Indian Attack", "g1f3 d7d5 g2g3"),
        Entry("A02", "Bird's Opening", "f2f4"),
        Entry("A01", "Larsen's Opening", "b2b3"),
        Entry("A06", "Nimzo-Larsen Attack", "g1f3 d7d5 b2b3"),
        Entry("A00", "King's Fianchetto", "g2g3"),
        Entry("A00", "Polish Opening", "b2b4"),
        Entry("A00", "Van't Kruijs Opening", "e2e3"),
        Entry("A00", "Dunst Opening", "b1c3"),
        Entry("A00", "Grob's Attack", "g2g4"),
    ]
}
