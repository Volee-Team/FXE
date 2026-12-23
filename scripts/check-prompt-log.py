#!/usr/bin/env python3
"""check-prompt-log.py TRANSCRIPT [LOG_DIR] [--fill | --replay]: did the prompt log record what
the person actually wrote in this chat?

session-start.sh runs it after a compaction or a resume. The log is what puts
Alex's exact words back after a compaction and what the weekly retro reads, and
from 2026-12-06 to 2026-12-22 it silently lost nearly all of them.

It compares the last ten messages a person typed (origin "human" in the
transcript) with the log. Quiet when they are all there. --fill adds the
missing ones from the whole transcript, through log-prompt.sh, so the same
redaction applies.

--replay prints this chat's last five messages and the start of Claude's last
reply, word for word, from the transcript. It used to read the prompt log: the
newest file by name, which since early October was README.md, so after every
compaction it printed nothing, and a log shared by every chat in the folder
could have shown another chat's words."""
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

def last_reply(path):
    said = ""
    for line in open(path, encoding="utf-8", errors="replace"):
        if '"assistant"' not in line:
            continue
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if e.get("type") == "assistant" and not e.get("isSidechain"):
            c = (e.get("message") or {}).get("content") or []
            t = "\n\n".join(b.get("text", "") for b in c if isinstance(b, dict) and b.get("type") == "text").strip()
            said = t or said
    return said

def show(title, text, most):
    lines = text.splitlines()
    print(f"\n### {title}\n~~~~text")
    print("\n".join(lines[:most]))
    if len(lines) > most:
        print(f"[... {len(lines) - most} more lines, in the transcript]")
    print("~~~~")

args = [a for a in sys.argv[1:] if not a.startswith("--")]
if "--replay" in sys.argv:
    rows = list(typed(args[0]))[-5:] if args and os.path.exists(args[0]) else []
    if not rows:
        print("\nREPLAY EMPTY: no typed message found in this chat's transcript. If a person has written here, scripts/check-prompt-log.py is broken: fix it, and do not trust the summary.")
        sys.exit(0)
    print(f"\n## The last {len(rows)} messages typed in this chat, word for word (the compaction summary is a paraphrase; this is the source)")
    for ts, t in rows:
        show(ts[:16] + "Z", t, 80)
    if last_reply(args[0]):
        show("The last thing Claude said, first lines", last_reply(args[0]), 25)
    sys.exit(0)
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
