#!/usr/bin/env python3
"""Every call an app version makes to the server, one per line, from its Swift.

  python3 scripts/app-calls.py v1.1.2-25 [more tags]

  rpc register_for_clinic p_clinic p_player p_note?     v1.0.0 v1.1.2-25
  read clinics_public * starts_at                       v1.1.2-25
  write accounts * first_name last_name phone           v1.1.2-25

A ? marks an argument the app leaves out when it has nothing to send, so the
server needs a default for it. A read lists the columns the app names itself
(select, filter, order), and * when it asks for every one, which is refused as a
whole if any is closed to it. A write lists the columns it sets, and * when it
asks for the row back. What it then decodes is not here."""
import collections, re, subprocess, sys


def balanced(text, start):
    """The text inside the bracket that opens at `start`."""
    depth, i, quoted = 0, start, False
    while i < len(text):
        c = text[i]
        if c == '"' and text[i - 1] != "\\": quoted = not quoted
        elif not quoted and c in "([{": depth += 1
        elif not quoted and c in ")]}":
            depth -= 1
            if not depth: return text[start + 1:i]
        i += 1
    return text[start + 1:]


def fields(text, name, near, field=r"p_\w+"):
    """field -> may be left out, for the struct `name` closest above `near`."""
    found = [m for m in re.finditer(rf"struct {re.escape(name.split('.')[-1])}\b[^{{]*", text)]
    if not found: return None
    m = max((m for m in found if m.start() < near), key=lambda m: m.start(), default=found[0])
    body = balanced(text, m.end())
    explicit = "func encode(" in body   # it writes its own nulls
    body = body.split("func encode(")[0]
    got = {f: opt == "?" and not explicit for f, opt in re.findall(r"(?:\b(?:let|var)|,)\s+(" + field + r"): (?:\[+[^\]\n]*\]+|[\w.]+)(\??)\s*(?=[,;\n}=/]|$)", body)}
    if len(got) != len(re.findall(rf"(?:\b(?:let|var)|,)\s+{field}\s*:", body)): sys.exit(f"FAIL: a field of {name} could not be read")
    return got


def calls(text):
    for m in re.finditer(r'\.rpc\(\s*"(\w+)"', text):
        inside = balanced(text, text.index("(", m.start()))
        p = re.search(r"params:\s*([\w.]+)", inside)
        if not p: yield "rpc", m[1], (); continue
        if p[1] in ("P", "Params") or p[1][0].isupper(): name = p[1]
        else:
            made = [x for x in re.finditer(rf"\b(?:let|var) {re.escape(p[1])}(?:: \w+)? = (\w+)\(", text) if x.start() < m.start()]
            name = made[-1][1] if made else ""
        got = fields(text, name, m.start()) if name else None
        labels = re.findall(r"\b(p_\w+):", inside)
        if got is None and not labels: yield "rpc", m[1], ("UNREAD",); continue
        yield "rpc", m[1], tuple(sorted(f"{f}?" if opt else f for f, opt in (got or {f: False for f in labels}).items()))
    for m in re.finditer(r'\.from\("(\w+)"\)', text):
        chain = re.split(r"\n\s*\n|\.execute\(", text[m.end():m.end() + 900])[0]
        cols, tables = set(), [(m[1], "read", set())]
        for s in re.findall(r'\.select\(\s*(?:"([^"]*)")?', chain):
            for table, inner in re.findall(r"([\w]+)(?:!\w+)?\(([^)]*)\)", s): tables.append((table, "read", {c.strip() for c in inner.split(",")}))
            cols |= {c.strip().split(":")[-1] for c in re.sub(r"[\w!:]+\([^)]*\)", "", s).split(",") if c.strip()} or (set() if "(" in s else {"*"})
        write = re.search(r"\.(update|insert|upsert|delete)\(", chain)
        if write:
            sent = balanced(chain, write.end() - 1)
            name = re.match(r"\s*(\w+)\(", sent)
            got = fields(text, name[1], m.start(), r"\w+") if name else None
            if write[1] != "update" or not got: sys.exit(f"FAIL: a {write[1]} of {m[1]} could not be read")
            tables.append((m[1], "write", set(got)))
            if ".minimal" not in sent: cols.add("*")   # it asks for the whole row back
        cols |= set(re.findall(r'\.(?:eq|neq|gt|gte|lt|lte|in|is|order|not|like|ilike)\(\s*"(\w+)"', chain))
        tables[0] = (m[1], "read", cols)
        for table, kind, names in tables: yield kind, table, tuple(sorted(names))


def main(tags):
    seen = collections.defaultdict(list)
    for tag in tags:
        git = lambda *a: subprocess.run(["git", *a], capture_output=True, text=True, check=True).stdout
        for f in git("ls-tree", "-r", "--name-only", tag, "FXETennis").split("\n"):
            if f.endswith(".swift"):
                for c in calls(git("show", f"{tag}:{f}")):
                    if tag not in seen[c]: seen[c].append(tag)
    if not any(k == "rpc" for k, _, _ in seen): sys.exit("FAIL: found no calls; the pattern no longer matches the app's code")
    for (kind, name, args), where in sorted(seen.items()): print(kind, name, *args, "|", *where)


if __name__ == "__main__": main(sys.argv[1:] or sys.exit(__doc__))
