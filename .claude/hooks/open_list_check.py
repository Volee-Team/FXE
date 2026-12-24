#!/usr/bin/env python3
"""open_list_check.py: a Stop hook. A reply's "Still open" list may not name a
pull request or issue that is already merged or closed.

A status is re-derived, never recalled (2026-10-16, when the list told Alex to
link a bank he had linked that day). live-status.sh is how; it still relied on
someone running it. This asks GitHub about each number in the list and, when
one is finished, sends the reply back once (exit 2) with what is wrong.
A line that says so itself ("merged", "closed", "done") is left alone. No
list, no numbers, no network or a second try: it stays out of the way.
It cannot check what has no number (a text to send, a setting to change)."""
import json, re, subprocess, sys

d = json.load(sys.stdin)
text = d.get("last_assistant_message") or ""
starts = [m.start() for m in re.finditer(r"(?im)^\W*still open\b", text)]
if d.get("stop_hook_active") or not starts:
    sys.exit(0)
section = re.sub(r"```.*?```", "", text[starts[-1]:], flags=re.S)
section = re.split(r"\n#{1,6} ", section, maxsplit=1)[0]
# Questions, decisions, builds and Waitlist places are numbered too, so a bare
# #64 counts only when the words before it say pull request or issue.
REF = re.compile(r"(?i)(?:\b(?:PRs?|pull requests?|issues?|merge|close|Volee-Team/FXE)[\s(]*(?:#\d+(?:,| and|,? or)?\s*)*)#(\d{1,5})\b"
                 r"|github\.com/Volee-Team/FXE/(?:pull|issues)/(\d{1,5})")
asked = {}
for line in section.splitlines():
    if re.search(r"(?i)\b(merged|closed|done|landed|shipped|replaced)\b", line):
        continue
    # "- #5 waits for John" is how the session start prints a pull request.
    if m := re.match(r"\W*(?:\d+\.\s*)?\W*#(\d{1,5})\b", line):
        asked.setdefault(m.group(1), line.strip())
    for ref in REF.finditer(line):
        for n in re.findall(r"#(\d{1,5})\b", ref.group(0)) or [ref.group(2)]:
            asked.setdefault(n, line.strip())
if not asked:
    sys.exit(0)
q = " ".join(f'n{n}: issueOrPullRequest(number: {n}) {{ ... on PullRequest {{ state }} ... on Issue {{ state }} }}' for n in list(asked)[:20])
try:
    r = subprocess.run(["gh", "api", "graphql", "-f", f'query={{ repository(owner: "Volee-Team", name: "FXE") {{ {q} }} }}'],
                       capture_output=True, text=True, timeout=10)
    found = json.loads(r.stdout)["data"]["repository"]
except Exception:
    sys.exit(0)
stale = [(n, found[f"n{n}"]["state"]) for n in asked if (found.get(f"n{n}") or {}).get("state") in ("MERGED", "CLOSED")]
if stale:
    print("Your \"Still open\" list names work that is finished:", file=sys.stderr)
    for n, state in stale:
        print(f"  #{n} is {state.lower()}: {asked[n][:140]}", file=sys.stderr)
    print("Re-derive those rows (scripts/live-status.sh) and send only the corrected list, not the whole reply again.", file=sys.stderr)
    sys.exit(2)
