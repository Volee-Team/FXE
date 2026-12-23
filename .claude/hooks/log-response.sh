#!/bin/bash
# Stop hook: append Claude's reply, verbatim, to the same log as the prompt.
#
# WHY THIS EXISTS
# ---------------
# Alex, 2026-08-13: "it only makes sense if my prompt and your replies are
# logged, probably exactly ... so i could TRULY restart with just the docs if
# anything happened and you would respond the same."
#
# He is right, and the reason is sharper than "more context is better". A prompt
# log alone records what was ASKED and loses what was DECIDED. Half of this
# project's decisions were made in a reply: the reasoning, the rejected option,
# the number that came back from a command. `docs/decisions/` captures the big
# ones deliberately. This captures everything else, automatically, including the
# parts nobody realised were load-bearing until three weeks later.
#
# Together with log-prompt.sh this makes docs/prompt-log/ a complete transcript.
# The 2026-08-13 /clear cost roughly a day precisely because no such file
# existed. After this, a fresh session can read the log and pick up mid-thought.
#
# HOW IT WORKS
# ------------
# The Stop hook receives JSON on stdin containing `transcript_path`, pointing at
# the session's JSONL transcript. We read the LAST assistant message from it.
# We do not get the reply text directly, which is why this parses a file rather
# than a field.
#
# Writes nothing to stdout. Always exits 0: a logging hook must never be able to
# block or fail a turn.
#
# `stop_hook_active` guards against recursion. When Claude is resumed BY a stop
# hook, that flag is true and we skip, otherwise a hook that causes further
# output could log itself in a loop.
#
# PRIVACY: same rule as log-prompt.sh. The log is gitignored since 2026-10-04
# (public repo); redact() still runs so a pasted secret never sits in plain text.

set -uo pipefail
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0

LOG_DIR="docs/prompt-log"
LOG_FILE="$LOG_DIR/$(date +%Y-%m).md"
mkdir -p "$LOG_DIR" 2>/dev/null || exit 0

PAYLOAD=$(cat 2>/dev/null) || exit 0

