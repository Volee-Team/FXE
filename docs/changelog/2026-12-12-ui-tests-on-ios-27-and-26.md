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
