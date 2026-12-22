# Outpost

![Outpost: get better at chess, one idea at a time. Short visual lessons, Socratic puzzles, and on-device game review for iPhone.](docs/poster.png)

A calm, focused iOS chess learning and tutoring app built with SwiftUI.

## Features

- **Structured curriculum:** Short visual concept lessons, worked examples, Socratic guided puzzles, and adaptive practice across 22 units.
- **Mastery & spaced review:** Five-level skill tracking per concept, interleaved unlabeled reviews, weak-spot recovery, and spaced repetition for missed tactics.
- **On-device game review:** Import games from chess.com (via username, share sheet, or PGN) and analyze them locally with Stockfish to turn mistakes into personal puzzles.
- **Analysis strength settings:** Four depth levels with an on-device speed test, honest "catches / may miss" notes, and time estimates for your phone.
- **Coach insights:** Opening detection, opening / middlegame / endgame accuracy across your analyzed games, recurring blind spots, and opening practice from your own games.
- **Learn an opening:** Pick one opening with White and one with Black from 18 broad ones (Italian, Ruy Lopez, London, Queen's Gambit, French, Sicilian, King's Indian and more), switch whenever you like, and play them against a partner whose replies come from real Lichess games at your rating: common ones, strong ones, and the mistakes people really make. Each game is reviewed for where you left the plan or let a mistake go, and those positions become puzzles. You move up once you reach good positions reliably.
- **Today:** One short plan a day on the Learn tab: review, learn, play.
- **Games become practice:** New chess.com games are analyzed on the phone and their biggest mistakes join your Daily mix. You can turn this off in You.
- **Sparring:** Play full games against [Maia-2](https://github.com/CSSLab/maia2), a neural network trained to play like humans at a chosen rating, running on-device with Core ML. Finished games go straight to Stockfish review.
- **Board & piece customization:** Seven built-in board themes, ten original piece sets, and support for importing custom `.chesspack` files.

## Building

Requires Xcode 15+ (iOS 17+) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) if regenerating the project file.

1. Download Stockfish NNUE networks (`nn-1111cefa1111.nnue` and `nn-37f18f62d772.nnue`) into `Outpost/Resources/nnue/`.
2. Build the Maia-2 sparring model (gitignored, ~40 MB) into `Outpost/Resources/maia/`:
   ```
   python3 -m venv /tmp/maia2-venv
   /tmp/maia2-venv/bin/pip install maia2 coremltools torch
   /tmp/maia2-venv/bin/python tools/convert_maia2.py
   ```
   The app still builds without it; Sparring is simply disabled.
3. For device builds, create a `LocalSigning.xcconfig` file (gitignored) with:
   ```
   DEVELOPMENT_TEAM = YOUR_TEAM_ID
   ```
4. Run `xcodegen generate` (if you modified `project.yml`) and open `Outpost.xcodeproj`.

## Tests

```
xcodebuild test -project Outpost.xcodeproj -scheme Outpost -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

They cover chess rules and notation, progress and review scheduling, saved files, and the openings, including simulated games that follow the app's own advice.

## Opening data

`Outpost/Resources/openings.bin` is included, so you only need this to rebuild it. How it works is described in [docs/openings.md](docs/openings.md#what-this-data-is).

```
tools/openings/download.sh 2026-11 1000 .               # the first 1000 MB of a month of Lichess games
(cd tools/openings/counter && cargo build --release)
zstd -dc 2026-11.pgn.zst | tools/openings/counter/target/release/counter 2026-11.tsv
python3 tools/openings/build.py grade 2026-*.tsv --stockfish "$(which stockfish)"   # needs `pip install chess`; can stop and resume
python3 tools/openings/build.py pack 2026-*.tsv
```

## License

Outpost is free software under the [GNU General Public License, version 3](LICENSE) or later. It links Stockfish, which is GPL-3.0, so the whole app is too. The app is still being built and has not been released.

## Credits

- Bundled puzzles are filtered from the [Lichess Puzzle Database](https://database.lichess.org/) (CC0).
- Opening replies are counted from the [Lichess Open Database](https://database.lichess.org/) (CC0). Opening names come from [lichess-org/chess-openings](https://github.com/lichess-org/chess-openings) (CC0).
- Local engine analysis uses [Stockfish](https://stockfishchess.org/) via [ChessKitEngine](https://github.com/chesskit-studio/chesskit-engine) (GPL-3.0).
- Sparring uses [Maia-2](https://github.com/CSSLab/maia2) by the University of Toronto CSSLab (MIT), converted to Core ML.
