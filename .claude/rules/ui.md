---
paths:
  - "**/FXETennis/**"
  - "**/web/**"
  - "**/docs/copy*"
  - "**/supabase/functions/**"
  - "**/docs/notifications.md"
---

# How it looks and what it says

Moved out of `CLAUDE.md` on 2026-12-23, word for word.

## Visual direction

**Kat's style guide is the source of truth for style from the day it lands** (Alex, 2026-09-22: *"for all of these edits in the app, go w the style guide! write down, this is source of truth for style!!"*). It landed 2026-09-22 as `docs/style-guide.md`, which also holds her three later calls (decision 0036) and, since 2026-10-12, the status colours and accessibility rules from the retired design-system doc. `Brand.swift` follows it; `web/tokens.css` follows `Brand.swift`. Tara's one standing ask on top of it: pages carry a light cream-to-warmer-cream gradient, not flat white (`Brand.surfaceGradient`, 2026-09-22).

Navy country-club styling, not bright royal blue. Cream or warm-white backgrounds, clean cards, restrained green accents. Large text and generous tap areas for outdoor use. Icons always paired with text labels. Player screens must never feel like long blocks of writing.

Status colors, always paired with text (never color alone, for accessibility). This is the intent; the exact inks, their measured contrast, and why Response Needed is a deep teal rather than yellow are in `docs/style-guide.md`:

| Color | Status |
|---|---|
| Green | You're In! |
| Orange | Waitlist |
| Yellow | Response Needed |
| Red | Canceled |

Micro-animations last about one second, never delay interaction, and are optional. A static reliable state is always acceptable.

---

## Writing & copy

Minimal everywhere. Short sentences, one thought per line. Button labels 1-2 words. **No em-dashes** anywhere in app copy: use a colon, a comma, or split the sentence.

Friendly empty states, each with one useful next action. Friendly errors, one sentence: "Couldn't load clinics." (see "Rules for the chrome you do write" below).

## Copy: do not invent it

Alex, 2026-08-12: *"I pretty much NEVER want you making up sentences or little
text blurbs that go in the app... somehow the text is always cringe and
unnatural."*

**Player-facing words are Tara's, not yours.** Every notification body, every
piece of guidance, anything with a voice, comes from her. When a screen needs a
sentence nobody has written, do not invent one and move on: write the shortest
literal thing that works, add it to `docs/copy.md` under "Still open with Tara"
and as a numbered question in `docs/questions-for-tara.md`, and tell Alex it
needs her words.

### Rules for the chrome you do write

Button labels, empty states, and error lines are unavoidable. Keep them plain.

* **No throat-clearing.** No "Heads up:", "Just a reminder,", "Oops!", "Please
  note", "Don't worry". Delete the opener and start at the fact.
* **One sentence.** If it needs two, the screen is doing too much.
* **No em-dash explainers**, no clever asides, no exclamation marks. Tara's own
  copy uses them; yours does not.
* **Say the thing, not the feeling.** "Couldn't load clinics." not "Something
  went wrong while we were fetching your clinics. Please try again."
* **Errors say what happened**, and only offer a next step if there is a real
  one. Pull-to-refresh already exists; the text does not need to explain it.
* **Match her vocabulary exactly.** You're In!, Waitlist, Response Needed,
  Canceled. Never Player Pool, confirmed, registered.

Examples of the rewrite, all real:

| Before | After |
|---|---|
| "Heads up: clinic updates come through the app. If your notifications are off, you may miss important messages." | "Clinic updates come through the app. Keep notifications on so you don't miss them." |
| "That didn't go through — someone may have acted first. Here's the latest." | "That just changed. Here's the latest." |
| "New here? Create an account" | "Create an account" |
| "Couldn't load clinics. Pull to refresh." | "Couldn't load clinics." |
