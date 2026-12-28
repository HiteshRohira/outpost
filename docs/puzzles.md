# Puzzles from your own games

How the app decides which of your mistakes become puzzles, and where each one starts. The rules are in [PuzzleChoice.swift](../Outpost/Sources/Games/PuzzleChoice.swift).

An engine always has a best move. Often it's a quiet one whose reasons lie many moves deep, and asking for it teaches nothing. So a mistake becomes a puzzle only when all three answers are yes. The rest stay notes in the game report.

## 1. Did it matter?

- The move gave up 20 points of winning chances, **or** three pawns of advantage when a mate or a win was missed. The second one catches a missed mate at +10 that still leaves you at +3.
- You had at least 30% winning chances before it. Below that the game was already gone.
- Unless a mate or a win was missed, you were under 70% afterwards. Above that you were still fine.

## 2. Is there a point?

| Kind | What it means | What the puzzle asks |
|---|---|---|
| Mate | A forced mate in three or fewer | Find the mate |
| Win | At least two points of material within five half-moves, after all the trades | What was there to win? |
| Defend | They threatened a capture, a check or a promotion, your move ran into trouble, and every other move is 10 points worse | How do you stop it? |
| Only move | Every other move is 15 points worse | Only one move works. Which? |

## 3. Would someone like you find it?

[Maia-2](https://github.com/CSSLab/maia2) knows how often people at each rating play a move. Among players 200 points above you, at least 10% must find a check, capture or promotion, and 20% a quiet move. Checks and captures are what you look at first, so they are easier to find in a puzzle than in a game.

Positions in the opening you're learning are different: quiet moves are the point there. The answer is the sound move people play most, and every other sound move counts too.

## Why these numbers

They were run over 108 rapid games: 100 from Lichess, players rated 1300 to 1550, and 8 of our own.

- Winning chances and pawns of advantage find about as many mistakes, 2.0 and 2.2 a game. About three in four of either have no mate, win or visible threat behind them, so no way of measuring the loss is enough by itself.
- All three questions together leave 60 puzzles, about one for every two games.
- Two that prompted this: 7. Bd2, found by 12%, and 8. a3, found by 1% while 83% take a knight that looks free. Both are gone.

## Before it's saved

Each mistake is looked at again, four plies deeper than the rest of the game and at least 16 deep. If it turns out not to be a mistake, it's dropped. Positions saved by an older version of these rules are checked the same way when their game is read again.

## Where it starts

The puzzle plays the last two moves of each side first, or everything when the game has just begun. It goes back up to eight half-moves when it would otherwise start in the middle of a trade or a check, or when the piece that matters got to its square earlier. You can skip it, or watch it again.

## When you're wrong

Stockfish's answer is played on the board and explained, like "Bxg4 takes a knight, but Bb4 wins a knight back." When it takes some preparation, the move that does it is named too: "Qxe4 takes a pawn, but after Nxe5 dxe5, Bc6 wins a rook. You get some of it back." Another move that's about as good as the listed one is accepted.
