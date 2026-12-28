#!/bin/bash
# SessionStart hook: put the working state in front of Claude before it acts.
#
# Why: sessions have started work on `main` believing they were on a feature
# branch, and have started work with a dirty tree from someone else's in-flight
# change. Both are cheap to prevent and expensive to unwind.
#
# stdout is injected into the session context.

set -uo pipefail
HOOKS=$(cd "$(dirname "$0")" && pwd)
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0

# Claude Code passes {"source": "startup" | "resume" | "clear" | "compact"} on
# stdin. Read it before anything else; a hook that ignores stdin still works,
# it just cannot tell a fresh start from a compaction.
# limit SECONDS command...: stops the command and anything it started. A plain
# alarm stops only the first process, and a child holding the output open kept
# the session start waiting for minutes (review of 2026-12-22).
limit() {
  perl -e '$t = shift; $p = fork; if (!$p) { setpgrp(0, 0); exec @ARGV or exit 127 }
    $SIG{ALRM} = sub { kill -9, $p; exit 124 }; alarm $t; waitpid $p, 0; exit($? >> 8)' "$@"
}
HOOK_INPUT=$(cat)
field() { printf '%s' "$HOOK_INPUT" | python3 "$HOOKS/hook_text.py" field "$1" 2>/dev/null; }
SOURCE=$(field source)
TRANSCRIPT=$(field transcript_path)
# The folder this chat works in. The hook itself runs in the main checkout, so
# a chat in a worktree was told the main checkout's branch and age.
HERE=$(field cwd)
git -C "${HERE:-.}" rev-parse --show-toplevel >/dev/null 2>&1 || HERE=.

BRANCH=$(git -C "$HERE" rev-parse --abbrev-ref HEAD 2>/dev/null) || exit 0
DIRTY=$(git -C "$HERE" status --porcelain 2>/dev/null | wc -l | tr -d ' ')

echo "## Working state"
echo ""
echo "Branch: \`$BRANCH\`"

if [ "$BRANCH" = "main" ]; then
  echo ""
  echo "WARNING: you are on \`main\`, which is the deployable branch. Create a"
  echo "feature branch before making changes unless Alex explicitly asked for a"
  echo "change on main."
fi

echo ""
echo "Uncommitted files: $DIRTY"
if [ "$DIRTY" -gt 0 ]; then
  echo ""
  echo '```'
  git -C "$HERE" status --short 2>/dev/null | head -25
  echo '```'
  echo ""
  echo "Some of this may be someone else's in-flight work. Do not revert, clean"
  echo "up, or commit files you did not change (CLAUDE.md hard rule 6)."
fi

# How old this folder is (2026-12-22). The main checkout sat on a branch
# merged on 2026-12-10 and fell 118 commits behind, so every chat opened
# here read twelve-day-old code, checklist and questions as if current.
# Offline just means the last fetch is used. Everything that needs the
# network runs at once here, eight seconds at most in all.
NET=$(mktemp -d)
if command -v gh >/dev/null 2>&1; then
  limit 8 gh issue list --label tara-answers --state open --json title -q '.[].title' > "$NET/tara" 2>/dev/null &
  limit 8 gh issue list --label sign-up-times --state open --json title -q '.[].title' > "$NET/times" 2>/dev/null &
  limit 8 gh issue list --label main-red --state open --json number,title -q '.[] | "  - #\(.number) \(.title)"' > "$NET/red" 2>/dev/null &
  limit 8 gh issue list --label production --state open --json number,title -q '.[] | "  - #\(.number) \(.title)"' > "$NET/prod" 2>/dev/null &
  limit 8 gh api user --jq .login > "$NET/me" 2>/dev/null &
  limit 8 gh pr list --state open --limit 30 \
    --json number,title,author,headRefName,files \
    -q '.[] | . as $p | .files[] | [$p.author.login, ($p.number|tostring), $p.headRefName, $p.title, .path] | @tsv' \
    > "$NET/prs" 2>/dev/null && touch "$NET/prs-ok" &
  # Our own open PRs with their age: #202 held a lesson for eleven days with
  # a merge conflict nobody was told about (2026-12-22).
  limit 8 gh pr list --author @me --state open --json number,title,createdAt,mergeable,isDraft \
    -q '.[] | "  - #\(.number) \(.title): \(((now - (.createdAt|fromdate)) / 86400)|floor) days\(if .mergeable == "CONFLICTING" then ", CONFLICTS with main" else "" end)\(if .isDraft then ", draft" else "" end)"' > "$NET/mine" 2>/dev/null &
  # Claimed issues: #211 was built twice on 2026-12-13, half an hour apart.
  limit 8 gh issue list --state open --limit 50 --json number,title,assignees,labels \
    -q '.[] | select((.assignees|length>0) and ([.labels[].name]|any(. == "sign-up-times" or . == "main-red" or . == "production")|not)) | "  - #\(.number) \(.title): \([.assignees[].login]|join(", "))"' > "$NET/claimed" 2>/dev/null &
