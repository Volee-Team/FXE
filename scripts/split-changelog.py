#!/usr/bin/env python3
"""Move dated diary entries out of CLAUDE.md into docs/changelog/, one file each.

Why (2026-12-05): CLAUDE.md is loaded into every Claude Code session, John's
and Alex's, every subagent and every @claude run. Its changelog was 158 KB of
the file's 218 KB, about 40k tokens of history read before every task, and the
one spot every session edited, so two branches always conflicted there.
Anthropic's memory guidance is to keep CLAUDE.md short and put the rest where
it is read on demand.

Idempotent: run it after any merge that brought an entry back into CLAUDE.md
(an older branch written before the split); it moves that entry too and leaves
the pointer section in place. `scripts/check-doc-status.sh` fails while one
remains.
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLAUDE = os.path.join(ROOT, "CLAUDE.md")
OUT = os.path.join(ROOT, "docs", "changelog")
HEAD = "## Changelog"
POINTER = """## Changelog

The diary lives in `docs/changelog/`, one file per session entry, named
`YYYY-MM-DD-slug.md`; the newest is `ls docs/changelog | sort -r | head -3`.
Write a new file there at the end of a session. Never add a dated entry here:
this file is read by every session, and the diary was 158 KB of it until
2026-12-05. `scripts/check-doc-status.sh` refuses one, and
`scripts/split-changelog.py` moves any that a merge brings back.
"""

ENTRY = re.compile(r"^- \*\*(\d{4}-\d{2}-\d{2})([^*]*)\*\*\s*[—-]*\s*(.*)$")


def slug(text):
    m = re.match(r"\*\*(.+?)\*\*", text)
    words = re.sub(r"[^a-z0-9 ]+", " ", (m.group(1) if m else text).lower()).split()
    return "-".join(words[:7]) or "entry"


def main():
    text = open(CLAUDE, encoding="utf-8").read()
    i = text.find("\n" + HEAD + "\n")
    if i < 0:
        sys.exit("CLAUDE.md has no '## Changelog' section")
    before, section = text[: i + 1], text[i + 1 :]
    lines = section.splitlines()[1:]
    entries, cur = [], None
    for line in lines:
        m = ENTRY.match(line)
        if m:
            cur = [m, [line]]
            entries.append(cur)
        elif cur is not None:
            cur[1].append(line)
    os.makedirs(OUT, exist_ok=True)
    taken = set(os.listdir(OUT))
    moved = 0
    for m, body in entries:
        date, qual, rest = m.group(1), m.group(2).strip(), m.group(3)
        while body and not body[-1].strip():
            body.pop()
        first = body[0][2:]  # drop the leading "- "
        rest_lines = [l[2:] if l.startswith("  ") else l for l in body[1:]]
        label = f"{date} {qual}".strip()
        content = f"# {label}\n\n" + "\n".join([first] + rest_lines).rstrip() + "\n"
        # Idempotent by content: an entry already in the folder is skipped,
        # not written again as "-2". The first conflict resolution with this
        # script (2026-12-06) ran it on a tree that already held the files and
        # made 118 duplicates.
        base = f"{date}-{slug(rest)}"
        same = [n for n in taken if n.startswith(base) and open(os.path.join(OUT, n), encoding="utf-8").read() == content]
        if same:
            continue
        name = f"{base}.md"
        n = 2
        while name in taken:
            name = f"{base}-{n}.md"
            n += 1
        taken.add(name)
        with open(os.path.join(OUT, name), "w", encoding="utf-8") as f:
            f.write(content)
        moved += 1
    with open(CLAUDE, "w", encoding="utf-8") as f:
        f.write(before + POINTER)
    print(f"moved {moved} new entr{'y' if moved == 1 else 'ies'} to docs/changelog/ ({len(entries)} found)")


if __name__ == "__main__":
    main()
