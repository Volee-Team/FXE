#!/usr/bin/env python3
"""hook_text.py: the Python the shell hooks need, in a file of its own.

It used to sit inside python3 -c '...' in each hook. An apostrophe in there
ends the shell's quote early, and the hook dies without a word: 2026-10-04 and
2026-12-06. `bash -n` was the guard, and on 2026-12-23 it passed a logger
broken that way on purpose, because the stray quote paired up with a later
one. With no quoted Python there is no quote to break, and
tests/hooks-selftest.sh refuses a hook that has any.

  prompt        what the person typed, from a UserPromptSubmit payload
  reply         Claude's last reply, from a Stop payload
  field NAME    a top-level field of the payload
  input NAME    a field of tool_input
  reset-dir     the folder a `supabase db reset` would run in
  redact        stdin with ids, card and bank numbers, keys and addresses out
"""
import json, re, sys


def prompt(d):
    raw = d.get("prompt", "")
    # A picture sent with no words: a real message, and nothing is broken
    # (Tara's answers came that way, 2026-12-26). No "prompt" at all still is.
    if isinstance(raw, str) and "prompt" in d and not raw.strip():
        return "[an image or a file, with no words]"
    # The desktop app puts <system-reminder> notes in front of what a person
    # typed. Take the notes out and keep the words. From 2026-12-06 to
    # 2026-12-22 the hook skipped any prompt that STARTED with one, so nearly
    # everything Alex wrote was dropped without an error. A prompt that is
    # only notes is marked so the caller's empty check stays quiet.
    text = re.sub(r"<system-reminder>.*?</system-reminder>", "", raw, flags=re.S).strip()
    return text if text or not raw.strip() else "<only-harness-notes>"


def reply(d):
    # The harness hands over the final reply itself; the transcript can lag
    # behind it (hooks docs), which logged the reply before last. Older
    # versions fall through to the transcript.
    direct = d.get("last_assistant_message")
    if isinstance(direct, str) and direct.strip():
        return direct
    last = ""
    try:
        for line in open(d.get("transcript_path") or "", encoding="utf-8"):
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if e.get("type") != "assistant":
                continue
            parts = [b.get("text", "") for b in (e.get("message") or {}).get("content") or []
                     if isinstance(b, dict) and b.get("type") == "text"]
            last = "\n\n".join(p for p in parts if p.strip()) or last
    except OSError:
        pass
    return last


def reset_dir(d):
    cmd = d.get("tool_input", {}).get("command", "")
    head = cmd[:cmd.find("supabase db reset")]
    cds = re.findall(r"(?:^|&&|;|\|\||\()\s*cd\s+(\"[^\"]+\"|'[^']+'|[^\s;&|)]+)", head)
    return cds[-1].strip("\"'") if cds else d.get("cwd", "")


def redact(t):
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
    return t


if __name__ == "__main__":
    what, name = sys.argv[1], (sys.argv + [""])[2]
    if what == "redact":
        out = redact(sys.stdin.read())
    else:
        d = json.load(sys.stdin)
        out = {"prompt": lambda: prompt(d), "reply": lambda: reply(d),
               "field": lambda: d.get(name, ""), "reset-dir": lambda: reset_dir(d),
               "input": lambda: d.get("tool_input", {}).get(name, "")}[what]()
    sys.stdout.write(str(out if out is not None else ""))
