# Outpost

A calm, focused iOS chess learning and tutoring app built with SwiftUI.

## Features

- **Structured curriculum:** Short visual concept lessons, worked examples, Socratic guided puzzles, and adaptive practice across 22 units.
- **Mastery & spaced review:** Five-level skill tracking per concept, interleaved unlabeled reviews, weak-spot recovery, and spaced repetition for missed tactics.
- **On-device game review:** Import games from chess.com (via username, share sheet, or PGN) and analyze them locally with Stockfish to turn mistakes into personal puzzles.
- **Board & piece customization:** Seven built-in board themes, ten original piece sets, and support for importing custom `.chesspack` files.

## Building

Requires Xcode 15+ (iOS 17+) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) if regenerating the project file.

1. Download Stockfish NNUE networks (`nn-1111cefa1111.nnue` and `nn-37f18f62d772.nnue`) into `Outpost/Resources/nnue/`.
2. For device builds, create a `LocalSigning.xcconfig` file (gitignored) with:
   ```
   DEVELOPMENT_TEAM = YOUR_TEAM_ID
   ```
3. Run `xcodegen generate` (if you modified `project.yml`) and open `Outpost.xcodeproj`.

## Credits & Licenses

- Bundled puzzles are filtered from the [Lichess Puzzle Database](https://database.lichess.org/) (CC0).
- Local engine analysis uses [Stockfish](https://stockfishchess.org/) via [ChessKitEngine](https://github.com/chesskit-studio/chesskit-engine) (GPL-3.0).
