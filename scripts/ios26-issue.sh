#!/usr/bin/env bash
# ios26-issue.sh (ios-26.yml): one open issue while the iPhone tests fail on
# iOS 26, closed by the next green run of main. Self-test: scripts-selftest.sh.
#   ASKED      result of the job that asks whether this code already passed
#   TESTS      result of the tests; "skipped" when it already had
#   FIRST_TRY  "true" on the first night run, which has a second behind it
set -euo pipefail
title="The iPhone tests fail on iOS 26"
open=$(gh issue list --state open --limit 200 --json number,title -q "[.[] | select(.title == \"$title\")][0].number // empty")
if [ "$ASKED" = success ] && { [ "$TESTS" = success ] || [ "$TESTS" = skipped ]; }; then
  if [ -n "$open" ] && [ "$WHAT" = main ]; then gh issue close "$open" --comment "Green on main again: $RUN_URL"; fi
  echo "Green on iOS 26."
  exit 0
fi
if [ "$TESTS" = cancelled ] && [ "$FIRST_TRY" = true ]; then
  echo "No result (most likely no free Mac). The second run tonight tries again."
  exit 0
fi
body="On \`$WHAT\`, the iOS 26 run ended \"$TESTS\". \"cancelled\" usually means GitHub had no free Mac; \"failure\" names each failed test in its log.

Run: $RUN_URL

Until it is green, do not upload this code to the App Store (\`scripts/check-ios26-tested.sh\`). Restart it with \`gh workflow run ios-26.yml --ref $WHAT\`."
if [ -n "$open" ]; then
  gh issue comment "$open" --body "$body"
else
  gh issue create --assignee jdsouz07 --title "$title" --body "$body"
fi
