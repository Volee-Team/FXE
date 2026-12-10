# 2026-12-10: the hosted smoke no longer deadlocks a PR that adds a function

The required check "Hosted is closed to a signed-out caller" treats a 404 as
MISSING, and a PR's new function cannot be on hosted before the merge, because
hosted is pushed after it (`gate.sh`). So #192 (12-09) and #193 (12-10) each
stayed red until the migration was pushed early with `FXE_PUSH_BEFORE_MERGE=1`:
the emergency override had become the routine path.

- `scripts/hosted-smoke.sh`: with `SMOKE_BASE_REF` set (probes.yml sets it to
  the PR's base), a function created in a migration file the PR adds reads
  PENDING on a 404 and does not fail. Unset, on `main` and in the hourly
  `hosted-watch.yml`, every 404 fails as before, so a merged migration nobody
  pushed is still caught within the hour.
- `tests/smoke/pending.sh`, a step in the same job: a throwaway commit adds a
  made-up function; with a base it reads PENDING and passes, without one it
  reads MISSING and fails. Run red twice, one break each: the rule removed (rows
  1 and 3 red), the rule leaking to runs with no base (rows 4 and 5 red).
- The job checks out full history (`fetch-depth: 0`) and its timeout is 8
  minutes (a full run took 2 min 20 s here).
