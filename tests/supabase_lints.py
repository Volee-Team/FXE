"""Judge splinter's output (CSV from psql, or JSON lines from hosted-read.sh)
against tests/supabase-lints-accepted.txt. Used by tests/sql/supabase_lints.sh.
The first word printed is PASS or FAIL: tests/run-probes.sh reads it."""
import csv
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
# Speed and upkeep, or the way this schema is meant to be (see the .sh).
NOT_ASKED = {
    "unindexed_foreign_keys", "auth_rls_initplan", "unused_index", "multiple_permissive_policies",
    "duplicate_index", "table_bloat", "no_primary_key", "extension_versions_outdated",
    "autovacuum_disabled", "rls_enabled_no_policy", "authenticated_security_definer_function_executable",
}

path = sys.argv[1]
with open(path, encoding="utf-8", newline="") as f:
    rows = [json.loads(line) for line in f if line.strip()] if path.endswith(".jsonl") else list(csv.DictReader(f))
if not rows or any("cache_key" not in r for r in rows):
    sys.exit("FAIL the linter's answer has no findings at all, or no keys: " + str(rows[:1])[:300])

accepted = set()
with open(os.path.join(HERE, "supabase-lints-accepted.txt"), encoding="utf-8") as f:
    for line in f:
        if line.split("#")[0].strip():
            accepted.add(line.split("#")[0].strip())

asked = {r["cache_key"]: r for r in rows if r["name"] not in NOT_ASKED}
new = sorted(set(asked) - accepted)
gone = sorted(accepted - set(asked))
if new:
    print(f"FAIL {len(new)} finding(s) nobody accepted. Fix it, or accept it with its reason in tests/supabase-lints-accepted.txt:")
    for k in new:
        print(f"  {k}: {asked[k]['detail']}")
if gone:
    print(("" if new else "FAIL ") + "accepted but no longer found, so take these lines out:")
    for k in gone:
        print("  " + k)
if new or gone:
    sys.exit(1)
print(f"PASS {len(asked)} security findings, all accepted on purpose ({len(rows)} rows read)")
