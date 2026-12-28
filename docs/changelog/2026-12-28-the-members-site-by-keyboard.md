**2026-12-28** — **The members' site keeps a keyboard's and a screen reader's
place.** Every screen there is drawn by replacing the page's middle, which dropped
the focus to the top: after Register, the next Tab started over. The whole middle
was also one live region, so VoiceOver was handed the entire screen on every
redraw. `web/play/place.js` puts the focus on a new page's title, back on the
button after a redraw (or on the title when the button is gone), and says a notice
or an error once. A field she left on purpose never gets the focus back, so no
phone keyboard comes up by itself.

Text now grows with the size chosen in the browser (it was fixed at 16 px).
`axe` runs on eleven pages in `web/tests/play-stubbed.spec.mjs`; it found the lit
tab's green at 4.4 to 1 (4.5 is the line), no main heading on Home, and
notifications whose label left out their date. No word on the screen changed.
Not checked: a person using VoiceOver on it.

On Tara's laptop, a sign-up whose status the page does not know (one added to the
server later) is listed under that word; it used to be on no list at all.

Also supabase-js 2.121.0 and Playwright 1.66.1 (they replace Dependabot's #213,
#214 and #245), and `.claude/rules/registration.md` now says the double-105 rule
has been off since 2026-11-25.

Two reviews of it found: a refused card was no longer said at all, since only errors and
notices were; the same refusal was silent the second time; after a saved note the focus
still fell off the page; and a closed "Are you sure?" on an iPhone could bring the
keyboard back. Each has a test.
