# Shift key specification

This document defines how the Shift key of the Lex keyboard works. Shift is on the letters plane
only. Lex follows the iOS keyboard, except for the rules in
[Differences from the iOS keyboard](#differences-from-the-ios-keyboard).

## States

| State | Key symbol | Letters |
| --- | --- | --- |
| `off` | `shift` | Lowercase. |
| `on` | `shift.fill` | Uppercase. The next input without a Shift hold sets Shift to `off`. |
| `locked` | `capslock.fill` | Uppercase until Shift changes again. This is Caps Lock. |

## Time limits

Both limits are 0.3 s. Both comparisons use `<`, not `<=`.

- **Quick tap.** The time from the Shift press to the Shift release is less than 0.3 s. A time of
  0.3 s or more is a **hold**.
- **Double tap.** The time from the previous Shift press to the new Shift press is less than
  0.3 s. Any other key that goes down or acts resets this timer. A press from `locked` is never a
  double tap.

## Shift press and release

When Shift goes down, Shift is `on` while it is held. A double tap sets Shift to `locked`. The
release sets the state from this table:

| State before the press | While held | Quick tap, no other key | Hold, no other key | Another key |
| --- | --- | --- | --- | --- |
| `off` | `on` | `on` | `on` | `off` |
| `on` | `on` | `off` | `off` | `off` |
| `locked` | `on` | `off` | `on` | `off` |
| Double tap | `locked` | `locked` | `locked` | `locked` |

When another key counts during the hold, the last column applies, whatever the time. Example: Shift
goes down, `P` goes down, and Shift comes up in less than 0.3 s. The text is `P` and Shift is
`off`.

Three quick taps from `off` give `locked`, then `off`. The first two taps are a double tap. The
third press is from `locked`, so it is a quick tap.

## Other keys while Shift is held

| Key | Result |
| --- | --- |
| Letter | Types an uppercase letter. Shift stays `on` until the release. |
| Space, Delete, `.`, `@` | Act as usual. Shift stays `on` until the release. |
| Return | Acts as usual on its release. Shift stays `on` until the Shift release. |
| `123` | Does nothing. The plane and Shift do not change. It is not another key and it does not reset the double-tap timer. |
| Globe | Switches to another keyboard. The dismissal ends the hold. |

Another key counts when it goes down while Shift is held. Return and Globe act on their release.
They also count when they act while Shift is held.

## Keys when Shift is not held

An input key types or deletes text: a letter, Space, Delete, Return, `.` and `@`.

- A letter is uppercase when Shift is `on` or `locked`.
- An input key changes `on` to `off`. It does not change `locked`.
- Return changes the state when it acts, on its release.
- Globe is not an input key. It does not change the state.

## Plane switch

Shift is on the letters plane only. When `123` switches to the numbers plane, Shift resets to
`off` from every state, `locked` included. `ABC` returns to the letters plane with Shift `off`.

## End of the hold

- The hold ends when the last finger on Shift comes up. While Shift is held, a press of Shift by
  another finger does nothing.
- These events also end the hold: a cancelled touch on Shift when no other finger holds Shift, a
  keyboard dismissal, a layout change, and a change of the text field or the cursor. The table
  rules apply at that time.
- Assistive technologies activate Shift as a quick tap.

## Differences from the iOS keyboard

| Action | iOS keyboard | Lex |
| --- | --- | --- |
| Hold Shift while Caps Lock is on. | Different rules. | The rules in the `locked` row. |
| Touch `123` while Shift is held. | Shift goes off while held and comes back on at the release. The plane does not change. | Nothing changes. |
| Switch to `123` and back to `ABC` with Shift `on` or `locked`. | Not recorded. | Shift is `off`. |
