#!/usr/bin/env python3
"""lessons.py: a correction is saved in the turn it is given, or it is named
as unsaved until someone deals with it.

Alex, 2026-12-22: "I don't wanna keep having to prod you to be like, are you
remembering this." Lessons were saved only when the model thought of it, and
one that was saved (PR #202) sat unmerged for eleven days where no session
could see it.

  capture   UserPromptSubmit hook. Spots a correction or a standing rule in the
            person's own words, queues it, and tells Claude how to close it.
  gate      called by gate.sh: refuses a push while this session has one open.
  report    called by session-start.sh: open ones from any session.
  index     called by session-start.sh: every lesson on origin/main, on a
            pushed lesson/* branch (so it counts before its PR merges), and
            in this folder.

Closing one (what Claude runs):
  shared <slug> "<one line>" --body FILE   about the project: a file in
            .claude/team-memory/, pushed as its own branch and PR
  personal "<rule and why>"                about how one person likes to work:
            ~/.claude/rules/how-i-work.md, on this laptop only
  saved <path>                             already written elsewhere
  none "<why>"                             not a lesson
  Add --for ID (repeatable) when more than one is open.

The queue is inside .git, shared by every worktree and never committed.
"""
import json, os, re, subprocess, sys, tempfile, time

MEM = ".claude/team-memory"

CORRECTION = re.compile(r"""(?ix)\b(
    from\ now\ on | going\ forward | in\ (the\ )?future | next\ time | every\ ?time
  | always | never | hard\ rule | rules?\ for\b | new\ rule | (?-i:RULE)\b
  | remember\ (this|that|to) | (write|put|save)\ (this|that|it)\ (down|in)
  | stop\ (\w+ing|the) | (do\ ?n[o'’]?t|dont)\ (ever|do\ that|ask|assume|say|make)
  | i\ (already\ )?told\ (you|u) | (you|u)\ (keep|forgot|should|need\ to\ stop|need\ to\ always)
  | why\ (did|didn['’]?t|didnt|are|r|would|wd)\ (you|u)
  | (that['’]?s|thats|ur|you['’]?re|you\ were)\ (wrong|not\ (right|what))
  | not\ what\ i | make\ sure\ (you|u) | (instead\ of|before)\ (you\ |u\ )?(assum|guess)\w*
)""")
NOT_A_PERSON = ("<scheduled-task", "<task-notification", "<cross-session-message",
                "[SYSTEM NOTIFICATION", "Another Claude session sent a message")
PRIVATE = [
    ("an email address", re.compile(r"\b[\w.+-]+@(?!example\.|fxe\.test)[\w-]+\.[a-z]{2,}\b", re.I)),
    ("a phone number", re.compile(r"(?<!\d)(\+?1[ .-]?)?\(?\d{3}\)?[ .-]\d{3}[ .-]\d{4}(?!\d)")),
    ("a key or token", re.compile(r"\b(sk-ant-|sk_live_|sk_test_|rk_live_|whsec_|sbp_|sb_secret_|gh[pousr]_|github_pat_)\w{4,}")),
]


def git(*a, cwd=None, check=True):
    r = subprocess.run(["git", *a], cwd=cwd, capture_output=True, text=True)
    if check and r.returncode:
        sys.exit(f"lessons: git {' '.join(a)} failed: {r.stderr.strip()}")
    return r.stdout.strip()


def own_words(prompt):
    """What the person typed: no harness notes, no pasted material."""
    t = re.sub(r"<system-reminder>.*?</system-reminder>", "", prompt, flags=re.S)
    t = re.sub(r"<pasted_content\b.*?</pasted_content[^>]*>", " ", t, flags=re.S)
    return t.strip()


def queue_file():
    d = os.path.join(git("rev-parse", "--path-format=absolute", "--git-common-dir"), "fxe-lessons")
    os.makedirs(d, exist_ok=True)
    return os.path.join(d, "queue.jsonl")


def add(event):
    with open(queue_file(), "a", encoding="utf-8") as f:
        f.write(json.dumps(event) + "\n")


def open_items(session=None):
    items = {}
    try:
        lines = open(queue_file(), encoding="utf-8").read().splitlines()
    except FileNotFoundError:
        lines = []
    for line in lines:
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if e.get("event") == "open":
            items[e["id"]] = e
        else:
            items.pop(e.get("id"), None)
    return [e for e in items.values() if session is None or e["session"] == session]


