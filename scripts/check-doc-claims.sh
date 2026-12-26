#!/bin/bash
# check-doc-claims.sh: the counts and index facts a doc states must match what
# the repo can derive right now. Companion to check-doc-paths.sh (paths exist)
# and check-doc-inventory.sh (schema objects are documented; needs the DB).
#
#   bash scripts/check-doc-claims.sh
#
# WHY: the 2026-09-12 docs audit found the same stale numbers copied across
# four files ("14 probes", "8 Playwright tests", "13 unit tests", "20
# migrations") weeks after each had changed, plus decisions written but never
# indexed, and a "last audited" date nobody looked at. A number a script can
# derive should never be typed by a person; this makes typing it safe.
#
# WHAT IT CHECKS
#   1. Every "N <thing>" claim in the CURRENT-STATE docs below equals the
#      derived N, for thing in: probes | unit tests | XCUITests | Playwright
#      tests | browser tests | migrations. Lines that are explicitly historical
#      ("as of <date>", "was N", "then N", "at the time") are skipped, and so is
#      everything under CLAUDE.md's "## Changelog" (a diary is allowed to be
#      old). Decision records and the feature review are snapshots by nature
#      and are not scanned.
#   2. Every docs/decisions/NNNN-*.md is linked from docs/decisions/README.md,
#      and every NNNN the README links exists.
#   3. Every numbered question in docs/questions-for-tara.md carries a status
#      line (*ANSWERED / DEFERRED / OVERRULED / SUPERSEDED / Default ...*).
#   3b. A question a decision record answers is not still open in
#      docs/questions-for-tara.md. A decision's answer table is one whose
#      header is "| # | Her answer |"; each row's first number is the
#      question. Rows the record itself calls open ("Still open", "**Open**",
#      "(no answer)") are skipped. In questions-for-tara.md the question's
#      block must carry a closing word (ANSWERED, CONFIRMED, SUPERSEDED,
#      WITHDRAWN, MERGED, MOVED, CLOSED, DEFERRED, OVERRULED, in capitals or
#      as "Status: answered ...") and must not say "Status: open". Added 2026-10-12, when the docs audit found questions
#      answered in decisions 0024 and 0040 still listed as open.
#   4. docs/.last-doc-audit is recent: a warning past 21 days, a failure past
#      45. The audit is the human-shaped check this script cannot do.
#      DOC_DATES=warn (2026-12-21, audit finding E1) turns the 45-day failure
#      into a GitHub warning titled "Doc date overdue"; every other check
#      still fails. Unset is strict, which the pre-push gate relies on. Pull
#      requests run warn; the daily doc-dates.yml runs strict. Set
#      TODAY=YYYY-MM-DD to test the age rule.
#
# Exit 1 on any failure; prints one line per finding.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
FAIL=0
say() { echo "  $*"; }
fail() { echo "  FAIL  $*"; FAIL=1; }

