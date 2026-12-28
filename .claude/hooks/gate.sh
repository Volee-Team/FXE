#!/bin/bash
# gate.sh: a PreToolUse hook on Bash that refuses four commands outright
# (exit 2: the command does not run and the model is told why).
#
#   1. `gh pr merge` while any check on that PR is not green. "CI is the
#      gate" was a claim until now: PR #9 merged red through a `;` chain
#      (2026-09-01). Since 2026-10-12 GitHub also requires all 15 checks on
#      main, admins included; this refuses earlier, before the API call.
#      It also refuses a `git push` while this chat has an unsaved
#      correction (scripts/lessons.py), and if this script itself cannot run
#      ("onFailure": "block" in settings.json) the command does not go through.
#   2. `supabase db reset` (and psql against the main local database) while
#      a UI test run holds /tmp/fxe-ui-tests.lock: a reset wipes the run's
#      data mid-test (the run-probes.sh and browser-suite guards, 10-01 and
#      10-12, never covered the hand-typed command).
#
# Workflow audit, 2026-10-12: "mechanism over discipline".
input=$(cat)
# Without python3 nothing below can read the command. Refuse only what the
# rules are about, so everything else still runs.
if ! command -v python3 >/dev/null 2>&1; then
  case "$input" in *"git push"*|*"git -C"*push*|*"gh pr merge"*|*"supabase db "*)
    echo "gate: python3 is missing, so this command cannot be checked. Install it (xcode-select --install) and try again." >&2; exit 2;;
  esac
  exit 0
fi
hooks=$(cd "$(dirname "$0")" && pwd)
# A gate that cannot read the command must close: exit 0 here would switch off
# every rule below because of one bad edit to hook_text.py (review, 2026-12-23).
cmd=$(printf '%s' "$input" | python3 "$hooks/hook_text.py" input command 2>/dev/null) || {
  echo "gate: .claude/hooks/hook_text.py cannot read this command, so nothing can be checked. Repair that file with the Edit tool (python3 -m py_compile names the line)." >&2; exit 2; }
[ -n "$cmd" ] || exit 0
# $bare is what the command runs, without comments, quoted text and heredoc
# bodies (shell_text.py says why). It decides WHETHER a rule applies.
bare=$(printf '%s' "$input" | python3 "$hooks/shell_text.py" bare 2>/dev/null)
[ -n "$bare" ] || bare=$cmd

# Anywhere in $bare, which holds no quoted text. Until 2026-12-27 only at the
# start of a line or after &&, ||, ; or |, and a review got every one of these
# through: "then gh pr merge", "GH_PAGER= gh pr merge", "gh -R x pr merge",
# "git --no-pager push", "npx supabase db push", "supabase --debug db push".
# OPT is a program's own options before its command; only the named ones take a
# value, or "git --no-pager stash push" reads as a push.
OPT='([[:space:]]+((-C|-c|-R|--repo|--git-dir|--work-tree|--workdir|--profile|--project-ref)[[:space:]]+[^[:space:]]+|-[^[:space:]]+))*[[:space:]]+'
runs() { printf '%s' "$bare" | grep -qE "(^|[^A-Za-z0-9_.-])$1([^A-Za-z0-9_-]|\$)"; }
MERGE="gh${OPT}pr[[:space:]]+merge"
PUSH="git${OPT}push"
SUPA='supabase(@[^[:space:]]+)?'
DBPUSH="$SUPA${OPT}(db${OPT}push|migration${OPT}repair|migration${OPT}up[^;&|]*--(linked|db-url))"

if runs "$MERGE"; then
  # Each merge with its first bare number, wherever its options put it.
  prs=$(printf '%s' "$bare" | grep -oE 'pr[[:space:]]+merge([[:space:]]+[^;&|]*)?' | sed -E 's/^(pr[[:space:]]+merge)(.*[[:space:]])?[[:space:]]*$/\1\2/' \
    | awk '{n="none"; for (i=3; i<=NF; i++) if ($i ~ /^[0-9]+$/) {n=$i; break}; print n}')
  if printf '%s\n' "$prs" | grep -qvE '^[0-9]+$'; then
    echo "gate: name the PR number in gh pr merge so its checks can be read first." >&2; exit 2
  fi
  repo=$(printf '%s' "$bare" | grep -oE '(-R|--repo)[= ]+[^ ;&|]+' | head -1 | sed -E 's/^(-R|--repo)[= ]+//')
  for pr in $(printf '%s\n' "$prs" | grep -oE '[0-9]+$'); do
  states=$(gh pr checks "$pr" ${repo:+-R "$repo"} --json bucket -q '.[].bucket' 2>/dev/null)
  if [ -z "$states" ]; then
    echo "gate: could not read the checks of PR #$pr; not merging blind." >&2; exit 2
  fi
  bad=$(printf '%s\n' "$states" | grep -vcE '^(pass|skipping)$')
  if [ "$bad" -gt 0 ]; then
    echo "gate: PR #$pr has $bad check(s) not green (pending or failing). Merge only when every check passes." >&2; exit 2
  fi
  done
  # Stop the line (2026-12-27): four merges went onto a red main, each hiding
  # the next one's failure. The merge that repairs main says so.
  case "$bare" in *FXE_MAIN_RED_OK=1*) ;; *)
    red=$(gh issue list ${repo:+-R "$repo"} --label main-red --state open --json title -q '.[].title' 2>/dev/null)
    if [ -n "$red" ]; then
      echo "gate: $red. Read the open main-red issue and fix that first. If this merge is the fix, or the cause is known and harmless, put FXE_MAIN_RED_OK=1 in the command." >&2; exit 2
    fi ;;
  esac