def describe(e):
    return f'#{e["id"]} ({time.strftime("%Y-%m-%d %H:%M", time.localtime(e["at"]))}): "{e["text"]}"'


HOW = """Close each one before the final reply, in this same turn, with ONE of:
  python3 scripts/lessons.py shared <slug> "<one line>" --body FILE   (about the project: both Claudes get it)
  python3 scripts/lessons.py personal "<rule, and why, dated>"         (how this person likes to work)
  python3 scripts/lessons.py saved <path>                              (already in a decision, question, backlog row...)
  python3 scripts/lessons.py none "<why it is not a lesson>"
Add --for ID when several are open. git push is refused while this session has one open.
In the reply, say in one line what was saved and where."""


def capture():
    d = json.load(sys.stdin)
    text = own_words(d.get("prompt", ""))
    session = d.get("session_id", "")
    if text and not text.startswith(NOT_A_PERSON):
        m = CORRECTION.search(text)
        if m:
            a = max(0, m.start() - 120)
            snippet = " ".join(text[a:m.end() + 180].split())
            add({"event": "open", "id": time.time_ns() // 1_000_000 % 10_000_000,
                 "at": int(time.time()), "session": session, "text": snippet})
    mine = open_items(session)
    if mine:
        print("Unsaved correction or standing rule from this chat (scripts/lessons.py):")
        for e in mine[-5:]:
            print("  " + describe(e))
        print(HOW)


def gate(session):
    mine = open_items(session)
    if mine:
        print("gate: this session has a correction that was never saved:", file=sys.stderr)
        for e in mine[-5:]:
            print("  " + describe(e), file=sys.stderr)
        print(HOW, file=sys.stderr)
        sys.exit(2)


def report():
    old = open_items()
    if old:
        print(f"UNSAVED LESSONS ({len(old)}), from any chat on this laptop. Read the prompt log around each time, then close it:")
        for e in old[-8:]:
            print("  " + describe(e))
        print(HOW)


def take_for(args):
    ids = []
    while "--for" in args:
        i = args.index("--for")
        ids.append(int(args[i + 1].lstrip("#")))
        del args[i:i + 2]
    everyone = open_items()
    if ids:
        missing = set(ids) - {e["id"] for e in everyone}
        if missing:
            sys.exit(f"lessons: not open: {sorted(missing)}")
        return ids
    mine = open_items(os.environ.get("CLAUDE_CODE_SESSION_ID", ""))
    if len(mine) > 1:
        sys.exit("lessons: several are open, name them with --for ID:\n  " + "\n  ".join(map(describe, mine)))
    return [e["id"] for e in mine]


def close(ids, how, ref):
    for i in ids:
        add({"event": "close", "id": i, "at": int(time.time()), "how": how, "ref": ref})
    print(f"lessons: {how}: {ref}" + (f" (closed {', '.join('#%d' % i for i in ids)})" if ids else ""))


def refuse_private(text):
    for name, pat in PRIVATE:
        if pat.search(text):
            sys.exit(f"lessons: this holds {name}, and the repo is public. Take it out.")


def check(root="."):
    """CI: every lesson file has a name and a one-line description, links only
    to lessons that exist, and holds nothing private."""
    bad, names = [], set()
    folder = os.path.join(root, MEM)
    files = sorted(f for f in os.listdir(folder) if f.endswith(".md") and f != "README.md")
    names = {f[:-3] for f in files}
    for f in files:
        t = open(os.path.join(folder, f), encoding="utf-8").read()
        if not re.match(r"---\n(?:.*\n)*?name: *\S", t) or not description(t):
            bad.append(f"{f}: needs name and description in its front matter")
        for link in re.findall(r"\[\[([^\]]+)\]\]", t):
            if link not in names:
                bad.append(f"{f}: links to [[{link}]], which is not here")
        for name, pat in PRIVATE:
            if pat.search(t):
                bad.append(f"{f}: holds {name}, and the repo is public")
    for b in bad:
        print("FAIL " + b)
    print(f"{len(files)} lessons, {len(bad)} problems")
    return not bad


def description(t):
    m = re.search(r"^description: *(.+)$", t.split("\n---", 1)[0], re.M)
    return m.group(1).strip().strip('"') if m else ""


