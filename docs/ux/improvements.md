# UX improvements, in priority order

The app teaches well inside a lesson or puzzle. It is weaker between things: what to do next, what happens after a game, and what survives when someone leaves a screen. The highest-value work is making sure nothing the person did is lost, then joining Learn, Train and Games into one daily loop.

**How to read this.** Evidence comes from reading the code (commit `e941131` plus uncommitted changes, 19 December 2026). No usage data exists yet, so impact is a judgment, not a measurement. The measures named here are defined in [tracking.md](/Users/hitesh/projects/outpost/docs/ux/tracking.md). The flows are in [flows.md](/Users/hitesh/projects/outpost/docs/ux/flows.md).

**Already fixed (20 December 2026, uncommitted), so skip these parts below:** the username is kept after a reset and the app opens on Learn (#1), closing an unfinished sparring game asks first (#1, it still isn't saved), an invalid username is explained everywhere (#5), a failed share keeps its error (#6), and stat tiles and path rows work at large text sizes (#12).

**Effort:** S is up to about 2 developer days, M about a week, L two weeks or more.

| # | Change | Impact | Effort |
|---|---|---|---|
| [1](#1-stop-losing-the-users-games-settings-and-results) | Stop losing the user's games, settings and results | High | M |
| [2](#2-give-every-session-a-clear-ending-and-next-step) | Give every session a clear ending and next step | High | S |
| [3](#3-turn-each-game-into-practice) | Turn each game into practice | High | M |
| [4](#4-show-one-plan-for-today) | Show one plan for today | High | M |
| [5](#5-make-onboarding-prove-its-value-and-check-its-inputs) | Make onboarding prove its value and check its inputs | High | M |
| [6](#6-make-imports-and-analysis-dependable) | Make imports and analysis dependable | High | M |
| [7](#7-make-the-board-work-with-voiceover) | Make the board work with VoiceOver | High for those affected | L |
| [8](#8-use-one-plain-set-of-words) | Use one plain set of words | Medium | S |
| [9](#9-let-coach-advice-open-the-unit-it-recommends) | Let coach advice open the unit it recommends | Medium | S |
| [10](#10-pitch-sparring-at-the-right-level-and-make-it-repeatable) | Pitch sparring at the right level and make it repeatable | Medium | S |
| [11](#11-merge-the-overlapping-own-game-entry-points) | Merge the overlapping own-game entry points | Medium | M |
| [12](#12-fix-contrast-text-size-and-motion) | Fix contrast, text size and motion | Medium | M |
| [13](#13-let-lessons-resume) | Let lessons resume | Medium | S |
| [14](#14-offer-optional-reminders) | Offer optional reminders | Medium, uncertain | M |

## 1. Stop losing the user's games, settings and results

**Problem.** Several ordinary actions throw away work without warning. A full sparring game can take half an hour and disappear with one tap.

**Evidence**

- A sparring game is only saved from [Review with Stockfish](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:530). [Done](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:478), the close button and quitting the app all discard it. Close has no confirmation, although Resign does.
- Finishing onboarding after a reset [saves an empty username](/Users/hitesh/projects/outpost/Outpost/Sources/Onboarding/OnboardingView.swift:168) over the one that was [deliberately kept](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:480). The same happens to a profile shared in before page 3 is open.
- Re-analyzing [deletes the saved analysis](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameReviewView.swift:252) before the new one exists.
- If `state.json` can't be read, the app [starts fresh](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:123) and the next save replaces the file. Games already [keep a copy](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:139) in the same situation.

**Change**

1. Save a sparring game after each move. Offer "Resume game" on the sparring row, and add every finished game to Games whether or not it is reviewed.
2. On close, offer Keep for later, Resign and Cancel.
3. Fill the onboarding username from settings, and set the tab to Learn when onboarding finishes.
4. Keep the old analysis on screen until the new one succeeds.
5. Copy an unreadable `state.json` aside before continuing.

**Done (20 December 2026, uncommitted).** Items 1 and 3. A sparring game is saved after every move and can be resumed from the sparring row, and every finished game goes to Games. Item 2 is no longer needed: closing keeps the game, so nothing is asked. Items 4 and 5 are still open.

**Expected impact.** More sparring games reviewed, and fewer moments that make the app feel unsafe. Watch `sparring_abandoned` and the share of finished games that are reviewed.

**Effort:** M. Items 3 to 5 are each S and can ship first.

**Risks.** Very short games could clutter the list, so skip games under two moves. Resuming must rebuild the position history, or the repetition rule will be wrong.

## 2. Give every session a clear ending and next step

**Problem.** Sessions end with "Done" at the moment the person is most willing to continue. They also can't see how close the next level is, and the one rule shown is incomplete.

**Evidence**

- Only practice offers [Keep going](/Users/hitesh/projects/outpost/Outpost/Sources/Puzzles/PuzzleSessionView.swift:442). Daily mix, test-out and coach sessions offer only Done.
- The store already reports [the newly unlocked unit](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:401), and nothing displays it.
- The unit page says "Get 8 of 10 clean to reach Solid". The code also needs [12 attempts](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:42), and a session is 10 puzzles. A perfect first session therefore ends without reaching Solid or explaining why.
- After the rules lesson, the app names the next step but only offers [Done](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/RulesLessonView.swift:134).

**Change.** Make the main button on each summary the next useful step, with Done second:

| After | Main button |
|---|---|
| Unit reaches Solid, or test-out passed | Start the next unit |
| Practice, not Solid yet | Keep going, with "8 of 10 clean, 2 more puzzles to go" |
| Daily mix | Continue your lesson, or play a game |
| Test-out failed | Start the lesson, or practice if the lesson is done |
| Rules lesson | Start Checkmate in one |
| Coach session | Back to insights, or the next recommendation |

Either remove the 12-attempt rule or show it. Showing a counter is the safer first step. Also end a test-out at the first miss.

**Expected impact.** More people start a second unit and more sessions lead to another. Watch `next_step_tapped` and lesson to Solid.

**Effort:** S.

**Risks.** Too much pushing would hurt the calm tone, so keep Done equally easy to reach and don't start anything automatically.

## 3. Turn each game into practice

**Problem.** Reviewing a game is the app's most personal feature, but the lessons from it only reach Train if the person adds them one at a time. The button that does this is mislabeled.

**Evidence**

- [Practice this](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameReviewView.swift:619) doesn't start practice. It files the position, then turns into a disabled "Added" with no mention of Train or the Daily mix.
- A review ends after the last key moment card. There is no summary or follow-up.
- In Coach Insights, opening Your mistakes [saves the same kind of position](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsightsView.swift:46) without saying so. One screen asks and the other doesn't.
- Reviews and sparring don't count towards the streak. [logActivity](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:444) is only called for puzzles and lessons.

**Change**

1. Replace the per-card button with one action under the key moments: "Practice these 3 positions". It starts a session at once and saves them for review.
2. Keep a small "Save for later" on each card, with the confirmation "Saved. It will be in your next Daily mix", and allow undo.
3. Store and show where a position came from. [personalSource](/Users/hitesh/projects/outpost/Outpost/Sources/Model/AppState.swift:215) is already written but never read, so a solved position could link back to its game.
4. Count a finished sparring game or a reviewed game as activity for the day.

**Expected impact.** Clear rise in the share of reviews that lead to practice, which is the link that makes play feed learning.

**Effort:** M.

**Risks.** Many saved positions could crowd out other work. The mix already limits reviews to [half](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:299). Add a cap per game too. Counting games as activity changes what a streak means, so explain it once.

## 4. Show one plan for today

**Problem.** Learn, Train and Games each suggest something different. Nobody decides for the person, and nothing marks the day as finished except a puzzle count.

**Evidence**

- Learn has [Up next](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LearnView.swift:118), Train has [Daily mix](/Users/hitesh/projects/outpost/Outpost/Sources/Train/TrainView.swift:140) and [Focus from your games](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsightsView.swift:505), and Insights has [Next for you](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsightsView.swift:265). All four compete.
- The same weak spot can be the main card in Learn, a row in Train and part of the mix.
- The default tab is Learn, so due reviews are only hinted at by a dot on another tab.
- Someone who plays regularly sees an empty Train tab on the first day, because unlocked units [don't count as practiced](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:200) until they do a lesson.

**Change.** Put a Today card at the top of Learn with up to three steps, chosen from what exists:

1. **Keep it fresh:** the Daily mix, if reviews or check-ups are due.
2. **Learn something:** the next lesson step, or the weak spot.
3. **Use it:** play a sparring game, or review the newest game.

Each step ticks off, and finishing two of the three counts as a full day. Build it in one place, for example `DailyPlan`, and let Train and Insights read the same answer. Keep the four tabs.

**Expected impact.** A faster first action each day and more days that mix learning with play. Watch days with two or more activity types.

**Effort:** M. Do items 2 and 3 first, because the card needs those links to work.

**Risks.** A rigid plan can feel like homework, so keep everything else open. If a third card is added without removing the Up next card, the crowding gets worse.

## 5. Make onboarding prove its value and check its inputs

**Problem.** Onboarding asks two questions and shows nothing of the product. A wrong answer is hard to fix, and a mistyped username fails later, on another tab.

**Evidence**

- Starting rating comes only from the [self-described level](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:240). It can't be changed later without a full reset.
- Page 3 [replaces Back with Skip](/Users/hitesh/projects/outpost/Outpost/Sources/Onboarding/OnboardingView.swift:151).
- An invalid name is dropped silently here, does nothing on Save in [You](/Users/hitesh/projects/outpost/Outpost/Sources/You/YouView.swift:124), and disables Save in [Games](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesView.swift:206). That is three behaviors for one mistake.
- A name that doesn't exist is only reported in Games, after a fetch.

**Change**

1. After the experience question, offer three quick puzzles (or one drill for Never played). Use them to set the starting point and say so: "Starting you at Forks". Allow skipping.
2. Check the username with chess.com while the person waits a moment, and show "Found 24 recent games" or a clear error. Let them continue if offline.
3. Put Back on every page.
4. If games were found, mention that the first review is ready in Games, and start fetching straight away.
5. Add "Change my starting level" in You that adjusts unlocks and rating without a reset.

**Expected impact.** More people finish a first lesson, with fewer starting in the wrong place. Connected users see their games on day one.

**Effort:** M.

**Risks.** Every extra step can lose people. Keep the puzzles under a minute, and compare onboarding completion before and after. Three puzzles give a rough placement, so let later results correct it.

## 6. Make imports and analysis dependable

**Problem.** Bringing games in and analyzing them can fail without a clear message, and some results are quietly wrong.

**Evidence**

- When a shared game fails to import, [the error is set](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:447) and then [cleared](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:205) by the refresh that runs next. Permanent failures are also removed from the inbox, so the share vanishes.
- Errors appear only in the Games tab, with no Retry button.
- A pasted game with unfamiliar names [assumes the person was White](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:577). The doubt is saved but never shown.
- [Removed](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:274) chess.com games return when that month is fetched again.
- A single analysis belongs to the review screen and [stops when it closes](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameReviewView.swift:67). Batch analysis survives moving around the app.
- In a batch, a game that fails is [skipped without a message](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GamesStore.swift:377).
- The speed test can run during a batch on the same engine, which makes the phone look slower than it is.

**Change**

1. Keep import errors separate from sync errors. Show them wherever the person is, with the reason and a fix: Retry, Add username or Paste PGN.
2. Ask "Which side did you play?" when the side is unknown, before analyzing.
3. Remember removed games, and offer Undo.
4. Move all analysis into one queue in `GamesStore`. Opening a game moves it to the front, leaving the screen doesn't stop it, and each game shows Waiting, Analyzing, Done or Failed.
5. Report batch results: "4 analyzed, 1 failed. Try again".
6. Hold the speed test until the queue is empty.

**Expected impact.** Fewer lost imports, more completed analyses, and coach advice that describes the right player.

**Effort:** M. Items 1 to 3 are S each. The queue is most of the work.

**Risks.** Long analysis uses battery and warms the phone. Keep the five-game limit, pause in Low Power Mode, and don't promise work while the app is closed, because iOS decides that.

## 7. Make the board work with VoiceOver

**Problem.** Someone using VoiceOver can't play a move, so lessons, puzzles and sparring can't be completed.

**Evidence.** [BoardView](/Users/hitesh/projects/outpost/Outpost/Sources/Board/BoardView.swift:61) hides all its contents and presents one element called "Chess board". Moves only work through a [drag gesture](/Users/hitesh/projects/outpost/Outpost/Sources/Board/BoardView.swift:259). The promotion choices are inside the same hidden area. Nothing announces the opponent's move, and the new game banner disappears after 8 seconds.

**Change**

1. Expose 64 squares as elements, such as "Knight, white, g1", ordered by rank, with double-tap to select and move.
2. Announce moves, check, results, and "Not that, try again".
3. Make the promotion picker reachable.
4. Add a "Type a move" option that accepts notation such as `Nf3`. It also helps people who can't drag precisely.
5. Keep the banner until it is dismissed when VoiceOver is on.

**Expected impact.** The core of the app becomes usable for people who are currently shut out. Typed moves also make scripted interface tests easier.

**Effort:** L.

**Risks.** Sixty-four elements on every small board would be exhausting, so give [mini boards](/Users/hitesh/projects/outpost/Outpost/Sources/Board/BoardView.swift:299) a one-sentence description instead. Test with VoiceOver users before calling it finished.

## 8. Use one plain set of words

**Problem.** The same idea has several names, and some names mean two things. People can't build a mental model of progress.

**Evidence**

| Today | Why it confuses | Use instead |
|---|---|---|
| "Solid" for level 3, "mastered" in [Learn](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LearnView.swift:209), "Completed" for the section | Mastered is also the name of [level 4](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/Curriculum.swift:252) | "Solid" everywhere for level 3 |
| "Solid session" in the [summary](/Users/hitesh/projects/outpost/Outpost/Sources/Puzzles/PuzzleSessionView.swift:461) | Sounds like reaching Solid | "Good session" |
| "Surprise check-up", "Check-up due", "Slipped on a check-up" | Check-ups are explained only by hints on the unit page. The last label also shows when the slip came from practice | "Memory check", explained in one line the first time |
| [Expert: "a week on"](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/Curriculum.swift:259) | The waits are 20 hours, then 3 days | "still recall it days later", or lengthen the wait |
| "Clean" | Never defined | "First try, no hints" |
| "Puzzle rating" and "Unit rating" | Different numbers, similar names | Show puzzle rating only. Keep unit rating under Stats |
| "Maia", "Sparring" and "Partner" | Maia is only credited at the bottom of You | "Practice partner", with Maia named in About |
| "Depth 12" | Engine jargon on the main review screen | "Balanced", with depth in settings |
| "acc" | Abbreviation | "Accuracy" or "82%" |

Also show the level name beside the dots, so the dots don't need a legend hidden in You.

**Change.** Adopt the table, keep the words in one file, and add a short tap-for-meaning note on the level card.

**Expected impact.** Fewer misunderstandings about progress. Best checked by asking five people what Solid and a memory check mean.

**Effort:** S.

**Risks.** Current users know the old words, and renaming "Sparring" loses a strong label. If that feels like too much, keep Sparring and drop Maia and Partner from the main screens.

## 9. Let coach advice open the unit it recommends

**Problem.** The coach can send someone to a unit that Learn still shows as locked. Their work there is never mixed into daily practice.

**Evidence.** [learnSession](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsightsView.swift:36) and the key moment [Train button](/Users/hitesh/projects/outpost/Outpost/Sources/Games/GameReviewView.swift:425) don't check for a lock. [completeLesson](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:204) unlocks nothing for normal units. [isUnlocked](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:170) only looks at the saved list and the previous unit, so the unit stays locked even at level 3, and [practicedUnits](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:200) leaves it out. For a beginner, Rook endgames is last on the path, so the mismatch can last for months.

**Change.** Unlock a unit when its lesson is started from the coach or a key moment, and label it in Learn: "Opened from your games". If the unit is far above the person's level, offer an earlier one with the reason.

**Expected impact.** Coach practice shows up in progress and returns in the mix.

**Effort:** S.

**Risks.** Opening a hard unit early can frustrate beginners, so use the unit's starting rating as a guide. Check that the next-unit card doesn't jump to the opened unit and skip basics.

## 10. Pitch sparring at the right level and make it repeatable

**Problem.** The first game can be badly mismatched, and playing again takes several taps.

**Evidence**

- Without a chess.com rating, the partner defaults to [1200](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:270), even for someone who just chose Never played. The [card](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:566) promises "at your level".
- The result card has Review and Done, and [Done returns to setup](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/SparringView.swift:478).
- Games lists sparring games but can't start one.
- If the model fails to load once, it [won't be tried again](/Users/hitesh/projects/outpost/Outpost/Sources/Sparring/MaiaEngine.swift:30) until the app restarts, and the game screen offers only Close.

**Change**

1. Choose the starting partner from chess.com, then onboarding level and past sparring results. Never played should start at Under 1100.
2. After a game, suggest a small step up or down, and offer Rematch with sides swapped.
3. Add "Play a game" to Games, including its empty state.
4. Offer Try again when the model fails, and keep the game.
5. Record how many take-backs were used, and show it in the review.

**Expected impact.** Better first games, more repeat games, and a path to Games for people who don't use chess.com.

**Effort:** S.

**Risks.** Even the lowest band may beat a true beginner, since the model has no level below Under 1100. Say so, and suggest finishing the first units before a full game. A third entry point is fine only if all three open the same flow, as they do now.

## 11. Merge the overlapping own-game entry points

**Problem.** Positions from the person's games appear under several names, with different rules for what is included.

**Evidence**

| Place | Label | What it uses |
|---|---|---|
| Review | Practice this | Saves one position |
| Train | [From your games](/Users/hitesh/projects/outpost/Outpost/Sources/Train/TrainView.swift:85) | Saved positions |
| Train | [Focus from your games](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsightsView.swift:514) | One coach recommendation |
| Coach Insights | [Your mistakes](/Users/hitesh/projects/outpost/Outpost/Sources/Games/CoachInsightsView.swift:240) | Key moments, saved or not |
| Daily mix | No label until opened | Saved positions that are due |

**Change.** Make one "From your games" block in Train, with the top recommendation first and all positions second. Fill it automatically from analyzed games, so saving is optional. Let Coach Insights explain and link to that block instead of running its own version.

**Expected impact.** Train becomes easier to scan, and the app's most personal content is easier to find.

**Effort:** M.

**Risks.** Automatic filling makes the list long. Limit it to the biggest mistakes of recent games. Positions already saved must keep their review dates.

## 12. Fix contrast, text size and motion

**Problem.** Important labels are hard to read in light mode, and larger text sizes will be cut off in places.

**Evidence.** Contrast was calculated from the colors in [Theme](/Users/hitesh/projects/outpost/Outpost/Sources/Shared/Theme.swift:13). The usual target for normal text is 4.5 to 1.

| Use | Contrast on white |
|---|---|
| Green accent text, and white text on green buttons | 3.97 |
| "Check-up due", blue | 3.35 |
| "Weak spot", and white on the orange "Fix it" button | 2.20 |
| Gold | 1.85 |

- Path rows are [fixed at 66 points](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LearnView.swift:284) high, so large text can clip.
- Every board runs a [repeating animation](/Users/hitesh/projects/outpost/Outpost/Sources/Board/BoardView.swift:59), and nothing in the code checks Reduce Motion.
- Close buttons are [34 points](/Users/hitesh/projects/outpost/Outpost/Sources/Puzzles/PuzzleSessionView.swift:204), below the 44 points Apple recommends for touch.

**Change.** Darken text colors in light mode while keeping the current shades for fills. Let rows grow. Stack the three Train tiles at large sizes. Respect Reduce Motion. Enlarge touch areas without changing the look.

**Expected impact.** Easier reading for everyone, especially outdoors and for older players.

**Effort:** M.

**Risks.** The green is part of the brand. Keep it for large shapes and use a darker green for text and button fills.

## 13. Let lessons resume

**Problem.** Being interrupted near the end of a lesson costs the whole lesson. It is worst for beginners, whose first lesson is the longest.

**Evidence.** Lesson and drill steps are [held in memory](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/LessonFlowView.swift:42). The rules lesson has [11 drills](/Users/hitesh/projects/outpost/Outpost/Sources/Learn/RulesLessonView.swift:15) and saves only at the end. [drillsDone](/Users/hitesh/projects/outpost/Outpost/Sources/Model/AppState.swift:221) exists in saved state but nothing uses it.

**Change.** Save the furthest step per unit. Reopen there with a "Start over" option, and make the card say "Continue lesson, 3 of 6". For the rules lesson, save each drill and offer a break after the six pieces.

**Expected impact.** More finished first lessons, most of all for Never played.

**Effort:** S.

**Risks.** Example puzzles are picked when the lesson opens. If the puzzle file changes between versions, the saved step could point to different content, so save the puzzle ids or restart safely.

## 14. Offer optional reminders

**Problem.** Check-ups and reviews depend on the person coming back at the right time, and nothing outside the app tells them.

**Evidence.** The app schedules check-ups after [20 hours](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:26) and [3 days](/Users/hitesh/projects/outpost/Outpost/Sources/Model/Store.swift:27), and reviews from 1 to 35 days. The code has no notifications and no widget. The only signal is a dot on the Train tab, inside the app.

**Change.** After the second completed mix, offer "Remind me when something is due" and ask for a time. Send at most one a day, only when something is due, and name it: "3 reviews and a memory check, about 4 minutes". Schedule it on the phone. Consider a Home Screen widget later.

**Expected impact.** Better return rates and reviews done nearer their due date. This is the least certain item, so measure it.

**Effort:** M.

**Risks.** Reminders can feel like nagging in a calm app, and a refused permission is hard to win back. Ask only after the app has proved useful, avoid streak threats, and stop automatically after several ignored reminders.

## Recommended roadmap

Order follows three rules: stop losing work first, build links before the screen that depends on them, and measure as you go.

| Step | What to do | Why now | Effort |
|---|---|---|---|
| 1 | **Protect the person's work** (#1), with the small fixes from #6: failed shares, unknown side and removed games | Losing a game or getting wrong advice undoes everything else | M |
| 2 | **Add on-device event recording** for lessons, sessions, sparring and analysis, from the [tracking plan](/Users/hitesh/projects/outpost/docs/ux/tracking.md) | Gives a baseline before the larger changes | S |
| 3 | **Better endings and plain words** (#2, #8), with coach unlocks (#9) | Small, visible, and needed by the steps below | M |
| 4 | **Close the loop from game to practice** (#3) and fix sparring level and rematch (#10) | Makes playing feed learning | M |
| 5 | **Today plan** (#4), merging the own-game entry points (#11) | Works only once the links from steps 3 and 4 exist | L |
| 6 | **Onboarding with a quick placement and username check** (#5), and lessons that resume (#13) | New people then arrive in a joined-up app | M |
| 7 | **One analysis queue** (#6, the rest) | Larger technical change with a clear payoff for regular players | M |
| 8 | **Accessible board** (#7), with contrast and text size (#12) | Largest single piece. Start the contrast fixes earlier if there is time between steps | L |

Reminders (#14) come after the Today plan, once there is something worth reminding people about.

**If only one week is available:** do items 3 to 5 of #1, save finished sparring games automatically, fix the cleared share error, and add the next-step buttons from #2.
