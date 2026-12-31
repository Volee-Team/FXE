#!/usr/bin/env python3
"""Extract every user-visible string across EVERY surface.

Used two ways:
  * `python3 scripts/extract-copy.py` prints the inventory (one per line).
  * `python3 scripts/extract-copy.py --report` prints it grouped by file, for review.
  * `scripts/check-copy.sh` diffs it against docs/copy-approved.txt in CI.

WHY
---
Alex, 2026-08-16: "text should either come straight from tara or made by u and
checked by me first". The failure mode is AI filler like "Press play - Start
Hitting!" reaching a real member because nobody noticed one new line in a diff.

SCANNING SWIFT ONLY WAS NOT ENOUGH. On 2026-08-27 Tara read the toast "You're in
the Player Pool. Tara picks from here." in the prototype walkthrough. Invented,
by me, one turn after hard rule 13 was written. The gate did not catch it because
it only scanned FXETennis/, and that string was in a web page. A gate with a
blind spot teaches you to trust it in exactly the places it cannot see.

Now scans Swift AND the web admin AND any prototype HTML.
"""
import re, os, sys, json, html, collections

# Every surface a human can read words on.
ROOTS = [
    ("FXETennis", (".swift",)),
    ("web",       (".html", ".js")),
]

# A Swift literal starting with a capital, interpolations kept as written.
LABEL = r'"([A-Z](?:[^"\\\n]|\\\((?:[^"()\n]|\([^"()\n]*\))*\))*)"'

SWIFT = [
    r'Text\(\s*"([^"]{2,})"',
    r'Label\(\s*"([^"]{2,})"',
    r'Button\(\s*"([^"]{2,})"',
    r'\.(?:navigationTitle|navyTitle|bannerTitle)\(\s*"([^"]{2,})"',  # the last two: decision 0033
    r'EmptyLine\(\s*"([^"]{2,})"',
    r'SectionBlock\(\s*title:\s*"([^"]{2,})"',
    r'OutlinedButtonLabel\(\s*"([^"]{2,})"',
    r'FilledButtonLabel\(\s*"([^"]{2,})"',
    r'\.accessibilityLabel\(\s*"([^"]{2,})"',
    r'\.accessibilityHint\(\s*"([^"]{2,})"',
    # Siri, Spotlight and the Shortcuts app read these (NextClinicIntent,
    # 2026-09-28). The first run of the gate after that intent was written
    # said "Copy unchanged" with five new strings in the diff: a blind spot,
    # like the web page in 2026-08-27's note above.
    r'LocalizedStringResource\s*=\s*"([^"]{2,})"',
    r'IntentDescription\(\s*"([^"]{2,})"',
    r'shortTitle:\s*"([^"]{2,})"',
    r'"([^"]*\\\(\.applicationName\)[^"]*)"',   # App Shortcut phrases
    r'static let \w*Line\s*=\s*"([^"]{2,})"',     # sentences kept as constants
    # Button labels kept as constants. Invisible until 2026-12-13, when
    # "Request Drop-In" moved from Text("...") into JuniorSessionCopy beside
    # the new "Drop In" (decision 0070) and the gate saw one label removed
    # and the new one not at all.
    r'static let \w*Button\s*=\s*"([^"]{2,})"',
    # A box's placeholder and a refusal's line are read by players too. Both
    # were invisible until 2026-10-11, when Tara's own example sentence for
    # the note box ("please put me on court with my friend Jane") and its
    # error line went through the gate as "unchanged".
    r'(?:TextField|SecureField)\(\s*"([^"]{2,})"',
    r'notice:\s*"([^"]{2,})"',
    # A switch's label and a picker's title are read on screen too. Invisible
    # until 2026-11-20, when "Show canceled" on Tara's clinic list went
    # through the gate as "unchanged", with three older toggles behind it.
    r'(?:Toggle|Picker)\(\s*"([^"]{2,})"',
    # A SENTENCE held in a variable, returned, or passed along. Invisible
    # until 2026-12-21: the structure review (finding P11) counted 34 such
    # sentences in 20 files, among them "Couldn't load guests." assigned to
    # guestsLine, "Keep the message under 500 characters." in a ternary, and
    # "Your profile didn't save. Please try again." assigned to authError.
    #
    # The rule: a string literal that starts with a capital letter and ends
    # with . ! or ?, at least four characters long, right after `return`, `=`,
    # `?` (a ternary, or `??`), `:` (a ternary's other side, or a labelled
    # argument), `,` or `(` (a plain argument, as in a confirmationDialog's
    # title). Interpolations \(...) inside it are
    # kept as written, one level of parentheses deep.
    #
    # What it leaves out, on purpose: identifiers, RPC names, keys, SF Symbol
    # names and accessibility identifiers (lower case, so never start with a
    # capital); error codes matched with .contains("name_too_long") (lower
    # case); NSLog and other log formats (none ends in . ! or ?, and a log
    # line that did would only add a line to the snapshot); date formats such as "EEEE, MMM d" (no end mark).
    # A label with no end mark ("Waitlist", "Spot Available") is not a
    # sentence and is not caught here either: see docs/changelog/2026-12-21-
    # copy-gate-sees-more.md for that list.
    r'(?:\breturn|=|\?|:|,|\()\s*"(?=[A-Z][^"\n]{3,}")([A-Z](?:[^"\\\n]|\\\((?:[^"()\n]|\([^"()\n]*\))*\))*[.!?])"',
    # A LABEL chosen between two: cond ? "Yes, cancel my spot" : "Yes, leave
    # the pool". Invisible until 2026-12-23 (audit P13), so a player's confirm
    # button kept a word Tara had retired. Both sides must be quoted and start
    # with a capital, which leaves out keys, symbol names and log formats.
    r'\?\s*' + LABEL + r'(?=\s*:\s*"[A-Z])',
    r'\?\s*' + LABEL.replace("(", "(?:", 1) + r'\s*:\s*' + LABEL,
    # A sentence a one-line function returns: static func registerQuestion(...)
    # -> String { "Register \\(child) for \\(program)?" }. Invisible until
    # 2026-12-27, when a review found two of decision 0073's sentences outside
    # the snapshot. It may start with a name, so any first character counts.
    r'static func [^\n{]*-> String\??\s*\{\s*(?:return\s+)?"((?:[^"\\\n]|\\\((?:[^"()\n]|\([^"()\n]*\))*\))+)"',
]

