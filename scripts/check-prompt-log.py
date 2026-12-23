#!/usr/bin/env python3
"""check-prompt-log.py TRANSCRIPT [LOG_DIR] [--fill]: did the prompt log record what
the person actually wrote in this chat?

session-start.sh runs it after a compaction or a resume. The log is what puts
Alex's exact words back after a compaction and what the weekly retro reads, and
from 2026-12-06 to 2026-12-22 it silently lost nearly all of them.

It compares the last ten messages a person typed (origin "human" in the
transcript) with the log. Quiet when they are all there. --fill adds the
missing ones from the whole transcript, through log-prompt.sh, so the same
redaction applies."""
import glob, json, os, re, subprocess, sys

def typed(path):
    for line in open(path, encoding="utf-8", errors="replace"):
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if e.get("type") != "user" or (e.get("origin") or {}).get("kind") != "human":
            continue
        c = (e.get("message") or {}).get("content")
        if isinstance(c, list):
            c = "\n".join(b.get("text", "") for b in c if isinstance(b, dict) and b.get("type") == "text")
        t = re.sub(r"<system-reminder>.*?</system-reminder>", "", c or "", flags=re.S).strip()
        if t and not t.startswith("<scheduled-task"):
            yield e.get("timestamp", ""), t

def key(t):
    """The first line's letters: redaction and wrapping do not change most of it."""
    return re.sub(r"[^a-z]", "", t.lower())[:40]

args = [a for a in sys.argv[1:] if a != "--fill"]
if not args or not os.path.exists(args[0]):
    sys.exit(0)
folder = args[1] if len(args) > 1 else "docs/prompt-log"
log = re.sub(r"[^a-z]", "", "".join(open(f, encoding="utf-8", errors="replace").read() for f in glob.glob(folder + "/*.md")).lower())
rows = list(typed(args[0]))
if "--fill" not in sys.argv:
    rows = rows[-10:]
missing = [(ts, t) for ts, t in rows if len(key(t)) >= 8 and key(t) not in log]
if "--fill" in sys.argv:
    hook = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".claude", "hooks", "log-prompt.sh")
    for ts, t in missing:
        subprocess.run(["bash", hook], input=json.dumps({"prompt": f"[added later, sent {ts[:16]}Z]\n{t}"}), text=True)
    print(f"added {len(missing)} of {len(rows)} messages")
elif missing:
    print(f"\nPROMPT LOG BROKEN: {len(missing)} of the last {len(rows)} messages typed in this chat are not in docs/prompt-log/.")
    print("The words below may be old. Read the transcript instead, and fix .claude/hooks/log-prompt.sh now.")
    print("Then: python3 scripts/check-prompt-log.py <transcript> --fill")
