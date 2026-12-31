#!/usr/bin/env python3
"""Another club can be set up from its folder alone.

Copies the repo's tracked files to a temp folder, turns the copy into a made-up
club with scripts/apply-club.py, and reads every word a person can see. Any
"FXE", "Tara" or "Foxcroft" left over is a name somebody typed into a screen
instead of reading it from the club (Club.swift, web/club.js).

  python3 tests/apply-club.py          run the checks
  python3 tests/apply-club.py --keep   and leave the made-up club's copy behind
"""
import json, os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
work = Path(tempfile.mkdtemp(prefix="test-club-"))
failed = 0

def ok(name, good, why=""):
    global failed
    print(f"{'ok  ' if good else 'MISS'}  {name}" + (f": {why}" if not good and why else ""))
    failed += not good

files = subprocess.check_output(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard",
                                 "FXETennis", "web", "clubs", "scripts", "project.yml"], cwd=ROOT, text=True)
for f in filter(None, files.split("\0")):
    if (ROOT / f).is_file():
        (work / f).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / f, work / f)

def run(*extra, club="test"):
    return subprocess.run([sys.executable, str(ROOT / "scripts/apply-club.py"), club, "--root", str(work), *extra],
                          capture_output=True, text=True)

def text(p): return (work / p).read_text(encoding="utf-8")

# ── FXE's own files match its folder ──
r = run("--check", club="fxe")
ok("fxe_matches_its_folder", r.returncode == 0, r.stdout)

# ── A made-up club ──
TEST = {
    "name": "Oakwood Tennis", "shortName": "Oakwood", "legalName": "Oakwood Tennis, Inc.",
    "memberOf": "Oakwood Swim & Racquet Club", "clubShareName": "Oakwood", "coach": "Jordan",
    "contactEmail": "coach@oakwood.example", "bundleId": "com.example.oakwood", "urlScheme": "oakwoodtennis",
    "appStoreId": "1", "appStoreSlug": "oakwood-tennis", "siteHost": "oakwood.example", "membersDomain": "play.oakwood.example",
    "supabaseUrl": "https://oakwood.supabase.example", "supabaseKey": "sb_publishable_test",
    "features": {"juniors": False, "courts": False},
    "colors": {"primary": "#4A1230", "primaryPressed": "#6B1D47", "accent": "#C77B30", "accentText": "#7A4614",
               "page": "#F6F1EA", "pageWarm": "#EEE5D8"},
}
folder = work / "clubs/test"
folder.mkdir()
for pic in ("logo.webp", "backdrop.jpg"):
    shutil.copyfile(work / "clubs/fxe" / pic, folder / pic)

def write(**change):
    club = json.loads(json.dumps(TEST))
    colors = change.pop("colors", {})
    club.update(change)
    club["colors"].update(colors)
    (folder / "club.json").write_text(json.dumps(club))

write()
ok("check_sees_the_wrong_club", run("--check").returncode == 1)
r = run("--no-logo")
ok("the_club_applies", r.returncode == 0, r.stdout + r.stderr)
r = run("--check")
ok("everything_but_the_logo_matches", r.returncode == 1 and r.stdout.count("\n  ") == 1 and "the logo pictures" in r.stdout, r.stdout)
# With no Pillow, nothing may be written: the club would keep FXE's logo.
(work / "nopil/PIL").mkdir(parents=True)
(work / "nopil/PIL/__init__.py").write_text("raise ImportError")
was = text("web/club.js")
write(name="Half Done Tennis")
r = subprocess.run([sys.executable, str(ROOT / "scripts/apply-club.py"), "test", "--root", str(work)], capture_output=True, text=True,
                   env={**os.environ, "PYTHONPATH": str(work / "nopil")})
ok("no_pillow_writes_nothing", r.returncode != 0 and "Pillow" in r.stderr and text("web/club.js") == was, r.stderr)
write()
r = subprocess.run([sys.executable, str(ROOT / "scripts/apply-club.py"), "test"], capture_output=True, text=True)
ok("the_repo_itself_stays_fxe", r.returncode != 0 and "stays FXE" in r.stderr, r.stderr)

# ── No other club's name is left on any screen ──
# These still name FXE, each for the reason given. The list only shrinks.
LEFT = {
    "web/privacy.html": "a legal text each club approves for itself",
    "web/review.html": "Tara's own review page",
    "web/index.html": ["For testing with Tara and Kat."],
}
NAMES = re.compile(r"\b(FXE|Tara|Foxcroft|fersctennispro|fxeclinics)\b", re.I)
r = subprocess.run([sys.executable, str(work / "scripts/extract-copy.py"), "--report"], cwd=work,
                   env={**os.environ, "CLUB": "test"}, capture_output=True, text=True)
where, seen, jordan = "", [], 0
for line in r.stdout.splitlines():
    if line.startswith("--- "):
        where = line[4:].rsplit(" (", 1)[0]
    elif line.startswith("    "):
        jordan += "Jordan" in line
        allowed = LEFT.get(where)
        if NAMES.search(line) and not (isinstance(allowed, str) or allowed and any(a in line for a in allowed)):
            seen.append(f"{where}: {line.strip()}")