# Swift members that hold sentences nobody reads in the app. Each is cut out,
# braces and all, before the patterns run, so a sentence in it never reaches
# the snapshot. Name the member, never a string, so a new sentence elsewhere
# in the same file is still seen.
NOT_SHOWN = {
    # `trigger` documents which event sends each notification, for review
    # beside the copy; nothing displays it. `catalogueSamples` builds sample
    # notifications for the unit tests ("Courts are wet. We start 15 minutes
    # late." is a test body, not Tara's).
    "NotificationCopy.swift": ("trigger", "catalogueSamples"),
}

def drop_members(text, names):
    """Remove each `var NAME` / `func NAME` declaration through its closing brace."""
    for name in names:
        m = re.search(r'^[ \t]*(?:[\w@]+[ \t]+)*(?:var|func)[ \t]+' + re.escape(name) + r'\b', text, flags=re.M)
        if not m:
            continue
        i = text.index("{", m.end())
        depth = 0
        for j in range(i, len(text)):
            if text[j] == "{":
                depth += 1
            elif text[j] == "}":
                depth -= 1
                if depth == 0:
                    text = text[:m.start()] + text[j + 1:]
                    break
    return text
# Web: prose in HTML text nodes, plus strings that are clearly sentences in JS.
WEB = [
    r'>([A-Z][^<>{}]{11,}?)<',                 # HTML text nodes
    r'(?:return|=|\()\s*"([A-Z][^"]{11,})"',   # JS sentences
    r"(?:return|=|\()\s*'([A-Z][^']{11,})'",
    r'placeholder="([^"]{4,})"',
    r'aria-label="([^"]{4,})"',
    # The same sentence rule as Swift's last pattern (2026-12-21), for all
    # three JS quotes. The JS patterns above want 12 characters, so "Really
    # refund?" and "Copied." slipped under them, and they never looked after
    # a ternary's ? or :, after a comma, or inside a `template ${literal}`.
    # A ${...} inside a template is kept as written.
    r'(?:\breturn|=|\?|:|,|\(|\|\|)\s*"([A-Z][^"\n]{2,}?[.!?])"',
    r"(?:\breturn|=|\?|:|,|\(|\|\|)\s*'([A-Z][^'\n]{2,}?[.!?])'",
    r'(?:\breturn|=|\?|:|,|\(|\|\|)\s*`([A-Z][^`\n]{2,}?[.!?])`',
]

