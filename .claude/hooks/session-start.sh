#!/bin/bash
# SessionStart hook: put the working state in front of Claude before it acts.
#
# Why: sessions have started work on `main` believing they were on a feature
# branch, and have started work with a dirty tree from someone else's in-flight
# change. Both are cheap to prevent and expensive to unwind.
#
# stdout is injected into the session context.

set -uo pipefail
cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0

# Claude Code passes {"source": "startup" | "resume" | "clear" | "compact"} on
# stdin. Read it before anything else; a hook that ignores stdin still works,
# it just cannot tell a fresh start from a compaction.
SOURCE=$(python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("source",""), end="")
except Exception: pass' 2>/dev/null)

BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) || exit 0
DIRTY=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')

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
  git status --short 2>/dev/null | head -25
  echo '```'
  echo ""
  echo "Some of this may be someone else's in-flight work. Do not revert, clean"
  echo "up, or commit files you did not change (CLAUDE.md hard rule 6)."
fi

echo ""
# Shared team memory (2026-10-21): the lessons every Claude on this repo
# needs, kept in git so John's Claude and Alex's start from the same notes.
if [ -f .claude/team-memory/INDEX.md ]; then
  echo ""
  echo "Team memory (read the files that bear on this task; update them in .claude/team-memory/, never a private copy):"
  grep '^- \[' .claude/team-memory/INDEX.md | sed 's#](#](.claude/team-memory/#'
fi

echo ""
echo "Recent commits:"
echo '```'
git log --oneline -5 2>/dev/null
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
# saves, and this puts every open one at the top of the session. Capped at
# five seconds (perl's alarm; macOS has no timeout(1)) so a slow network
# never holds up the session.
if command -v gh >/dev/null 2>&1; then
  TARA=$( (perl -e 'alarm 5; exec @ARGV' gh issue list --label tara-answers --state open --json title -q '.[].title' 2>/dev/null || true) | head -5)
  if [ -n "$TARA" ]; then
    echo ""
    echo "TARA ANSWERED (open tara-answers issues). Read them before anything else:"
    echo "$TARA" | sed 's/^/  - /'
    echo "Her answers are on the web admin: the small Testing link at the foot of the page."
  fi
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
  ME=$(perl -e 'alarm 5; exec @ARGV' gh api user --jq .login 2>/dev/null || true)
  perl -e 'alarm 8; exec @ARGV' gh pr list --state open --limit 30 \
    --json number,title,author,headRefName,files \
    -q '.[] | . as $p | .files[] | [$p.author.login, ($p.number|tostring), $p.headRefName, $p.title, .path] | @tsv' \
    > .claude/.cache/open-pr-files.tsv.new 2>/dev/null && mv .claude/.cache/open-pr-files.tsv.new .claude/.cache/open-pr-files.tsv
  rm -f .claude/.cache/open-pr-files.tsv.new .claude/.cache/overlap-warned
  printf '%s' "$ME" > .claude/.cache/me
  if [ -n "$ME" ] && [ -s .claude/.cache/open-pr-files.tsv ]; then
    OTHERS=$(awk -F'\t' -v me="$ME" '$1!=me' .claude/.cache/open-pr-files.tsv)
    if [ -n "$OTHERS" ]; then
      echo ""
      echo "Teammates' open PRs (do not edit these files without coordinating; the overlap hook warns if you do):"
      printf '%s\n' "$OTHERS" | awk -F'\t' '{k=$2; t[k]=$1" #"$2" "$4" ("$3")"; n[k]++; if (n[k]<=6) f[k]=f[k]"\n      "$5} END {for (k in t) {print "  - " t[k] ": " n[k] " files" f[k]; if (n[k]>6) print "      ..."}}'
    fi
  fi
fi

# After a compaction (and on resume), put Alex's last prompts back in front
# of Claude VERBATIM. The compaction summary is written by the model, so it
# is a claim (hard rule 12), and a paraphrase of "tiny rounding of the
# corners" is exactly the kind of thing that drifts. The prompt log already
# holds every prompt word for word (log-prompt.sh); this reads the newest
# ones back so the summary can be checked against the source instead of
# trusted. Alex, 2026-09-23: "anything to make sure its as least lossy as
# possible compacting?"
if [ "$SOURCE" = "compact" ] || [ "$SOURCE" = "resume" ]; then
  python3 - <<'PY' 2>/dev/null
import glob, re
files = sorted(glob.glob("docs/prompt-log/*.md"))
if files:
    text = open(files[-1], encoding="utf-8", errors="replace").read()
    # A prompt entry starts "## <stamp> · `branch`" and holds one ~~~~text block.
    entries = [e for e in re.findall(r"^## ([^\n]+)\n\n~~~~text\n(.*?)\n~~~~", text, re.S | re.M) if not e[1].lstrip().startswith("<task-notification>")]
    replies = re.findall(r"^### Claude replied · ([^\n]+)\n\n~~~~text\n(.*?)\n~~~~", text, re.S | re.M)
    last = entries[-3:]
    if last:
        print()
        print("## Alex's last %d prompts, verbatim (from the prompt log; the compaction summary is a paraphrase, this is the source)" % len(last))
        for stamp, body in last:
            lines = body.rstrip().splitlines()
            cut = lines[:60]
            print()
            print("### %s" % stamp)
            print("```text")
            print("\n".join(cut))
            if len(lines) > len(cut):
                print("[... %d more lines in %s]" % (len(lines) - len(cut), files[-1]))
            print("```")
    if replies:
        stamp, body = replies[-1]
        lines = body.rstrip().splitlines()[:25]
        print()
        print("### The last reply Claude sent (%s), first lines" % stamp)
        print("```text")
        print("\n".join(lines))
        print("```")
    print()
    print("Before touching code: check the summary's pending list against these prompts, `git log --oneline -5`, section 0 of docs/launch-checklist.md (the one list of what is left) and the newest file in docs/changelog/. If they disagree, the repo wins over the summary.")
PY
fi