def shared(args):
    ids = take_for(args)
    replace = "--replace" in args
    if replace:
        args.remove("--replace")
    if "--body" not in args:
        sys.exit("lessons: shared needs --body FILE (what happened, why, how to apply)")
    i = args.index("--body")
    body = open(args[i + 1], encoding="utf-8").read().strip()
    del args[i:i + 2]
    slug, line = args
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]{3,60}", slug):
        sys.exit("lessons: slug is lower-case words joined by dashes")
    text = f"---\nname: {slug}\ndescription: {json.dumps(line, ensure_ascii=False)}\nmetadata:\n  type: feedback\n---\n\n{body}\n"
    refuse_private(text)
    root = git("rev-parse", "--show-toplevel")
    git("fetch", "-q", "origin", "main", cwd=root)
    tmp = tempfile.mkdtemp(prefix="lesson-")
    tree = os.path.join(tmp, "t")
    git("worktree", "add", "-q", "--detach", tree, "origin/main", cwd=root)
    try:
        path = f"{MEM}/{slug}.md"
        full = os.path.join(tree, path)
        if os.path.exists(full) and not replace:
            sys.exit(f"lessons: {path} exists. Read it, merge the two, and pass --replace.")
        os.makedirs(os.path.dirname(full), exist_ok=True)
        open(full, "w", encoding="utf-8").write(text)
        if not check(tree):
            sys.exit("lessons: not saved")
        git("add", path, cwd=tree)
        git("commit", "-q", "-m", f"Lesson: {line}\n\nCo-Authored-By: Claude <noreply@anthropic.com>", cwd=tree)
        git("push", "-q", "origin", f"HEAD:refs/heads/lesson/{slug}", cwd=tree)
        git("fetch", "-q", "origin", f"+refs/heads/lesson/{slug}:refs/remotes/origin/lesson/{slug}", cwd=root)
        pr = subprocess.run(["gh", "pr", "create", "--head", f"lesson/{slug}", "--base", "main",
                             "--title", f"Lesson: {line}"[:200],
                             "--body", f"{body}\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)"],
                            cwd=tree, capture_output=True, text=True)
        ref = pr.stdout.strip() if pr.returncode == 0 else f"branch lesson/{slug} (no PR: {pr.stderr.strip()[:200]})"
    finally:
        git("worktree", "remove", "--force", tree, cwd=root, check=False)
    close(ids, "shared", ref)
    print("Every session that starts from now reads it from the branch. Merge the PR once its checks are green.")


def personal(args):
    ids = take_for(args)
    path = os.path.expanduser("~/.claude/rules/how-i-work.md")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    new = not os.path.exists(path)
    with open(path, "a", encoding="utf-8") as f:
        if new:
            f.write("# How I like Claude to work (this laptop, every project)\n\n")
        f.write(f"- {args[0].strip()}\n")
    close(ids, "personal", path)


def index():
    """One line per lesson. origin/main and pushed lesson branches count, so an
    old checkout or an unmerged PR cannot hide one."""
    seen = {}
    refs = ["origin/main"] + git("for-each-ref", "--format=%(refname:short)", "refs/remotes/origin/lesson/", check=False).split()
    for ref in refs:
        for path in git("ls-tree", "--name-only", ref, MEM + "/", check=False).split("\n"):
            name = os.path.basename(path)
            if not name.endswith(".md") or name in ("README.md", "INDEX.md") or name in seen:
                continue
            here = os.path.exists(path)
            where = f"[{name[:-3]}]({path})" if here else f"{name[:-3]} (git show {ref}:{path})"
            seen[name] = f"- {where}: {description(git('show', f'{ref}:{path}', check=False))}"
    if os.path.isdir(MEM):
        for name in os.listdir(MEM):
            if name.endswith(".md") and name not in ("README.md", "INDEX.md") and name not in seen:
                seen[name] = f"- [{name[:-3]}]({MEM}/{name}) (only in this folder, not pushed): {description(open(os.path.join(MEM, name), encoding='utf-8').read())}"
    for name in sorted(seen):
        print(seen[name])


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "capture":
        capture()
    elif cmd == "gate":
        gate(args[0] if args else "")
    elif cmd == "report":
        report()
    elif cmd == "index":
        index()
    elif cmd == "check":
        sys.exit(0 if check() else 1)
    elif cmd == "shared":
        shared(args)
    elif cmd == "personal" and args:
        personal(args)
    elif cmd == "saved" and args:
        ids = take_for(args)
        if not os.path.exists(os.path.expanduser(args[0])):
            sys.exit(f"lessons: {args[0]} does not exist")
        close(ids, "saved", args[0])
    elif cmd == "none" and args:
        ids = take_for(args)
        close(ids, "none", args[0])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
