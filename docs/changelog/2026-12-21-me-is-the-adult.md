# 2026-12-21: "me" is the account's adult, never a child that came first

Finding S1 of the 2026-12-21 iOS stability audit.

**What was wrong.** Since juniors (decision 0057) a parent's children are
`players` rows under the parent's account, with kind `junior`. The app read
every row for the account (`ProfileRepository.myPlayers()`, no kind filter,
no order) and took `players.first` as "me" in two places in `SessionStore`:
the profile load (`apply`) and the instant open from the phone's snapshot.
Postgres returns rows in no fixed order, so once the parent's own row is
updated the child can come back first.

**How it would show.** Home greets the parent by the child's name; member
prices and the Thursday window are lost; Register sends the child; the gender
question asks again and saves to the child; and Edit Profile writes the
parent's name and rating onto the child's row.

**Who could hit it.** Fewer people than the audit first said. Since
`20261115000001` the `players_own` policy returns only the adult row to a
member, and `players_update_own` lets a member update only the adult. So on
the server as it stands a member never receives a child row. An admin does
(`or is_admin()`), so an admin account with children was exposed, and so was
any snapshot on a phone that holds a child row. The members' site already
picked the adult (`web/play/play.js`).

**The fix.** One rule in one place, `SessionStore.me(in:)`: the adult row,
else the first row, else nobody, the members' site's rule. Both assignments
use it. The query and what `session.players` holds are unchanged: nothing
else in the app reads `session.players` (only the snapshot save does), and
children come from `my_children()`. Every write to "my" player row
(Edit Profile, the gender answer, Register, the level request) already takes
`session.activePlayer.id`, so it now reaches the adult. The snapshot step was
split out (`show(_:)`) so a test can open one without a network.

**The test.** `SessionResilienceTests`, eight new tests, rows decoded from
the JSON `players` returns: `[junior, adult]` and `[adult, junior]` give the
adult, `[junior]` alone gives that junior, `[]` gives nobody, for both the
load and the snapshot. With `players.first` put back, the two `[junior,
adult]` tests went red (4 failed assertions: the child's id, "Sam" for
"Maria", and member false); restored, `Executed 451 tests, with 0 failures`.
