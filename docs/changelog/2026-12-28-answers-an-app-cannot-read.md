**2026-12-28** — **The phone says when it cannot read an answer.** When the
server renames a field or adds a status, an older app fails to read the answer and
shows "Couldn't load", and until now nobody was told. Every answer from the
database goes through one decoder (`FXETennis/Data/AnswerDecoder.swift`), so a
fault there is reported once per launch: what was being read, the field and the
kind of fault. Never the answer: Swift's own description of the error can quote a
value from it, so it is left out, and a test holds that with a made-up name.
Production watch opens an issue for it, as it does for a crash
(`20261228000007`, `scripts/check-production-health.sh`).

Rejected: reporting from each of the 40 places that read an answer (one would be
forgotten), and a crash-reporting service (decision 0035).

Waiting: the privacy policy speaks of crashes only, so it needs one approved
sentence before this ships.