# Identifiers, symbol names, CSS, interpolation fragments: not prose.
NOISE = re.compile(
    r'^(clinic|home|auth|profile|admin|tab|status)\.'
    r'|^[a-z][a-z0-9]*(\.[a-z][a-z0-9]*)+$'
    r'|^\\\((?!.*[A-Za-z]{3}.*[.!?]$)'       # starts with a name and is no sentence
    r'|^\\\(.*\s\?$'                        # cut off inside \(x ? "a" : "b")
    r'|^answer-$'                             # an accessibility identifier
    r'|^[^A-Za-z]*\\\([^)]*\)[^A-Za-z]*$'   # only an interpolation, e.g. “\(m)”
    r'|^[%$#]'
    r'|^[A-Z_]+$'
    r'|^\s*$'
    r'|^(GET|POST|http|https|utf|viewport|width=)'
)

# The app and website read the club's name and coach from clubs/<club>/
# (scripts/apply-club.py). They are read here as FXE's, so the snapshot stays
# the words a member sees, and a sentence that names the coach is still seen.
# CLUB: another club, for tests/apply-club.py.
with open(os.path.join("clubs", os.environ.get("CLUB", "fxe"), "club.json"), encoding="utf-8") as f:
    CLUB = json.load(f)

def fill_in_club(text, is_web):
    """`Ask \\(Club.coach)` and `Ask ${CLUB.coach}` become `Ask Tara`."""
    text = text.replace(r"\(Club.coach.uppercased())", CLUB["coach"].upper()).replace("${CLUB.coach.toUpperCase()}", CLUB["coach"].upper())
    text = re.sub(r'\\\(Club\.(\w+)\)', lambda m: CLUB.get(m.group(1), m.group(0)), text)
    text = re.sub(r'\$\{esc\(CLUB\.(\w+)\)\}', lambda m: html.escape(CLUB.get(m.group(1), m.group(0)), quote=False), text)
    # Naming the coach made a "sentence" a `sentence`. With nothing else filled
    # in it is read as the "sentence" it was, so the same patterns see it.
    if is_web:
        text = re.sub(r'`([^`"\n]*\$\{CLUB\.\w+\}[^`"\n]*)`',
                      lambda m: m.group(0) if "${" in re.sub(r'\$\{CLUB\.\w+\}', "", m.group(1)) else f'"{m.group(1)}"', text)
    text = re.sub(r'\$\{CLUB\.(\w+)\}', lambda m: CLUB.get(m.group(1), m.group(0)), text)
    # `Text(Club.name)` was `Text("FXE Tennis")`.
    return text if is_web else re.sub(r'\(Club\.(name|shortName|coach|memberOf)\)', lambda m: f'("{CLUB[m.group(1)]}")', text)

def extract():
    found = collections.defaultdict(set)
    for root, exts in ROOTS:
        if not os.path.isdir(root):
            continue
        for dirpath, dirnames, files in os.walk(root):
            # Dependencies and test tooling are not the product's copy.
            # web/node_modules alone would add tens of thousands of strings.
            # web/vendor is supabase-js, a dependency like any other
            # (scripts/vendor-supabase-js.sh); its error strings were never
            # scanned while it came from esm.sh either.
            dirnames[:] = [d for d in dirnames if d not in ("node_modules", "test-results", "playwright-report", "tests", ".vercel", "vendor")]
            for f in sorted(files):
                if not f.endswith(exts):
                    continue
                path = os.path.join(dirpath, f)
                pats = SWIFT if f.endswith(".swift") else WEB
                text = open(path, encoding="utf-8", errors="replace").read()
                # Comments explain code to developers; they are not user copy.
                text = re.sub(r'^\s*(//|--|\*|/\*).*$', '', text, flags=re.M)
                text = drop_members(text, NOT_SHOWN.get(f, ()))
                glued = re.search(r'\b(?:Club|CLUB)\.(?:name|shortName|coach|memberOf)\s*\+|\+\s*(?:Club|CLUB)\.(?:name|shortName|coach|memberOf)\b', text)
                if glued:
                    sys.exit(f"{path}: '{glued.group(0)}' hides a sentence from this check. Put the club's word inside the sentence.")
                text = fill_in_club(text, not f.endswith(".swift"))
                for p in pats:
                    for m in re.finditer(p, text):
                        s = " ".join(m.group(1).split())
                        if not s or NOISE.match(s):
                            continue
                        found[path].add(s)
    return found

if __name__ == "__main__":
    found = extract()
    if "--report" in sys.argv:
        total = sum(len(v) for v in found.values())
        print(f"{total} user-visible strings across {len(found)} files\n")
        for path in sorted(found):
            print(f"--- {path} ({len(found[path])}) ---")
            for s in sorted(found[path]):
                print(f"    {s}")
            print()
    else:
        for s in sorted({s for v in found.values() for s in v}):
            print(s)
