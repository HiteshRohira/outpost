# Outpost user flows

What a person can do in the app today, step by step, with the states they can land in and where the result is stored.

**Basis.** Read from the source on 19 December 2026: commit `e941131` plus the uncommitted changes in the working tree at that time. Nothing here was checked by running the app. Line numbers will drift as the code changes. Problems are marked **Gap** and link to the matching item in [improvements.md](/Users/hitesh/projects/outpost/docs/ux/improvements.md).

**Contents**

1. [Navigation map](#1-navigation-map)
2. [First launch and onboarding](#2-first-launch-and-onboarding)
3. [Learn](#3-learn)
4. [Puzzle sessions (shared)](#4-puzzle-sessions-shared)
5. [Train](#5-train)
6. [Sparring](#6-sparring)
7. [Games](#7-games)
8. [You and settings](#8-you-and-settings)
9. [Where state is stored](#9-where-state-is-stored)
10. [How the flows connect](#10-how-the-flows-connect)

## 1. Navigation map

The app has one gate (onboarding) and four tabs. [RootView](/Users/hitesh/projects/outpost/Outpost/Sources/OutpostApp.swift:51) chooses between them using the saved `onboarded` flag. [MainTabs](/Users/hitesh/projects/outpost/Outpost/Sources/OutpostApp.swift:76) holds the tabs, and a small [Router](/Users/hitesh/projects/outpost/Outpost/Sources/OutpostApp.swift:44) carries cross-tab jumps.

```mermaid
flowchart TD
    Launch["App launch"] --> Gate{"Onboarded?"}
    Gate -- "No" --> Onb["Onboarding, 3 pages"]
    Onb --> Learn
    Gate -- "Yes" --> Learn["Learn tab (default)"]
    Tabs["Tab bar"] --- Learn
    Tabs --- Train["Train tab"]
    Tabs --- Games["Games tab"]
    Tabs --- You["You tab"]

    Learn --> Unit["Unit page"]
    Learn --> Lesson["Lesson or practice"]
    Unit --> Lesson
    Unit --> Test["Test out"]
    Learn --> Spar["Sparring setup"]

    Train --> Mix["Daily mix"]
    Train --> Focus["Coach focus session"]
    Train --> Weak["Weak spot practice"]
    Train --> Mine["From your games"]
    Train --> Spar
    Train -- "Insights" --> Coach

    Spar --> Play["Sparring game"]
    Play -- "Review with Stockfish" --> Review

    Games --> Review["Game review"]
    Games --> Coach["Coach Insights"]
    Games --> Import["Import a game sheet"]
    Import --> Review
    Review --> Lesson
    Coach --> Lesson
    Coach --> Mine

    You --> Look["Board and pieces"]
    You --> Analysis["Analysis settings"]
    You -- "Reset progress" --> Onb

    Share["iOS share sheet"] --> Inbox["Shared inbox"]
    Inbox -- "Next time app is active" --> Banner["Banner: Analyze?"]
    Banner --> Review
    Pack["Pack file from AirDrop, Files or Mail"] --> PackSheet["Pack applied sheet"]
```

| Cross-tab jump | Code | Notes |
|---|---|---|
| New game banner to review | [banner action](/Users/hitesh/projects/outpost/Outpost/Sources/OutpostApp.swift:100) | Shows for [8 seconds](/Users/hitesh/projects/outpost/Outpost/Sources/OutpostApp.swift:145), then goes away |
| Sparring to review | [openPendingReview](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:540) | Waits for the sheet to close before switching tabs |
| Train to Coach Insights | [openInsights](/Users/hitesh/projects/outpost/Outpost/Sources/Train/TrainView.swift:62) | Pushes onto the Games stack, so Back leads to Games, not Train |
| Empty Train to Learn | [Go to Learn](/Users/hitesh/projects/outpost/Outpost/Sources/Train/TrainView.swift:38) | Switches tab only |

The Train tab shows a dot when [reviews or check-ups are due](/Users/hitesh/projects/outpost/Outpost/Sources/OutpostApp.swift:89) and fewer than 12 mix puzzles are done today. No other tab has a badge. An `outpost://` URL scheme is declared, but [onOpenURL](/Users/hitesh/projects/outpost/Outpost/Sources/OutpostApp.swift:70) only handles pack files, so there are no deep links.

## 2. First launch and onboarding

**Entry points:** first launch, or Reset progress in You.

```mermaid
flowchart TD
    A["Page 1: Welcome"] --> B["Page 2: How much chess do you know?"]
    B -- "Back" --> A
    B --> C{"Pick one of 4"}
    C --> C0["Never played: rating 600, starts at How pieces move"]
    C --> C1["Know the rules: rating 800, starts at Checkmate in one"]
    C --> C2["Play casually: rating 1100, starts at Forks"]
    C --> C3["Play regularly: rating 1400, starts at Deflection"]
    C0 --> D["Page 3: chess.com username, optional"]
    C1 --> D
    C2 --> D
    C3 --> D
    D -- "Type, paste or share a profile" --> E{"Looks like a valid name?"}
    E -- "Yes" --> F["Saved, not checked with chess.com"]
    E -- "No" --> G["Dropped without a message"]
    D -- "Skip" --> H["Learn tab"]
    F --> H
    G --> H
```

| Step | What happens | Code |
|---|---|---|
| Welcome | Headline and Continue | [welcome](/Users/hitesh/projects/outpost/Outpost/Sources/Onboarding/OnboardingView.swift:51) |
| Experience | Continue is disabled until one is picked | [levels](/Users/hitesh/projects/outpost/Outpost/Sources/Onboarding/OnboardingView.swift:11) |
| Username | Accepts a name, `@name` or profile link. Short share links are resolved over the network | [usernamePage](/Users/hitesh/projects/outpost/Outpost/Sources/Onboarding/OnboardingView.swift:122), [normalize](/Users/hitesh/projects/outpost/Outpost/Sources/Shared/ChessComUsernameField.swift:59) |
| Finish | Sets rating, unlocked units, username and `onboarded` | [finish](/Users/hitesh/projects/outpost/Outpost/Sources/Onboarding/OnboardingView.swift:166), [applyOnboarding](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:238) |

**Decisions:** experience level (changes rating, unlocks and the first recommended unit) and whether to add a username.

**Exit:** the selected tab. On a first launch that is Learn.

**States**

- **Loading:** a small spinner while a short share link resolves.
- **Error:** inline text for a link that isn't a profile or couldn't be read. An invalid typed name gives no message.
- **Persistence:** nothing is saved until the last page, so quitting part-way starts again.

**Gaps**

- Page 3 offers Skip in place of Back, so the experience choice can't be corrected. It can't be changed later except by a full reset. ([#5](improvements.md#5-make-onboarding-prove-its-value-and-check-its-inputs))
- A username already in settings is wiped, because the page starts with an empty field and [finish](/Users/hitesh/projects/outpost/Outpost/Sources/Onboarding/OnboardingView.swift:168) saves it. This affects anyone who resets, or who shares a profile before reaching page 3. ([#1](improvements.md#1-stop-losing-the-users-games-settings-and-results))
- After a reset the router still points at You, so the person lands there rather than on Learn.
- Nothing is fetched at this point. Games load when the Games tab is first shown or when the app next becomes active.

## 3. Learn

### 3.1 The path

**Entry points:** default tab, the Train empty state, the end of onboarding.

```mermaid
flowchart TD
    L["Learn tab"] --> N{"Is there a next unit?"}
    N -- "Weak spot exists" --> W["Card: Fix a weak spot"]
    N -- "Unit below level 3" --> U["Card: Up next"]
    N -- "None" --> X["No card shown"]
    W --> P["Practice, 10 puzzles"]
    U --> LD{"Lesson done?"}
    LD -- "No" --> LS["Lesson"]
    LD -- "Yes" --> P
    L --> S["Spar with Maia"]
    L --> M["Stage sections with open units"]
    L --> C["Completed, collapsed"]
    M --> UP["Unit page"]
    C --> UP
    UP --> LK{"Locked?"}
    LK -- "Yes" --> T1["Test out (not on the rules unit)"]
    LK -- "No" --> PR["Start lesson, Continue practice or Review"]
    LK -- "No" --> T2["Test out, below level 3"]
    LK -- "No" --> RP["Replay lesson, if done"]
```

There are 22 units in 5 stages, defined in [Curriculum](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/Curriculum.swift:44). [nextUnit](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:176) puts weak spots first, then the first open unit at or after the experience starting point. A unit unlocks when the one before it [reaches level 3](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:173), or when it is unlocked by onboarding or a test-out.

Units at level 3 or above without a weak spot move into a collapsed [Completed section](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LearnView.swift:193).

### 3.2 Unit levels

```mermaid
flowchart LR
    L0["0 Not started"] -- "Finish lesson" --> L1["1 Introduced"]
    L1 -- "3 clean solves" --> L2["2 Practising"]
    L2 -- "12 or more attempts and 8 of last 10 clean" --> L3["3 Solid"]
    L3 -- "Check-up after 20 hours, 3 of 4 clean" --> L4["4 Mastered"]
    L4 -- "Check-up after 3 days, 3 of 4 clean, unit rating high enough" --> L5["5 Expert"]
    L0 -- "Test out, 3 of 3 clean" --> L3
    L3 -- "Failed check-up, or under 5 of last 10 clean" --> W["2 Practising, weak spot"]
    L4 -- "Failed check-up, or under 5 of last 10 clean" --> W
    L5 -- "Under 5 of last 10 clean" --> W
    W -- "Same rule as reaching Solid" --> L3
```

The rules are in [applyPractice](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:33) and [applyCheck](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:73). Two of 4 clean on a check-up changes nothing and the check-up is tried again later. The rules unit skips the ladder and goes straight to level 3.

**Gaps**

- The unit page says ["Get 8 of 10 clean"](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LearnView.swift:396), but the code also needs [12 attempts](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:42). A first session of 10 perfect puzzles can't reach Solid. ([#2](improvements.md#2-give-every-session-a-clear-ending-and-next-step))
- Learn counts level 3 units as ["mastered"](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LearnView.swift:209), but Mastered is the name of level 4. ([#8](improvements.md#8-use-one-plain-set-of-words))
- ["Check-up due"](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LearnView.swift:269) only applies to levels 3 and 4, and those units are now inside the collapsed section, so the label is usually hidden.

### 3.3 Lesson

**Entry points:** the Up next card, the unit page, Replay lesson, Train on a key moment, and Coach Insights or Train focus when the lesson isn't done.

```mermaid
flowchart LR
    A["Concept card 1"] --> B["Concept card 2"]
    B --> C["Worked example, step through"]
    C --> D["Your turn, puzzle 1"]
    D --> E["Your turn, puzzle 2"]
    E --> F["Lesson done, level 1"]
    F -- "Start practice" --> G["Practice, 10 puzzles"]
    F -- "Later" --> H["Back to where it started"]
    A -. "Close" .-> H
    D -. "Close" .-> H
```

- Steps come from [LessonFlowView.steps](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LessonFlowView.swift:64). The lesson counts as done when the person [reaches the last step](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LessonFlowView.swift:113).
- Guided puzzles start with a coaching question and show more help after a wrong move. They don't affect rating or level.
- **Gap:** the step is kept in memory only. Closing on the last puzzle means starting over, and the card still says Start lesson. ([#13](improvements.md#13-let-lessons-resume))

### 3.4 Rules lesson

For people who picked Never played. An intro, then 11 drills on a real board: rook, bishop, queen, knight, king, pawn, check, checkmate, castling, en passant and promotion. Each asks the person to [collect stars](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/RulesLessonView.swift:223).

- **Retry:** piece drills have a Reset button. In rule drills a wrong move shakes and is undone.
- **Exit:** "You know the rules. Next: your first checkmates", with only a [Done](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/RulesLessonView.swift:134) button.
- **Gap:** all 11 drills have to be finished in one sitting. There is no partial saving.

### 3.5 Practice and test-out

Both use the shared puzzle session.

- **Practice:** [10 puzzles](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LearnView.swift:111), each chosen after the last result, aiming for about 85 percent success.
- **Test-out:** 3 puzzles, slightly harder. All 3 must be clean. Passing unlocks this unit and the next one through [applyTestOut](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:219). After a miss the remaining puzzles still run even though the result is already decided.

## 4. Puzzle sessions (shared)

[PuzzleSessionView](/Users/hitesh/projects/outpost/Outpost/Sources/Puzzles/PuzzleSessionView.swift:21) runs practice, test-out, Daily mix, coach sessions and personal positions.

```mermaid
flowchart TD
    A["Puzzle appears, opponent moves"] --> B{"Person's move"}
    B -- "Right" --> C{"More moves?"}
    C -- "Yes" --> D["Opponent replies"]
    D --> B
    C -- "No" --> S["Solved card"]
    B -- "Wrong" --> E["Shake, undo, Try again"]
    E -- "Second miss" --> H["Hint appears on its own"]
    E --> B
    H --> B
    B -- "Hint" --> H1["Question, narrower question, piece, move"]
    H1 --> B
    B -- "Own-game puzzle, other move on last step" --> K["Stockfish checks it"]
    K -- "About as good" --> S
    K -- "Worse" --> E
    S -- "Next" --> A
    S -- "Last one" --> R["Summary"]
    A -. "Close, nothing solved yet" .-> Z["Closed"]
    A -. "Close, some solved" .-> R
    R -- "Practice only: Keep going" --> A
    R -- "Done" --> Z
```

| Result | When | Effect |
|---|---|---|
| Clean | No hint, no wrong move | Full credit |
| Assisted | Hint used | Quarter credit, puzzle returns for review |
| Failed | Any wrong move, then solved | No credit, puzzle returns for review |

Scoring is in [PuzzleController.score](/Users/hitesh/projects/outpost/Outpost/Sources/Puzzles/PuzzleController.swift:43), and every result goes through [Store.record](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:353). Reviews come back after [1, 3, 7, 16 and 35 days](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:29).

**States**

- **Empty:** ["Nothing here right now"](/Users/hitesh/projects/outpost/Outpost/Sources/Puzzles/PuzzleSessionView.swift:52) with Close.
- **Saved as you go:** each solved puzzle is recorded at once. The position within the session is not kept.

**Gaps**

- A Daily mix, test-out or coach session ends with only Done. The store works out [which unit was unlocked](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:401), but no screen uses it. ([#2](improvements.md#2-give-every-session-a-clear-ending-and-next-step))
- After a solve there is no way to replay the solution or see why a wrong move failed.

## 5. Train

**Entry point:** the Train tab. All sections are in [TrainView](/Users/hitesh/projects/outpost/Outpost/Sources/Train/TrainView.swift:19).

```mermaid
flowchart TD
    T["Train tab"] --> Q{"Anything learned or due?"}
    Q -- "No" --> E["Empty state: Go to Learn"]
    Q -- "Yes" --> M["Daily mix card"]
    M --> B["Build: due reviews up to half, check-ups, mixed practice"]
    B --> S["Puzzle session"]
    S --> R["Summary: Done"]
    T --> P["Play: Spar with Maia"]
    T --> A{"Any analyzed games?"}
    A -- "Yes" --> F["Focus from your games"]
    F --> F1["Opening practice"]
    F --> F2["Lesson or practice on a unit"]
    F --> F3["Your mistakes, up to 10"]
    T --> W{"Weak spots?"}
    W -- "Yes" --> W1["Fix it: 10 puzzles"]
    T --> G{"Saved positions?"}
    G -- "Yes" --> G1["From your games, up to 10"]
```

| Flow | Appears when | What it runs | Code |
|---|---|---|---|
| Daily mix | A tactics or endgame lesson is done (the rules lesson doesn't count), or something is due | Up to 12 a day. Themes are hidden until solved | [buildMix](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:296) |
| Another round | 12 done today | 4 more puzzles | [mix size](/Users/hitesh/projects/outpost/Outpost/Sources/Train/TrainView.swift:41) |
| Focus from your games | At least one analyzed game with a recommendation | The top coach recommendation | [CoachFocusRow](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsightsView.swift:505) |
| Weak spots | A unit has slipped | Easier puzzles first, then harder | [weak spots](/Users/hitesh/projects/outpost/Outpost/Sources/Train/TrainView.swift:67) |
| From your games | At least one saved position | Due ones first, then others | [personalItems](/Users/hitesh/projects/outpost/Outpost/Sources/Train/TrainView.swift:129) |

**Exits:** every session returns to Train. Only coach lessons can chain into practice.

**States**

- **Empty:** shown until a lesson is done or something is due. People who said they play casually or regularly also see it, because onboarding unlocks units without marking any practised.
- **Done:** gold ring and "Done for today."
- **Persistence:** `mixDay` and `mixDone` in `state.json`. The streak and the Today count only include lessons and puzzles, not sparring or reviewing.

## 6. Sparring

**Entry points:** Learn and Train. Both use the same [sparringSheet](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:551) modifier. Sparring was only in Train until recently. Games lists finished sparring games but has no way to start one.

```mermaid
flowchart TD
    A["Sparring setup sheet"] --> B["Choose partner rating and side"]
    B --> C{"Model in this build?"}
    C -- "No" --> C1["Warning, Start disabled"]
    C -- "Yes" --> D["Game board"]
    D --> E["Your move"]
    E --> F["Partner thinks and replies"]
    F --> E
    F -- "No move returned" --> X["Model couldn't load, only Close works"]
    E -- "Take back" --> E
    E -- "Resign and confirm" --> R["Result card"]
    E -- "Mate or draw" --> R
    F -- "Mate or draw" --> R
    D -- "Close, no warning" --> L["Game is lost"]
    R -- "Review with Stockfish" --> S["Saved to Games"]
    S --> V["Games tab, review opens"]
    R -- "Done" --> N["Back to setup, game is not saved"]
```

| Step | Detail | Code |
|---|---|---|
| Setup | 11 rating bands from Under 1100 to 2000+. Starts at the last used band, else the chess.com rating, else 1200 | [SparringSetupView](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:262) |
| Play | Replies after a short human-like pause. No clock, no draw offer, unlimited take-backs | [scheduleReply](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:126) |
| Result | Win, loss or draw, with the reason and move count | [bottomArea](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:459) |
| Hand-off | Adds the game, closes the sheet, switches to Games, opens the review | [SparringSheet](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:511) |

**States**

- **Loading:** the model [warms up](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:352) while the person picks. The partner row shows a spinner while thinking.
- **Error:** missing model disables Start. A failure during play leaves Close as the only action, and a failed load is [remembered until relaunch](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/MaiaEngine.swift:30).
- **Persistence:** only the last rating and side, in `UserDefaults`. The game itself lives in memory until Review is tapped.

**Gaps**

- Closing, quitting or tapping Done loses the game. ([#1](improvements.md#1-stop-losing-the-users-games-settings-and-results))
- Someone who has never played and has no chess.com rating is offered a 1200 partner described as "at your level". ([#10](improvements.md#10-pitch-sparring-at-the-right-level-and-make-it-repeatable))
- There is no rematch on the result card.

## 7. Games

### 7.1 Getting games in

```mermaid
flowchart TD
    A["Username saved"] --> B["Fetch last 2 monthly archives"]
    B -- "Success" --> C["Games list"]
    B -- "Player not found, offline or busy" --> D["Error card in Games"]
    E["Plus button or Paste a game"] --> F["Import sheet"]
    F --> G{"What was pasted?"}
    G -- "PGN" --> H["Saved, review opens"]
    G -- "Profile link" --> A
    G -- "Game link" --> I{"Username set?"}
    I -- "No" --> I1["Add your username first"]
    I -- "Yes" --> J["Search last 3 months"]
    J -- "Found" --> H
    J -- "Not found" --> J1["Couldn't find that game"]
    G -- "Anything else" --> G1["Not a game link or PGN"]
    K["iOS share sheet"] --> M["Inbox, up to 10 items"]
    M --> N["App becomes active"]
    N -- "Imported" --> O["Banner: Analyze?"]
    N -- "Failed" --> P["Error card in Games, may vanish"]
    O --> H
```

| Path | Detail | Code |
|---|---|---|
| Sync | On becoming active, when Games appears, or pull to refresh. Automatic syncs wait [60 seconds](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:125) | [refresh](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:193) |
| New game banner | Only the newest new game, and not on the first import | [detectNew](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:496) |
| Paste | Text editor with a system Paste button | [PasteImportSheet](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesView.swift:224) |
| Share | The extension saves the text, shows a tick, and closes. Without the App Group it copies to the clipboard | [handle](/Users/hitesh/projects/outpost/ShareExtension/ShareViewController.swift:89) |
| Inbox | Network and missing-username failures stay for a retry. Others are dropped | [consumeInbox](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:427) |

**States**

- **No username:** username card plus a paste button.
- **Username, no games:** "No games yet" with Paste a game.
- **Loading:** spinner, only while the list is empty.
- **Error:** a card with a dismiss button. Retry means pulling to refresh.

**Gaps** (all under [#6](improvements.md#6-make-imports-and-analysis-dependable))

- A failed share sets the error, then the refresh that follows [clears it](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:205) on success. The person never learns the share failed.
- A pasted PGN with unknown player names [assumes White](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:577). The uncertainty is stored but never shown, so accuracy, key moments and coach advice can describe the wrong player.
- Removing a chess.com game is not remembered. The next time that month changes, it comes back through [merge](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:465).

### 7.2 Analysis and review

**Entry points:** a game row, a finished import, the banner, or the end of a sparring game.

```mermaid
flowchart TD
    A["Open a game"] --> B{"Moves readable?"}
    B -- "No" --> B1["Can't read this game"]
    B -- "Yes" --> C{"Analysis saved?"}
    C -- "No" --> D["Analyze now, progress and time left"]
    C -- "Yes" --> E["Accuracy, graph, key moments, all moves"]
    D -- "Done" --> E
    D -- "Failed" --> D1["Didn't finish: Try again"]
    D1 --> D
    D -. "Leave the screen" .-> D2["Stops, starts over next time"]
    E --> F{"Key moments?"}
    F -- "None" --> F1["Clean game, end of flow"]
    F -- "Up to 5" --> G["Key moment card"]
    G -- "Tap" --> G1["Board jumps to the move"]
    G -- "Practice this" --> G2["Added to Train, button turns off"]
    G -- "Train a theme" --> G3["Lesson or practice"]
    E --> H["Menu: side, open on chess.com, analyze again"]
    L["Games list"] --> M["Analyze up to 5 recent games"]
    M --> N["Progress, time left, cancel"]
    N --> O["Coach Insights card appears"]
```

| Step | Detail | Code |
|---|---|---|
| Single analysis | Starts by itself when the review opens, at the level set in You | [analyzeIfNeeded](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameReviewView.swift:406) |
| Batch | Up to [5 games](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsightsView.swift:426) in order. Keeps running while the person uses other tabs. Each finished game is saved | [startBatchAnalysis](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:282) |
| Key moments | The person's worst moves, up to [5](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameAnalyzer.swift:14) | [KeyMomentCard](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameReviewView.swift:556) |
| Re-analyze | Offered when the current level is deeper than the saved one | [reviewMetaBar](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameReviewView.swift:230) |

**Gaps**

- "Practice this" doesn't start practice. It saves the position, then shows a disabled ["Added"](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameReviewView.swift:619). Nothing says where it went. ([#3](improvements.md#3-turn-each-game-into-practice))
- Re-analyze and Analyze again [delete the old result first](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameReviewView.swift:252). If the new run fails or the person leaves, they have nothing.
- If games in a batch fail, the card just returns to its starting state.

### 7.3 Coach Insights

**Entry points:** the card in Games (after one game is analyzed) and Insights in Train.

| Section | Leads to |
|---|---|
| Next for you | Opening practice, a unit, or your mistakes |
| By phase | Information only: opening, middlegame, endgame accuracy |
| Your openings | Practice on positions from your own games |
| Focus | Up to 4 blind spots, plus Your mistakes (up to 10, which also saves them to Train) |

Profiles are built in [CoachInsightsEngine.build](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsights.swift:127) and are not stored. A message says how many games they are based on, but advice appears after a single game.

**Gap:** the coach can recommend a locked unit. [learnSession](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsightsView.swift:36) starts it without unlocking it. The unit stays locked in Learn, and [practicedUnits](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:200) leaves it out of the mix. ([#9](improvements.md#9-let-coach-advice-open-the-unit-it-recommends))

## 8. You and settings

**Entry point:** the You tab, in [YouView](/Users/hitesh/projects/outpost/Outpost/Sources/You/YouView.swift:4).

| Flow | Steps | Feedback and states | Stored in |
|---|---|---|---|
| Rating and streak | Read only | Chart appears after 2 scored puzzles | `state.json` |
| Skill map | Expand All skills. Rows can't be tapped | "x of 21 solid" | `state.json` |
| What the levels mean | Expand | The only place levels are explained | Static text |
| chess.com username | Edit, Save | Haptic only. An invalid name [does nothing](/Users/hitesh/projects/outpost/Outpost/Sources/You/YouView.swift:124). A player that doesn't exist is only reported in Games | `state.json` |
| Board and pieces | Tap a board or set, or add a pack | Applied at once. Packs can be switched back | `UserDefaults`, `Packs/` |
| Analysis level | Pick from 4 levels | Shows what each catches, misses and takes | `state.json` |
| Speed test | Runs by itself the first time, or Re-test | Spinner, result, or "Test didn't finish" | `state.json` |
| Coordinates, haptics, sounds | Toggle | Turning sounds on plays one | `state.json` |
| Reset progress | Tap, confirm | Returns to onboarding without saying so | Clears `state.json` except settings |

```mermaid
flowchart TD
    A["Reset progress"] --> B{"Confirm?"}
    B -- "Cancel" --> Y["You tab"]
    B -- "Reset" --> C["Levels, ratings, reviews and saved positions cleared"]
    C --> D["Settings and games kept"]
    D --> E["Onboarding"]
    E -- "Username page starts empty" --> F["Saved username is overwritten"]
    F --> Y2["Lands on You, not Learn"]
```

The [confirmation text](/Users/hitesh/projects/outpost/Outpost/Sources/You/YouView.swift:116) doesn't mention that saved positions go, that games stay, or that onboarding starts again.

**Gap:** the speed test shares one engine with game analysis. If a batch is running, the test's timing includes waiting for other searches, so it can report the phone as slower than it is. The wait happens in [acquire](/Users/hitesh/projects/outpost/Outpost/Sources/Games/StockfishService.swift:165), inside the timed part of [benchmark](/Users/hitesh/projects/outpost/Outpost/Sources/Games/StockfishService.swift:176).

## 9. Where state is stored

| What | Where | Written | If it can't be read |
|---|---|---|---|
| Progress, rating, reviews, saved positions, settings | `Application Support/state.json` via [Store](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:112) | 0.6 s after a change, and on entering the background | [Starts fresh](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:123) with no copy kept |
| Games, analyses, sync markers | `Application Support/games.json` via [GamesStore](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:88) | 0.7 s after a change, and on entering the background | Copied to [games.corrupt.json](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:139) |
| Board theme, piece set | `UserDefaults` | At once | Default used |
| Imported packs | `Application Support/Packs/` | On import | Skipped |
| Last sparring rating and side | `UserDefaults` | Start of a game | Default used |
| Shared links waiting | App Group `shareInbox` | By the share extension | Ignored |

**Memory only:** lesson step, drill step, session position, sparring game, single-game analysis in progress, the batch queue, the banner and the error card.

The games list keeps every analyzed, pasted or sparring game, plus up to [150](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:124) unanalyzed chess.com games.

## 10. How the flows connect

```mermaid
flowchart LR
    Learn["Learn an idea"] --> Mix["Daily mix keeps it fresh"]
    Mix -- "Check-up passed" --> Level["Level goes up"]
    Mix -- "Check-up failed" --> Weak["Weak spot"]
    Weak --> Learn
    Play["Play: sparring or chess.com"] --> Review["Review"]
    Review -- "Person taps Practice this" --> Mix
    Review -- "Person taps Train" --> Learn
    Review --> Coach["Coach Insights"]
    Coach --> Learn
    Mix -. "No link today" .-> Play
    Learn -. "No link today" .-> Play
```

The learning half is automatic: lessons feed the mix, and the mix finds weak spots. The playing half depends on the person tapping the right buttons. Nothing at the end of a lesson or mix suggests playing, and playing or reviewing doesn't count towards the streak. Closing that gap is the main theme of [improvements.md](/Users/hitesh/projects/outpost/docs/ux/improvements.md).