fi
limit 8 git fetch -q origin 2>/dev/null &
wait
# The hooks run from this folder, so a fix merged to main is not live until it
# is here: on 2026-12-27 the main checkout was 155 commits behind and none of
# that day's hook fixes ran. Only main, only with no changed file, and only
# forward; anything else is left for a person and said below. Only as a chat
# starts, and never under a UI test run, whose record counts for one version.
if [ "$SOURCE" = startup ] && [ "$BRANCH" = main ] && ! kill -0 "$(cat /tmp/fxe-ui-tests.lock/pid 2>/dev/null)" 2>/dev/null \
   && git -C "$HERE" diff --quiet HEAD -- 2>/dev/null && [ "$(git -C "$HERE" rev-list --count HEAD..origin/main 2>/dev/null || echo 0)" -gt 0 ]; then
  git -C "$HERE" merge -q --ff-only origin/main >/dev/null 2>&1 && echo "This folder was behind; it is now at main's newest commit."
fi
BEHIND=$(git -C "$HERE" rev-list --count HEAD..origin/main 2>/dev/null || echo 0)
if [ "$BEHIND" -gt 0 ]; then
  echo ""
  echo "STALE FOLDER: \`$BRANCH\` is $BEHIND commits behind origin/main, so the code, checklist, questions and lessons in it are old."
  if git -C "$HERE" merge-base --is-ancestor HEAD origin/main 2>/dev/null; then
    echo "Nothing here is missing from main. Before reading a doc or changing code: git switch main && git merge --ff-only origin/main, then a new branch."
  else
    echo "It has commits main lacks. Read shared docs with git show origin/main:<path>, or merge origin/main in before relying on them."
  fi
fi

# Is this Claude Code new enough for the guards here? An older one ignores
# onFailure "block", REVIEW.md and the Interrupt hook without a word: a laptop
# sat on 2.1.335 for weeks (2026-12-23). Raise FLOOR when a guard needs more.
FLOOR=2.1.348
# The app runs its own copy (CLAUDE_CODE_EXECPATH), which need not be the PATH's.
V=$(limit 5 "${CLAUDE_CODE_EXECPATH:-claude}" --version 2>/dev/null | grep -oE '^[0-9]+(\.[0-9]+)+')
if [ -n "$V" ] && [ "$(printf '%s\n' "$FLOOR" "$V" | sort -V | head -1)" != "$FLOOR" ]; then
  echo ""
  echo "OLD CLAUDE CODE: this machine has $V and the guards in this repo need $FLOOR or newer, or some of them silently do nothing. Update it (claude update), then start a new chat."
fi

# Every lesson, for both Claudes (scripts/lessons.py): read from origin/main
# and from pushed lesson/* branches, so neither an old folder nor an unmerged
# PR hides one.
if [ -f scripts/lessons.py ]; then
  echo ""
  echo "Team memory, one lesson per file (read the ones that bear on this task; add with scripts/lessons.py, never a private copy):"
  python3 scripts/lessons.py index 2>&1
  echo ""
  python3 scripts/lessons.py report 2>&1
