# 2026-12-10: the hosted smoke no longer deadlocks a PR that adds a function

The required check "Hosted is closed to a signed-out caller" treats a 404 as
MISSING, and a PR's new function cannot be on hosted before the merge, because
hosted is pushed after it (`gate.sh`). So #192 (12-09) and #193 (12-10) each
stayed red until the migration was pushed early with `FXE_PUSH_BEFORE_MERGE=1`:
the emergency override had become the routine path.

- `scripts/hosted-smoke.sh`: with `SMOKE_BASE_REF` set (probes.yml sets it to
  the PR's base, or to `origin/main` on a push to any other branch, since the
  branch push runs the same required check), a function created in a
  migration file the branch adds reads PENDING on a 404 and does not fail.
  Unset, on a push to `main` and in the daily `hosted-watch.yml`, every 404
  fails as before, so a merged migration nobody pushed turns `main` red until
  it is pushed. Functions only: a new edge function or table still needs its
  deploy before the merge.
- `tests/smoke/pending.sh`, a step in the same job: a throwaway commit adds a
  made-up function; with a base it reads PENDING and passes, without one it
  reads MISSING and fails; a 404 the branch did not add still fails with a
  base. Run red three times, one break each: the rule removed, the rule
  leaking to runs with no base, and every 404 treated as PENDING.
- Reviewed by a fresh agent, which found the branch-push run (fixed above),
  the untested over-broad case (the third check) and "hourly" for a daily
  watch.
- The job checks out full history (`fetch-depth: 0`) and its timeout is 8
  minutes (a full run took 2 min 20 s here).
