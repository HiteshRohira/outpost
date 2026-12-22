# Tracking plan

What to measure in each flow, how to do it without collecting personal data, and where each event goes in the code.

**Today.** The app has developer logging only. [Log](../../Outpost/Sources/Shared/Log.swift#L6) writes to Apple's system log in five categories: `sparring`, `review`, `engine`, `nav` and `hang`. Those messages help with debugging but can't answer questions such as "how many lessons are finished?" There is no analytics code and no event history.

**Basis.** Commit `e941131` plus the uncommitted changes on 19 December 2026. Flow details are in [flows.md](flows.md).

## 1. Questions to answer

1. Do new people finish onboarding and a first lesson on day one?
2. Do people come back to the Daily mix, and finish it?
3. Does playing or reviewing a game lead to practice?
4. Where do imports and analysis fail, and how long does analysis take?
5. Which changes in [improvements.md](improvements.md) made a difference?

## 2. Approach: on the phone first

1. **Record locally.** Append events to one file on the phone. No account, no third-party code, no network.
2. **Show it to the person.** Add "Your activity data" in You: a short summary, an on/off switch, Export and Delete.
3. **Learn from people who choose to share.** Testers export the file and send it themselves. The export screen shows exactly what is in it.
4. **Use Apple's tools for the rest.** App Store Connect gives installs and retention from people who agreed to share with developers. MetricKit gives crash and hang reports on the phone, which can join the export.
5. **Decide on uploading later.** If the app grows, offer an opt-in upload of daily counts, not raw events. This plan doesn't need it.

**The limit of this approach.** Local data answers "how is this person doing?" Comparing many people needs exports from testers, so early funnels will rest on small numbers. Treat them as clues and back them up by watching a few people use the app.

### Privacy rules

| Never record | Record instead |
|---|---|
| chess.com username or opponent names | `has_username`: yes or no |
| Game ids, links, PGN or positions | Source and number of moves in a range |
| Text that was typed, pasted or shared | Kind of input: PGN, game link, profile link, other |
| Full error messages | A short fixed reason, such as `network` |
| Exact rating | A 200-point range |

- Keep 90 days, then delete. Keep the file out of device backups.
- Turning tracking off stops recording at once. Reset progress should offer to delete this file too.
- Only property names listed in this document are allowed. Check that in a debug build.
- Review the existing logs: they print game ids as [public](../../Outpost/Sources/Games/GameReviewView.swift#L413). A chess.com id identifies a public game and its players, so mark it private.
- The repository has no `PrivacyInfo.xcprivacy` file. The app uses `UserDefaults`, which Apple requires apps to declare there before App Store submission. That is needed with or without this plan.

### A small recorder

This sketch was compiled and run on its own, outside the app: 500 events were saved in order, the file was excluded from backup, and delete worked. It is not in the app. It still needs the 90-day clean-up and the export.

```swift
import Foundation

/// Records what happens in the app, on this phone only. Nothing here uses the network.
final class Track: @unchecked Sendable {
    static let shared = Track()

    private struct Entry: Codable {
        let name: String
        let at: Date
        let session: String
        let version: String
        let props: [String: String]
    }

    private let queue = DispatchQueue(label: "outpost.track", qos: .utility)
    private let session = UUID().uuidString
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private let url: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) {
        url = directory.appendingPathComponent("activity.jsonl")
    }

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "track.enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "track.enabled") }
    }

    /// The serial queue keeps events in the order they were sent.
    func log(_ name: String, _ props: [String: String] = [:]) {
        guard enabled else { return }
        let entry = Entry(name: name, at: Date(), session: session, version: version, props: props)
        queue.async { [url] in
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard var line = try? encoder.encode(entry) else { return }
            line.append(0x0A)
            if let file = try? FileHandle(forWritingTo: url) {
                defer { try? file.close() }
                _ = try? file.seekToEnd()
                try? file.write(contentsOf: line)
            } else {
                try? line.write(to: url)
                var target = url
                var values = URLResourceValues()
                values.isExcludedFromBackup = true // keep it out of iCloud and computer backups
                try? target.setResourceValues(values)
            }
        }
    }

    func deleteAll() { queue.async { [url] in try? FileManager.default.removeItem(at: url) } }
}
```

**Sessions.** The sketch starts a session at each app launch. Start a new one after 30 minutes in the background as well, or a phone that keeps the app open for days will look like one long visit.

## 3. Properties on every event

Added by the recorder: `name`, `at`, `session`, `version`.

Added by the caller where a flow has a start and an end: `run`, a random id that joins the two. **An abandoned flow is a start with no matching end.** That also catches the app being closed, which no "abandoned" event can.

Ranges used below:

- `rating_range`: 200-point steps
- `moves_range`: under 20, 20 to 39, 40 to 59, 60 or more
- `seconds`: rounded to a whole number

## 4. Events by flow

### Onboarding

| Event | When | Properties | Hook |
|---|---|---|---|
| `onboarding_started` | Page 1 first shown | `reason`: first_launch, reset | [OnboardingView](../../Outpost/Sources/Onboarding/OnboardingView.swift#L18). Guard against repeat appearances |
| `onboarding_step_viewed` | Page changes | `page`: welcome, experience, username | [footer button](../../Outpost/Sources/Onboarding/OnboardingView.swift#L145) |
| `onboarding_completed` | Finish | `experience`: 0 to 3, `username`: added, skipped, invalid, `seconds` | [finish](../../Outpost/Sources/Onboarding/OnboardingView.swift#L166). Work out `invalid` before the field is replaced |

### Learn

| Event | When | Properties | Hook |
|---|---|---|---|
| `lesson_started` | Lesson opens | `run`, `unit`, `source`: learn, unit_page, coach, key_moment, train, `replay` | [LearnFlowView](../../Outpost/Sources/Learn/LearnView.swift#L91), and [flowView in the review](../../Outpost/Sources/Games/GameReviewView.swift#L430), which has its own copy |
| `lesson_step_viewed` | Step changes | `run`, `unit`, `step`, `kind`: card, worked, guided | [advance](../../Outpost/Sources/Learn/LessonFlowView.swift#L107) |
| `lesson_finished` | Last step reached | `run`, `unit`, `seconds`, `next`: practice, later | [completion](../../Outpost/Sources/Learn/LessonFlowView.swift#L113). Record `next` from the two end buttons |
| `lesson_closed` | Close tapped | `run`, `unit`, `step` | [close button](../../Outpost/Sources/Learn/LessonFlowView.swift#L75) |
| `drill_finished` | Rules drill complete | `run`, `drill`, `misses` | [moved](../../Outpost/Sources/Learn/RulesLessonView.swift#L223) |
| `test_out_finished` | Third puzzle, or closed early | `run`, `unit`, `passed`, `solved` | [finishSession](../../Outpost/Sources/Puzzles/PuzzleSessionView.swift#L132) |
| `level_changed` | Unit level moves | `unit`, `from`, `to`, `cause`: lesson, practice, check, test_out, `attempts` | [record](../../Outpost/Sources/Model/Store.swift#L353), [completeLesson](../../Outpost/Sources/Model/Store.swift#L204), [applyTestOut](../../Outpost/Sources/Model/Store.swift#L219) |

### Puzzles and Daily mix

| Event | When | Properties | Hook |
|---|---|---|---|
| `session_started` | Session opens | `run`, `kind`: mix, practice, test_out, personal, mistakes, opening, `size`, `due_reviews`, `due_checks` | [setup](../../Outpost/Sources/Puzzles/PuzzleSessionView.swift#L67) |
| `puzzle_solved` | Puzzle ends | `run`, `context`, `unit`, `result`: clean, assisted, failed, `hints`, `misses`, `seconds` | [onFinished](../../Outpost/Sources/Puzzles/PuzzleSessionView.swift#L100) |
| `session_finished` | Summary shown | `run`, `kind`, `solved`, `clean`, `early` | [finishSession](../../Outpost/Sources/Puzzles/PuzzleSessionView.swift#L132) |
| `mix_day_completed` | 12th mix puzzle of the day | `minutes_since_first`, `streak` | [noteMixProgress](../../Outpost/Sources/Model/Store.swift#L344). Send only when the count reaches 12 |
| `next_step_tapped` | Summary button used | `kind`, `target`: keep_going, next_unit, lesson, play, done | [SessionSummaryView](../../Outpost/Sources/Puzzles/PuzzleSessionView.swift#L373) |

`session_finished` doesn't fire when someone closes before solving anything. The missing end covers that.

### Sparring

| Event | When | Properties | Hook |
|---|---|---|---|
| `sparring_setup_opened` | Sheet opens | `source`: learn, train, games | [sparringSheet](../../Outpost/Sources/Sparring/SparringView.swift#L551). Add a source argument |
| `sparring_started` | Game appears | `run`, `band`, `side`, `band_source`: last, chesscom, default | [start](../../Outpost/Sources/Sparring/SparringView.swift#L109) |
| `sparring_finished` | Result decided | `run`, `band`, `result`, `reason`, `moves_range`, `take_backs`, `seconds` | [finish](../../Outpost/Sources/Sparring/SparringView.swift#L203), beside the existing log |
| `sparring_abandoned` | Closed with no result | `run`, `moves_range` | [close button](../../Outpost/Sources/Sparring/SparringView.swift#L419) |
| `sparring_review_opened` | Review tapped | `run` | [SparringSheet](../../Outpost/Sources/Sparring/SparringView.swift#L531) |
| `sparring_engine_failed` | No move returned | `run`, `moves_range` | [scheduleReply](../../Outpost/Sources/Sparring/SparringView.swift#L150) |

### Games: import and sync

| Event | When | Properties | Hook |
|---|---|---|---|
| `username_saved` | Name changes | `source`: onboarding, games, you, share, paste | Each place that sets it. Better to add one `Store.setUsername(_:source:)` first |
| `sync_finished` | Fetch ends | `result`: ok, not_found, network, busy, `new_games`, `seconds`, `trigger`: active, tab, pull | [refresh](../../Outpost/Sources/Games/GamesStore.swift#L193) |
| `import_finished` | Paste or share ends | `source`: paste, share, `input`: pgn, game_link, profile_link, other, `result`: ok, duplicate, or a reason below | [submit](../../Outpost/Sources/Games/GamesView.swift#L297), [consumeInbox](../../Outpost/Sources/Games/GamesStore.swift#L427) |
| `banner_action` | Banner opened, dismissed or timed out | `kind`: new_game, shared, `action` | [MainTabs](../../Outpost/Sources/OutpostApp.swift#L76) |
| `game_removed` | Remove tapped | `source`, `analyzed` | [delete](../../Outpost/Sources/Games/GamesStore.swift#L274) |

Import reasons: `need_username`, `not_found`, `invalid`, `network`, `busy`, `no_such_player`. They match [ImportError](../../Outpost/Sources/Games/GamesStore.swift#L40) and [ChessComError](../../Outpost/Sources/Games/ChessComClient.swift#L28).

The share extension runs as a separate process and shouldn't write to this file. Record the result when the app reads the inbox.

### Games: analysis, review and coach

| Event | When | Properties | Hook |
|---|---|---|---|
| `analysis_started` | Engine work begins | `run`, `mode`: single, batch, reanalyze, `level`, `moves_range`, `estimate_seconds` | [analyzeIfNeeded](../../Outpost/Sources/Games/GameReviewView.swift#L406), [startBatchAnalysis](../../Outpost/Sources/Games/GamesStore.swift#L282) |
| `analysis_finished` | Work ends | `run`, `result`: ok, failed, cancelled, `seconds`, `misses`, `key_moments` | Same places. `misses` needs [analyze](../../Outpost/Sources/Games/GameAnalyzer.swift#L109) to return it |
| `batch_finished` | Batch ends | `asked`, `done`, `failed`, `cancelled`, `seconds` | End of [startBatchAnalysis](../../Outpost/Sources/Games/GamesStore.swift#L386) and [cancelBatchAnalysis](../../Outpost/Sources/Games/GamesStore.swift#L400) |
| `review_opened` | Game ready on screen | `run`, `source`: list, banner, import, sparring, `analyzed` | [setUp](../../Outpost/Sources/Games/GameReviewView.swift#L344) |
| `key_moment_action` | Card used | `run`, `action`: jump, save, train, `motif` | [KeyMomentCard](../../Outpost/Sources/Games/GameReviewView.swift#L556) |
| `coach_opened` | Insights shown | `source`: games, train, `games_range` | [CoachInsightsView](../../Outpost/Sources/Games/CoachInsightsView.swift#L77) |
| `coach_action` | Recommendation used | `source`, `kind`: opening, unit, mistakes, `unit`, `locked` | [CoachLauncher.session](../../Outpost/Sources/Games/CoachInsightsView.swift#L20) |

### You and app health

| Event | When | Properties | Hook |
|---|---|---|---|
| `app_opened` | App becomes active | `due_reviews`, `due_checks`, `streak` | [scenePhase](../../Outpost/Sources/OutpostApp.swift#L23). Only after 30 minutes away |
| `setting_changed` | Setting changes | `setting`, `value` (fixed choices only) | [Store setters](../../Outpost/Sources/Model/Store.swift#L484) and [Appearance](../../Outpost/Sources/Shared/Appearance.swift#L107). Imported packs are recorded as `imported`, never by name |
| `benchmark_finished` | Speed test ends | `result`, `ms_per_move`, `batch_running` | [runBenchmark](../../Outpost/Sources/You/AnalysisSettingsView.swift#L136) |
| `progress_reset` | Reset confirmed | `days_used`, `units_solid` | [resetProgress](../../Outpost/Sources/Model/Store.swift#L477). Read the values before clearing |
| `save_file_unreadable` | Load fails | `file`: state, games | [Store.init](../../Outpost/Sources/Model/Store.swift#L123), [GamesStore.init](../../Outpost/Sources/Games/GamesStore.swift#L139) |
| `app_hang` | Main thread stuck over 1 second | `seconds`, `tab` | [HangWatch](../../Outpost/Sources/Shared/Log.swift#L18) |

## 5. Funnels

```mermaid
flowchart LR
    subgraph F1["First day"]
        A1["onboarding_started"] --> A2["onboarding_completed"] --> A3["lesson_started"] --> A4["lesson_finished"] --> A5["session_finished"]
    end
    subgraph F2["Game to practice"]
        B1["sparring_finished or import ok"] --> B2["review_opened"] --> B3["analysis_finished: ok"] --> B4["key_moment_action: save or train"] --> B5["puzzle_solved: personal"]
    end
```

| Funnel | Steps | Time limit | If it drops |
|---|---|---|---|
| First day | Onboarding started, completed, lesson started, lesson finished, first practice finished | 24 hours | Split by experience level. Look at the last lesson step seen |
| Lesson | Started, each step, finished, practice started | Same run | The step with the largest loss needs rewriting or splitting |
| Level up | Lesson finished, level 2, level 3, level 4 | 14 days | Long time at level 2 suggests hard puzzles or an unclear goal |
| Daily mix | App opened with something due, mix started, 12 solved | Same day | Not started points to visibility. Not finished points to length |
| Sparring | Setup opened, started, finished, reviewed | Same day | Finished but not reviewed points to the result screen |
| Game to practice | Finished or imported, reviewed, analyzed, saved or trained, position solved | 3 days | This is the main link between playing and learning |
| Connect chess.com | Username saved, sync ok, first review, batch done | 7 days | `not_found` points to typing mistakes |

## 6. Key measures

**Main measure: learning days per week.** A day counts when the person does at least two of these: finish a lesson or practice session, complete the Daily mix, or finish or review a game. It rewards the loop, not time spent. Once the Today plan exists, use the same rule for both.

| Measure | How to work it out | Why |
|---|---|---|
| First lesson on day one | People with `lesson_finished` within 24 hours / people who completed onboarding | Early value |
| Mix completion | Days with `mix_day_completed` / days with a mix started | Is 12 the right size? |
| Game to practice | Reviews with a save, train, or personal puzzle within 3 days / all reviews | Is the loop working? |
| Sparring games kept | `sparring_review_opened` / `sparring_finished` | Games lost today |
| Import success | `ok` and `duplicate` / all imports | Reliability |
| Analysis success | `ok` / (`ok` + `failed`). Show `cancelled` separately | Leaving early isn't an engine failure |
| Analysis time | Middle value and slowest tenth, by level and game length | Is the default level right? |
| Estimate accuracy | `seconds` / `estimate_seconds` | Can people trust the time shown? |
| Memory check pass rate | Checks that raise a level / checks completed | Is learning lasting? |
| Hangs | `app_hang` per 100 sessions | Smoothness |

**Watch alongside, so a gain in one place doesn't hide a loss elsewhere:** hints per puzzle, failed puzzle rate, sessions closed with nothing solved, and settings turned off.

There are no targets yet, because there is no baseline. Record for two weeks, write down the starting values, then set a target for each change before building it.

## 7. Measuring the improvements

| Change | Main measure | Also check |
|---|---|---|
| Keep sparring games | Sparring games kept, games resumed | Very short games in the list |
| Better endings | `next_step_tapped` that isn't Done | Sessions closed with nothing solved |
| Game to practice | Game to practice | Mix completion, in case reviews crowd it |
| Today plan | Learning days per week | Use of Train and Games directly |
| New onboarding | First lesson on day one | Onboarding completion and time |
| Analysis queue | Cancelled analyses, batch results | Hangs, speed on older phones |
| Reminders | Return within a day of something being due | Reminders turned off |

Compare by app version, the same number of days after install. This isn't a controlled test, so other causes are possible. Change one large thing per version where you can.

## 8. Getting the numbers right

- **Screens can appear more than once.** SwiftUI may call `onAppear` again, so send start events from a button or behind a flag.
- **Cancelled is not failed.** Closing a review ends its analysis. [analyzeIfNeeded](../../Outpost/Sources/Games/GameReviewView.swift#L421) logs both as an error today, but includes whether it was cancelled.
- **Lesson puzzles leave early.** [Store.record](../../Outpost/Sources/Model/Store.swift#L357) returns before rating guided puzzles. An event placed below that line misses them.
- **A successful sync can bring nothing.** The server may answer "unchanged". Record `ok` with zero new games.
- **The Daily mix is recognized by [its title](../../Outpost/Sources/Puzzles/PuzzleSessionView.swift#L102).** Renaming or translating the title would break both progress and tracking. Give it a proper type first.

## 9. Build order

1. Recorder, switch, Export and Delete, with `app_opened`, `onboarding_completed`, `lesson_started`, `lesson_finished`, `session_started` and `session_finished`.
2. Sparring, import and analysis events. These cover the known losses and failures.
3. Review, coach, level and next-step events, before the Today plan is built.
4. MetricKit reports in the export, and a small script that turns exports into the funnels above.

**Test each event** by running the flow once, exporting, and checking for one start, one end, the right properties and nothing personal. Include closing the app half-way through.