fi

echo ""
echo "Recent commits:"
echo '```'
git -C "$HERE" log --oneline -5 2>/dev/null
echo '```'

# Doc freshness. Docs rot silently between sessions; this makes the age of the
# last audit visible at the top of every session instead of discoverable by
# accident. The marker is updated by whoever completes a docs pass.
if [ -f docs/.last-doc-audit ]; then
  LAST=$(cat docs/.last-doc-audit)
  AGE=$(( ( $(date +%s) - $(date -j -f %Y-%m-%d "$LAST" +%s 2>/dev/null || date -d "$LAST" +%s) ) / 86400 ))
  echo ""
  echo "Docs last audited: $LAST ($AGE days ago)."
  if [ "$AGE" -gt 7 ]; then
    echo "OVERDUE: run a docs-freshness pass (check docs/ claims against reality,"
    echo "move fixed backlog rows, then update docs/.last-doc-audit)."
  fi
fi

# The launch checklist's full re-derivation is a CI gate at 21 days
# (check-launch-checklist.sh), and on 2026-12-06 it went red on every PR at
# once, John's included, because nothing said it was coming. Warn from day 14.
if [ -f docs/launch-checklist.md ]; then
  RD=$(grep -oE 'Last full[[:space:]]*$|re-derivation: \*\*[0-9-]{10}' docs/launch-checklist.md | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}' | head -1)
  if [ -n "$RD" ]; then
    RAGE=$(( ( $(date +%s) - $(date -j -f %Y-%m-%d "$RD" +%s 2>/dev/null || date -d "$RD" +%s) ) / 86400 ))
    if [ "$RAGE" -ge 14 ]; then
      echo ""
      echo "Launch checklist last fully re-derived $RD ($RAGE days ago). CI fails every PR past 21 days:"
      echo "re-check every row by command (parallel read-only reviewers work) and update the date in docs/launch-checklist.md, as its own docs-only PR."
    fi
  fi
fi

# The prompt log is local only since 2026-10-04 (gitignored; the repo is
# public), so there is nothing to commit and nothing to remind about.

# Tara's review answers. Her 2026-09-22 answers sat unread for five days
# (decision 0016); review-watch.yml now opens a tara-answers issue when she
# saves, and this puts every open one at the top of the session.
if command -v gh >/dev/null 2>&1; then
  TARA=$(head -5 "$NET/tara" 2>/dev/null)
  if [ -n "$TARA" ]; then
    echo ""
    echo "TARA ANSWERED (open tara-answers issues). Read them before anything else:"
    echo "$TARA" | sed 's/^/  - /'
    echo "Her answers are on the web admin: the small Testing link at the foot of the page."
  fi
fi

if [ -s "$NET/times" ]; then
  echo ""
  echo "MEMBERS MAY BE LOCKED OUT (sign-up-times-watch.yml). Check Tara's laptop admin now:"
  sed 's/^/  - /' "$NET/times"
fi

# Broken now, for users or on main (production-watch.yml, main-watch.yml).
# 2026-12-27: main was red after four merges and nobody had read GitHub's mail.
if [ -s "$NET/prod" ] || [ -s "$NET/red" ]; then
  echo ""
  echo "BROKEN RIGHT NOW. Find out why before any new work, and tell the person you work with:"
  cat "$NET/prod" "$NET/red" 2>/dev/null
fi

# Rules that are live on our own guess (scripts/check-guesses.sh).
GUESSES=$(bash "$(git -C "$HERE" rev-parse --show-toplevel)/scripts/check-guesses.sh" 2>/dev/null | head -6)
if [ -n "$GUESSES" ]; then
  echo ""
  echo "Live on our own guess, never confirmed by Tara. Touching one? Get her answer first:"
  echo "$GUESSES"
