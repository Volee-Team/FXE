**2026-12-28** — **The calls of the apps on people's phones are a test.** Nine
times by 2026-12-27 the server and the app were each right and did not fit each
other, because a phone keeps its old app for weeks. `scripts/app-calls.py` reads
every call out of a release tag's Swift (102 functions in 1.1.2, equal to a plain
search), `tests/released-app-calls.txt` holds them for 1.0.0 to 1.1.4, and
`tests/sql/released_app_calls.sh` asks the database whether each still fits: the
function is there, takes what the app sends, has a default for what it leaves out,
and the named columns exist. All 148 fit today. Seen red on a copy of the database
with a new required argument, a renamed column and a function closed to members; an
argument added with a default passes.

Review found it read direct writes as reads and let two overloads both fit (the server
then refuses the call as ambiguous). Both are checked now, and so is a whole-row read,
which one closed column refuses.

Rejected: running the old app's screens on every pull request (over an hour of a
Mac each time). Still not covered: what a call answers.

Also measured and dropped: a check that every decision is built. Every decision
that needs code is already named in code, so it would have caught none of the nine.
