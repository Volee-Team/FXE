#!/usr/bin/env bash
# Does hosted grant client roles anything the migrations do not? Read-only.
#
#   bash scripts/check-hosted-grants.sh
#
# Runs scripts/grants-snapshot.sql on hosted (scripts/hosted-read.sh, a
# read-only transaction) and diffs it with tests/grants-baseline.txt, the same
# query on a database built fresh from the migrations. tests/sql/grants_baseline.sh
# keeps that file true, in CI, on a fresh database. It used to diff with the
# local database, which had carried the very drift this looks for: two wrongs
# agreed and it said fine (review, 2026-12-26).
#
# Why (2026-11-14): tests/sql/grants_are_explicit.sql only ever sees fresh
# databases, so it certifies the migrations, not production. Hosted had
# writes and MAINTAIN on news_reads, MAINTAIN on accounts and players, EXECUTE
# on seven functions and open default privileges that no migration wrote; a
# docs audit found them by reading hosted's ACLs. This is that read, made a
# check. Called by scripts/live-status.sh.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT

if ! bash scripts/hosted-read.sh "$(grep -v '^--' scripts/grants-snapshot.sql)" > "$tmp/hosted.raw"; then
  echo "   could not read hosted (is the Supabase CLI signed in?)"; exit 2
fi
python3 -c '
import json, sys
for l in open(sys.argv[1]):
    if l.startswith("{"):
        d = json.loads(l)
        if "line" in d: print(d["line"])
' "$tmp/hosted.raw" | LC_ALL=C sort > "$tmp/hosted.txt"
# An empty answer would differ in nothing and read as clean.
[ -s "$tmp/hosted.txt" ] || { echo "   hosted answered with no grants at all: not read"; exit 2; }

extra=$(LC_ALL=C comm -13 tests/grants-baseline.txt "$tmp/hosted.txt")
missing=$(LC_ALL=C comm -23 tests/grants-baseline.txt "$tmp/hosted.txt")
echo "   hosted $(wc -l < "$tmp/hosted.txt" | tr -d ' ') grant lines, the migrations $(wc -l < tests/grants-baseline.txt | tr -d ' ')"
if [ -n "$missing" ]; then
  echo "   in the migrations, not on hosted (one not pushed yet, or hosted lost a grant):"
  echo "$missing" | sed 's/^/     - /'
fi
if [ -n "$extra" ]; then
  echo "   ON HOSTED ONLY (no migration wrote it, or one not pushed yet takes it away):"
  echo "$extra" | sed 's/^/     + /'
  exit 1
fi
echo "   hosted grants nothing the migrations do not"
