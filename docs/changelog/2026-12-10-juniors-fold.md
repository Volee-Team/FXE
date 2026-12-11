# 2026-12-10: fold a box on the Juniors tab

Tara, item 2 of her "New update for app" text: "allow user to minimize the
box. So if I don't want to see the 20 kids I approved, I have the option to
just minimize. Otherwise I'm scrolling a ton w all the sign ups."

- `web/index.html`: each Juniors heading (Sessions, Program approvals, Approve
  a child, Programs) is a button that folds the card under it, with an arrow
  and `aria-expanded`. The fold is kept in the laptop's localStorage
  (`fxe.fold.<box>`), so it survives a reload. Everything starts open.
- `web/tests/juniors.spec.mjs`: folds Program approvals, checks the next box is
  untouched, reloads, opens it again, reloads. Red twice, one break each: the
  fold not hiding (line 380) and the fold not remembered (line 385).
- Looked at in a screenshot of the folded tab: the headings keep their font;
  only the arrow is new.
- The batch review: a session's error line sat inside the Sessions card, so
  folding Sessions hid errors from an open session below it. It now sits
  outside the card, and the fold test checks it is never inside one.
