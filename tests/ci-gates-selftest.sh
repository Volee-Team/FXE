#!/usr/bin/env bash
# ci-gates-selftest.sh: the checks that decide what a pull request must pass
# can fail. Throwaway git repositories; no database, no network.
#
#   bash tests/ci-gates-selftest.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "MISS  $1: wanted [$2], got [$3]"; FAIL=1; fi; }
g() { git -C "$T/r" -c user.name=t -c user.email=t@example.com "$@"; }

# A repository whose origin/main holds one of everything.
git init -q -b main "$T/r"
mkdir -p "$T/r"/{FXETennis/Views,docs,scripts,supabase/migrations,.github/workflows}
cp "$ROOT"/scripts/{app-changed,check-migrations-unchanged,check-migration-versions,check-required-checks}.sh "$T/r/scripts/"
cp "$ROOT"/.github/{required-checks,not-required-checks}.txt "$T/r/.github/"
cp "$ROOT"/.github/workflows/*.yml "$T/r/.github/workflows/"
seq 1 40 > "$T/r/FXETennis/Views/A.swift"
seq 1 40 > "$T/r/supabase/migrations/20260101000001_a.sql"
seq 41 80 > "$T/r/supabase/migrations/20260101000002_b.sql"
echo x > "$T/r/docs/a.md"; echo x > "$T/r/project.yml"
g add -A; g commit -qm base; g update-ref refs/remotes/origin/main HEAD
fresh() { g checkout -q -f -B pr origin/main; g clean -qfd; }
save() { g add -A; g commit -qm change; }

# ── does this run need a Mac? ──
app() { (cd "$T/r" && GITHUB_EVENT_NAME=${1:-pull_request} bash scripts/app-changed.sh "${2:-probes.yml}" 2>/dev/null) || echo refused; }
fresh; echo y >> "$T/r/docs/a.md"; save
ok docs_only_pr_needs_no_mac false "$(app)"
ok the_same_code_merged_to_main_builds true "$(app push)"
ok a_run_by_hand_builds true "$(app workflow_dispatch)"
fresh; echo y >> "$T/r/FXETennis/Views/A.swift"; save
ok swift_pr_builds true "$(app)"
echo y >> "$T/r/docs/a.md"; save
ok docs_on_top_of_a_swift_branch_still_builds true "$(app)"
fresh; git -C "$T/r" mv FXETennis/Views/A.swift docs/A.swift; save
ok a_file_moved_out_of_the_app_builds true "$(app)"
fresh; g rm -q FXETennis/Views/A.swift; save
ok a_deleted_file_builds true "$(app)"
fresh; echo y >> "$T/r/project.yml"; save
ok the_project_file_builds true "$(app)"
fresh; echo '#' >> "$T/r/.github/workflows/probes.yml"; save
ok its_own_workflow_builds true "$(app)"
ok another_workflow_does_not false "$(app pull_request ui-tests.yml)"
g update-ref -d refs/remotes/origin/main
ok no_main_to_compare_with_is_a_failure refused "$(app)"
g update-ref refs/remotes/origin/main main

# ── a migration on main stays as it is ──
mig() { (cd "$T/r" && bash "scripts/check-$1.sh" >/dev/null 2>&1; echo $?); }
fresh; echo z > "$T/r/supabase/migrations/20260102000001_c.sql"; save
ok a_new_migration_passes 0 "$(mig migrations-unchanged)"
fresh; echo z >> "$T/r/supabase/migrations/20260101000001_a.sql"; save
ok an_edited_one_fails 1 "$(mig migrations-unchanged)"
fresh; g mv supabase/migrations/20260101000001_a.sql supabase/migrations/20260103000001_a.sql; save
ok a_renamed_one_fails 1 "$(mig migrations-unchanged)"
ok the_version_check_alone_would_let_it_through 0 "$(mig migration-versions)"
# ── a function rewritten from an old copy ──
new() { printf '%s\ncreate or replace function public.f() returns int language sql as $$ select 1 $$;\n' "$2" > "$T/r/supabase/migrations/$1_f.sql"; }
fresh; new 20260102000001 "--"; new 20260103000001 "--"; save
ok a_function_from_an_older_body_fails 1 "$(mig migration-versions)"
fresh; new 20260102000001 "--"; new 20260103000001 "-- from 20260102000001"; save
ok naming_the_newest_body_passes 0 "$(mig migration-versions)"
fresh; g rm -q supabase/migrations/20260101000001_a.sql; save
ok a_deleted_one_fails 1 "$(mig migrations-unchanged)"
g update-ref -d refs/remotes/origin/main
ok no_main_to_compare_with_fails yes "$([ "$(mig migrations-unchanged)" != 0 ] && echo yes)"
g update-ref refs/remotes/origin/main main

# ── every job is required or says why not ──
req() { (cd "$T/r" && bash scripts/check-required-checks.sh 2>&1); }
fresh
ok the_real_workflows_pass 1 "$(req | grep -c '^All ')"
sed -i.bak '/^Clinic photos/d' "$T/r/.github/not-required-checks.txt"
ok an_unlisted_job_fails 1 "$(req | grep -c "FAIL  'Clinic photos'.*can be red and still merge")"
fresh; sed -i.bak 's/^Clinic photos.*/Clinic photos |/' "$T/r/.github/not-required-checks.txt"
ok a_listed_job_needs_a_reason 1 "$(req | grep -c "FAIL  'Clinic photos'")"
fresh; echo 'No such job | gone' >> "$T/r/.github/not-required-checks.txt"
ok a_line_for_a_job_that_is_gone_fails 1 "$(req | grep -c "lists 'No such job'")"
fresh; sed -i.bak '/^Did Swift change?$/d' "$T/r/.github/required-checks.txt"
ok a_required_job_behind_an_optional_one_fails 1 "$(req | grep -c "is skipped, which passes, when 'Did Swift change?' fails")"
fresh; echo 'Renamed job' >> "$T/r/.github/required-checks.txt"
ok a_required_name_no_job_makes_fails 1 "$(req | grep -c "'Renamed job' is made by no job")"

# ── every check is itself tested, or says why not ──
# 2026-12-27: two checks went out the same day with tests written from their
# code, and neither caught the bug it was made for. A test copies the real line.
untested() { (cd "$1" && for c in scripts/check-*.sh scripts/hosted-smoke.sh; do [ -f "$c" ] || continue; b=$(basename "$c" .sh)
  has=$(grep -l "$b" tests/*-selftest.sh 2>/dev/null | head -1); listed=$(grep -cE "^$b [^ ]" scripts/checks-without-a-test.txt)
  [ -n "$has" ] || [ "$listed" -gt 0 ] || echo "$b has no test"
  [ -z "$has" ] || [ "$listed" = 0 ] || echo "$b has a test now: take it off the list"; done); }
ok every_check_has_a_test_or_a_reason "" "$(untested "$ROOT")"
mkdir -p "$T/u/scripts" "$T/u/tests"; : > "$T/u/scripts/check-new.sh"; : > "$T/u/scripts/checks-without-a-test.txt"; : > "$T/u/tests/a-selftest.sh"
ok a_check_with_no_test_is_said "check-new has no test" "$(untested "$T/u")"

if [ "$FAIL" = 0 ]; then echo "ci gates: all pass"; else echo "ci gates: FAILURES"; fi
exit $FAIL
