# 2026-12-21: the copy gate sees sentences held in variables

The structure review (finding P11) counted 34 user-visible sentences in 20
Swift files that `docs/copy-approved.txt` did not hold: the copy gate only
knew text constructors (`Text("…")`, `Button("…")`, `static let …Line`), so a
sentence that was returned, assigned to `errorLine` or `authError`, passed as
an argument, or sat in a ternary went to players without anyone seeing it.
"Couldn't load clinics. Pull to refresh.", which CLAUDE.md's own copy table
rewrote, survived that way.

`scripts/extract-copy.py` gained one Swift rule and three web rules of the
same shape: a string that starts with a capital letter and ends with `.`, `!`
or `?`, right after `return`, `=`, `?`, `:`, `,` or `(` (web also `||`), with
interpolations (`\(x)`, `${x}`) kept as written. Two Swift members whose
sentences nobody reads are cut out before scanning, by name:
`NotificationCopy.swift`'s `trigger` (documentation of which event sends each
notification) and `catalogueSamples` (unit-test samples). The snapshot went
from 569 to 665 lines; the 96 new ones are listed in `docs/copy-review.md`
under "The copy gate sees more (2026-12-21)", awaiting Alex.

`tests/extract-copy-selftest.sh` runs the extractor on made-up files: 15
shapes it must capture, 14 strings it must leave out. Each new rule was
removed in turn and the test went red on exactly its rows. CI runs it in the
copy-gate job.

## Still invisible to the gate

* **Labels with no end mark**, returned from a function: status names
  ("Waitlist", "Canceled"), notification titles ("Spot Available"), filter
  names ("Members", "Non-members"), day words ("Today", "This week"), and the
  NTRP chart's descriptions in `NTRPRating.swift`. A rule for those would
  also take font names (`Brand.swift`: "Inter-Regular") and similar
  identifiers, so it needs an exclusion list and was left for a separate
  change.
* **Sentences built with `+`**, such as Tara's notification bodies in
  `NotificationCopy.swift` ("Thanks for registering! I personally create…",
  "Registration is LIVE!! Hope to see you on the court"): only a piece that
  is itself a sentence is caught.
* **Web labels under 12 characters** in HTML (`>Money<`, `>Print<`,
  `>Ladies<`, about 120 lines, all one- or two-word chrome). The HTML rule's
  12-character minimum is what keeps it from reading markup fragments.