fi

#   3. `git push` while the doc checks CI runs would fail. 2026-10-12: the
#      checks ran green, then the build number moved to 11, and one check reads
#      it; CI went red on a line the local run never saw. About 11 seconds.
#      Its limit: a PreToolUse hook sees the tree BEFORE the command runs, so
#      `edit && commit && git push` in one command is checked on the old
#      files (2026-10-13: a build bump and its push in one command passed,
#      and the stale "build 10" lines it created reached CI). Push in a
#      command of its own.
#      Second limit, 2026-11-03: the checks read the working tree, not the
#      commit. fix-doc-counts.py corrected docs/architecture.md, the commit
#      named its files one by one and left that one out, the checks passed on
#      the tree and CI failed on the commit. So a push with uncommitted
#      changes to tracked files is refused: what is checked must be what goes.
# The folder a command runs in: the last `cd` before $1 in the command, else
# the session's cwd from the hook input, else this hook's own folder. A
# PreToolUse hook runs in the project's main checkout, so from a worktree
# session `git rev-parse` here named the main checkout's tree, not the one
# being pushed (2026-12-13: the push of issue #211's branch was refused for
# a checklist row fixed in its worktree and stale only in the main checkout).
cmd_root() {
  local dir
  dir=$(printf '%s' "$input" | python3 "$hooks/shell_text.py" folder "$1" 2>/dev/null)
  [ -n "$dir" ] && [ -d "$dir" ] || dir=.
  (cd "$dir" && git rev-parse --show-toplevel 2>/dev/null)
}

if runs "gh${OPT}api" && printf '%s' "$cmd" | grep -qE 'pulls/[0-9]+/merge'; then
  echo "gate: merge with gh pr merge <number>, so its checks are read first." >&2; exit 2
fi

