# 2026-12-21: a passed date no longer blocks a merge

The audit of the scripts and CI (finding E1) found "Docs are consistent", a
required check, red on `main` because checklist row D4 was due 2026-12-11.
Three rules are about dates: a checklist row past its due date, a checklist
not fully re-derived in 21 days, and a docs audit older than 45 days. When
one passed, every pull request went red, an urgent fix included, and the
quickest way back to green was to edit the date: D4 was re-dated twice that
way while the drill itself still waited on a key.

Now the two scripts take `DOC_DATES=warn`. In that mode the three date rules
print a GitHub warning titled "Doc date overdue" and do not fail; every other
rule (owner, status word, a date on a DONE row, counts, the decisions index)
still fails. Unset, the scripts are strict exactly as before, which the
pre-push gate in `.claude/hooks/gate.sh` relies on. `probes.yml` sets warn on
pull requests and pushes.

The dates still bite, somewhere else: `.github/workflows/doc-dates.yml` runs
the checks strict every morning and keeps one issue titled "Doc dates
overdue" current. It opens the issue when a date passes, comments when the
list changes, says when it is clear, and leaves closing to a person.

`tests/doc-dates-selftest.sh` (in the docs job) builds throwaway checklists
and asserts strict fails on an overdue row, warn passes it with the warning,
and warn still fails a row with no status word. Proved red first: with warn
mode made to swallow every failure, three of its eleven cases failed.

Not changed: the session-start hook still says "CI fails every PR past 21
days" about the re-derivation date. It is under `.claude/`, which this change
did not touch; it now overstates, and needs a one-line edit.

## Retried UI tests are visible

The same audit (findings C2 and E6) found that 22 of 41 sampled green UI jobs
held a test that failed and then passed on xcodebuild's retry, and that the
job log dropped the assertion line, so once the 7-day xcresult expired a
failure could not be read. `scripts/ci-ui-tests.sh` now prints every
`file:line: error: -[...]` line, and `scripts/ui-test-retries.py` names each
test whose first run failed and a later run passed: a "Passed only on retry"
warning plus a row in the step summary with the first failure's line. The
retry policy and what makes the job pass or fail are unchanged.

`tests/ui-test-retries-selftest.sh` checks the parser on a sample log written
from xcodebuild's known line formats, not one captured from CI: the first
real run is the first proof against real output. Proved red twice, one break
at a time: counting a test that failed twice, and keeping the retry's
message instead of the first.
