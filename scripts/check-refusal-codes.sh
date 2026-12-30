#!/usr/bin/env bash
# check-refusal-codes.sh: every reason the server can refuse for has words
# somewhere, and the newest released app knows it too.
#
# 2026-11-06: a new server rule refused people before the app in their hands
# had words for it. Version 1.0.1 told members "someone beat you to the punch",
# and Tara had it switched off within the hour.
#
# Reads the newest definition of each function in supabase/migrations for
# raise exception 'some_code'. A code must have words on every surface that
# calls a function raising it: the app, Tara's page, the members' site. Until
# 2026-12-28 one surface's words answered for all three, and a second Leave on
# the members' site said "someone beat you to the punch".
# One newer than the app in the App Store must also be in that app, when that app
# can meet it, or the phones already out there cannot explain it. It can meet a
# code raised by a function it calls, by one that function calls in turn, or by
# any trigger. Until 2026-12-27 only the first counted, and both refusals of
# 2026-11-06 came from triggers: this check would have missed its own bug.
# The version is asked of the App Store: 1.1.3 was tagged and never uploaded, so
# the newest tag is not what people hold. Exceptions
# go in scripts/refusals-without-words.txt, "code reason" for every surface or
# "play:code reason" for one (app, admin, play), and a line that no
# longer applies fails, so the list only shrinks.
#   TAG=v1.2.3   compares with that release
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
tag="${TAG:-}"
if [ -z "$tag" ]; then
  # CI checks out no tags
  [ -n "$(git tag -l 'v*')" ] || git fetch -q --depth=1 origin 'refs/tags/v*:refs/tags/v*' 2>/dev/null
  live=$(curl -fsS -m 15 --retry 2 'https://itunes.apple.com/lookup?bundleId=com.fxetennis.app&country=us' 2>/dev/null |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["results"][0]["version"])' 2>/dev/null)
  [ -z "$live" ] || tag=$(git tag -l "v$live-*" --sort=-creatordate | head -1)
  if [ -z "$tag" ]; then
    tag=$(git tag -l 'v*' --sort=-creatordate | head -1)
    echo "note: could not match the App Store's version (${live:-no answer}) to a tag; comparing with the newest one"
  fi
fi
[ -n "$tag" ] || { echo "FAIL: no v* tag found, so the released app cannot be read"; exit 1; }
calls=tests/released-app-calls.txt
[ ! -f "$calls" ] || grep -q -- "$tag" "$calls" || echo "::warning::$tag is out and $calls does not have its calls: add it to RELEASED in tests/sql/released_app_calls.sh and run it with --write"
TAG="$tag" python3 - <<'PY'
import glob, os, re, subprocess, sys
tag, LIST = os.environ["TAG"], "scripts/refusals-without-words.txt"
git = lambda *a: subprocess.run(["git", *a], capture_output=True, text=True, check=True).stdout
def codes(texts):
    """code -> the functions that raise it; then every live body; then the triggers."""
    live, triggers = {}, set()
    for s in texts:
        s = re.sub(r"--.*", "", s)
        for m in re.finditer(r"create\s+(?:or\s+replace\s+)?function\s+(?:public\.)?\"?(\w+)\"?\s*\(.*?\bas\s+(\$\w*\$)(.*?)\2", s, re.S | re.I):
            live[m[1].lower()] = m[3]
            head = m[0][:m[0].index(m[2])]
            (triggers.add if re.search(r"returns\s+trigger", head, re.I) else triggers.discard)(m[1].lower())
    raised = {}
    for fn, body in live.items():
        for c in re.findall(r"raise\s+exception\s+'([a-z][a-z0-9]*(?:_[a-z0-9]+)+)'", body, re.I): raised.setdefault(c, set()).add(fn)
    return raised, live, triggers
