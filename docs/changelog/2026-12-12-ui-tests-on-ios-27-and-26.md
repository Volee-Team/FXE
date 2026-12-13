# 2026-12-12: the app's tests run on iOS 27 and 26, not 26 and 18

John asked why we test on iOS 18. Of the people signed in to the app that day,
about 73% were on iOS 27, 26% on 26 and 1% on 18 or 17, and no test ran on 27.

Now every PR that touches the app runs the whole suite on iOS 27 (iPhone 17
Pro) and on iOS 26 (iPhone SE, still the smallest screen). Both, and the build
and unit test job, use GitHub's `xcode-27` machine and Xcode 27.2, the Xcode
the app ships from; the build job used Xcode 16.4 before. The machine has no
iOS 26, so `scripts/ci-ui-tests.sh` downloads it from Apple in each run.

The app still installs on iOS 17 and up. Nothing tests it there any more.
