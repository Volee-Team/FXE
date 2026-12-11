# 0067. "I am not planning on playing myself" in place of a rating (2026-12-08)

Amends decision 0012 (rating required at sign-up).

## Decision

1. **A parent who does not play answers the rating question with "I am not
   planning on playing myself"**, Tara's words (2026-12-07: "If the parent
   doesn't play they still are asked rating so maybe one option be to not
   select a rating and instead say, 'I am not planning on playing myself or
   something like that'"). It sits under the rating pills on the sign-up
   profile and on Edit details, in the app and on the members' site.
2. **It saves no rating** (`players.adult_rating` null). Choosing a rating
   replaces it and choosing it clears the rating; the two are one answer.
   Sign-up and Edit details accept either.
3. **No server change.** `create_my_account` always accepted a null rating
   and players have set their own since 2026-12-04 (`20261204000001`); only
   the clients required one. A null rating is not gated by the level check
   (question 136), and a pro's roster shows no number for it.
4. **Shipped as 1.1.1 build 24**, replacing build 23 in review, because Tara
   is holding the email inviting junior parents until it is in (2026-12-08:
   "I'm not gonna send the junior email or get any junior parents on the app
   until that one's fixed").

## Rejected

- **Hiding the rating question for anyone who adds a child.** A parent may
  play too, and the app cannot know which at sign-up.
- **A server rule.** Nothing on the server needed to change; a rule would
  have been code with nothing to enforce.

## Found on the way

Edit details sends the player's fields through a Swift `Encodable` struct,
and a synthesized `Encodable` omits a nil optional. "Not playing" in Edit
details would have saved nothing and kept the old rating. The struct now
always sends `adult_rating`, null included; `testPlayerSaysTheyAreNotPlaying`
was red without that (the database kept 3.5), the same trap as the court
assignment's explicit null (2026-09-01).

## Open

- Whether a parent who does not play still signs the adult waiver before
  using the app: question 191.

## How we would know we were wrong

A parent who does not play still picks a made-up rating, or Tara reports a
parent stuck on the sign-up screen.