if runs "$PUSH"; then
  root=$(cmd_root 'git push')
  # A correction this session was given and never saved (2026-12-22, Alex:
  # "I dont wanna keep having to prod you"). Refused here and not when the
  # reply ends, because a refused ending buries the answer he is waiting for.
  # The lessons.py beside this hook, so an older worktree is held to it too;
  # only for this repo (the same .git), never for another one.
  ours=$(git -C "$hooks" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
  if [ -n "$root" ] && [ -f "$hooks/../../scripts/lessons.py" ] \
     && [ "$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" = "$ours" ]; then
    sid=$(printf '%s' "$input" | python3 "$hooks/hook_text.py" field session_id 2>/dev/null)
    python3 "$hooks/../../scripts/lessons.py" gate "$sid" || exit 2
  fi
  # Hooks run on every prompt and reply, and a shell-quoting slip (an
  # apostrophe inside a python -c '...' block) breaks one silently: it
  # happened 2026-10-04 and again 2026-12-06. Refuse a push while any hook
  # fails `bash -n`.
  if [ -n "$root" ]; then
    for h in "$root"/.claude/hooks/*.py; do
      [ -f "$h" ] || continue
      if ! err=$(python3 -c "import ast,sys; ast.parse(open(sys.argv[1]).read())" "$h" 2>&1); then
        echo "gate: ${h#$root/} is not valid Python, so every hook that uses it fails. Fix it before pushing:" >&2
        printf '%s\n' "$err" | tail -3 >&2
        exit 2
      fi
    done
    for h in "$root"/.claude/hooks/*.sh; do
      [ -f "$h" ] || continue   # a repo with no hooks (the playbook, 2026-12-20) was refused
      if ! err=$(bash -n "$h" 2>&1); then
        echo "gate: ${h#$root/} has a shell syntax error, so it fails on every run. Fix it before pushing:" >&2
        printf '%s\n' "$err" | head -3 >&2
        exit 2
      fi
    done
  fi
  if [ -n "$root" ] && ! (cd "$root" && git diff --quiet HEAD --); then
    echo "gate: tracked files have uncommitted changes, so the doc checks would judge files this push does not carry. Commit or stash them, then push in a command of its own:" >&2
    (cd "$root" && git diff --name-only HEAD --) | head -5 >&2
    exit 2
  fi
  # The app or the database changed and the iPhone tests never ran on it.
  # 2026-12-27: #228 changed a rule in the database, its iPhone test still
  # expected the old one, and GitHub took 68 minutes to say so; here the suite
  # takes about 35. FXE_UI_UNTESTED=1 in the command is for an early draft.
  # A run counts for the commits before it, so merging main afterwards does not
  # ask for another one: GitHub runs the suite on the merged code.
  if [ -n "$root" ] && [ -f "$root/scripts/app-changed.sh" ] && [ -f "$root/scripts/app-fingerprint.sh" ]; then
    skip=no
    case "$bare" in *FXE_UI_UNTESTED=1*) skip=yes;; esac
    # Deleting a branch or pushing a version tag carries no new code. Every
    # push in the command has to be one of those.
    pushes=$(printf '%s' "$bare" | grep -oE "$PUSH([[:space:]][^;&|]*)?")
    printf '%s\n' "$pushes" | grep -qvE '[[:space:]](--delete|-d|--tags|v[0-9]+(\.[0-9]+)+-[0-9]+)([[:space:]]|$)' || skip=yes
    case "$skip" in yes) ;; *)
      if [ "$(cd "$root" && GITHUB_EVENT_NAME=pull_request bash scripts/app-changed.sh ui-tests.yml 2>/dev/null)" = true ]; then
        fp=$(cd "$root" && bash scripts/app-fingerprint.sh 2>/dev/null)
        last=$(git -C "$root" log -1 --no-merges --format=%H origin/main..HEAD -- FXETennis FXETennisTests FXETennisUITests supabase/migrations supabase/seed.sql project.yml 2>/dev/null)
        ran=$(git -C "$root" log --first-parent --no-merges -p --format= "${last:-HEAD}..HEAD" -- docs/ui-test-runs.log 2>/dev/null | grep -cE '^\+[0-9a-f]+	PASS')
        if [ -n "$fp" ] && [ "$ran" = 0 ] && ! grep -q "^$fp	PASS" "$root/docs/ui-test-runs.log" 2>/dev/null; then
          echo "gate: this branch changes the app or the database, and the iPhone tests have not passed on it here ($fp). Run: bash scripts/run-ui-tests.sh (about 35 minutes; GitHub needs over an hour to say the same), then commit docs/ui-test-runs.log and push. For an early draft put FXE_UI_UNTESTED=1 before git push." >&2
          exit 2
        fi
      fi
    esac
  fi
  if [ -n "$root" ] && [ -f "$root/scripts/check-doc-status.sh" ]; then
    for s in check-doc-claims check-doc-status check-doc-paths check-doc-registry check-launch-checklist check-bug-log; do
      # DOC_DATES=warn as CI does: a passed date is doc-dates.yml's to say. Strict
      # here, it would have refused every push from 2026-12-29, fixes included.
      if ! out=$(cd "$root" && DOC_DATES=warn bash "scripts/$s.sh" 2>&1); then
        echo "gate: scripts/$s.sh fails, so CI's doc job would too. Fix it before pushing:" >&2
        printf '%s\n' "$out" | grep -E 'FAIL|MISSING|:[0-9]+  ' | head -5 >&2   # check-doc-paths says MISSING, and names file:line
        exit 2
      fi
    done
  fi
fi

# The checks that read the app and the database in seconds, before the 35 minutes
# on the simulator and before a push. 2026-12-28: a run was green, and then two
# of these, which GitHub would have refused, meant editing the app and running
# all of it again.
if runs "$PUSH" || runs 'bash[[:space:]]+[^;&|[:space:]]*run-ui-tests\.sh'; then
  root=$(cmd_root 'run-ui-tests.sh'); runs "$PUSH" && root=$(cmd_root 'git push')
  for s in check-quiet-errors check-rpc-callers check-refusal-codes check-migration-versions check-copy; do
    [ -n "$root" ] && [ -f "$root/scripts/$s.sh" ] || continue
    if ! out=$(cd "$root" && bash "scripts/$s.sh" 2>&1); then
      echo "gate: scripts/$s.sh fails, so GitHub would refuse this. Fix it first, then run the iPhone tests:" >&2
      printf '%s\n' "$out" | grep -vE '^(OK|Every)' | head -8 >&2
      exit 2
    fi
  done
fi

#   4. `supabase db push` while a local migration is not on origin/main.
#      Hosted then holds a version `main` does not have, and the next person's
#      push from main is refused for it. It happened three times in eleven
#      days: 11-20 and 11-25 (#153, five days unmerged) and 11-30 (the level
#      check, from an unmerged branch). A real emergency (Tara needs it live
#      now) can still go: put FXE_PUSH_BEFORE_MERGE=1 in the command, and
#      merge the PR the same day.
#      In the command itself: until 2026-12-27 a comment naming it was enough.
#      By content: a merged migration edited here since is not main's either.
if runs "$DBPUSH"; then
  case "$bare" in *FXE_PUSH_BEFORE_MERGE=1*) ;; *)
    root=$(cmd_root 'supabase db push')
    if [ -n "$root" ]; then
      (cd "$root" && git fetch -q origin main 2>/dev/null)
      unmerged=$(cd "$root" && for f in supabase/migrations/*.sql; do [ "$(git rev-parse -q --verify "origin/main:$f" 2>/dev/null)" = "$(git hash-object "$f")" ] || echo "$f"; done)
      if [ -n "$unmerged" ]; then
        echo "gate: these migrations are not on origin/main as they are here, so pushing them makes hosted ahead of main:" >&2
        printf '%s\n' "$unmerged" | head -5 >&2
        echo "Merge the PR first, then push from main. For a real emergency put FXE_PUSH_BEFORE_MERGE=1 in the command and merge the same day." >&2
        exit 2
      fi
    fi
  esac
fi

# A function goes live from what main holds, as a migration does.
if runs "$SUPA${OPT}functions${OPT}deploy"; then
  case "$bare" in *FXE_PUSH_BEFORE_MERGE=1*) ;; *)
    root=$(cmd_root 'supabase functions')
    if [ -n "$root" ] && [ -d "$root/supabase/functions" ]; then
      (cd "$root" && git fetch -q origin main 2>/dev/null)
      if ! git -C "$root" diff --quiet origin/main -- supabase/functions; then
        echo "gate: supabase/functions here is not what origin/main holds, so this would put unmerged code live. Merge first, or put FXE_PUSH_BEFORE_MERGE=1 in the command for a real emergency." >&2; exit 2
      fi
    fi
  esac
fi
if runs "$SUPA${OPT}db${OPT}reset[^;&|]*--linked" || runs "$SUPA${OPT}migration${OPT}down[^;&|]*--linked" \
   || printf '%s' "$cmd" | grep -qE "supabase[^;&|]*(reset|down)[^;&|]*--db-url[^;&|]*(supabase\.(co|com)|amnaxvznkadkgzdxzegw|SUPABASE_DB_URL)"; then
  echo "gate: that is the hosted database, and this erases it. Never." >&2; exit 2
fi

# psql straight at the hosted database could write it with no review.
HOSTED='(supabase\.(co|com)|amnaxvznkadkgzdxzegw|\$\{?(SUPABASE_)?DB_URL)'
# The name in the same command as psql, or put in a variable for it.
NAMED="(^|[;&|(]|[[:space:]])[A-Za-z_]+=[^;&|[:space:]]*$HOSTED[^;&|]*[;&[:space:]][^|]*psql[[:space:]]"
if runs psql && printf '%s' "$cmd" | grep -qE "(^|[^A-Za-z0-9_.-])psql[[:space:]][^;&|]*$HOSTED|$NAMED"; then
  echo "gate: hosted is read with scripts/hosted-read.sh and written with supabase db push, never with psql." >&2; exit 2
fi

if printf '%s' "$bare" | grep -qE '(^|&&|\|\||;|\|)[[:space:]]*(supabase db reset|docker exec[^|;]*supabase_db_FXE-Tennis[^|;]*psql)'; then
  if [ -d /tmp/fxe-ui-tests.lock ] && kill -0 "$(cat /tmp/fxe-ui-tests.lock/pid 2>/dev/null)" 2>/dev/null; then
    case "$cmd" in *run-ui-tests.sh*) exit 0;; esac
    echo "gate: a UI test run holds the local database (/tmp/fxe-ui-tests.lock). Wait for it to finish." >&2; exit 2
  fi
fi
# 3. A reset where supabase/.temp/postgres-version is missing. The directory
# is the last `cd` before the reset in the command, else the hook's cwd.
# A reset of a remote database (--db-url, --linked) is not this case.
if printf '%s' "$bare" | grep -qE '(^|&&|\|\||;|\||\()[[:space:]]*supabase db reset' \
   && ! printf '%s' "$bare" | grep -qE 'supabase db reset[^;&|]*--(db-url|linked)'; then
  dir=$(printf '%s' "$input" | python3 "$hooks/hook_text.py" reset-dir 2>/dev/null)
  if [ -n "$dir" ] && [ -d "$dir/supabase" ] && [ ! -f "$dir/supabase/.temp/postgres-version" ]; then
    echo "gate: $dir has no supabase/.temp/postgres-version, so a reset would rebuild the local database on a Postgres that crashes in the probes. Copy it first: mkdir -p $dir/supabase/.temp && cp <main checkout>/supabase/.temp/* $dir/supabase/.temp/" >&2
    exit 2
  fi
fi
exit 0
