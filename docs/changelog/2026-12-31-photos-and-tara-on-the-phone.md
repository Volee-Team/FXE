# 2026-12-31: photos on the message board, and two more things on Tara's phone

The iPhone half of issue 266. The server was ready and did not change.

- **Photos on a clinic's messages.** Add photos in Message Players, to a group.
  Each is made upright, 1600 px at most and under 1 MB on the phone, so the
  place a picture was taken never leaves it. They upload at Send, and each
  remembers where it went, so Send again does not upload twice. If the answer to
  a send is lost, the server refuses the same photos a second time, and the sheet
  takes that as sent instead of messaging everyone twice.
  While photos upload the sheet is locked and says so, and Cancel, or a sheet
  that closes, stops the message. One player cannot be sent photos: picked ones wait, and it says so.
- **Seeing them.** Players see them under the message, and a tap opens one full
  screen. Pros have Messages beside Rounds on their Manage tab, and the same
  messages on the clinic page. Pictures load with the person's own login, never
  a link that works for anyone.
- **Add a Player** in More on Tara's clinic page: straight in, with the full
  question first, now with a Cancel you can see (Invite, Move In and Add guest too).
- **Sign-up closes** on the same page, in New York time whatever the phone says.

Checked against a real Supabase (a throwaway one on a laptop): two camera photos
sent from Tara's sheet arrived under 1 MB with no location in them, the player in
the clinic saw both, and two people outside it were refused. Still to do on
production: open one real photo as a member.

GitHub's iPhone run was red once, just after midnight on January 1: a test gave
a child the birthday "this year minus 5, March 3" and expected age 5, which is
4 until March 3. The app was right. The birthday is now counted back from today.