bare = lambda text: re.sub(r"(?m)^\s*(?://|\*|/\*).*$|\s//\s.*$", "", text)   # a comment is not words
read = lambda pats: "".join(bare(open(f).read()) for p in pats for f in sorted(glob.glob(p, recursive=True)) if "/tests/" not in f and "/vendor/" not in f)
now, bodies, triggers = codes(open(f).read() for f in sorted(glob.glob("supabase/migrations/*.sql")))
if not now: sys.exit("FAIL: found no refusals; the pattern no longer matches the migrations")
old_files = [f for f in git("ls-tree", "-r", "--name-only", tag, "supabase/migrations").split() if f.endswith(".sql")]
then, _, _ = codes(git("show", f"{tag}:{f}") for f in sorted(old_files))
surfaces = {"app": read(["FXETennis/**/*.swift"]), "play": read(["web/play/*.js", "web/play/*.html"]), "admin": read(["web/*.js", "web/index.html"])}
word = lambda c, text: re.search(rf"(?<![a-z0-9_]){c}(?![a-z0-9_])", text)
released = subprocess.run(["git", "grep", "-hE", "[a-z]_[a-z]", tag, "--", "FXETennis"], capture_output=True, text=True).stdout
silent = {c for c in now if not any(word(c, text) for text in surfaces.values())}
names = {fn: {o for o in re.findall(r"\w+", body.lower()) if o in bodies} for fn, body in bodies.items()}
def reach(fns):   # and every function those call in turn
    while more := set().union(*(names[fn] for fn in fns)) - fns if fns else set(): fns |= more
    return fns
met = reach({fn for fn in bodies if fn in triggers or word(fn, released)})
used = {s: reach({fn for fn in bodies if re.search(rf"[\"'`]{fn}[\"'`]", text)}) for s, text in surfaces.items()}
for s, text in surfaces.items():
    if text and not used[s]: sys.exit(f"FAIL: {s} calls no function of ours; the pattern no longer matches its code")
alone = {f"{s}:{c}" for s, text in surfaces.items() for c in now if c not in silent and not word(c, text) and now[c] & used[s]}
# "name_required" is inside "legal_name_required": match whole words with says().
code_rx = r"[a-z0-9]+(?:_[a-z0-9]+)+"
loose = re.compile(rf"\.(?:includes|contains|indexOf)\([\"']{code_rx}[\"']\)|/{code_rx}/\w*\.test\("
                   r"|(?:\b(?:m|raw|text|message|msg|e|s|err|error|body)|\(describing: \w+\))\.(?:includes|contains)\((?:code|c|x|\$0)\)")
parts = [f"{f}:{i}" for p in ("FXETennis/**/*.swift", "web/*.js", "web/index.html", "web/play/*.js") for f in glob.glob(p, recursive=True)
         for i, l in enumerate(open(f), 1) if not l.lstrip().startswith("//") and loose.search(l)]
early = {c for c in now if c not in then and not word(c, released) and now[c] & met}
why = dict(re.match(r"(\S+)\s*(.*)", l).groups() for l in open(LIST) if l.strip() and not l.startswith("#"))
bad = 0
if parts: bad = 1; print(f"FAIL: matched as part of a word, so a longer code can answer for it; use says(): {', '.join(parts)}")
for c in sorted(silent | early | alone):
    if why.get(c) or c in alone and why.get(c.split(":")[1]): continue
    bad = 1
    if c in alone:
        s, code = c.split(":"); who = {"app": "the app", "play": "the members' site", "admin": "Tara's page"}[s]
        print(f"FAIL: {who} can be refused with {code} ({', '.join(sorted(now[code] & used[s]))}) and has no words for it")
    elif c in silent: print(f"FAIL: the server can refuse with {c}, and neither the app nor the site has words for it")
    else: print(f"FAIL: {c} is new since {tag}, and that app has no words for it. Ship the app first, or keep the rule switched off until it is out")
    print(f"      or list it in {LIST} with the reason nobody will meet it")
# A note and no failure: a release or a merge elsewhere makes a line stale, and
# that must not turn every open pull request red.
needed = silent | early | alone | {c.split(":")[1] for c in alone}
for c in sorted(set(why) - needed): print(f"note: {LIST} lists {c}, which no longer needs it; remove the line")
for c in sorted(c for c in why if not why[c]): print(f"FAIL: {LIST} gives no reason for {c}"); bad = 1
if not bad: print(f"OK: {len(now)} refusals; {len(why)} listed with a reason; compared with {tag}")
sys.exit(bad)
PY
