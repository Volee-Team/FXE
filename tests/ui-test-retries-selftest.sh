#!/bin/bash
# ui-test-retries-selftest.sh: scripts/ui-test-retries.py on a made-up
# xcodebuild log in its usual format (2026-12-21, audit finding C2). Not a
# captured CI log: written from xcodebuild's "Test Case '-[...]'" and
# "file:line: error: -[...] : message" lines. No simulator, no network.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/log" <<'LOG'
Test Suite 'All tests' started at 2026-12-12 18:50:01.123.
Test Suite 'FXETennisUITests.xctest' started at 2026-12-12 18:50:01.124.
Test Suite 'PlayerFlowUITests' started at 2026-12-12 18:50:01.125.
Test Case '-[FXETennisUITests.PlayerFlowUITests testPlayerCanReadNotificationsFromTheBell]' started.
    t =     0.00s Start Test at 2026-12-12 18:50:01.126
    t =    12.40s Tap "Bell" Button
/Users/runner/work/FXE/FXE/FXETennisUITests/PlayerFlowUITests.swift:214: error: -[FXETennisUITests.PlayerFlowUITests testPlayerCanReadNotificationsFromTheBell] : XCTAssertTrue failed - The bell row | Today did not appear
Test Case '-[FXETennisUITests.PlayerFlowUITests testPlayerCanReadNotificationsFromTheBell]' failed (41.204 seconds).
Test Case '-[FXETennisUITests.PlayerFlowUITests testPlayerCanReadNotificationsFromTheBell]' started.
    t =     0.00s Start Test at 2026-12-12 18:50:43.001
Test Case '-[FXETennisUITests.PlayerFlowUITests testPlayerCanReadNotificationsFromTheBell]' passed (35.100 seconds).
Test Case '-[FXETennisUITests.PlayerFlowUITests testNewUserCanSignUpAndReachAWorkingApp]' started.
Test Case '-[FXETennisUITests.PlayerFlowUITests testNewUserCanSignUpAndReachAWorkingApp]' passed (52.010 seconds).
Test Suite 'PlayerFlowUITests' passed at 2026-12-12 18:52:11.000.
Test Suite 'AdminFlowUITests' started at 2026-12-12 18:52:11.001.
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminA_RunsAClinicFromThePhone]' started.
/Users/runner/work/FXE/FXE/FXETennisUITests/AdminFlowUITests.swift:77: error: -[FXETennisUITests.AdminFlowUITests testAdminA_RunsAClinicFromThePhone] : XCTAssertTrue failed - Move In never appeared
/Users/runner/work/FXE/FXE/FXETennisUITests/AdminFlowUITests.swift:80: error: -[FXETennisUITests.AdminFlowUITests testAdminA_RunsAClinicFromThePhone] : XCTAssertEqual failed: ("0") is not equal to ("1")
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminA_RunsAClinicFromThePhone]' failed (60.000 seconds).
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminA_RunsAClinicFromThePhone]' started.
/Users/runner/work/FXE/FXE/FXETennisUITests/AdminFlowUITests.swift:91: error: -[FXETennisUITests.AdminFlowUITests testAdminA_RunsAClinicFromThePhone] : XCTAssertTrue failed - second run message
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminA_RunsAClinicFromThePhone]' passed (58.000 seconds).
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminD_CancelsAClinicWithConfirmation]' started.
/Users/runner/work/FXE/FXE/FXETennisUITests/AdminFlowUITests.swift:301: error: -[FXETennisUITests.AdminFlowUITests testAdminD_CancelsAClinicWithConfirmation] : XCTAssertTrue failed - Cancel Clinic button missing
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminD_CancelsAClinicWithConfirmation]' failed (20.000 seconds).
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminD_CancelsAClinicWithConfirmation]' started.
/Users/runner/work/FXE/FXE/FXETennisUITests/AdminFlowUITests.swift:301: error: -[FXETennisUITests.AdminFlowUITests testAdminD_CancelsAClinicWithConfirmation] : XCTAssertTrue failed - Cancel Clinic button missing
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminD_CancelsAClinicWithConfirmation]' failed (20.000 seconds).
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminM_MessagesEveryoneAfterARecap]' started.
Restarting after unexpected exit, crash, or test timeout in AdminFlowUITests.testAdminM_MessagesEveryoneAfterARecap(); summary will include totals from previous launches.
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminM_MessagesEveryoneAfterARecap]' failed (300.000 seconds).
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminM_MessagesEveryoneAfterARecap]' started.
Test Case '-[FXETennisUITests.AdminFlowUITests testAdminM_MessagesEveryoneAfterARecap]' passed (44.000 seconds).
Test Case '-[FXETennisUITests.AdminFlowUITests testLaterSkipped]' started.
Test Case '-[FXETennisUITests.AdminFlowUITests testLaterSkipped]' skipped (0.001 seconds).
Test Suite 'AdminFlowUITests' failed at 2026-12-12 19:01:00.000.
	 Executed 11 tests, with 5 failures (0 unexpected) in 650.000 (650.100) seconds
