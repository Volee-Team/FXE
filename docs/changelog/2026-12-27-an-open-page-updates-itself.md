# 2026-12-27: a page left open updates itself

Tara got a notification that a child was waiting and could not see her on her
laptop. The sign-up was fine. Her page was from before that evening's deploy: a
browser downloads the code once and keeps running it, and `refreshIfOld` reads
new data into the old code.

`web/fresh.js`, on Tara's page and the members' site, asks which version is
live as the page opens, on coming back to it, and every five minutes. A newer
one reloads the page, on the same tab, unless something is half done or a tap
was just made: then a bar says "A new version is available." with Refresh, and
the next change of tab loads it. `scripts/deploy-web.sh` writes the version, a
fingerprint of the published files, so the byte-for-byte check now also proves
that this very deploy is the one being served.

It cannot reach a page opened before this deploy: that one is refreshed by hand
once more.

Rejected: reloading no matter what (it would throw away a half-written message
or a card form), and a bar alone (she would have to notice it).

Browser tests: `web/tests/fresh.spec.mjs`, each rule taken out once and seen red.

An independent review found what those first tests had missed: on Juniors, the
very tab Tara was on, the page fills her texting number in by itself, which the
first version took for typed words, so it would never have reloaded there. It
also cut off a save sent from a confirm box, and lost a new member's taps on
"Almost there!". All three are fixed, each with a test.

Known and accepted: a page opened in the second a deploy lands can have the old
page and the new version file, and stays old until the next deploy.
