import Foundation

/// The openings you can choose from: broad ones, the way people say "I play the French". Finer variations
/// come up by themselves, because the partner's replies are the ones people really play.
/// Every line here needs its positions in openings.bin: add its root to STUDIED in tools/openings/build.py too.
extension OpeningCourse {
    static let all: [OpeningCourse] = [
        // MARK: White
        OpeningCourse(
            id: "london", name: "London System", side: .white, symbol: "square.stack.3d.up",
            tagline: "The same solid setup against almost anything Black does.",
            ideas: [
                "Start with the d-pawn, then bring the bishop to f4 before a pawn on e3 shuts it in.",
                "Pawns on d4, e3 and c3 form a wall that is hard to break.",
                "Knights go to f3 and d2, the other bishop to d3. Castle, then put a knight on e5 or push e4.",
            ],
            mainLine: "d4 d5 Bf4 Nf6 e3 c5 c3 Nc6 Nd2 e6 Ngf3 Bd6 Bg3 O-O Bd3",
            setup: ["d2d4", "c1f4", "e2e3", "g1f3", "c2c3", "b1d2", "f1d3", "f4g3", "e1g1"],
            defining: ["d2d4", "c1f4"], excluded: ["c2c4"]),
        OpeningCourse(
            id: "italian", name: "Italian Game", side: .white, symbol: "scope",
            tagline: "Quick, natural development with the bishop aimed at f7.",
            ideas: [
                "Take the center with e4, bring the knight to f3, then the bishop to c4, where it eyes f7.",
                "Castle early. Pawns on c3 and d3 keep the center safe and prepare d4.",
                "Bring the rook to e1 and the other knight to d2, then push d4 when it is well supported.",
            ],
            mainLine: "e4 e5 Nf3 Nc6 Bc4 Bc5 c3 Nf6 d3 d6 O-O O-O Re1 a6 Nbd2",
            partnerStart: ["e7e5", "b8c6"],
            setup: ["e2e4", "g1f3", "f1c4", "e1g1", "c2c3", "d2d3", "f1e1", "b1d2", "h2h3", "c4b3", "d2d4"],
            defining: ["e2e4", "g1f3", "f1c4"], within: 3),
        OpeningCourse(
            id: "ruylopez", name: "Ruy Lopez", side: .white, symbol: "building.columns",
            tagline: "The classic, also called the Spanish: slow, lasting pressure on the center.",
            ideas: [
                "The bishop goes to b5 to bother the knight that guards e5.",
                "If a pawn chases it, drop back to a4 and later b3. It is still doing its job there.",
                "Castle, put the rook on e1, play c3, and only then push d4.",
            ],
            mainLine: "e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Re1 b5 Bb3 d6 c3 O-O h3",
            partnerStart: ["e7e5", "b8c6"],
            setup: ["e2e4", "g1f3", "f1b5", "b5a4", "e1g1", "f1e1", "a4b3", "c2c3", "h2h3", "d2d4", "d2d3"],
            defining: ["e2e4", "g1f3", "f1b5"], within: 3),
        OpeningCourse(
            id: "scotch", name: "Scotch Game", side: .white, symbol: "bolt",
            tagline: "Opens the center on move three, before Black is settled.",
            ideas: [
                "Push d4 right away. When Black takes, take back with the knight.",
                "Your pieces get open lines, so develop fast: a knight to c3, a bishop to d3 or e3.",
                "Castle soon. An open center punishes whoever leaves the king there.",
            ],
            mainLine: "e4 e5 Nf3 Nc6 d4 exd4 Nxd4 Nf6 Nc3 Bb4 Nxc6 bxc6 Bd3 d5 exd5 cxd5 O-O O-O",
            partnerStart: ["e7e5", "b8c6"],
            setup: ["e2e4", "g1f3", "d2d4", "f3d4", "b1c3", "c1e3", "d4c6", "f1d3", "e4d5", "e1g1"],
            defining: ["e2e4", "g1f3", "d2d4"], within: 3),
        OpeningCourse(
            id: "vienna", name: "Vienna Game", side: .white, symbol: "flame",
            tagline: "Knight first, then f4: an attack that is easy to learn.",
            ideas: [
                "Bring the queen's knight out first, so the f-pawn stays free to move.",
                "If Black's knight comes to f6, strike with f4. Otherwise the bishop to c4 is a good move.",
                "Then the knight to f3, a pawn on d4 or d3, and castle toward the open f-file.",
            ],
            mainLine: "e4 e5 Nc3 Nf6 f4 d5 fxe5 Nxe4 Nf3 Be7 d4 O-O Bd3",
            partnerStart: ["e7e5"],
            setup: ["e2e4", "b1c3", "f2f4", "f4e5", "g1f3", "f1c4", "d2d4", "d2d3", "f1d3", "e1g1"],
            defining: ["e2e4", "b1c3"], within: 2),
        OpeningCourse(
            id: "queensgambit", name: "Queen's Gambit", side: .white, symbol: "crown",
            tagline: "Offers a side pawn to win the center. Rich and very sound.",
            ideas: [
                "Push the c-pawn next to the d-pawn to pull Black's d5 pawn away from the center.",
                "If Black takes on c4, you win the pawn back with your bishop after e3.",
                "Knights go to c3 and f3, the dark bishop comes out before e3, then castle.",
            ],
            mainLine: "d4 d5 c4 e6 Nc3 Nf6 Nf3 Be7 Bg5 O-O e3 h6 Bh4 b6",
            partnerStart: ["d7d5"],
            setup: ["d2d4", "c2c4", "b1c3", "g1f3", "c1g5", "c1f4", "e2e3", "g5h4", "f1c4", "f1d3", "c4d5", "e1g1"],
            defining: ["d2d4", "c2c4"], within: 2),
        OpeningCourse(
            id: "english", name: "English Opening", side: .white, symbol: "arrow.up.right",
            tagline: "Controls the center from the side. Calm and flexible.",
            ideas: [
                "The c-pawn guards d5 without showing where your center pawns will go.",
                "Knight to c3, then g3 and bishop to g2: both look at d5.",
                "Knight to f3, castle, and expand with d3, a rook to b1 and b4, or with d4.",
            ],
            mainLine: "c4 e5 Nc3 Nf6 g3 d5 cxd5 Nxd5 Bg2 Nb6 Nf3 Nc6 O-O Be7 d3 O-O",
            setup: ["c2c4", "b1c3", "g2g3", "f1g2", "c4d5", "g1f3", "e1g1", "d2d3", "a1b1", "d2d4"],
            defining: ["c2c4"], excluded: ["d2d4", "e2e4"], within: 2),

        // MARK: Black against 1. e4
        OpeningCourse(
            id: "carokann", name: "Caro-Kann", side: .black, symbol: "shield.lefthalf.filled",
            tagline: "A sturdy answer to 1. e4 that rarely gets you into early trouble.",
            ideas: [
                "The c-pawn steps to c6 so your d-pawn can take the center with support.",
                "Get the light bishop out to f5 or g4 before you play e6.",
                "Then develop with e6, Nd7 and Ngf6, and hit back at White's center with c5.",
            ],
            mainLine: "e4 c6 d4 d5 Nc3 dxe4 Nxe4 Bf5 Ng3 Bg6 h4 h6 Nf3 Nd7",
            partnerStart: ["e2e4"],
            setup: ["c7c6", "d7d5", "d5e4", "c8f5", "f5g6", "e7e6", "b8d7", "g8f6", "c6c5", "h7h6"],
            defining: ["c7c6", "d7d5"]),
        OpeningCourse(
            id: "french", name: "French Defense", side: .black, symbol: "lock.shield",
            tagline: "A tight pawn chain first, then a counterattack on the center.",
            ideas: [
                "The e-pawn goes to e6 so the d-pawn can challenge e4 on the next move.",
                "When White pushes to e5, hit the base of the pawn chain with c5.",
                "Knight to c6 and queen to b6 add pressure on d4. The light bishop often waits its turn.",
            ],
            mainLine: "e4 e6 d4 d5 e5 c5 c3 Nc6 Nf3 Qb6 Be2 cxd4 cxd4 Nh6 Nc3 Nf5",
            partnerStart: ["e2e4"],
            setup: ["e7e6", "d7d5", "c7c5", "b8c6", "d8b6", "c5d4", "g8h6", "h6f5", "e6d5", "g8f6", "f6d7", "f8d6", "f8e7", "e8g8"],
            defining: ["e7e6", "d7d5"], within: 3),
        OpeningCourse(
            id: "sicilian", name: "Sicilian Defense", side: .black, symbol: "tornado",
            tagline: "Fights for the win from move one. Sharp and very popular.",
            ideas: [
                "The c-pawn stops White from getting an easy center with d4.",
                "When White plays d4 anyway, trade your c-pawn for it. Now you have more center pawns and an open c-file.",
                "Develop with d6, knights to f6 and c6, and castle before you go for the attack.",
            ],
            mainLine: "e4 c5 Nf3 d6 d4 cxd4 Nxd4 Nf6 Nc3 a6 Be2 e5 Nb3 Be7 O-O O-O",
            partnerStart: ["e2e4"],
            setup: ["c7c5", "d7d6", "c5d4", "g8f6", "b8c6", "a7a6", "e7e5", "e7e6", "g7g6", "f8g7", "f8e7", "e8g8"],
            defining: ["c7c5"], within: 1),
        OpeningCourse(
            id: "kingspawn", name: "King's Pawn Game", side: .black, symbol: "equal.square",
            tagline: "Meets 1. e4 with 1…e5: an equal share of the center and easy development.",
            ideas: [
                "Match White's pawn with e5, then guard it with a knight on c6.",
                "Bring the other knight to f6, where it attacks e4, and the bishop to c5 or e7.",
                "Castle early, support e5 with d6, and look for the right moment to push d5.",
            ],
            mainLine: "e4 e5 Nf3 Nc6 Bc4 Nf6 d3 Bc5 c3 d6 O-O O-O",
            partnerStart: ["e2e4"],
            setup: ["e7e5", "b8c6", "g8f6", "f8c5", "f8e7", "d7d6", "e8g8", "a7a6", "e5d4", "b7b5", "d7d5", "c6a5"],
            defining: ["e7e5"], within: 1),
        OpeningCourse(
            id: "scandinavian", name: "Scandinavian Defense", side: .black, symbol: "arrow.left.arrow.right",
            tagline: "Challenges e4 at once, so there's little to memorize.",
            ideas: [
                "Hit the e-pawn with d5 on move one. When White takes, take back with the queen.",
                "White gains time on the queen, so put it on a5, where it is safe and useful.",
                "Knight to f6, bishop to f5, then c6 and e6 make a solid shell.",
            ],
            mainLine: "e4 d5 exd5 Qxd5 Nc3 Qa5 d4 Nf6 Nf3 c6 Bc4 Bf5 Bd2 e6",
            partnerStart: ["e2e4"],
            setup: ["d7d5", "d8d5", "d5a5", "g8f6", "c7c6", "c8f5", "c8g4", "e7e6", "b8d7", "f8e7", "f8b4"],
            defining: ["d7d5"], within: 1, goodWin: 40),
        OpeningCourse(
            id: "pirc", name: "Pirc Defense", side: .black, symbol: "mountain.2",
            tagline: "Lets White build a big center, then chips away at it.",
            ideas: [
                "Start with d6 and a knight on f6, which hits the e4 pawn.",
                "Then g6 and the bishop to g7, aimed at the center, and castle.",
                "Don't wait forever: strike back with e5 or c5 before White's center rolls forward.",
            ],
            mainLine: "e4 d6 d4 Nf6 Nc3 g6 Nf3 Bg7 Be2 O-O O-O c6",
            partnerStart: ["e2e4"],
            setup: ["d7d6", "g8f6", "g7g6", "f8g7", "e8g8", "c7c6", "e7e5", "c7c5", "b8c6", "c8g4", "b8d7"],
            defining: ["d7d6", "g8f6"], within: 3, goodWin: 40),

        // MARK: Black against 1. d4
        OpeningCourse(
            id: "qgd", name: "Queen's Gambit Declined", side: .black, symbol: "lock",
            tagline: "Holds the center with solid pawns and gives White nothing for free.",
            ideas: [
                "Hold d5 and support it with e6 instead of taking on c4.",
                "Knight to f6, bishop to e7, and castle. Everything has a natural square.",
                "Your light bishop is behind its pawns: free it with b6, or by taking on c4 and pushing c5.",
            ],
            mainLine: "d4 d5 c4 e6 Nc3 Nf6 Bg5 Be7 e3 O-O Nf3 h6 Bh4 b6",
            partnerStart: ["d2d4", "c2c4"],
            setup: ["d7d5", "e7e6", "g8f6", "f8e7", "e8g8", "h7h6", "b7b6", "e6d5", "b8d7", "c7c6", "c7c5", "d5c4"],
            defining: ["d7d5", "e7e6"], within: 3),
        OpeningCourse(
            id: "slav", name: "Slav Defense", side: .black, symbol: "link",
            tagline: "Guards d5 with the c-pawn, so your light bishop stays free.",
            ideas: [
                "Support d5 with c6. Unlike e6, that keeps the light bishop's path open.",
                "Knight to f6, then take on c4 when White can't win the pawn back at once.",
                "Put the bishop on f5 before you play e6, then develop and castle.",
            ],
            mainLine: "d4 d5 c4 c6 Nf3 Nf6 Nc3 dxc4 a4 Bf5 e3 e6 Bxc4 Bb4 O-O O-O",
            partnerStart: ["d2d4", "c2c4"],
            setup: ["d7d5", "c7c6", "g8f6", "d5c4", "c6d5", "c8f5", "e7e6", "f8b4", "b8c6", "b8d7", "f8d6", "e8g8"],
            defining: ["d7d5", "c7c6"], within: 3),
        OpeningCourse(
            id: "kingsindian", name: "King's Indian Defense", side: .black, symbol: "bolt.shield",
            tagline: "Castle first, let White have the center, then attack it.",
            ideas: [
                "Knight to f6, then g6 and the bishop to g7. Castle right after.",
                "Put a pawn on d6 so White's center can't push on to e5.",
                "Then strike with e5. If White closes the center with d5, your play is on the king's side.",
            ],
            mainLine: "d4 Nf6 c4 g6 Nc3 Bg7 e4 d6 Nf3 O-O Be2 e5 O-O Nc6 d5 Ne7",
            partnerStart: ["d2d4", "c2c4"],
            setup: ["g8f6", "g7g6", "f8g7", "d7d6", "e8g8", "e7e5", "b8c6", "c6e7", "b8d7", "c7c5"],
            defining: ["g8f6", "g7g6", "f8g7"], excluded: ["d7d5"], within: 4, goodWin: 40),
        OpeningCourse(
            id: "nimzoindian", name: "Nimzo-Indian Defense", side: .black, symbol: "pin",
            tagline: "Pins the knight on c3 to keep White out of the center.",
            ideas: [
                "Knight to f6 and e6, then the bishop to b4, which pins the knight on c3.",
                "That stops White from pushing e4. You may trade the bishop to give White doubled pawns.",
                "Castle, then challenge the center with d5 or c5.",
            ],
            mainLine: "d4 Nf6 c4 e6 Nc3 Bb4 e3 O-O Bd3 d5 Nf3 c5 O-O Nc6",
            partnerStart: ["d2d4", "c2c4", "b1c3"],
            setup: ["g8f6", "e7e6", "f8b4", "e8g8", "d7d5", "c7c5", "b8c6", "b4c3", "b7b6", "c8b7", "d5c4"],
            defining: ["g8f6", "e7e6", "f8b4"], within: 3),
        OpeningCourse(
            id: "dutch", name: "Dutch Defense", side: .black, symbol: "wind",
            tagline: "Grabs e4 with the f-pawn and heads for a king's side attack.",
            ideas: [
                "The f-pawn stops White from playing e4 and starts gaining space near White's king.",
                "It also loosens your own king, so bring the knight to f6 and castle quickly.",
                "With e6, bishop to e7 and d6, prepare to push e5.",
            ],
            mainLine: "d4 f5 g3 Nf6 Bg2 e6 Nf3 Be7 O-O O-O c4 d6",
            partnerStart: ["d2d4"],
            setup: ["f7f5", "g8f6", "e7e6", "f8e7", "e8g8", "d7d6", "d7d5", "g7g6", "f8g7", "c7c6"],
            defining: ["f7f5"], within: 1, goodWin: 40),
    ]

    static func course(_ id: String?) -> OpeningCourse? { all.first { $0.id == id } }

    /// The choices, grouped the way people decide: one opening with White and one with Black.
    static let groups: [(title: String, courses: [OpeningCourse])] = [
        ("With White", all.filter { $0.side == .white }),
        ("With Black, against 1. e4", all.filter { $0.side == .black && $0.partnerStart.first == "e2e4" }),
        ("With Black, against 1. d4", all.filter { $0.side == .black && $0.partnerStart.first == "d2d4" }),
    ]
}
