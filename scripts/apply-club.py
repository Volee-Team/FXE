#!/usr/bin/env python3
"""apply-club.py: put one club's name, coach, links, colours and pictures into
the app and the website.

Everything that differs between clubs is in clubs/<club>/: club.json, logo and
backdrop.jpg. Nothing this script writes is edited by hand.

  python3 scripts/apply-club.py fxe            write FXE's files
  python3 scripts/apply-club.py fxe --check    change nothing; fail if any
                                               file does not match the club
  python3 scripts/apply-club.py oak --to DIR   make a copy of the repo in DIR,
                                               ready to ship for clubs/oak
  --root DIR   work on a copy that is already in DIR
  --no-logo    leave the logo pictures (needs no Pillow); --check then says so

The repo itself always holds FXE's files, so the tests run once, on FXE, and
every club ships that same code. Another club is only ever put into a copy.

Two kinds of output:
  * whole files, Club.swift and club.js, which the code reads;
  * single values inside files that cannot read code: page titles, the app's
    id and name in project.yml, colours in tokens.css. Each is a RULE below,
    and a rule that no longer finds its line fails, so a renamed line is never
    silently skipped.
"""
import hashlib, json, re, shutil, subprocess, sys
from html import escape
from pathlib import Path

HERE = Path(__file__).resolve().parent
args = [a for a in sys.argv[1:] if not a.startswith("--")]
CHECK = "--check" in sys.argv
ROOT = HERE.parent
REPO = ROOT
def folder_after(flag):
    given = sys.argv[sys.argv.index(flag) + 1:][:1]
    if not given or given[0].startswith("--"):
        sys.exit(f"{flag} needs a folder")
    args.remove(given[0])
    return Path(given[0]).resolve()
TO = folder_after("--to") if "--to" in sys.argv else None
if "--root" in sys.argv:
    ROOT = folder_after("--root")
if len(args) != 1 or not re.fullmatch(r"[a-z0-9-]+", args[0]):
    sys.exit(__doc__)
if ROOT == REPO and args[0] != "fxe" and not TO and (REPO / ".git").exists():
    sys.exit(f"This repo stays FXE. Make a copy: python3 scripts/apply-club.py {args[0]} --to DIR")
DIR = ROOT / "clubs" / args[0]

NEEDED = ["name", "shortName", "legalName", "memberOf", "clubShareName", "coach", "contactEmail",
          "bundleId", "urlScheme", "appStoreId", "appStoreSlug", "siteHost", "membersDomain",
          "supabaseUrl", "supabaseKey"]
# On or off for each club, chosen before it opens. Off hides the screens, and
# the server still answers (clubs/README.md).
FEATURES = ["juniors", "courts"]
COLORS = ["primary", "primaryPressed", "accent", "accentText", "page", "pageWarm"]

def stop(why):
    sys.exit(f"clubs/{args[0]}: {why}")

try:
    club = json.loads((DIR / "club.json").read_text(encoding="utf-8"))
except FileNotFoundError:
    stop("no club.json")
except json.JSONDecodeError as e:
    stop(f"club.json is not valid JSON: {e}")

# ── Is the club complete and safe to write into code? ──
for k in NEEDED:
    v = club.get(k)
    if not isinstance(v, str) or not v.strip():
        stop(f'"{k}" is missing')
    # These land inside Swift, JavaScript, HTML, YAML and XML.
    if re.search(r'["\\`$<>\n\r]', v):
        stop(f'"{k}" has a character that cannot go in: " \\ ` $ < > or a new line')
