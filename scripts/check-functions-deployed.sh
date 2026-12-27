#!/usr/bin/env bash
# check-functions-deployed.sh: is each edge function on hosted newer than the
# last change to its code on main? Functions are deployed by hand
# (supabase/functions/README.md), so a merged fix can sit undeployed while
# everything reads green: hosted-smoke.sh proves a function exists, not which
# version. Read-only; needs the Supabase CLI signed in, so live-status.sh runs
# it here and CI does not.
#   FUNCTIONS_JSON=file   reads that list instead (tests/scripts-selftest.sh)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
ref="${FXE_MAIN_REF:-origin/main}"
list=$(if [ -n "${FUNCTIONS_JSON:-}" ]; then cat "$FUNCTIONS_JSON"; else supabase functions list --project-ref amnaxvznkadkgzdxzegw -o json 2>/dev/null; fi)
LIST="$list" REF="$ref" python3 - <<'PY'
import json, os, re, subprocess, sys
ref = os.environ["REF"]
git = lambda *a: subprocess.run(["git", *a], capture_output=True, text=True).stdout
try:
    live = {f["slug"]: f["updated_at"] / 1000 for f in json.loads(os.environ["LIST"])}
    assert live
except Exception:
    sys.exit("   (could not read the deployed functions: is the CLI signed in?)")
root = "supabase/functions/"
names = [n for n in git("ls-tree", "--name-only", f"{ref}:{root}").split() if git("cat-file", "-t", f"{ref}:{root}{n}/index.ts").strip() == "blob"]
if not names: sys.exit(f"   (no functions found on {ref})")
def needs(path, seen):
    """This file and every _shared file it imports, one inside another too."""
    if path in seen: return seen
    seen.add(path)
    for m in re.findall(r"""from\s+["'](\.[^"']+)["']""", git("show", f"{ref}:{path}")):
        needs(os.path.normpath(os.path.join(os.path.dirname(path), m)), seen)
    return seen
bad = 0
for n in names:
    when = lambda *f: float(git("log", "-1", "--format=%ct", ref, "--", *f).strip() or 0)
    shared = sorted(f for f in needs(f"{root}{n}/index.ts", set()) if not f.startswith(f"{root}{n}/"))
    if n not in live: print(f"   NOT DEPLOYED: {n}"); bad = 1
    elif live[n] < when(f"{root}{n}"): print(f"   OLD ON HOSTED: {n} (its code changed after the last deploy)"); bad = 1
    else:
        # Often a part this function never calls, so said and not failed.
        newer = [os.path.basename(f) for f in shared if live[n] < when(f)]
        if newer: print(f"   maybe old: {n} ({', '.join(newer)} changed after its last deploy; deploy it if it uses that part)")
for n in sorted(set(live) - set(names)): print(f"   ON HOSTED, NOT ON MAIN: {n}"); bad = 1
if not bad: print(f"   all {len(names)} edge functions are deployed at their newest own code")
sys.exit(bad)
PY
