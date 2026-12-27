#!/bin/bash
# run-probes-selftest.sh: tests/run-probes.sh reports a FAIL or ERROR row in a
# probe whose output is bigger than a pipe buffer, and refuses a probe that
# compares by substring. No database: a stub docker on PATH plays psql.
#
#   bash tests/run-probes-selftest.sh
#
# WHY: on 2026-12-11 pro_role printed about 66 KB with three FAIL rows and the
# push run of PR 197 still said "ok pro_role (200 checks)", while the PR run of
# the same code said FAIL. The runner tested `echo "$out" | grep -q "FAIL"`
# under `set -o pipefail`: grep -q exits at the first FAIL, echo is still
# writing past the 64 KB pipe buffer and dies of SIGPIPE ("echo: write error:
# Broken pipe" in the log), pipefail makes the whole test false, and the probe
# fell through to "ok". Whether echo finished first was a race.

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo/tests/sql" "$T/bin"
cp tests/run-probes.sh "$T/repo/tests/"

# Each fake probe's text names the case; the stub prints one bad row first,
# then about 1 MB of PASS rows, so grep -q always finds it long before echo
# could finish writing.
printf fail > "$T/repo/tests/sql/big_fail.sql"
printf error > "$T/repo/tests/sql/big_error.sql"
printf pass > "$T/repo/tests/sql/big_pass.sql"
printf "pass -- case when strpos(actual, expected) > 0 then 'PASS' end" > "$T/repo/tests/sql/loose.sql"
echo 'echo PASS' > "$T/repo/tests/sql/noop.sh"
cat > "$T/bin/docker" <<'EOF'
#!/bin/bash
case "$*" in
  *pg_isready*) exit 0 ;;
  *-Atc*) echo 0; exit 0 ;;
esac
kind=$(cat)
[ "$kind" = fail ] && echo " r_bad | x | y | FAIL"
[ "$kind" = error ] && echo "psql:<stdin>:1: ERROR:  boom"
i=0
while [ $i -lt 20000 ]; do echo " r_$i | x | x | PASS"; i=$((i + 1)); done
EOF
chmod +x "$T/bin/docker"

PATH="$T/bin:$PATH" FXE_DB_CONTAINER=selftest bash "$T/repo/tests/run-probes.sh" > "$T/out" 2>&1
code=$?

bad=0
expect() {
  if grep -qF -- "$1" "$T/out"; then echo "  ok    $1"; else echo "  MISS  $1"; bad=1; fi
}
expect "FAIL  big_fail"
expect "ERROR big_error"
expect "ok    big_pass (20000 checks)"
expect "pass a row whose value only contains the expected one:"
expect "          tests/sql/loose.sql"
if [ $code -eq 1 ]; then echo "  ok    exit 1"; else echo "  MISS  exit 1 (got $code)"; bad=1; fi

if [ $bad -ne 0 ]; then
  echo "run-probes.sh misreported a large probe. Its output:"
  grep -v '^ *r_' "$T/out"
  exit 1
fi
echo "run-probes.sh reports FAIL and ERROR in large output."
