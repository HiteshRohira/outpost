# The look: quiet studio

A calm, precise training instrument. Deep slate, one blue, hairlines, and numbers in monospace. The board is the brightest thing on the screen. The first mockup is option B in [design/looks](../design/looks/2026-12-22-options.html).

The app is dark. **You > Light mode** and onboarding switch it to light. It doesn't follow the phone. Every screen must work in both.

## Color means one thing

All colors come from [Theme.swift](../Outpost/Sources/Shared/Theme.swift). Never write a color in a screen.

| Token | Use |
|---|---|
| `page`, `panel` | The screen, and one step up from it |
| `ink`, `quiet` | Main text, and everything secondary. Use `quiet` instead of `.secondary` |
| `line`, `track` | Hairlines and borders, and the empty part of a bar or ring |
| `accent` | Things you can press, and where you are. Never a verdict |
| `success`, `failure`, `warning`, `gold` | How it went: right, wrong, careful, mastered |
| `hint`, `slip` | On the board only: the move to play, and the move that went wrong |

## Type

- System font everywhere, no serif. `.text(.title2, .semibold)` for a screen's main sentence, `.text(.headline, .semibold)` for section titles and row titles, `.subheadline` in `quiet` for details.
- `.move(…)` for chess moves. `.number(…)` for ratings, counts, scores and times that stand on their own, like "1432", "2 / 5" or "5 min". Not for numbers inside a sentence.
- Sentence case. No all-caps labels.

## Shape

- Lists sit on the bare page. Each line is a `.row()`, closed by a hairline.
- `.panel()` is for the few things that stand apart: a verdict, a message, a form field. One or two per screen at most, and never a panel inside a panel.
- Radii: panels and buttons 12, small buttons 9, the board 8.
- One filled blue button per screen, for the thing to do next. Others are `SecondaryButtonStyle` or `QuietButtonStyle`.
- 16 points at the sides. The board runs nearly edge to edge and keeps its size and place while the text under it changes.
- No shadows, gradients or glow, except the banner that floats over a screen.