SHAPES = {
    "coach": r"[^\W\d_][\w '.-]*",   # goes into web pages as it is
    "bundleId": r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+){2,}",
    "urlScheme": r"[a-z][a-z0-9]*",
    "appStoreId": r"\d+",
    "appStoreSlug": r"[a-z0-9-]+",
    "siteHost": r"[a-z0-9-]+(\.[a-z0-9-]+)+",
    "membersDomain": r"[a-z0-9-]+(\.[a-z0-9-]+)+",
    "supabaseUrl": r"https://[a-z0-9-]+(\.[a-z0-9-]+)+",
    # Never the secret key: this one ships inside the app.
    "supabaseKey": r"sb_publishable_[A-Za-z0-9_-]+",
    "contactEmail": r"[^@\s]+@[^@\s]+\.[^@\s]+",
}
for k, shape in SHAPES.items():
    if not re.fullmatch(shape, club[k]):
        stop(f'"{k}" does not look right')
features = club.get("features")
if not isinstance(features, dict) or set(features) != set(FEATURES) or not all(isinstance(v, bool) for v in features.values()):
    stop(f'"features" must say true or false for each of: {", ".join(FEATURES)}')
colors = club.get("colors", {})
for k in COLORS:
    if not re.fullmatch(r"#[0-9A-Fa-f]{6}", str(colors.get(k, ""))):
        stop(f'color "{k}" must look like #0A1B3D')

