# 2026-12-28, evening: app 1.1.4 submitted

- Build 28 of 1.1.4 (tag `v1.1.4-28`, commit `107356c`) uploaded and submitted
  to Apple at 18:34 New York time. It releases to everyone on approval.
- The first upload was refused: Xcode on Alex's Mac had been signed out of the
  App Store account. A small loop tried again every minute and stopped for any
  other error, so the upload went through as soon as the account was back.
- After approval: write the release in `docs/live-facts.md` and add the tag's
  calls to `tests/released-app-calls.txt` with `scripts/app-calls.py`.
