# 2026-12-11: a FAIL in a large probe no longer reads "ok"

On PR 197 the same tree gave `pro_role` "ok" on one CI run and FAIL on the
other. The runner checked a probe's output with `echo "$out" | grep -q FAIL`
under `pipefail`. `grep -q` stops at the first match; once the output is
past the 64 KB pipe buffer, `echo` dies of a broken pipe, the pipeline reads
false, and the probe fell through to "ok". The push run's log has the
"echo: write error: Broken pipe" line on exactly that check. The FAIL and
ERROR checks now read a here-string, so there is no pipe to break.

Test: `tests/run-probes-selftest.sh` (no database) runs the runner against a
fake `docker` that prints a FAIL or ERROR row and then about 500 KB of PASS
rows. It is red on the old runner every time and green on the new one,
breaking each line alone fails only its own row, and it is the first step
of the `sql-probes` job. Reviewed by a fresh agent: no blocking findings.