# ── Can people read it? WCAG: 4.5 to 1 for words. ──
def light(c):
    parts = [int(c[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    r, g, b = [p / 12.92 if p <= 0.03928 else ((p + 0.055) / 1.055) ** 2.4 for p in parts]
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
def contrast(a, b):
    hi, lo = sorted((light(a), light(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)
for a, b, what in [
    (colors["primary"], "#FFFFFF", "white words on the main color"),
    (colors["primaryPressed"], "#FFFFFF", "white words on the pressed color"),
    (colors["primary"], colors["page"], "main-color words on the page"),
    (colors["primary"], colors["pageWarm"], "main-color words on the lower page"),
    (colors["accentText"], colors["page"], "accent words on the page"),
]:
    if contrast(a, b) < 4.5:
        stop(f"{what} are too hard to read ({contrast(a, b):.1f} to 1, and 4.5 is the least)")

logo = next(iter(sorted(DIR.glob("logo.*"))), None)
if not logo:
    stop("no logo picture (logo.png or logo.webp)")
backdrop = DIR / "backdrop.jpg"
if not backdrop.exists():
    stop("no backdrop.jpg")
# Before anything is written: without it the club would keep FXE's logo.
if not CHECK and "--no-logo" not in sys.argv:
    try:
        import PIL
    except ImportError:
        sys.exit("The logo needs Pillow: python3 -m pip install pillow")

if TO:
    if TO.exists() and any(TO.iterdir()):
        sys.exit(f"{TO} is not empty")
    listed = subprocess.check_output(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"], cwd=REPO, text=True)
    for f in filter(None, listed.split("\0")):
        if (REPO / f).is_file():
            (TO / f).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(REPO / f, TO / f)
    ROOT = TO

HEAD = f"Written by scripts/apply-club.py from clubs/{args[0]}/club.json. Do not edit."
SITE = f"https://{club['siteHost']}"
hexed = lambda k: "0x" + colors[k][1:].upper()
q = json.dumps
js = lambda v: json.dumps(v, ensure_ascii=False)

FILES = {
"FXETennis/Resources/Club.swift": f'''//
//  Club.swift
//  {HEAD}
//
//  Everything that belongs to one club. A screen that names the club or its
//  coach reads it from here, never from a word typed into the screen.
//

import Foundation

enum Club {{
    static let name = {js(club["name"])}
    static let shortName = {js(club["shortName"])}
    /// The club whose members get member prices.
    static let memberOf = {js(club["memberOf"])}
    static let coach = {js(club["coach"])}
    static let contactEmail = {js(club["contactEmail"])}

    static let urlScheme = {js(club["urlScheme"])}
    static let storeURL = URL(string: {js("https://apps.apple.com/app/id" + club["appStoreId"])})!
    static let privacyURL = URL(string: {js(SITE + "/privacy.html")})!
    static let resetURL = URL(string: {js(SITE + "/reset.html")})!

    static let supabaseURL = URL(string: {js(club["supabaseUrl"])})!
    /// The publishable key: safe in an app (SupabaseClient.swift).
    static let supabaseKey = {js(club["supabaseKey"])}

    enum Features {{
        static let juniors = {js(features["juniors"])}
    }}

    enum Colors {{
        static let primary: UInt32 = {hexed("primary")}
        static let accent: UInt32 = {hexed("accent")}
        static let accentText: UInt32 = {hexed("accentText")}
        static let page: UInt32 = {hexed("page")}
        static let pageWarm: UInt32 = {hexed("pageWarm")}
    }}
}}
''',
"web/club.js": f'''// {HEAD}
// Everything that belongs to one club. A page that names the club or its coach
// reads it from here.
export const CLUB = {{
  name: {js(club["name"])},
  shortName: {js(club["shortName"])},
  memberOf: {js(club["memberOf"])},
  coach: {js(club["coach"])},
  contactEmail: {js(club["contactEmail"])},
  urlScheme: {js(club["urlScheme"])},
  site: {js(SITE)},
  installUrl: {js(f"https://apps.apple.com/app/{club['appStoreSlug']}/id{club['appStoreId']}")},
  supabaseUrl: {js(club["supabaseUrl"])},
  supabaseKey: {js(club["supabaseKey"])},
  primary: {js(colors["primary"])},
  features: {{ juniors: {js(features["juniors"])}, courts: {js(features["courts"])} }},
}};
''',
}

# ── Single values: (file, pattern whose one group is replaced, value, how many) ──
h = lambda s: escape(s, quote=False)
name = h(club["name"])
def css(token, key):
    return ("web/tokens.css", rf"--fxe-{token}: (#[0-9A-Fa-f]{{6}});", colors[key], 1)
RULES = [
    ("project.yml", r'INFOPLIST_KEY_CFBundleDisplayName: "([^"]*)"', club["name"], 1),
    ("project.yml", r'INFOPLIST_KEY_NSPhotoLibraryUsageDescription: "(.*) does not use your photo library\."', club["name"], 1),
    ("project.yml", r"PRODUCT_BUNDLE_IDENTIFIER: ([\w.-]+?)(?=\.tests|\.uitests|\n)", club["bundleId"], 3),
    ("project.yml", r"bundleIdPrefix: ([\w.-]+)", club["bundleId"].rsplit(".", 1)[0], 1),
    ("FXETennis/Resources/Info.plist", r"<string>([\w.-]+)\.stripe-return</string>", club["bundleId"], 1),
    ("FXETennis/Resources/Info.plist", r"<key>CFBundleURLSchemes</key>\s*<array>\s*<string>([^<]*)</string>", club["urlScheme"], 1),
    # Siri reads this at build time, so it must be plain text in the file.
    ("FXETennis/App/NextClinicIntent.swift", r'IntentDescription\("Your next (.*) clinic and your status in it\."\)', club["name"], 1),
    ("web/vercel.json", r'"value": "\(\?:www\\\\\.\)\?([^"]+)"', club["membersDomain"].replace(".", "\\\\."), 1),
    ("web/index.html", r"<title>(.*) Admin</title>", name, 1),
    ("web/index.html", r"<h1>(.*) Admin</h1>", name, 1),
    ("web/index.html", r'<h1 style="margin-top:0;font-size:20px">([^<]*)</h1>', name, 1),
    ("web/index.html", r">([^<>]*) share %</label>", h(club["clubShareName"]), 1),
    ("web/app/index.html", r"<title>([^<]*)</title>", name, 1),
    ("web/app/index.html", r"<h1>([^<]*)</h1>", name, 1),
    ("web/play/index.html", r"<title>([^<]*)</title>", name, 1),
    ("web/play/index.html", r'<h1 id="bar-title" class="sr-only">([^<]*)</h1>', name, 1),
    ("web/play/index.html", r'<meta name="theme-color" content="(#[0-9A-Fa-f]{6})">', colors["primary"], 1),
    ("web/qr.html", r"<title>(.*) QR code</title>", name, 1),
    ("web/qr.html", r"<h1>([^<]*)</h1>", name, 1),
    ("web/qr.html", r'download="([^"]*)-QR\.png"', h(club["name"]).replace(" ", "-"), 1),
    ("web/qr.html", r'alt="QR code for ([^"/]*)/app"', club["siteHost"], 1),
    ("web/qr.html", r'<div class="url">([^</]*)/app</div>', club["siteHost"], 1),
    ("web/reset.html", r"<title>(.*) Password Reset</title>", name, 1),
    ("web/sheet.html", r"<title>(.*) Court Sheet</title>", name, 1),
    ("web/support.html", r"<title>(.*) Support</title>", name, 1),
    ("web/support.html", r'<p class="who">([^<]*)</p>', h(club["legalName"]), 1),
    ("web/support.html", r'href="mailto:([^"]*)"', club["contactEmail"], 1),
    ("web/support.html", r'<a href="mailto:[^"]*">([^<]*)</a>', club["contactEmail"], 1),
    css("navy", "primary"), css("court", "accent"), css("accent", "accent"), css("court-text", "accentText"),
    css("surface", "page"), css("surface-warm", "pageWarm"),
    css("navy-pressed", "primaryPressed"), css("surface-inverted", "primary"),
    css("text-primary", "primary"), css("focus-ring", "primary"),
]

out = {ROOT / p: text for p, text in FILES.items()}
for path, pattern, value, times in RULES:
    f = ROOT / path
    text = out.get(f) or f.read_text(encoding="utf-8")
    seen = 0
    def put(m):
        global seen
        seen += 1
        a, b = m.start(1) - m.start(0), m.end(1) - m.start(0)
        return m.group(0)[:a] + value + m.group(0)[b:]
    text = re.sub(pattern, put, text)
    if seen != times:
        sys.exit(f"{path}: expected {times} place(s) for {pattern}, found {seen}. The line moved: fix its rule in scripts/apply-club.py.")
    out[f] = text

changed = [f for f, text in out.items() if not f.exists() or f.read_text(encoding="utf-8") != text]
BACKDROP = ROOT / "FXETennis/Resources/Assets.xcassets/court-backdrop.imageset/court-backdrop.jpg"
if BACKDROP.read_bytes() != backdrop.read_bytes():
    changed.append(BACKDROP)

# Which club's logo the pictures were made from. Written last, so a run that
# stopped half way does not read as done.
APPLIED = ROOT / "clubs/applied.json"
made = json.dumps({"club": args[0], "logo": hashlib.sha256(logo.read_bytes()).hexdigest()}, indent=2) + "\n"
if CHECK and (not APPLIED.exists() or APPLIED.read_text() != made):
    changed.append(ROOT / "the logo pictures")

if CHECK:
    if changed:
        print(f"::error::These files do not match clubs/{args[0]}/:")
        for f in changed:
            print(f"  {f.relative_to(ROOT)}")
        print(f"Change clubs/{args[0]}/club.json, then: python3 scripts/apply-club.py {args[0]}")
        sys.exit(1)
    print(f"OK: every file matches clubs/{args[0]}/")
    sys.exit(0)

for f in changed:
    if f != BACKDROP:
        f.write_text(out[f], encoding="utf-8")
    print(f"wrote {f.relative_to(ROOT)}")
if BACKDROP in changed:
    shutil.copyfile(backdrop, BACKDROP)
if "--no-logo" not in sys.argv:
    subprocess.run([sys.executable, str(HERE / "make-logo-assets.py"), str(logo), str(ROOT)], check=True)
    APPLIED.write_text(made)
print(f"Done: {ROOT} is {club['name']}.")
