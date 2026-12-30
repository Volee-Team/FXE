# Ways to break it

Alex, 2026-12-28: "what's everything if you were literally trying to break this
app? What would you do?" Each row is one way in, and what tries it for us. Add
a row when a bug shows a way nobody listed.

| Way in | Tried by |
|---|---|
| Call the server directly with another person's id, or as nobody | `privilege_escalation.sql`, `information_hiding.sql`, `scripts/hosted-smoke.sh`, `fuzz.py` |
| Blank, huge, negative, year 1000, emoji and script-shaped values into every function | `fuzz.py` |
| Real actions in an order nobody thought of, with weeks passing | `sim.py`, 17 rules after every action |
| A name, note or phone made of code, drawn on Tara's laptop or the members' site | `web/tests/attack.spec.mjs` |
| A web address made of code, or pointing at nothing | `web/tests/attack.spec.mjs` |
| Two people for the last spot, at the same instant | `capacity_race.sh`, `rush_via_api.sh`, `junior_capacity_race.sh`, `court_booking_race.sh` |
| Tara and the parent or player tapping at the same instant | the other `*_race.sh` |
| Double tap on Charge, Register or Cancel | `charge_player_race.sh`, `one_fee_race.sh`, `faults-junior-money.spec.mjs`, `play-stubbed.spec.mjs` |
| Charged twice, charged after a cancel, refunded past what was paid | `sim.py`, `one_fee_race.sh`, `payments_ledger.sql` |
| Signal lost halfway, or an answer that comes late | `faults-*.spec.mjs`, `play-stubbed.spec.mjs`, `RequestFailureTests`, `OverlappingLoadsTests` |
| A page left open for hours, then used | `fresh.spec.mjs`, `faults-week.spec.mjs` |
| A sign-in that ran out, or was ended from elsewhere | `play-stubbed.spec.mjs`, `SessionResilienceTests` |
| Midnight, daylight saving, a laptop in another time zone | `registration_window_rule.sql`, `juniors-sessions.spec.mjs`, `play-stubbed.spec.mjs` |
| An old app on a phone, against today's server | `released_app_calls.sh`, `scripts/check-refusal-codes.sh` |
| A child's birthday: today, the future, 1985, the year 17, after the waiver | `tara_fixes_a_child.sql`, `juniors_review.sql`, `sim.py` |
| 620 of something where the page expects 5 | `size.spec.mjs`, `faults-juniors.spec.mjs`, `scripts/size-check.sh` |

## Not tried yet

- The iPhone app with the network cut in the middle of a flow, on the screen
  (its logic is unit tested, its screens are not).
- The iPhone app killed and reopened in the middle of Register or adding a card.
- Stripe's messages arriving twice and out of order on purpose, in the middle
  of the random actions. Late ones are tested alone (`declined_card.sql`).
- Two parents, two phones, one child: comes with that feature.
- Many people at once on the live server's own hardware: `rush_via_api.sh` is
  200 at once on a laptop.
