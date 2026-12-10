# 2026-12-10: "Waiver signed, register here"

Tara had three parents try juniors sign-up before her blast. They found it
easy; she found the way to register a little hidden: "mention under their
name, like Quinn Brown, it says waiver signed, register here." John picked her
words as written.

- The child's row on My Children now reads "Age 7, Waiver signed, register
  here" (website) and "Age 7, waiver signed, register here" (app) once the
  waiver is signed. The child's own page keeps "Waiver signed". The hint above
  the list (decision 0066) stays.
- Tests: `web/tests/juniors.spec.mjs` (11 passed) and
  `JuniorsTests.testRowWaiverLines` (19 of 19 in the class). Each was run red
  first with the old line put back: "Age 10, Waiver signed" and
  `("Waiver signed") is not equal to ("Waiver signed, register here")`.
- Recorded: her other three asks of the day in `docs/roadmap.md`; questions
  166 (not needed), 193 ("let you") and 194 (walk-ins, "yes") answered by John.
- Also: the 20261210000002 push (PR 194) verified on hosted, every migration
  paired and the hosted smoke 282 targets, 0 open.