# ---------------------------------------------------------------- derived ----
PROBES=$(ls tests/sql/*.sql | wc -l | tr -d ' ')
# The shell probes (the races and the 200-request rush) are a separate count:
# "plus eleven race probes" sat in the checklist while there were fourteen
# (2026-10-12).
SHPROBES=$(ls tests/sql/*.sh | wc -l | tr -d ' ')
UNIT=$(cat FXETennisTests/*.swift | grep -c 'func test')
UITESTS=$(cat FXETennisUITests/*.swift | grep -c 'func test')
# Every spec file: the browser suite has been more than admin.spec.mjs since
# 2026-09-27 (pages.spec.mjs, week.spec.mjs), and a count of one file would
# keep a stale total looking consistent.
PLAYWRIGHT=$(cat web/tests/*.spec.mjs | grep -cE '^\s*test\(')
MIGRATIONS=$(ls supabase/migrations/*.sql | wc -l | tr -d ' ')
echo "Derived now: probes=$PROBES shell-probes=$SHPROBES unit=$UNIT xcuitests=$UITESTS playwright=$PLAYWRIGHT migrations=$MIGRATIONS"

# ------------------------------------------------------------ 1. counts ----
DOCS="docs/roadmap.md docs/architecture.md docs/launch-checklist.md README.md web/README.md supabase/functions/README.md"
TMP=$(mktemp); trap 'rm -f "$TMP"' EXIT
for f in $DOCS; do [ -f "$f" ] && awk -v F="$f" '{print F ":" NR ":" $0}' "$f"; done > "$TMP"
for f in .claude/rules/*.md; do awk -v F="$f" '{print F ":" NR ":" $0}' "$f"; done >> "$TMP"
# CLAUDE.md above the changelog only
awk '/^## Changelog/{exit} {print "CLAUDE.md:" NR ":" $0}' CLAUDE.md >> "$TMP"
# A count broken across two lines ("... and 13" / "XCUITests: 8 player
# flows") is invisible to a line-by-line grep: architecture.md said 13
# XCUITests while the repo had 18, and this script passed (2026-09-28). So
# every line that ends in a number is also checked joined to the start of the
# next line, keeping the end of the first line so "was 13" still excuses it.
# Both sides are trimmed before the join: an indented continuation ("29" /
# "  XCUITests") joined to "29   XCUITests", which the one-space patterns
# below never matched, so a stale 29 sat in State today while the repo had 41
# and this script said consistent (found 2026-12-06).
for f in $DOCS; do [ -f "$f" ] && awk -v F="$f" '
  prev ~ /[0-9]+[[:space:]]*$/ { p = prev; sub(/[[:space:]]+$/, "", p); n = $0; sub(/^[[:space:]]+/, "", n); print F ":" NR-1 ":" substr(p, length(p) - 40) " " substr(n, 1, 60) }
  { prev = $0 }' "$f"; done >> "$TMP"

check_count() { # label regex expected
  local label=$1 re=$2 want=$3
  grep -iE "$re" "$TMP" \
    | grep -viE 'as of 20[0-9][0-9]|\bwas [0-9]|\bthen [0-9]|at the time|used to|previously|→' \
    | while IFS= read -r line; do
        n=$(echo "$line" | grep -oiE "$re" | head -1 | awk '{print tolower($1)}')
        case $n in one) n=1;; two) n=2;; three) n=3;; four) n=4;; five) n=5;; six) n=6;; seven) n=7;;
          eight) n=8;; nine) n=9;; ten) n=10;; eleven) n=11;; twelve) n=12;; thirteen) n=13;; fourteen) n=14;;
          fifteen) n=15;; sixteen) n=16;; esac
        n=$(echo "$n" | grep -oE '[0-9]+' | head -1)
        [ "$n" = "$want" ] || echo "  FAIL  $label: doc says $n, repo has $want :: ${line%%:*}:$(echo "$line" | cut -d: -f2)"
      done
}
{
check_count "probes"      '\b[0-9]+ (sql )?probes?\b'                       "$PROBES"
check_count "shell probes" '\b([0-9]+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen) (race|shell|concurrency) probes?\b' "$SHPROBES"
check_count "unit tests"  '\b[0-9]+ (swift )?unit tests?\b'                 "$UNIT"
check_count "XCUITests"   '\b[0-9]+ (xcuitests?|ui tests?)\b'               "$UITESTS"
check_count "Playwright"  '\b[0-9]+ (playwright|browser) tests?\b'          "$PLAYWRIGHT"
check_count "migrations"  '\b[0-9]+ migrations?\b'                          "$MIGRATIONS"
# A count in a table cell has no noun after it ("| Swift unit tests | every PR
# | 31 |"), so the patterns above cannot see it. The launch checklist's testing
# table held a stale 31 for a day while the prose said 33 (2026-09-27). Rows
# are matched by their first cell; the count is the first cell that is only a
# number.
check_table() { # file row-regex expected label
  grep -E "^\\| *$2" "$1" | while IFS= read -r row; do
    n=$(echo "$row" | awk -F'|' '{for (i=3;i<=NF;i++) { c=$i; gsub(/^ +| +$/,"",c); if (c ~ /^[0-9]+$/) { print c; exit } }}')
    [ -z "$n" ] || [ "$n" = "$3" ] || echo "  FAIL  $4: table says $n, repo has $3 :: $1 ($(echo "$row" | cut -c1-50))"
  done
}
check_table docs/launch-checklist.md 'Swift unit tests'            "$UNIT"       "unit tests"
check_table docs/launch-checklist.md 'Web admin browser tests'     "$PLAYWRIGHT" "Playwright"
check_table docs/launch-checklist.md 'XCUITests'                   "$UITESTS"    "XCUITests"
} | tee "$TMP.counts"
grep -q FAIL "$TMP.counts" && FAIL=1
rm -f "$TMP.counts"

# --------------------------------------------------- 2. decisions index ----
for f in docs/decisions/[0-9][0-9][0-9][0-9]-*.md; do
  n=$(basename "$f" | cut -c1-4)
  grep -q "($(basename "$f"))" docs/decisions/README.md || fail "decision $n ($f) is not linked from docs/decisions/README.md"
done
for link in $(grep -oE '\([0-9]{4}-[a-z0-9-]+\.md\)' docs/decisions/README.md | tr -d '()'); do
  [ -f "docs/decisions/$link" ] || fail "docs/decisions/README.md links $link, which does not exist"
done

# ------------------------------------------ 3. every question has a status ----
awk '
  /^\*\*[0-9]+\./ { if (q != "" && !seen) print "  FAIL  " q " has no status or default line"; q=$1 " " $2; seen=0; next }
  /^\*(ANSWERED|DEFERRED|OVERRULED|SUPERSEDED|HALF ANSWERED|WITHDRAWN|MERGED|MOVED|Default|Re-asked|\(Not built|\(Moot)/ { seen=1 }
  END { if (q != "" && !seen) print "  FAIL  " q " has no status or default line" }
' docs/questions-for-tara.md | tee "$TMP.q"
grep -q FAIL "$TMP.q" && FAIL=1; rm -f "$TMP.q"

# ------------------------- 3b. answered in a decision, open in the list ----
python3 - <<'PY' | tee "$TMP.qa"
import re, glob
answered = {}
for f in sorted(glob.glob("docs/decisions/[0-9][0-9][0-9][0-9]-*.md")):
    in_table = False
    for line in open(f, encoding="utf-8"):
        if re.match(r"^\|\s*#\s*\|\s*Her answer\s*\|", line):
            in_table = True
            continue
        if in_table and not line.startswith("|"):
            in_table = False
        if not in_table or line.startswith("|---"):
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        m = re.match(r"(\d+)", cells[0])
        if not m:
            continue
        rest = " ".join(cells[1:])
        if re.search(r"Still open|\*\*Open\*\*|\(no answer\)", rest):
            continue
        answered.setdefault(int(m.group(1)), f.split("/")[-1][:4])
blocks, cur = {}, None
for line in open("docs/questions-for-tara.md", encoding="utf-8"):
    m = re.match(r"^\*\*(\d+)\.", line)
    if m:
        cur = int(m.group(1))
        blocks[cur] = ""
    elif line.startswith("#"):
        cur = None
    if cur is not None:
        blocks[cur] += line
CLOSED = re.compile(r"\b(ANSWERED|CONFIRMED|SUPERSEDED|WITHDRAWN|MERGED|MOVED|CLOSED|DEFERRED|OVERRULED)\b|(?i:status:\s*(answered|closed|withdrawn|merged|moved|superseded))")
for q, dec in sorted(answered.items()):
    b = blocks.get(q)
    if b is None:
        continue
    if not CLOSED.search(b) or re.search(r"Status:\s*open", b, re.I):
        print(f"  FAIL  question {q} is answered in decision {dec} but still open in docs/questions-for-tara.md")
PY
grep -q FAIL "$TMP.qa" && FAIL=1; rm -f "$TMP.qa"

# ------------------------------------------------------- 4. audit age ----
if [ -f docs/.last-doc-audit ]; then
  LAST=$(tr -d '[:space:]' < docs/.last-doc-audit)
  epoch() { if date -j >/dev/null 2>&1; then date -j -f %Y-%m-%d "$1" +%s; else date -d "$1" +%s; fi; }
  if [ -n "${TODAY:-}" ]; then NOW=$(epoch "$TODAY"); else NOW=$(date +%s); fi
  AGE=$(( ( NOW - $(epoch "$LAST") ) / 86400 ))
  say "last docs audit: $LAST ($AGE days ago)"
  AUDIT_MSG="docs audit is $AGE days old (limit 45). Run the audit (CLAUDE.md, 'Audit this file periodically') and write today's date to docs/.last-doc-audit"
  if [ "$AGE" -gt 45 ] && [ "${DOC_DATES:-}" = warn ]; then echo "::warning title=Doc date overdue::$AUDIT_MSG";
  elif [ "$AGE" -gt 45 ]; then fail "$AUDIT_MSG";
  elif [ "$AGE" -gt 21 ]; then echo "::warning::docs audit is $AGE days old; due at 45"; fi
else
  fail "docs/.last-doc-audit is missing"
fi

if [ $FAIL -eq 0 ]; then echo "Doc claims consistent."; else echo "Doc claims drifted."; exit 1; fi