REPLY=$(printf '%s' "$PAYLOAD" | python3 -c '
import json, sys

try:
    payload = json.load(sys.stdin)
except Exception:
    sys.exit(0)

# Do not log a turn that a stop hook itself resumed.
if payload.get("stop_hook_active"):
    sys.exit(0)

# The harness hands over the final reply itself; the transcript can lag behind
# it (hooks docs), which logged the reply before last. Older versions fall
# through to the transcript.
direct = payload.get("last_assistant_message")
if isinstance(direct, str) and direct.strip():
    print(direct, end="")
    sys.exit(0)

path = payload.get("transcript_path") or ""
if not path:
    sys.exit(0)

# Walk the transcript backwards to the most recent assistant turn and collect
# its text blocks. Tool calls and thinking blocks are skipped: the log is for
# what Claude SAID, and a transcript of every tool call would bury it.
last = None
try:
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                entry = json.loads(line)
            except Exception:
                continue
            if entry.get("type") != "assistant":
                continue
            msg = entry.get("message") or {}
            parts = []
            for block in msg.get("content") or []:
                if isinstance(block, dict) and block.get("type") == "text":
                    text = block.get("text") or ""
                    if text.strip():
                        parts.append(text)
            if parts:
                last = "\n\n".join(parts)
except Exception:
    sys.exit(0)

if last:
    print(last, end="")
' 2>/dev/null) || exit 0

[ -z "$REPLY" ] && exit 0

{
  printf '\n### Claude replied · %s\n\n' "$(date '+%H:%M:%S %Z')"

# Redact anything that looks like a government id, a bank or card number, or
# an SSN line before it touches the log. Tara sent her SSN and bank details in
# a message on 2026-09-16 and this hook copied them into a file that lives in
# a public repository until scrubbed by hand. Never again: the log is for what
# she decided, not for what she is.
redact() {
  python3 -c '
import re, sys
t = sys.stdin.read()
t = re.sub(r"\b\d{3}-\d{2}-\d{4}\b", "[redacted id number]", t)
t = re.sub(r"(?i)\b(ssn|social security)[^\n]*", r"\1 [redacted]", t)
t = re.sub(r"(?i)\b(routing|account|acct|iban|card)( number| no\.?| #)?[ :#\s]*\d[\d -]{6,}", r"\1 [redacted]", t)
# 2026-10-14: a bank page puts the label on one line and the number on the
# next ("Account Number\n5533..."), which the line above missed, and nothing
# caught a SWIFT code. Any bare run of 9 to 17 digits is now redacted (a bank
# account or ABA routing number; a phone without separators too, harmlessly),
# and so is a SWIFT/BIC code, by label or by its shape (a digit in it).
t = re.sub(r"(?<![\w.-])(?!20\d{12}(?!\d))\d{9,17}(?![\w.-])", "[redacted number]", t)  # a migration version (20 + 12 digits) is kept
t = re.sub(r"(?i)\b(swift|bic)( code)?[\s:#]*[A-Z0-9]{8,11}\b", r"\1 [redacted]", t)
t = re.sub(r"\b[A-Z]{6}\d[A-Z0-9](?:[A-Z0-9]{3})?\b", "[redacted SWIFT]", t)
t = re.sub(r"\b(?:\d[ -]?){13,19}\b", "[redacted long number]", t)
# Keys and secrets (2026-09-27, before Alex set up Stripe): this log is
# committed to a public repository, so a key pasted into a prompt would be
# published. Stripe secret and restricted keys, webhook signing secrets,
# Supabase secret keys, and long JWTs. Publishable keys (pk_) are public by
# design and stay readable.
t = re.sub(r"\b(sk|rk)_(test|live)_[A-Za-z0-9]{8,}", r"[redacted Stripe \2 key]", t)
t = re.sub(r"\bwhsec_[A-Za-z0-9]{8,}", "[redacted webhook secret]", t)
# 2026-12-06, from the recruiting chat (its version of this hook): Anthropic, GitHub and
# Google tokens, the ones most likely to be pasted while setting up tools.
t = re.sub(r"\bsk-ant-[A-Za-z0-9_-]{16,}", "[redacted Anthropic key]", t)
t = re.sub(r"\b(ghp|gho|ghs|ghu|ghr)_[A-Za-z0-9]{20,}|\bgithub_pat_[A-Za-z0-9_]{20,}", "[redacted GitHub token]", t)
t = re.sub(r"\bya29\.[A-Za-z0-9_-]{20,}", "[redacted Google token]", t)
t = re.sub(r"\bsb_secre[t]_[A-Za-z0-9_-]{8,}", "[redacted Supabase secret]", t)
t = re.sub(r"\beyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{10,}", "[redacted token]", t)
# A reset link is a one-hour sign-in as the member (decision 0017).
t = re.sub(r"token_hash=[0-9A-Fa-f]{20,}", "token_hash=[redacted]", t)
# 2026-10-04: a Stripe activation summary pasted into a prompt carried
# Tara: her date of birth, home address and phone, and the EIN letter was one
# photo away. None reached a commit (scrubbed by hand), but the rules above
# would not have caught them. An EIN (12-3456789), a date of birth after its
# label, and a street address with a number and a street-type word.
t = re.sub(r"\b\d{2}-\d{7}\b", "[redacted EIN]", t)
t = re.sub(r"(?i)\b(born on|date of birth|dob)\b[: ]*[^\n]*", r"\1 [redacted]", t)
t = re.sub(r"\b\d{2,6} (?:[A-Z][a-z]+ ){1,3}(?:Lane|Ln|Street|St|Road|Rd|Drive|Dr|Avenue|Ave|Court|Ct|Circle|Cir|Way|Boulevard|Blvd|Place|Pl|Trail|Trl)\b\.?", "[redacted address]", t)
# A phone in the "+1 (704) 555-0100" form that Stripe prints.
t = re.sub(r"\+1 \(\d{3}\) \d{3}-\d{4}", "[redacted phone]", t)
sys.stdout.write(t)
'
}
REPLY=$(printf '%s' "$REPLY" | redact)
  # ~~~~ fence: long enough that a ``` block inside the reply cannot close it.
  printf '~~~~text\n'
  printf '%s\n' "$REPLY"
  printf '~~~~\n'
} >> "$LOG_FILE" 2>/dev/null

exit 0
