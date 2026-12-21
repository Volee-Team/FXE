# 2026-12-21: A double-click only arms a two-click button

From the web audit of 2026-12-21 (findings C1, C5, D1, D2).

**What was wrong.** Tara's laptop guards its dangerous buttons with a second
click: the first sets `data-armed` and changes the label, a second within
5 s does the thing. A double-click is two clicks about 100 ms apart, so it
armed and fired in one gesture: Cancel clinic (which tells every player),
Refund (money back through Stripe), the held-charge answers, Remove, Remove
guest, and on the Juniors tab Cancel session, Remove child and Remove walk-in.
The clinic Message and Message one player recaps had the same shape, so a
double-click on Send sent the message without the recap being read (C1).
Separately, a refund queued while Stripe could not be reached skipped the
reload, so the Money tab kept a live Refund button (C5).

**The fix.** One helper, `twoClick(el, e)`, in `web/index.html` and a copy in
`web/junior-sessions.js`: "arm" on the first click, "go" on a click of its
own, "wait" (nothing happens, the button stays armed) when `event.detail > 1`
or the click lands within 600 ms of arming. Every two-click site and
`recapFirst` ask it. No wording changed. Refund now has Charge's shape:
reload whatever happened, then say the problem.

**Tests.** New in `admin.spec.mjs` ("a double-click only arms a two-click
button": Cancel clinic, Remove, the Send recap, Refund, and the unreachable
Stripe refund) and `juniors-sessions.spec.mjs` ("a double-click on Cancel
session only asks"): each double-clicks, then reads the network and the
database for nothing sent, then confirms with a click of its own 700 ms
later, which must still work. They were committed first, on the unfixed page,
so CI shows them red before the fix. Existing confirming clicks now wait
700 ms, as a person reading the new label does.

Two test fixes ride along. D1, the juniors.spec flake on CI: the tabs show
before the page's sign-in player list is read, and that late list redrew the
rows under an open note box; `signInAdmin` (and admin.spec's new
`playersTab`) now wait for the first list. D2: play.spec's "a non-member sees
nothing member-only" passed before Home had drawn its list; it now waits for
the list first.
