import Foundation

struct LessonCard: Hashable {
    let title: String
    let body: String
}

struct Unit: Identifiable, Hashable {
    let id: String
    let stage: Int
    let title: String
    let subtitle: String
    let symbol: String
    /// Lichess theme keys whose puzzles train this unit. Empty for the rules unit.
    let themes: [String]
    /// Rating where a newcomer to this unit starts.
    let startRating: Int
    /// Rating at which the unit counts as expert-level (level 5).
    let expertRating: Int
    let cards: [LessonCard]
    /// Socratic prompts, broad to narrow, used as the first hints in a puzzle.
    let questions: [String]
    /// One-line takeaway shown on the unit page and in reviews.
    let keyIdea: String

    var isRulesUnit: Bool { themes.isEmpty }
}

struct Stage: Identifiable {
    let id: Int
    let title: String
    let subtitle: String
}

enum Curriculum {
    static let stages: [Stage] = [
        Stage(id: 0, title: "First steps", subtitle: "How the game works"),
        Stage(id: 1, title: "Winning material", subtitle: "Spot free pieces and simple mates"),
        Stage(id: 2, title: "Core tactics", subtitle: "Forks, pins and their friends"),
        Stage(id: 3, title: "Deeper tactics", subtitle: "Calculate two and three moves ahead"),
        Stage(id: 4, title: "Endgames", subtitle: "Convert your advantage"),
    ]

