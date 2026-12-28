# 2026-12-28: four causes, not four symptoms

A read of the whole code for what the last three months' bugs had in common.
Four of the causes were still in it. Issue #247.

1. **A word the app does not know.** One registration with a status added after
   the app was built made the whole list fail to load, on every screen that
   reads registrations. `RegistrationStatus` now reads it as `unknown`: no chip,
   no action, and the other rows show. It counts as held, so the page never
   offers Register on top of a spot it cannot name; on Tara's phone the page
   says "Couldn't load everything."
2. **Her setting, written in as 3.** Move In confirms and Invite asks; which one
   it is depends on the cancel cutoff she can change. The phone's roster and the
   laptop's week both had 3 hours written in, while the server read the setting.
   `ServiceWeek.isBeforeClinicDay` has no default any more, so a caller cannot
   forget it. On the members' site a cancel whose cutoff could not be read used
   3 and could charge without saying so: it stops now, and the words name her
   number.
3. **A refusal found inside a longer one.** `name_required` also answered for
   `legal_name_required`, so a parent who signed the waiver with one name was
   told to add the child's. Every match is a whole word now (`says`, in
   `web/helpers.js` and `ServerRefusal.swift`). All 192 codes, live and retired, were run
   through the six functions before and after: the only sentences that moved are that
   one, and a second Cancel or Leave on the members' site, which said someone
   beat you to the punch. No new words: each is one another screen had.
   `check-refusal-codes.sh` had let that through because Tara's page had words
   for it. It asks each surface by itself now, follows a function into the
   ones it calls, and refuses a new match on part of a word.
4. **A failed read drawn as "none".** The members' site and the phone asked a
   member Tara had approved to request approval again when the approvals could
   not be read. Not known is now different from none, and gates nothing: the
   server decides. The payment switches and the bell's dot had the same shape.
   `check-quiet-errors.sh` could not see it, because supabase-js never throws:
   the site drops an error by not reading it. It counts those lines now.

An independent review of the first version found causes 2, 3 and 4 still alive
in places it had not touched (messages on the clinic page, the court page's
errors, the cancel cutoff), and a test that passed with its fix removed. The
lesson: a fix for a cause is done when a search for its shape comes back empty.

Rejected: one shared table of sentences for the phone and the site. It would
need a build step on a site that has none, to save a check that takes a second.

**A second review, the same night.** The phone still took a cutoff it could not
read to be 3, so with a longer one a late cancel would have been charged with no
word of it. "Yes, cancel my spot" now reads the setting and the clock again, for
a member and for a parent, and cancels nothing without an answer
(`CancelPolicy.cancel`, three unit tests). The review also got ten more shapes of
the same two mistakes past the two checks; each is now a self-test. What they
still cannot see: an `x.error` read in a neighbouring function, and a code that
only appears in a log line.
