#!/usr/bin/env bash
# check-ios26-tested.sh [tag or commit]: has the whole iPhone suite passed on
# iOS 26 for exactly this code? Run it on the tag before every App Store
# upload (docs/testflight.md). With no argument it checks the files here.
#
# WHY: since 2026-12-27 a pull request runs the suite on iOS 27 only (John: it
# took over two hours on both). ios-26.yml runs iOS 26 every night and on
# every version tag, and a green run leaves an artifact named after the
# fingerprint of the code it tested (scripts/app-fingerprint.sh). This looks
# for that name, so a build number alone does not ask for another run.
#
# Exit 0: tested and green. 1: not tested, or red. 2: could not ask GitHub or
# read that commit, which is never a pass. Self-test: tests/scripts-selftest.sh.
set -uo pipefail
cd "$(dirname "$0")/.."
repo=${GH_REPO:-Volee-Team/FXE}
ref=${1:-}
if [ -n "$ref" ]; then
  tmp=$(mktemp -d)
  trap 'git worktree remove --force "$tmp/at" >/dev/null 2>&1; rm -rf "$tmp"' EXIT
  git worktree add -q --detach "$tmp/at" "$ref" 2>/dev/null || { echo "Cannot read $ref here. Run: git fetch --tags"; exit 2; }
  fp=$(bash "$tmp/at/scripts/app-fingerprint.sh")
else
  ref="this code"
  fp=$(bash scripts/app-fingerprint.sh)
fi
[[ "$fp" =~ ^[0-9a-f]{16}$ ]] || { echo "Could not work out the fingerprint of $ref."; exit 2; }
# A run from someone's fork can upload a file by any name, so only runs of this
# repository's own branches count.
runs=$(gh api "repos/$repo/actions/artifacts?name=ios26-green-$fp&per_page=100" \
  -q '.artifacts[] | select(.expired == false and .workflow_run.head_repository_id == .workflow_run.repository_id) | .workflow_run.id') \
  || { echo "Could not ask GitHub, so this is not a yes."; exit 2; }
if [ -n "$runs" ]; then
  echo "YES: the iPhone tests passed on iOS 26 for $ref ($fp). https://github.com/$repo/actions/runs/$(head -1 <<< "$runs")"
  exit 0
fi
echo "NO: the iPhone tests have not passed on iOS 26 for $ref ($fp). Do not upload it."
echo "Runs and results: https://github.com/$repo/actions/workflows/ios-26.yml"
echo "Start one (about an hour): gh workflow run ios-26.yml --ref <tag or branch>"
exit 1
