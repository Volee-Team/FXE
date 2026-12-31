#!/usr/bin/env bash
# ci-ui-tests.sh (CI): the whole unit and UI suite on GitHub's Mac, against the
# throwaway fxe-ci Supabase project, one iOS version per call: iOS 27 on an
# iPhone 17 Pro for every pull request (ui-tests.yml), and iOS 26 on the
# iPhone SE (3rd generation) every night and on version tags (ios-26.yml).
# One run at a time, because each resets the one project.
#   bash scripts/ci-ui-tests.sh 26 "iPhone SE (3rd generation)"
#
# Same rules as run-ui-tests.sh: a fresh database before each run (reset to
# every migration plus the seed), the service key passed and never printed,
# and a skipped test fails the run. Unlike the Mac, nothing is written to
# docs/ui-test-runs.log: the passing job is the record for its own PR
# (check-ui-test-record.sh is told by the workflow). Added 2026-11-21.
#
# Needs: DB_URL (the project's URI with its password; POOLER_HOST turns a
# direct one into the session pooler),
# FXE_URL, FXE_ANON_KEY, FXE_SERVICE_KEY. Never point DB_URL at hosted FXE:
# the reset drops every table.
set -uo pipefail
cd "$(dirname "$0")/.."
: "${1:?iOS major version}" "${2:?simulator name}" "${DB_URL:?}" "${FXE_URL:?}" "${FXE_ANON_KEY:?}" "${FXE_SERVICE_KEY:?}"
# Every club's live project (clubs/*/club.json), and FXE's by name as well.
LIVE=$(sed -n 's#.*"supabaseUrl": "https://\([a-z0-9-]*\)\..*#\1#p' clubs/*/club.json)
for ref in amnaxvznkadkgzdxzegw $LIVE; do
  case "$FXE_URL $DB_URL" in
    *"$ref"*) echo "::error::FXE_URL or DB_URL is a club's live project ($ref); refusing to reset it."; exit 1 ;;
  esac
done
# GitHub's runners have no IPv6, and a project's direct address
# (db.<ref>.supabase.co) is IPv6 only: the first run on 2026-11-21 failed
# with "hostname resolving error". A direct address is rewritten to the same
# project's session pooler (user postgres.<ref>, POOLER_HOST, port 5432),
# keeping the password exactly as given. A pooler address passes unchanged.
if [ -n "${POOLER_HOST:-}" ]; then
  DB_URL=$(python3 -c '
import sys, re
from urllib.parse import urlsplit, urlunsplit
url, pooler = sys.argv[1], sys.argv[2]
u = urlsplit(url)
m = re.fullmatch(r"db\.([a-z0-9]{20})\.supabase\.co", u.hostname or "")
if not m:
    print(url); sys.exit()
user = u.username or "postgres"
if user == "postgres": user = "postgres." + m.group(1)
pw = u.password or ""
netloc = f"{user}:{pw}@{pooler}:5432"
print(urlunsplit((u.scheme, netloc, u.path or "/postgres", u.query, u.fragment)))' "$DB_URL" "$POOLER_HOST")
fi
# GitHub masks the secret as a whole string; mask the password on its own
# too, since the rewritten address is a new string (public logs).
pw=$(python3 -c 'import sys; from urllib.parse import urlsplit, unquote; p = urlsplit(sys.argv[1]).password or ""; print(p); print(unquote(p))' "$DB_URL")
while IFS= read -r line; do [ -n "$line" ] && echo "::add-mask::$line"; done <<< "$pw"
unset pw
fp=$(bash scripts/app-fingerprint.sh)
xcodegen generate -q
status=0
# The phone on the newest installed iOS of that major version that can run
# it: GitHub's xcode-27 image also has an iOS 27.2 made only for the iPhone
# Duo, and creating an iPhone 17 Pro on it fails ("Incompatible device",
# 2026-12-12). The images ship neither phone by these names, so make it.
ensure_phone() {
  local major=$1 device=$2 rt rts
  rts=$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
major, device = sys.argv[1], sys.argv[2]
rts = [r for r in json.load(sys.stdin)["runtimes"]
       if r["identifier"].split(".")[-1].startswith("iOS-" + major + "-")
       and any(t["name"] == device for t in r.get("supportedDeviceTypes", []))]
for r in sorted(rts, key=lambda r: [int(n) for n in r["version"].split(".")], reverse=True):
    print(r["identifier"])' "$major" "$device")
  if [ -z "$rts" ]; then echo "::error::No iOS $major on this machine runs the $device."; return 1; fi
  # Newest first; if two runtimes share an identifier and the phone cannot be
  # made on the one simctl picks, the next version of that major is tried.
  for rt in $rts; do
    if xcrun simctl list devices available -j | python3 -c '
import json, sys
sys.exit(0 if any(d["name"] == sys.argv[2] for d in json.load(sys.stdin)["devices"].get(sys.argv[1], [])) else 1)' "$rt" "$device"; then
      return 0
    fi
    xcrun simctl create "$device" "$device" "$rt" >/dev/null && return 0
    echo "::warning::Could not make a $device on $rt; trying the next iOS $major."
  done
  echo "::error::Could not make a $device on any iOS $major."; return 1
}
# "Save Password?" came up after nearly every sign-in and covered the app, and
# looking for it took 8 of a run's 45 minutes (2026-12-27). iOS writes this
# file on its first start and reads it on the next, so: start, turn password
# saving off, start again. Fifteen minutes at most for each start: a stuck one
# would hold the fxe-ci queue for the job's whole timeout (perl's alarm, as
# macOS has no timeout command).
NO_SAVING_KEY=restrictedBool.allowPasswordAutoFill.value
phone_settings() {
  echo "$HOME/Library/Developer/CoreSimulator/Devices/$1/data/Containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles/UserSettings.plist"
}
password_saving_off() { [ "$(plutil -extract "$NO_SAVING_KEY" raw "$(phone_settings "$1")" 2>/dev/null)" = false ]; }
# iOS can write the file a little after the phone says it is ready, so wait up
# to a minute for it, and do the whole thing once more if it did not hold
# (2026-12-31: a busy runner's phone kept saving on, and the sheet got stuck
# over the sign-up test).
start_phone() {
  local try i
  perl -e 'alarm shift; exec @ARGV' 900 xcrun simctl bootstatus "$1" -b || return 1
  for try in 1 2; do
    for i in $(seq 30); do [ -f "$(phone_settings "$1")" ] && break; sleep 2; done
    plutil -replace "$NO_SAVING_KEY" -bool NO "$(phone_settings "$1")" || return 0
    xcrun simctl shutdown "$1"
    perl -e 'alarm shift; exec @ARGV' 900 xcrun simctl bootstatus "$1" -b || return 1
    password_saving_off "$1" && return 0
    echo "Try $try: password saving is still on."
  done
}
# The seed's pro clinic is dated the New York day of the reset, so a run that
# resets before midnight and tests after it finds the pro's Today empty
# (2026-11-28: reset 23:57, four pro tests red on iOS 18) or skips it
# (2026-12-30: reset 22:47, finished 00:01, just under the 23:00 this used to
# start at). From 22:30 New York, wait until just after midnight before the
# reset: that leaves 90 minutes for a suite that has taken up to 74.
minutes_past_midnight() {   # hour minute -> minutes to wait
  local now=$(( $1 * 60 + $2 ))
  if [ "$now" -ge $((22 * 60 + 30)) ]; then echo $((24 * 60 - now + 2)); else echo 0; fi
}
run_one() {
  local major=$1 device=$2 udid os log
  read -r udid os < <(xcrun simctl list devices available -j | python3 -c '
import json, sys, re
want, major = sys.argv[1], sys.argv[2]
best = None
for rt, devs in json.load(sys.stdin)["devices"].items():
    m = re.search(r"iOS-(\d+)-(\d+)", rt)
    if not m or m.group(1) != major: continue
    ver = (int(m.group(1)), int(m.group(2)))
    for d in devs:
        if d["name"] == want and (best is None or ver > best[0]):
            best = (ver, d["udid"])
print(best[1], f"{best[0][0]}.{best[0][1]}") if best else print("", "")' "$device" "$major")
  if [ -z "$udid" ]; then echo "::error::No simulator \"$device\" on iOS $major on this runner."; return 1; fi
  # Start the phone while the app builds, and wait until it is ready. A phone
  # made moments before and booted by the first test failed that test's launch
  # twice on iOS 27 ("does not have a process ID", 2026-12-12), and a later
  # test's once.
  local boot_log; boot_log=$(mktemp)
  start_phone "$udid" >"$boot_log" 2>&1 &
  local boot_pid=$!
  log="/tmp/ui-$major.log"
  xcodebuild build-for-testing -project FXETennis.xcodeproj -scheme FXETennis \
    -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath /tmp/dd ARCHS=arm64 >"$log" 2>&1
  local built=$?
  wait "$boot_pid" \
    || { echo "::error::The $device on iOS $os did not start (15-minute limit). Its last lines:"; tail -20 "$boot_log"; return 1; }
  if [ "$built" -ne 0 ]; then grep -E "error:" "$log" | sort -u | head -20; echo "::error::iOS $os on $device: the build failed (xcodebuild exit $built)."; tail -40 "$log"; return 1; fi
  # Read back, never assumed: without it the tests wait for the sheet as before.
  local saving_off=0
  password_saving_off "$udid" && saving_off=1
  echo "Password saving off on this phone: $saving_off"
  [ "$saving_off" = 1 ] || { echo "::warning::Password saving is still on, so this run is slower. Why:"; tail -5 "$boot_log"; }
  local wait_min; wait_min=$(minutes_past_midnight "$(TZ=America/New_York date +%-H)" "$(TZ=America/New_York date +%-M)")
  if [ "$wait_min" -gt 0 ]; then
    echo "::notice::$(TZ=America/New_York date +%H:%M) New York: waiting $wait_min min so this run does not cross midnight."
    sleep $((wait_min * 60))
  fi
  echo "::group::Reset fxe-ci, then iOS $os on $device"
  supabase db reset --db-url "$DB_URL" --yes >/tmp/ci-reset.log 2>&1 || { tail -20 /tmp/ci-reset.log; echo "::endgroup::"; echo "::error::Resetting fxe-ci failed."; return 1; }
  echo "::endgroup::"
  TEST_RUNNER_FXE_PASSWORD_SAVING_OFF="$saving_off" \
  TEST_RUNNER_FXE_SUPABASE_URL="$FXE_URL" \
  TEST_RUNNER_FXE_SUPABASE_ANON_KEY="$FXE_ANON_KEY" \
  TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY="$FXE_SERVICE_KEY" \
  xcodebuild test-without-building -project FXETennis.xcodeproj -scheme FXETennis \
    -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath /tmp/dd -resultBundlePath "/tmp/ui-$major.xcresult" \
    -retry-tests-on-failure -test-iterations 2 >>"$log" 2>&1
  local rc=$?
  grep -E "Executed [0-9]+ tests?, with" "$log" | sort -u | sed 's/^[[:space:]]*/  /'
  local skipped; skipped=$(grep -cE "Test Case .* skipped \(" "$log")
  grep -E "Test Case .* (failed|skipped) \(" "$log" | sed 's/^/  /'
  # The assertion lines (file:line: error: -[Class test] : message), so a
  # failure can be read from the job log after the 7-day xcresult is gone
  # (2026-12-21, audit finding E6).
  grep -E ': error: -\[' "$log" | sed 's/^/  /'
  # A test that failed and then passed on the retry leaves the job green;
  # name each one as a warning and in the step summary (audit finding C2).
  # Reporting only: the retry policy and this job's verdict are unchanged.
  python3 scripts/ui-test-retries.py "$log" "iOS $os on $device" || true
  if [ "$rc" -ne 0 ]; then echo "::error::iOS $os on $device: RED (xcodebuild exit $rc). Full log in the xcresult artifact."; tail -40 "$log"; return 1; fi
  if [ "$skipped" -ne 0 ]; then echo "::error::iOS $os on $device: a skipped test is not a passing test."; return 1; fi
  echo "GREEN: $fp on $device, iOS $os"
  echo "- $fp PASS $device iOS $os" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
}
{ ensure_phone "$1" "$2" && run_one "$1" "$2"; } || status=1
exit $status
