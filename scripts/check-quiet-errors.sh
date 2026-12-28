#!/usr/bin/env bash
# check-quiet-errors.sh: no NEW place in the app or the site throws an error
# away or reads only the first few rows, unless its line says why.
#
# The largest group of bugs that reached people between October and December
# 2026: a failed read drawn as empty, whose Save then wiped a private note
# (12-22); Tara's phone reading only the next 12 clinics, so later sign-ups
# looked like none (12-26); a rating that never saved and said it had, for four
# weeks (11-06).
#
# Counts, per file, the lines with try?, an empty catch, a catch that only
# empties the list, a fixed .limit(N) or .prefix(N), or on the web an answer read
# without its error (`const { data } = await`, `error ? [] :`, `x.data || []`
# with x.error nowhere near; one of those asked an approved member to ask again),
# and compares with scripts/quiet-errors.txt. A line with "quiet:" and a reason
# is not counted. Fewer than listed also fails, so the list only shrinks:
#   bash scripts/check-quiet-errors.sh --update   (after removing some)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
python3 - "${1:-}" <<'PY'
import collections, re, subprocess, sys
LIST = "scripts/quiet-errors.txt"
QUIET = {"swift": re.compile(r"\btry\?|\bcatch\s*\{\s*\}|\.(?:limit|prefix)\(\d+\)|\bcatch\s*\{\s*(?:return|\w+\s*=)\s*(?:\[\]|nil|\"\"|\d+|false)\s*\}"),
         "web": re.compile(r"\bcatch\s*(?:\(\w*\)\s*)?\{\s*(?:/\*.*?\*/\s*)?\}|\.catch\(\s*\(?\w*\)?\s*=>\s*(?:\{\s*\}|null|undefined)\s*\)|\.limit\(\d+\)"
                     # supabase-js never throws: an answer read without its error, or an error read as "none".
                     r"|\b(?:const|let)\s*\{(?![^}]*\berror\b)[^}]*\b(?:data|count)\b[^}]*\}\s*=\s*await\b|\berror\s*\?\s*(?:\[\]|\{\}|null|false|\d+)"
                     r"|\bif\s*\((?:\w+\.)?error\)\s*return\s*(?:\[\]|\{\}|null|false|\d+)|\(\{\s*data\s*\}\)\s*=>")}
files = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "FXETennis/*.swift", "web/*.js", "web/*.html",
                        ":!web/tests", ":!web/vendor", ":!web/review.html"], capture_output=True, text=True).stdout.split("\n")
found = collections.defaultdict(list)
for f in filter(None, files):
    try: lines = open(f, encoding="utf8").read().split("\n")
    except FileNotFoundError: continue
    rx = QUIET["swift" if f.endswith(".swift") else "web"]
    for i, line in enumerate(lines, 1):
        code = line.strip()
        if code.startswith(("//", "*", "/*")) or re.search(r"quiet:\s*\w", line): continue
        near = "\n".join(lines[max(0, i - 100):i + 25])
        unread = f.endswith((".js", ".html")) and any(
            not re.search(rf"\b{x}\.error\b", near) and not re.search(r"\.(?:some|find)\(\(?(\w+)\)? => \1\??\.error\)", near)
            for x in re.findall(r"\b(\w+)\.data\s*(?:\|\||\?\?|===?[^?]*\?[^:]*:)\s*(?:\[\]|\{\}|null|\d)", line))
        if rx.search(line) or unread: found[f].append((i, code[:110]))
if not found: sys.exit("FAIL: found none at all; the patterns no longer match the code")
if sys.argv[1] == "--update":
    open(LIST, "w").write("# Lines per file that throw an error away or read a fixed number of rows\n# (scripts/check-quiet-errors.sh). It only shrinks.\n"
                          + "".join(f"{f} {len(v)}\n" for f, v in sorted(found.items())))
    print(f"wrote {LIST}"); sys.exit()
listed = {l.split()[0]: int(l.split()[1]) for l in open(LIST) if l.strip() and l[0] != "#"}
bad = 0
for f in sorted(set(found) | set(listed)):
    n, was = len(found.get(f, [])), listed.get(f, 0)
    if n > was:
        bad = 1
        print(f"FAIL: {f} has {n} lines that lose an error or cut a list short; {was} were there before. Handle the new one, or end its line with // quiet: and why nobody needs to know:")
        for i, code in found[f]: print(f"      {f}:{i}  {code}")
    elif n < was:
        bad = 1; print(f"FAIL: {f} is down to {n} from {was}. Good: run bash scripts/check-quiet-errors.sh --update")
if not bad: print(f"OK: {sum(map(len, found.values()))} known quiet lines, none new")
sys.exit(bad)
PY
