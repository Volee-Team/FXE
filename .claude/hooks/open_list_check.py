#!/usr/bin/env python3
"""open_list_check.py: a Stop hook. A reply's "Still open" list may not name a
pull request or issue that is already merged or closed, and a list of two or
more items may not be written without looking: scripts/live-status.sh has to
have run since the person's last message. Seventeen times by 2026-12-27 a
status was said from memory and was wrong; push was dead through launch week
while the list said it was someone else's.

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
# [^\w\n], never \W: \W ate the blank line above the heading, the split below
# then cut at that same heading, and the list read as empty. 422 of 591 real
# lists had that shape (independent review, 2026-12-28).
starts = [m.start() for m in re.finditer(r"(?im)^[^\w\n]*still open\b", text)]
if d.get("stop_hook_active") or not starts:
    sys.exit(0)
section = re.sub(r"```.*?```", "", text[starts[-1]:], flags=re.S)
# Up to the next heading of its own rank: "### Alex" under it is still the list.
rank = len(re.match(r"\s*(#*)", section).group(1)) or 6
section = re.split(r"\n#{1,%d} " % rank, section, maxsplit=1)[0]


def typed(e, content, blocks):
    """A person's own words: not a finished job, a command's answer or a summary."""
    if e.get("isMeta") or e.get("isCompactSummary") or (e.get("origin") or {}).get("kind", "human") != "human":
        return False
    if any(b.get("type") == "tool_result" for b in blocks if isinstance(b, dict)):
        return False
    text = content if isinstance(content, str) else " ".join(b.get("text", "") for b in blocks if isinstance(b, dict))
    return bool(e.get("origin")) or not re.match(r"\s*(<|This session is being continued)", text)


# Run, not only named: grep and git log name it too.
RAN = re.compile(r"(?:^|[;&|(\n])\s*(?:time\s+|\w+=\S+\s+)*(?:(?:ba|z)?sh\s+)?[^\s;&|]*live-status\.sh\b")
EMPTY = re.compile(r"(?i)^\W*(?:[\w' ]{1,30}:\W*)?(?:nothing|none)\b.{0,30}$")


def looked(path):
    """Did live-status.sh run since the person last typed? None: cannot tell."""
    ran = None
    with open(path, errors="replace") as f:
        for line in f:
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if e.get("isSidechain"):
                continue
            content = (e.get("message") or {}).get("content")
            blocks = content if isinstance(content, list) else []
            if e.get("type") == "user" and typed(e, content, blocks):
                ran = False
            elif e.get("type") == "assistant":
                for b in blocks:
                    if b.get("type") == "tool_use" and RAN.search(str((b.get("input") or {}).get("command"))):
                        ran = True
    return ran


items = [l for l in section.splitlines()[1:] if re.match(r"\s*(?:[-*]|\d+\.)\s+\S", l) and not EMPTY.match(l)]
try:
    blind = len(items) >= 2 and looked(d["transcript_path"]) is False
except (KeyError, OSError, AttributeError, TypeError):
    blind = False
if blind:
    print("This \"Still open\" list was written without looking: scripts/live-status.sh has not run since the last "
          "message. Run it, check each line against it, and send only the corrected list, not the whole reply "
          "again.", file=sys.stderr)
    sys.exit(2)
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
