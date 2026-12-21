#!/bin/bash
# check-required-checks.sh: every check main requires (.github/required-checks.txt)
# is made by a job in .github/workflows/, and none of them can be skipped by
# a push run.
#
#   bash scripts/check-required-checks.sh
#
# WHY: GitHub counts a skipped check as passing. On 2026-12-12 the required
# UI checks lived in probes.yml, which runs on push and pull_request, with
# `if: github.event_name == 'pull_request'`. The push run's skipped copies
# were the only checks by those names for the hour before the PR's own ran,
# so a PR could merge with no UI run (review of PR 210). A renamed job whose
# protection entry was not renamed blocks every PR, so a missing name fails too.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
python3 - <<'PY'
import glob, sys, yaml
req = [l.strip() for l in open(".github/required-checks.txt") if l.strip() and not l.startswith("#")]
made, fail = {}, False
for path in sorted(glob.glob(".github/workflows/*.yml")):
    wf = yaml.safe_load(open(path)) or {}
    on = wf.get("on", wf.get(True, {}))  # YAML 1.1 reads a bare `on` as true
    events = [on] if isinstance(on, str) else list(on or [])
    for jid, job in (wf.get("jobs") or {}).items():
        name = job.get("name", jid)
        if name not in req:
            continue
        made.setdefault(name, []).append(path)
        cond = str(job.get("if", ""))
        if "push" in events and any(k in cond for k in ("event_name", "pull_request", "base_ref", "head_ref")):
            print(f"  FAIL  '{name}' ({path}, job {jid}) runs on push but its if: ({cond}) skips it there,")
            print("        and a skipped check passes. Run it on every event, or move it to a pull_request-only workflow.")
            fail = True
for name in req:
    if name not in made:
        print(f"  FAIL  required check '{name}' is made by no job: a rename needs branch protection renamed too.")
        fail = True
if fail:
    sys.exit(1)
print(f"All {len(req)} required checks are made by a job, and none is skipped on push.")
PY
