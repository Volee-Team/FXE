#!/usr/bin/env python3
"""ui-test-retries.py: name the UI tests that failed and then passed on retry.

scripts/ci-ui-tests.sh runs xcodebuild with -retry-tests-on-failure
-test-iterations 2, so a test that fails once and passes the second time
leaves a green job and no trace. The 2026-12-21 audit (finding C2) found one
in 22 of 41 sampled green jobs. This reads the xcodebuild log and, for each
test whose FIRST run failed and a later run passed, prints a GitHub warning
and adds a row to the step summary with the first failure's assertion line.
It changes no verdict: the retry policy and the job's pass or fail are
ci-ui-tests.sh's, untouched.

  python3 scripts/ui-test-retries.py LOG [LABEL]

Exit 0 always unless LOG cannot be read (exit 2).
"""
import os
import re
import sys

# Test Case '-[FXETennisUITests.PlayerFlowUITests testBell]' failed (41.204 seconds).
CASE = re.compile(r"^Test Case '-\[(?:[\w.]+\.)?(\w+) (\w+)\]' (passed|failed|skipped) \(")
# /path/PlayerFlowUITests.swift:88: error: -[FXETennisUITests.PlayerFlowUITests testBell] : XCTAssertTrue failed - Bell row
ERROR = re.compile(r"^(?:.*/)?([^/:]+):(\d+): error: -\[(?:[\w.]+\.)?(\w+) (\w+)\] : (.*)$")


def retried(lines):
    """[(test, first failure line)] for each test whose first run failed and a
    later run passed, in the order they first failed."""
    outcomes = {}   # test -> [outcome, ...] in log order
    first_error = {}
    for raw in lines:
        line = raw.rstrip("\n").strip()
        e = ERROR.match(line)
        if e:
            name = f"{e.group(3)} {e.group(4)}"
            # The message of the first run only: the line before its first "failed".
            if not outcomes.get(name):
                first_error.setdefault(name, f"{e.group(1)}:{e.group(2)}: {e.group(5)}")
            continue
        c = CASE.match(line)
        if c:
            outcomes.setdefault(f"{c.group(1)} {c.group(2)}", []).append(c.group(3))
    return [(name, first_error.get(name, "(no assertion line in the log)"))
            for name, runs in outcomes.items()
            if runs[0] == "failed" and "passed" in runs[1:]]


def cell(text, limit=160):
    text = text.replace("|", "\\|")
    return text if len(text) <= limit else text[: limit - 3] + "..."


def main(argv):
    if len(argv) < 2:
        print("usage: ui-test-retries.py LOG [LABEL]", file=sys.stderr)
        return 2
    try:
        with open(argv[1], encoding="utf-8", errors="replace") as f:
            found = retried(f)
    except OSError as err:
        print(f"ui-test-retries: cannot read {argv[1]}: {err}", file=sys.stderr)
        return 2
    label = argv[2] if len(argv) > 2 else "UI tests"
    if not found:
        print(f"No test needed a retry ({label}).")
        return 0
    for name, msg in found:
        # A newline would end the annotation early.
        print(f"::warning title=Passed only on retry::{label}: {name}: {msg}".replace("\n", " "))
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as out:
            out.write(f"\n**{len(found)} test(s) passed only on retry ({cell(label)})**\n\n")
            out.write("| Test | First failure |\n|---|---|\n")
            for name, msg in found:
                out.write(f"| `{cell(name)}` | {cell(msg)} |\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