LOG
FAIL=0
check() { if grep -qF -- "$2" <<< "$3"; then echo "ok    $1"; else echo "MISS  $1: wanted \"$2\""; FAIL=1; fi; }
same() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "MISS  $1: wanted $2, got $3"; FAIL=1; fi; }
refuse() { if grep -qF -- "$2" <<< "$3"; then echo "MISS  $1: did not want \"$2\""; FAIL=1; else echo "ok    $1"; fi; }

export GITHUB_STEP_SUMMARY="$T/summary.md"; : > "$GITHUB_STEP_SUMMARY"
out=$(python3 scripts/ui-test-retries.py "$T/log" "iOS 26 on iPhone SE"); code=$?
echo "$out" | sed 's/^/      /'
sum=$(cat "$GITHUB_STEP_SUMMARY")
same exit_is_zero 0 "$code"
check a_retried_test_is_named_with_its_first_message "::warning title=Passed only on retry::iOS 26 on iPhone SE: PlayerFlowUITests testPlayerCanReadNotificationsFromTheBell: PlayerFlowUITests.swift:214: XCTAssertTrue failed - The bell row | Today did not appear" "$out"
check the_first_failure_line_not_a_later_one "AdminFlowUITests testAdminA_RunsAClinicFromThePhone: AdminFlowUITests.swift:77: XCTAssertTrue failed - Move In never appeared" "$out"
refuse not_the_second_runs_message "second run message" "$out"
check a_crash_with_no_assertion_still_counts "AdminFlowUITests testAdminM_MessagesEveryoneAfterARecap: (no assertion line in the log)" "$out"
refuse a_test_that_failed_twice_is_not_a_retry_pass "testAdminD_CancelsAClinicWithConfirmation" "$out"
refuse a_test_that_passed_first_is_not_named "testNewUserCanSignUpAndReachAWorkingApp" "$out"
refuse a_skipped_test_is_not_named "testLaterSkipped" "$out"
same exactly_three 3 "$(grep -c '^::warning' <<< "$out")"
check the_summary_has_a_table "| Test | First failure |" "$sum"
check the_summary_escapes_a_pipe 'The bell row \| Today did not appear' "$sum"
check the_summary_counts "**3 test(s) passed only on retry (iOS 26 on iPhone SE)**" "$sum"

grep -v "testPlayerCanRead\|testAdminA_\|testAdminM_" "$T/log" > "$T/clean"
check a_log_with_no_retry_says_so "No test needed a retry" "$(python3 scripts/ui-test-retries.py "$T/clean")"
python3 scripts/ui-test-retries.py "$T/missing" 2>/dev/null; same a_missing_log_is_exit_2 2 "$?"
exit $FAIL