    static let units: [Unit] = [
        Unit(id: "rules", stage: 0, title: "How pieces move", subtitle: "Every piece, step by step", symbol: "figure.walk",
             themes: [], startRating: 400, expertRating: 400,
             cards: [
                LessonCard(title: "The goal", body: "Chess is won by checkmate: attacking the enemy king so it has no way to escape. Pieces are captured along the way, but the king itself is never taken."),
                LessonCard(title: "Taking turns", body: "White moves first. Each turn you move one piece. You capture by moving onto an enemy piece's square, which removes it from the board."),
             ],
             questions: [], keyIdea: "Every piece moves differently. Learn their paths and the board starts to make sense."),

        Unit(id: "mateIn1", stage: 1, title: "Checkmate in one", subtitle: "Finish the game in a single move", symbol: "crown",
             themes: ["mateIn1"], startRating: 500, expertRating: 1400,
             cards: [
                LessonCard(title: "Check and checkmate", body: "A check attacks the king. The defender must answer it: move the king, block the attack, or capture the attacker. If none of those work, it's checkmate."),
                LessonCard(title: "How to look", body: "List every check you can give. For each one ask: can the king run? Can something block? Can the checking piece be taken? If all three answers are no, you've found mate."),
             ],
             questions: ["Which of your moves give check?", "After that check, which squares can the king still reach?"],
             keyIdea: "Look at every check first. Mate is a check with no escape, no block and no capture."),

        Unit(id: "hangingPiece", stage: 1, title: "Free pieces", subtitle: "Take what isn't defended", symbol: "hand.raised",
             themes: ["hangingPiece"], startRating: 550, expertRating: 1500,
             cards: [
                LessonCard(title: "Hanging pieces", body: "A piece is \"hanging\" when it can be captured and nothing can take back. Winning one is often the easiest way to get ahead."),
                LessonCard(title: "Count attackers and defenders", body: "Before capturing, count who attacks the piece and who defends it. If your attackers outnumber the defenders, or the target is worth more than your attacker, the capture usually wins."),
             ],
             questions: ["Which enemy pieces are attacked right now?", "Which of those has no defender?"],
             keyIdea: "Every move, scan for enemy pieces nobody is protecting."),

        Unit(id: "backRankMate", stage: 1, title: "Back-rank mate", subtitle: "The king trapped by its own pawns", symbol: "rectangle.bottomthird.inset.filled",
             themes: ["backRankMate"], startRating: 650, expertRating: 1600,
             cards: [
                LessonCard(title: "A trapped king", body: "A king that has castled often sits behind three pawns. Those pawns protect it, but they also block its escape. A rook or queen landing on the back rank can be mate."),
                LessonCard(title: "What to check", body: "Is the enemy king stuck on its back rank? Is that rank guarded only by one piece? If you can remove or overload that guard, the back rank falls."),
             ],
             questions: ["Where can the enemy king go if it's checked along its back rank?", "Which piece guards that back rank, and can you distract or remove it?"],
             keyIdea: "A king with no escape square is in danger from any check along its rank."),

        Unit(id: "fork", stage: 2, title: "Forks", subtitle: "One piece, two targets", symbol: "arrow.triangle.branch",
             themes: ["fork"], startRating: 700, expertRating: 1700,
             cards: [
                LessonCard(title: "Double attack", body: "A fork is one piece attacking two enemy pieces at once. Your opponent can only save one of them."),
                LessonCard(title: "Knights love forks", body: "Knights jump in an L and attack pieces that can't attack back. Look for squares where a knight would hit the king and a big piece together. Queens and pawns fork too."),
             ],
             questions: ["Which enemy pieces are valuable or undefended?", "Is there one square from which a single piece attacks two of them?"],
             keyIdea: "Look for a square where one move creates two threats."),

        Unit(id: "pin", stage: 2, title: "Pins", subtitle: "Freeze a piece in place", symbol: "pin",
             themes: ["pin"], startRating: 800, expertRating: 1800,
             cards: [
                LessonCard(title: "Can't move, or shouldn't", body: "A pin attacks a piece that stands in front of something more valuable. If the pinned piece moves, the piece behind it is lost. Pinned to the king, it can't legally move at all."),
                LessonCard(title: "Using a pin", body: "A pinned piece is a weak defender and an easy target. Attack it again, often with a pawn, and it can't escape."),
             ],
             questions: ["Which enemy pieces stand on the same line as their king or queen?", "Can you attack along that line, or attack the pinned piece again?"],
             keyIdea: "Line up on a piece that shields something bigger, then pile on."),

        Unit(id: "skewer", stage: 2, title: "Skewers", subtitle: "A pin turned around", symbol: "arrow.right.to.line",
             themes: ["skewer"], startRating: 850, expertRating: 1800,
             cards: [
                LessonCard(title: "Big piece in front", body: "A skewer attacks a valuable piece that has a less valuable piece behind it. When the front piece steps away, you take the one behind."),
                LessonCard(title: "Where they appear", body: "Skewers come from bishops, rooks and queens along lines, often with a check on the king so it is forced to move."),
             ],
             questions: ["Are two enemy pieces lined up on a rank, file or diagonal?", "Can you check or attack the front one so it has to move?"],
             keyIdea: "Attack the big piece first; the one behind it falls."),

        Unit(id: "discoveredAttack", stage: 2, title: "Discovered attacks", subtitle: "Move one piece, unleash another", symbol: "rectangle.portrait.and.arrow.right",
             themes: ["discoveredAttack"], startRating: 900, expertRating: 1900,
             cards: [
                LessonCard(title: "Hidden power", body: "When a piece steps off a line, it can reveal an attack from the rook, bishop or queen behind it. Now two things happen at once: the revealed attack and whatever the moving piece does."),
                LessonCard(title: "Make the moving piece count", body: "The best discoveries move the front piece with a threat of its own, such as a check, a capture or an attack on the queen. The opponent can't answer both."),
             ],
             questions: ["Which of your pieces is blocking another of your pieces' lines?", "If it moves with its own threat, what does the piece behind it attack?"],
             keyIdea: "Moving a blocker can create two threats with one move."),

        Unit(id: "doubleCheck", stage: 2, title: "Double check", subtitle: "Two checks, one move", symbol: "exclamationmark.2",
             themes: ["doubleCheck"], startRating: 950, expertRating: 1900,
             cards: [
                LessonCard(title: "The strongest check", body: "A double check is a discovered check where the moving piece also gives check. Blocking or capturing can't stop two attackers, so the king must move."),
                LessonCard(title: "Why it's deadly", body: "Because only the king can respond, even a piece that's attacked or \"hanging\" can safely give the second check."),
             ],
             questions: ["Which piece is in front of a line to the enemy king?", "Can that piece move to a square where it also checks?"],
             keyIdea: "When only the king can move, mates appear out of nowhere."),

        Unit(id: "capturingDefender", stage: 2, title: "Remove the defender", subtitle: "Take the guard, win the target", symbol: "shield.slash",
             themes: ["capturingDefender"], startRating: 950, expertRating: 1900,
             cards: [
                LessonCard(title: "Who's guarding it?", body: "If a piece or square is protected by just one defender, capture or chase that defender. Then the target falls."),
                LessonCard(title: "Trades with a purpose", body: "Sometimes you give up a piece to take the defender. That's fine if what you win next is worth more."),
             ],
             questions: ["What would you like to capture or attack?", "Which single enemy piece stops you, and can you take it?"],
             keyIdea: "Find the one piece holding everything together and remove it."),

        Unit(id: "mateIn2", stage: 2, title: "Mate in two", subtitle: "Force it in two moves", symbol: "crown.fill",
             themes: ["mateIn2", "smotheredMate"], startRating: 950, expertRating: 1900,
             cards: [
                LessonCard(title: "Force the reply", body: "In a mate in two, your first move leaves the opponent with few choices, usually by giving check. Then the second move mates."),
                LessonCard(title: "Checks, captures, threats", body: "Try forcing moves first: checks, then captures, then direct threats. Forcing moves cut down how many replies you need to calculate."),
             ],
             questions: ["What checks do you have, even ones that sacrifice a piece?", "After the forced reply, is there a check with no escape?"],
             keyIdea: "Use forcing moves so the opponent's reply is predictable."),

        Unit(id: "deflection", stage: 3, title: "Deflection", subtitle: "Lure a defender away", symbol: "arrow.uturn.right",
             themes: ["deflection"], startRating: 1100, expertRating: 2000,
             cards: [
                LessonCard(title: "Overloaded pieces", body: "A defender often has two jobs. Give it a reason to do one, and it abandons the other."),
                LessonCard(title: "How it looks", body: "Usually a sacrifice or check forces the defender to move, which opens a square or line you wanted."),
             ],
             questions: ["Which enemy piece has an important defensive job?", "Can you force that piece to move away?"],
             keyIdea: "Pull a defender away from the square it must protect."),

        Unit(id: "attraction", stage: 3, title: "Attraction", subtitle: "Pull a piece onto a bad square", symbol: "arrow.down.to.line",
             themes: ["attraction"], startRating: 1150, expertRating: 2000,
             cards: [
                LessonCard(title: "Bring it here", body: "An attraction sacrifice forces an enemy piece, often the king, onto a square where it can be forked, mated or skewered."),
                LessonCard(title: "Think backwards", body: "Ask: where would I love their king or queen to stand? Then look for a sacrifice that drags it there."),
             ],
             questions: ["Is there a square where the enemy king or queen would be easy to attack?", "Can you sacrifice so that piece has to capture onto that square?"],
             keyIdea: "Force a piece onto the square where your tactic works."),

        Unit(id: "trappedPiece", stage: 3, title: "Trapped pieces", subtitle: "No safe squares left", symbol: "lock",
             themes: ["trappedPiece"], startRating: 1150, expertRating: 2000,
             cards: [
                LessonCard(title: "Mobility matters", body: "A piece with no safe squares can be won just by attacking it. Bishops and knights near the edge, and queens grabbing pawns, are common victims."),
                LessonCard(title: "Close the net", body: "Before attacking, check every square the piece could flee to. Cover them, then strike."),
             ],
             questions: ["Which enemy piece has very few safe squares?", "Can you attack it, or take away its last escape?"],
             keyIdea: "Count the escape squares. Zero escape squares means it can be won."),

        Unit(id: "intermezzo", stage: 3, title: "In-between moves", subtitle: "Don't recapture yet", symbol: "pause.circle",
             themes: ["intermezzo"], startRating: 1300, expertRating: 2100,
             cards: [
                LessonCard(title: "The zwischenzug", body: "When a recapture looks automatic, pause. Sometimes a check or bigger threat first gains even more, and the recapture can wait."),
                LessonCard(title: "Look before you recapture", body: "Before taking back, scan for checks and threats against the opponent's queen or king."),
             ],
             questions: ["Is there a move more forcing than the obvious recapture?", "After that move, can you still recapture safely?"],
             keyIdea: "Before an automatic move, check for a stronger forcing move first."),

        Unit(id: "clearance", stage: 3, title: "Clearance", subtitle: "Get out of your own way", symbol: "arrow.up.right.and.arrow.down.left",
             themes: ["clearance", "interference"], startRating: 1300, expertRating: 2100,
             cards: [
                LessonCard(title: "Your own pieces block you", body: "Sometimes a square or line you need is occupied by your own piece. Moving it away with tempo, or even sacrificing it, clears the way."),
                LessonCard(title: "Cutting their lines", body: "The reverse also works: put a piece between an enemy defender and what it defends (an interference)."),
             ],
             questions: ["Which square or line would you like to use?", "What's standing in the way, and can it move with a threat?"],
             keyIdea: "Open lines for your pieces, and cut lines for theirs."),

        Unit(id: "sacrifice", stage: 3, title: "Sacrifices", subtitle: "Give material, win more", symbol: "flame",
             themes: ["sacrifice", "xRayAttack", "exposedKing"], startRating: 1350, expertRating: 2200,
             cards: [
                LessonCard(title: "Material isn't everything", body: "A sacrifice gives up material for something bigger: a mating attack, a winning tactic or a promoting pawn."),
                LessonCard(title: "Calculate to the end", body: "Sacrifices need concrete calculation. Follow the forcing line until you can count that you're winning."),
             ],
             questions: ["What would happen if you ignored the material and attacked the king?", "After your sacrifice, what forced line follows?"],
             keyIdea: "Spend material when the forcing line pays you back."),

        Unit(id: "quietMove", stage: 3, title: "Quiet moves", subtitle: "The silent killer", symbol: "speaker.slash",
             themes: ["quietMove", "defensiveMove"], startRating: 1450, expertRating: 2300,
             cards: [
                LessonCard(title: "No check, no capture", body: "Some winning moves don't capture or check. They improve a piece or create an unstoppable threat."),
                LessonCard(title: "Defense counts too", body: "Sometimes the best move is calm defense: stopping the opponent's threat while keeping your own."),
             ],
             questions: ["What is your opponent threatening right now?", "Is there a calm move that creates a threat they can't meet?"],
             keyIdea: "When forcing moves fail, look for the quiet move that changes everything."),

        Unit(id: "mateIn3", stage: 3, title: "Longer mates", subtitle: "Three moves and beyond", symbol: "crown",
             themes: ["mateIn3", "kingsideAttack"], startRating: 1450, expertRating: 2300,
             cards: [
                LessonCard(title: "Keep it forcing", body: "Longer mates still rely on forcing moves. Each check should leave the king fewer squares."),
                LessonCard(title: "Picture the final position", body: "Imagine the mating pattern first, then find the moves that drive the king there."),
             ],
             questions: ["Which mating pattern could fit around this king?", "Which checks drive the king toward it?"],
             keyIdea: "Picture the mate, then find the forcing path to it."),

        Unit(id: "promotion", stage: 4, title: "Pawn promotion", subtitle: "Pawns become queens", symbol: "arrow.up.circle",
             themes: ["promotion"], startRating: 900, expertRating: 1900,
             cards: [
                LessonCard(title: "The race", body: "A pawn that reaches the last rank becomes a queen (or another piece). Often the whole game is about stopping, or achieving, that one promotion."),
                LessonCard(title: "Clear the path", body: "Look for sacrifices or deflections that remove the piece blocking your pawn."),
             ],
             questions: ["Which pawn is closest to promoting?", "What stops it, and can you remove that?"],
             keyIdea: "An advanced pawn is worth a lot. Clear its path."),

        Unit(id: "pawnEndgame", stage: 4, title: "Pawn endgames", subtitle: "Kings and pawns", symbol: "figure.stand",
             themes: ["pawnEndgame", "zugzwang"], startRating: 1100, expertRating: 2100,
             cards: [
                LessonCard(title: "The king is a fighter", body: "With few pieces left, the king becomes strong. Bring it forward to support pawns or stop enemy ones."),
                LessonCard(title: "Opposition and zugzwang", body: "Sometimes the side to move loses because every move makes things worse. Taking the opposition puts the opponent in that bind."),
             ],
             questions: ["Where should your king be to help?", "If it were your opponent's move, would every option hurt them?"],
             keyIdea: "Activate your king, and count the pawn races carefully."),

        Unit(id: "rookEndgame", stage: 4, title: "Rook endgames", subtitle: "The most common endgame", symbol: "building.columns",
             themes: ["rookEndgame"], startRating: 1200, expertRating: 2200,
             cards: [
                LessonCard(title: "Active rooks", body: "Rooks belong behind passed pawns and on open files. A passive rook usually loses."),
                LessonCard(title: "Cut off the king", body: "Use your rook to keep the enemy king away from the action along a rank or file."),
             ],
             questions: ["Is your rook active or passive?", "Can your rook cut off the enemy king or get behind a passed pawn?"],
             keyIdea: "Keep your rook active and cut off the enemy king."),
    ]

    static func unit(_ id: String) -> Unit? { units.first { $0.id == id } }

    static func index(of id: String) -> Int? { units.firstIndex { $0.id == id } }

    /// Maps a Lichess theme to the curriculum unit that trains it.
    static func unit(forTheme theme: String) -> Unit? {
        units.first { $0.themes.contains(theme) }
    }

    static let levelNames = ["Not started", "Introduced", "Practising", "Solid", "Mastered", "Expert"]
    static let levelDescriptions = [
        "You haven't started this yet.",
        "You've seen the idea.",
        "You can solve these with some help.",
        "You solve these on your own most of the time.",
        "You still remember it days later, mixed in with other ideas.",
        "You handle hard versions and still recall it a week on.",
    ]
}
