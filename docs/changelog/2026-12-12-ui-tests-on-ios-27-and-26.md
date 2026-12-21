# 2026-12-12: the app's tests run on iOS 27 and 26, not 26 and 18

John asked why we test on iOS 18. Of the people signed in to the app that day,
about 73% were on iOS 27, 26% on 26 and 1% on 18 or 17, and no test ran on 27.

Now every PR that touches the app runs the whole suite on iOS 26 (iPhone SE,
still the smallest screen) on GitHub's `macos-26` machine, then on iOS 27
(iPhone 17 Pro) on its `xcode-27` machine with Xcode 27.2, the Xcode the app
ships from. The build and unit test job moved to `xcode-27` too; it used Xcode
16.4 before. The first try ran both on `xcode-27`, downloading iOS 26 in each
run: it worked once, and the next run could not boot the downloaded iOS 26.
Both UI jobs now queue on the one `fxe-ci` project with `queue: max`, so a
third PR waits instead of cancelling the one waiting.

The app still installs on iOS 17 and up. Nothing tests it there any more.

The review of the two-job version found a hole in the merge gate: the iOS 27
check waits for the iOS 26 job, so GitHub creates it only once iOS 26 ends,
and until then the only check by that name was the push run's "skipped" copy,
which a required check accepts. The UI jobs and the record check now live in
`.github/workflows/ui-tests.yml`, which runs on pull requests only, so a check
not yet created reads "Expected" and blocks the merge.

The first iOS 27 run also found one test that looked for Text Tara as a
button: iOS 27 reads that Link as a link. It now matches any element.

A second review (2026-12-13) found the same hole still open for a branch cut
before this change: its push run uses its own old `probes.yml` and still
makes skipped copies under the old names. The two required checks are renamed,
"iOS 27 UI tests on a CI project" and "UI tests passed on this pull request",
and branch protection names them instead, so only this workflow can satisfy
them. "No edits to existing migrations" had the same shape (skipped on push)
and now runs on every event, comparing a pushed branch with main.
`scripts/check-required-checks.sh` fails "Docs are consistent" when a
required check is made by no job or by a job a push run skips; put back, each
of the three bugs turned it red. A new push to a PR now cancels that PR's
older UI run, and a phone that fails to start prints why.
