# 2026-12-28: trying to break it on purpose

Alex: "if you were literally trying to break this app, what would you do? And
then I want you to do that."

**What was tried**, on throwaway copies of the local database:

1. Every function a signed-in person may call, with blank, huge, negative,
   year 1000 and script-shaped values: 24,352 calls, none changed a row that
   was not the caller's.
2. About 50 real actions by adults, parents, Tara, a pro and Stripe in random
   order while weeks pass, with 17 rules checked after each: 11,979 actions,
   no rule broken.
3. Three old bugs planted back in, to prove the attack can see one. All three
   were caught. As first packaged it missed one of the two it carries, in six
   tries: a few long runs end with every session over. Many short runs catch
   both.

4. Every word the server sends with code stuck to it, on every tab, in every
   box that opens on Tara's laptop, and on every page of the members' site:
   none of it ran. With the protection taken off one name on each site, both
   walks failed (`web/tests/attack.spec.mjs`).

**What it found:**

1. A parent of a signed child is told "Only Tara can change this child's name
   or birthday now.", and Tara had no way to do it (decision 0061, M3). Edit
   on the child's row on her laptop now does (`admin_update_child`).
2. A birthday in the year 17 was saved: that is what a year typed with two
   numbers gives. Over 100 years ago is refused now, for the parent and her.
3. While fixing 1, a reviewer saw that Tara and a parent could make two of the
   same child at the same instant. Shown (two rows), then closed
   (`tests/sql/child_lock_race.sh`).
4. Smaller ones no screen can cause are one row in `docs/backlog.md`.

It stays as `tests/attack/run.sh`, run by hand before a big merge or a
release.

**What this teaches:** a test written by hand checks the paths its author
thought of. Random actions plus rules that must always hold (property-based
testing) reach orders nobody would write down, and a planted bug is the only
proof that a green run means anything.