ok("no_other_clubs_name_on_a_screen", r.returncode == 0 and not seen, "\n      ".join([r.stderr] + seen))
# The wording check does not see every string, so read them all in the code
# too. Small-letter names (fxe-play-auth, data-text-tara, --fxe-navy) and
# FXE_... settings are the code's own, never shown.
SHOWN = re.compile(r"\b(FXE|Tara|TARA|Foxcroft|fersctennispro|fxeclinics)\b")
typed = []
PAGES = [f for f in sorted((work / "web").rglob("*.html")) if not isinstance(LEFT.get(str(f.relative_to(work))), str)]
SCRIPTS = [f for f in sorted((work / "web").rglob("*.js")) if "vendor" not in f.parts and "tests" not in f.parts and "node_modules" not in f.parts]
def no_comments(s):
    """Comments blanked out, line for line, so the numbers still match."""
    return re.sub(r"<!--.*?-->|/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), s, flags=re.S)
for f in list((work / "FXETennis").rglob("*.swift")) + SCRIPTS + PAGES:
    for n, l in enumerate(no_comments(f.read_text(encoding="utf-8")).splitlines(), 1):
        if l.lstrip().startswith(("//", "*", "/*", "<!--")): continue
        code = re.sub(r"\s//\s.*$", "", l)
        if any(SHOWN.search(s) for s in re.findall(r'"(?:[^"\\]|\\.)*"|`[^`]*`|>[^<]*<', code)):
            if f.suffix == ".html" and any(a in l for a in LEFT.get(str(f.relative_to(work)), [])): continue
            typed.append(f"{f.relative_to(work)}:{n}: {l.strip()[:120]}")
ok("no_other_clubs_name_typed_in_the_code", not typed, "\n      ".join([""] + typed))
ok("the_new_coach_is_named", jordan >= 15, f"{jordan} sentences")

code = [f for f in (work / "FXETennis").rglob("*.swift")] + [work / "project.yml", work / "FXETennis/Resources/Info.plist",
        work / "web/vercel.json", work / "web/tokens.css", *SCRIPTS, *PAGES]
ours = json.loads((ROOT / "clubs/fxe/club.json").read_text())
strays = [f"{f.relative_to(work)} has {k}" for f in code for k in ("contactEmail", "appStoreId", "siteHost", "supabaseUrl", "supabaseKey")
          if any(ours[k] in l for l in no_comments(f.read_text(encoding="utf-8")).splitlines() if not l.lstrip().startswith(("//", "*", "#", "<!--")))]
ok("no_link_to_another_club", not strays, "; ".join(strays))
strays = [str(f.relative_to(work)) for f in list((work / "FXETennis").rglob("*.swift")) if re.search(r"0x(0A1B3D|4F7A38|446A30|F2F0EC|EAE6DF)", f.read_text(encoding="utf-8"), re.I)]
strays += [p for p in ("web/tokens.css", "web/play/play.css", "web/play/play.js", "web/play/index.html") if re.search(r"#(0A1B3D|4F7A38|446A30|F2F0EC|EAE6DF|16295C)", text(p), re.I)]
ok("no_color_of_another_club", not strays, ", ".join(strays))
ok("the_app_id_changes_everywhere", "com.fxetennis" not in re.sub(r"#.*", "", text("project.yml")) and "com.example.oakwood.uitests" in text("project.yml"))
ok("the_members_domain_changes", "play\\\\.oakwood\\\\.example" in text("web/vercel.json") and json.loads(text("web/vercel.json")))

# ── What the club switched off (club-features.spec.mjs and play-stubbed.spec.mjs open the pages) ──
ok("the_switches_reach_the_app_and_the_site", "static let juniors = false" in text("FXETennis/Resources/Club.swift")
   and "features: { juniors: false, courts: false }" in text("web/club.js"))
DOORS = {"ProfileView.swift": "NavigationLink { MyChildrenView() }", "AdminClinicsView.swift": "NavigationLink { AdminJuniorsView() }"}
ok("the_app_asks_the_switch_before_each_door", all(
   f"if Club.Features.juniors {{ {door}" in " ".join(text(f"FXETennis/Views/{v}").split()) for v, door in DOORS.items()))

# ── A bad folder is refused before anything is written ──
before = text("web/club.js")
for name, change, says in [
    ("a_missing_name_is_refused", {"name": ""}, "name"),
    ("a_quote_is_refused", {"name": 'Oak"wood'}, "character"),
    ("the_secret_key_is_refused", {"supabaseKey": "sb_secret_abc"}, "supabaseKey"),
    ("words_nobody_can_read_are_refused", {"colors": {"primary": "#F5C542"}}, "hard to read"),
    ("a_missing_switch_is_refused", {"features": {"juniors": True}}, "features"),
    ("a_switch_in_quotes_is_refused", {"features": {"juniors": "false", "courts": True}}, "features"),
    ("a_color_that_is_not_one_is_refused", {"colors": {"page": "cream"}}, "page"),
]:
    write(**change)
    r = run("--no-logo")
    ok(name, r.returncode != 0 and says in r.stderr and text("web/club.js") == before, r.stderr or "it was accepted")
write()
moved = work / "web/support.html"
kept = moved.read_text()
moved.write_text(kept.replace('<p class="who">', '<p class="owner">'))
r = run("--no-logo")
ok("a_line_that_moved_is_not_skipped", r.returncode != 0 and "support.html" in r.stderr, r.stderr)
moved.write_text(kept)

if "--keep" in sys.argv:
    print(f"kept: {work}")
else:
    shutil.rmtree(work)
sys.exit(1 if failed else 0)
