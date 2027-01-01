# 2026-12-31: photos on a clinic's message, and Tara sets when sign-up closes

The websites' half; the app's half follows with the next App Store version
(issue 266). The server has been ready since 2026-12-02 (`20261202000001`), so
nothing changes there.

- **Message players** on the laptop takes photos. Each is turned upright, made
  smaller and under 1 MB in the browser, and uploaded only on "Yes, send".
- **The members' site** shows them under the message; a tap makes one large.
  People on the app see the words only, until the app's half is out.
- **Edit clinic** has "Sign-up closes". It follows the start, 3 hours before,
  until she types her own. Before this, any edit that moved the start put it back
  to 3 hours without a word.

Tried against a real upload, real storage and a real database on a local stack,
as Tara and then as a member: both photos arrived, and the close she typed was
read back.

Two reviews before it shipped. The one that mattered: "Yes, send", then Cancel,
Remove or a corrected word while the photos were still going up, and the old
message went out anyway. Now her yes is asked for again once they are all up.
Also: the "Yes, send" button and the photo error were below the edge of a short
laptop screen, and an iPhone photo (HEIC, which Chrome cannot open and Safari
can) now says what to do.

The tests found one more, twice, on GitHub only: change a clinic's length, press
Save, and nothing happened. A line of text appeared at that very press and moved
the button from under the mouse. It could happen before; the new field made the
box tall enough for it to happen every time on a small screen. The line now
appears as she types.