fi

# Who else is working, and on which files (2026-12-05). Two people each with
# their own Claude cannot read each other's chats; the open PRs are the only
# shared signal. Three collisions this autumn came from not looking: question
# numbers 145-146 taken twice, migrations pushed to hosted from unmerged
# branches, and docs both branches edited. This prints the teammates' open PRs
# with the files they touch, and caches the list so the PostToolUse hook
# (overlap-check.sh) can warn the moment an edit lands on one of those files.
# Idea from Alex's hackathon kit (claim refuses a folder someone holds) and
# team-repo-setup; here it warns rather than refuses, since PRs live for days.
if command -v gh >/dev/null 2>&1; then
  mkdir -p .claude/.cache
  ME=$(cat "$NET/me" 2>/dev/null)
  [ -f "$NET/prs-ok" ] && cp "$NET/prs" .claude/.cache/open-pr-files.tsv
  rm -f .claude/.cache/overlap-warned .claude/.cache/unseen-warned .claude/.cache/claims.tsv
  [ -n "$ME" ] && printf '%s' "$ME" > .claude/.cache/me
  [ -n "$ME" ] || printf '\nGITHUB NOT READ (gh failed or timed out): open PRs and claimed issues are unknown, not empty.\n'
  MINE=$(cat "$NET/mine" 2>/dev/null)
  if [ -n "$MINE" ]; then
    echo ""
    echo "Your own open PRs (finish, merge when green, or close):"
    echo "$MINE"
  fi
  CLAIMED=$(cat "$NET/claimed" 2>/dev/null)
  if [ -n "$CLAIMED" ]; then
    echo ""
    echo "Issues someone is building (claim yours before the first edit: gh issue edit N --add-assignee @me):"
    echo "$CLAIMED"
  fi
  if [ -n "$ME" ] && [ -s .claude/.cache/open-pr-files.tsv ]; then
    OTHERS=$(awk -F'\t' -v me="$ME" '$1!=me' .claude/.cache/open-pr-files.tsv)
    if [ -n "$OTHERS" ]; then
      echo ""
      echo "Teammates' open PRs (do not edit these files without coordinating; the overlap hook warns if you do):"
      printf '%s\n' "$OTHERS" | awk -F'\t' '{k=$2; t[k]=$1" #"$2" "$4" ("$3")"; n[k]++; if (n[k]<=6) f[k]=f[k]"\n      "$5} END {for (k in t) {print "  - " t[k] ": " n[k] " files" f[k]; if (n[k]>6) print "      ..."}}'
    fi
  fi
fi

command -v gh >/dev/null 2>&1 || printf '\nGITHUB NOT READ (gh is not installed): open PRs and claimed issues are unknown, not empty.\n'
rm -rf "$NET"

# After a compaction (and on resume), put Alex's last prompts back in front
# of Claude VERBATIM. The compaction summary is written by the model, so it
# is a claim (hard rule 12), and a paraphrase of "tiny rounding of the
# corners" is exactly the kind of thing that drifts. The transcript
# holds every message word for word; this reads the newest ones back so the
# summary can be checked against the source instead of trusted. Alex, 2026-09-23: "anything to make sure its as least lossy as
# possible compacting?"
if [ "$SOURCE" = "compact" ] || [ "$SOURCE" = "resume" ]; then
  # Is the prompt log alive? It dropped nearly every message from 2026-12-06
  # to 2026-12-22 and nothing said so. Compare it with the transcript.
  python3 scripts/check-prompt-log.py "$TRANSCRIPT"
  python3 scripts/check-prompt-log.py "$TRANSCRIPT" --replay
  echo ""
  echo "Before touching code: check the summary's pending list against these messages, git log --oneline -5, section 0 of docs/launch-checklist.md on origin/main (the one list of what is left) and the newest file in docs/changelog/. If they disagree, the repo wins over the summary."
fi
