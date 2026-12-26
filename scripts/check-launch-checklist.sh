#!/usr/bin/env bash
# check-launch-checklist.sh: keeps docs/launch-checklist.md trustworthy.
#
# Alex, 2026-09-27: "i like having one thing to totally trust". The checklist
# is that thing, and a list is only trustworthy if every row says who owns it
# and where it stands, done rows say when, the steps file never points at a
# row that is not there, and the whole list has been re-derived recently.
# Those four are mechanical, so they are a CI check, not a habit.
#
# A fifth, 2026-10-12: a row that says "due YYYY-MM-DD" with that date in
# the past fails unless the row is DONE, and a "next due" date in the past
# fails even on a DONE row (a recurring job done once is not done again).
# The restore drill row said "DONE 2026-09-12; next due 2026-10-12" and
# would have kept saying DONE forever. Set TODAY=YYYY-MM-DD to test.
#
# DOC_DATES=warn (2026-12-21, audit finding E1): the two date rules (a row
# past its due date, a re-derivation older than 21 days) print a GitHub
# warning titled "Doc date overdue" and do not fail. Every other rule still
# fails. Unset or anything else is strict, which the pre-push gate relies on.
# Pull requests run warn, so a date cannot block an urgent fix; the daily
# doc-dates.yml runs strict and keeps one "Doc dates overdue" issue current.
#
#   bash scripts/check-launch-checklist.sh            # docs/launch-checklist.md
#   bash scripts/check-launch-checklist.sh FILE STEPS # for testing the checker
#   DOC_DATES=warn bash scripts/check-launch-checklist.sh
#
# Exit 1 on any failure; prints one line per problem.
set -u
cd "$(dirname "$0")/.." || exit 2
LIST="${1:-docs/launch-checklist.md}"
STEPS="${2:-docs/for-alex.md}"
python3 - "$LIST" "$STEPS" <<'PY'
import re, sys, datetime, os
# The club's date, not the runner's: CI runs in UTC, which is already
# tomorrow from 8 PM in Charlotte (decision 0038: Charlotte time everywhere).
from zoneinfo import ZoneInfo
today = (datetime.date.fromisoformat(os.environ["TODAY"]) if os.environ.get("TODAY")
         else datetime.datetime.now(ZoneInfo("America/New_York")).date())
lst, steps = sys.argv[1], sys.argv[2]
text = open(lst, encoding="utf-8").read()
bad = []    # (message, is_date_rule)
ids = set()
warn_dates = os.environ.get("DOC_DATES") == "warn"
OWNER = re.compile(r"\[(Alex|Tara|Kat|John|me|Apple|Stripe)\]")
STATUS = re.compile(r"^\*\*(DONE|OPEN|BLOCKED|DECIDE|LATER)\b")
for n, line in enumerate(text.splitlines(), 1):
    m = re.match(r"^\| ([A-Z]\d+) \|", line)
    if not m:
        continue
    rid = m.group(1)
    if rid in ids:
        bad.append((f"{lst}:{n} row {rid} appears twice", False))
    ids.add(rid)
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) < 4:
        bad.append((f"{lst}:{n} row {rid} has {len(cells)} cells, expected ID | item | owner | status", False))
        continue
    owner, status = cells[2], cells[3]
    if not OWNER.search(owner):
        bad.append((f"{lst}:{n} row {rid} has no owner in brackets: {owner[:40]!r}", False))
    sm = STATUS.match(status)
    if not sm:
        bad.append((f"{lst}:{n} row {rid} status does not start with DONE/OPEN/BLOCKED/DECIDE/LATER in bold: {status[:40]!r}", False))
    elif sm.group(1) == "DONE" and not re.search(r"\d{4}-\d{2}-\d{2}", status):
        bad.append((f"{lst}:{n} row {rid} is DONE without a date", False))
    done = bool(sm and sm.group(1) == "DONE")
    for dm in re.finditer(r"\b(next )?due (\d{4}-\d{2}-\d{2})", line):
        if datetime.date.fromisoformat(dm.group(2)) < today and (not done or dm.group(1)):
            bad.append((f"{lst}:{n} row {rid} was due {dm.group(2)} and is not done: do it, or re-date it with a reason", True))

m = re.search(r"Last full\s+re-derivation:\s*\*\*(\d{4}-\d{2}-\d{2})\*\*", text)
if not m:
    bad.append((f"{lst}: no 'Last full re-derivation: **YYYY-MM-DD**' line", False))
else:
    age = (today - datetime.date.fromisoformat(m.group(1))).days
    if age > 21:
        bad.append((f"{lst}: last full re-derivation was {age} days ago (limit 21): re-check every row by command and update the date", True))

try:
    stext = open(steps, encoding="utf-8").read()
    for n, line in enumerate(stext.splitlines(), 1):
        for ref in re.findall(r"checklist ([A-Z]\d+)", line):
            if ref not in ids:
                bad.append((f"{steps}:{n} points at checklist {ref}, which is not a row", False))
except FileNotFoundError:
    bad.append((f"{steps}: missing", False))

fails = [m for m, is_date in bad if not (is_date and warn_dates)]
for m, is_date in bad:
    if is_date and warn_dates:
        print(f"::warning title=Doc date overdue::{m}")
    else:
        print("  FAIL ", m)
if warn_dates and len(fails) < len(bad):
    print(f"{len(ids)} rows checked, {len(fails)} problem(s), {len(bad) - len(fails)} overdue date(s) as warnings (DOC_DATES=warn).")
else:
    print(f"{len(ids)} rows checked, {len(bad)} problem(s).")
sys.exit(1 if fails else 0)
PY
