# FXE Tennis - Project Context

iOS native app (Swift / SwiftUI). Backend is Supabase (Postgres + Auth + Edge Functions; APNs push through the `push` edge function, decision 0008). Clinic registration and roster management for the FXE tennis program.

**This is NOT Volee.** Separate repo, separate Supabase project, separate bundle ID, separate App Store listing. They share patterns and a developer, nothing else.

---

## What this app is

The digital front door for the FXE tennis program. It replaces repetitive texts, spreadsheets, manual clinic lists, and scattered reminders with one system for registration, player management, clinic communication, payment checkboxes, and court organisation.

**The product rule that settles most arguments:** the app organizes information. Tara makes all coaching, player-selection, clinic-balance, and court-placement decisions. When unsure whether to automate a decision or leave it to Tara, leave it to Tara.

Source spec: the FXE Tennis Version 1 Developer Guide. Engineering decisions derived from it: `docs/archive/engineering-design.md`. Questions for Tara, each marked with the decision that answered it: `docs/questions-for-tara.md` (the August version she was first sent is `docs/archive/for-tara.md`; the 2026-09-12 short list is `docs/archive/for-tara-2026-09-12.md`). These four lived in a folder beside the repo until 2026-09-12, when Alex moved them in: a doc outside the repo is a doc nobody can find or version.

---

## Who is who, and what matters to them

**Tara** — FXE tennis pro. She is the client, the sole administrator, and the
only person whose opinion settles a product argument. She currently runs the
program from texts, a spreadsheet, and a handwritten court sheet. She is not
technical and should never be asked a technical question; translate first.

**Alex** — building it. Relays Tara, makes engineering calls, does not want to
be asked the same thing twice.

**Kat** — product manager, joined 2026. Asks the questions a real company asks:
architecture diagrams, data docs, how changes get approved, where bugs live.

**Wayne** — joined the 2026-10-19 call with Tara, Kat and John; an ex data
engineer helping the team.

**FXE** is a member club. That is not decoration: it is why clinic location is
hidden from players. Tara, 2026-08-02: *"I don't want it to look like it is for
everyone and all nonmembers by listing where FXE is at."*

---

## Build & Run

```bash
# Local stack (Postgres, Auth, Storage). Docker must be running.
supabase start

# Apply every migration + seed. Destroys local data; that is the point.
supabase db reset

# The whole test suite. It prints its own totals; never quote a stale count
# in prose (the number 142 sat here for three weeks while the suite grew to
# 285).
bash tests/run-probes.sh

# Push migrations to the hosted project. THE ONLY sanctioned way to write hosted.
export SUPABASE_DB_PASSWORD='<from .env.local>'
supabase db push

# After any push, paste this into the session's file in docs/changelog/.
supabase migration list --linked
```

**`.env.local` goes at the repo root and IS ignored** as of 2026-08-13. It was
not before: `supabase/.gitignore` covers `supabase/.env.local` only, and the root
had no `.env` rule, so this very instruction was telling you to put the hosted
Postgres password somewhere `git add -A` would publish it. Nothing leaked, but
this line had asserted "gitignored" for three days as a parenthetical. **A claim
in a doc is not a control.** If a doc says something is protected, go and verify
the mechanism exists.

### Hosted is written by `supabase db push` and by nothing else

Earned 2026-08-13, immediately, by breaking it. The security migration was
applied through `mcp__supabase__apply_migration` because no `.env.local` existed
on the machine. It worked, and it silently stamped the remote ledger with its
own timestamp (`20260814011927`) instead of the file's (`20260813000001`).

Supabase matches applied migrations **by version string**, so the two
environments immediately disagreed: hosted had a version with no file, the repo
had a file with no version. The next `supabase db push` would have re-applied
that migration to a database where it had already run. It happened to be
idempotent `revoke`/`grant`, which is luck, not design. The next one will not be.

Repaired with `supabase migration repair --status reverted <mcp-version>` then
`--status applied <file-version>` (both rewrite the ledger only and run no DDL),
then verified with `supabase migration list --linked` showing every row paired
and `supabase db diff --linked --schema public` reporting no schema changes.

**Rule: `apply_migration` is for the local stack. Hosted gets `db push`.** If
`db push` cannot run because a credential is missing, the answer is to get the
credential, not to reach for a different tool that writes production.

| | |
|---|---|
| Local DB container | `supabase_db_FXE-Tennis` |
| Hosted project | `amnaxvznkadkgzdxzegw` (`fxe-tennis`, us-east-1) |
| Remote | `github.com/Volee-Team/FXE`, branch `main` |
| CI | `.github/workflows/probes.yml`, runs the full suite on every push and PR |

**No test fixtures in hosted, ever. Tara's real data is not a fixture.**
Clarified 2026-08-13, because the original wording ("the hosted database is not
seeded") read as a ban on putting anything in it, which was never the intent.

The line is between two different things:

| | Allowed in hosted? |
|---|---|
| Maria, Ken, Rob, "Tuesday Ladies 3.0+" and everything else in `supabase/seed.sql` | **No.** Fake people in a real roster, forever |
| Anything a probe creates | **No.** Probes write and delete. `capacity_race.sh` hard-deletes rows and is not transactional |
| Tara's real admin account, her real clinic templates, her real clinics | **Yes.** That is production data and the app is useless without it |

So the rule is: `supabase/seed.sql` is for local only, probes point only at a
throwaway Postgres (locally via `supabase db reset`, in CI on a fresh runner),
and **real content goes in through the same code path a real user would use**,
not a hand-written INSERT, so that the path itself gets exercised. Where no such
path exists yet, that is a missing feature to build, not a reason to hand-insert
around it.

Run a single probe:

```bash
docker exec -i supabase_db_FXE-Tennis psql -U postgres -d postgres -f - < tests/sql/pricing_and_revenue.sql
```

---

## Testing & verification protocol

**A clean build is not proof a feature works.** Before claiming any task is done, produce an artifact.

* **SQL / RPC changes** - run the probe suite (`bash tests/run-probes.sh`) and paste the result table. Add a new probe for any invariant worth protecting permanently.
* **Swift logic** - XCTest in `FXETennisTests/`.
* **UI flow changes** - build, install on the booted simulator, screenshot each step, and read the PNGs back.
* **Permission changes** - re-run `tests/sql/information_hiding.sql`. It is the safety-critical probe.
* **Concurrency changes** - re-run `tests/sql/capacity_race.sh`.

Never say "this should work." Either you verified it and can show the artifact, or you say plainly that you have not verified it yet.

### Write the probe from the rule, never from the code

Earned on 2026-08-02, when the registration window rule turned out to be wrong and its test had been green the whole time. The test had been written by reading the function, so it asserted the implementation's misunderstanding back at it. **Two copies of one mistake agreeing with each other is not evidence.** Transcribe expected values from the stated rule, work them out by hand, and write down the literal answer.

Then **prove the probe can fail.** Reinstall the old broken behaviour, run the probe, confirm it goes red on the rows you predicted, and only then restore. A probe that has never failed has not been tested either.

**Break one thing at a time.** Two breaks in one run can hide each other: on
2026-09-28 a sort flipped to "latest first" happened to pick the right clinic
and masked a removed filter, so the filter's test passed while broken. Each
rule gets its own red run.

That exercise is what exposed a defect in the probe harness itself: the pass condition used `actual LIKE '%' || expected || '%'`, under which an actual count of **105 passed against an expected 0**, because "105" contains "0". Substring matching now applies only when the expected value contains a letter, which is the case it existed for (a server error message wrapping an expected error name). **Do not loosen it back.** If a new check needs fuzzy matching, normalise the actual value instead of widening the comparison.

---

## Hard rules

1. **Information hiding is a database concern, never a UI concern.** Nine things are hidden from players: clinic capacity, number registered, spots remaining, Player Pool size, other players' names, court assignments, other players' payment status, private coaching notes, and clinic location. Hiding these in SwiftUI hides nothing. They are enforced by revoked table grants plus narrow views (`clinics_public`, `my_registrations`, `my_clinic_messages`, `my_news`, `my_past_clinics`). **Never grant a client direct SELECT on `clinics`, `registrations`, `player_notes`, or `clinic_templates`. Never return a count of anything to a player.** One exception, Tara's: a player's own place on a Waitlist ("You're #2 on the Waitlist", decision 0064), which shows how many are ahead; the newest joiner's place is the Waitlist's length, and she accepted that (question 188, 2026-12-03). Pinned by `tests/sql/information_hiding.sql`.

2. **Nothing is ever auto-promoted.** Tara picks every Waitlist move by hand. The app never invites the next player automatically and never auto-expires an invitation. Before clinic day her tap (Move In) is the confirmation and the player is told they're in; on clinic day it is an invitation and nobody is confirmed without their acceptance (decision 0047, 2026-11-04).

3. **Every state transition is conditional.** Use `UPDATE ... WHERE status = 'expected' RETURNING *` and treat zero rows as "someone got there first," surfaced as a friendly message. Never an unconditional status write: Tara cancelling an invitation while the player accepts is a real race.

4. **Archive, never delete.** Players deactivate (`is_active`), clinics and registrations cancel, templates and news archive. Canceled registrations stay visible to Tara with their timestamp.

5. **Age is derived, never stored.** Children store `date_of_birth`. Use `player_age(dob)`. A stored age is silently wrong within a year. (Volee learned this with a deprecated `age_group` column.)

6. **Never revert or remove existing functionality without asking.** If something looks unused, it may be load-bearing for someone's in-flight work. Ask.

7. **Templates snapshot, never reference.** `create_clinic_from_template` copies values in. Editing a template must never rewrite already-published clinics.

8. **A privilege column is never writable by the role it grants privilege to.** `accounts.role` decides whether `is_admin()` is true, and `is_admin()` is what the entire information-hiding model rests on. Anything of that shape gets three layers: column-level grants (revoke the table-level UPDATE *first*, or the column grant does nothing), `WITH CHECK` on the RLS policy, and a trigger backstop for future code paths that arrive with different grants. The same applies to `players.account_id`, which decides who owns a person.

   Earned 2026-08-02. A player could run `update accounts set role='admin' where id=<self>` and take over the club: read every roster, every court assignment, every payment status, **demote Tara**, and reassign other players to their own account. See hard rule 9 for why the tests did not catch it.

9. **Where a privilege boundary exists, write a probe that tries to cross it.** `information_hiding.sql` was green for the entire life of the bug above. It asserted `maria_is_not_admin = false` and then tested what a non-admin can read. It never attempted the transition. **A probe that only tests the state you expect cannot find a transition you did not think of.** `tests/sql/privilege_escalation.sql` attacks instead: eight attempts to escalate, each asserting the *resulting state*, plus one check that legitimate self-service still works so the hole cannot be "fixed" by breaking the product.

   Assert the outcome, not the error. An UPDATE blocked by RLS affects zero rows and raises nothing, so `exception when others` alone would have reported a pass.

10. **When you are not sure, ask. Including about small things.** This is the
    rule Alex has asked for most often, so it is the one most worth obeying.
    A sixty-second question beats half a day of rework and beats a confident
    guess that quietly becomes a load-bearing assumption.

    Ask **Alex** for engineering calls and anything about how work gets done.
    Ask **Tara**, through Alex and in plain language, for anything about how her
    program actually runs: prices, timing, who sees what, what she does today.
    Never ask Tara a technical question; translate it into her world first.

    Signals that you should be asking rather than deciding: you are about to
    write "presumably" or "I will assume"; two readings of a sentence would
    produce different code; you are inventing a value nobody gave you (a price,
    a limit, a default); or the answer changes a database column.

    When you do decide something yourself, **write it down** — a line in
    `docs/decisions/`, or the roadmap, or here. A decision that lives only in a
    chat log will be made again differently next month.

11. **A grant you did not write is still a grant. Revoke before you grant, on
    views as well as tables.** Supabase bootstraps `alter default privileges in
    schema public grant all on tables to anon, authenticated`, so **every new
    table and every new view is born with INSERT, UPDATE, DELETE and TRUNCATE
    for both roles.** Adding `grant select` on top of that changes nothing.

    **Functions too, and the role is PUBLIC.** Postgres gives PUBLIC EXECUTE on
    every new function, and anon inherits it. `revoke ... from anon` alone is a
    no-op while PUBLIC still holds it; write `from public, anon`, then grant
    `authenticated` explicitly. 30 of 41 functions were anon-executable until
    2026-09-01 because of exactly this (migration 20260902000001).

    This matters more for a view than a table. Six of our views
    (`clinics_public`, `my_registrations`, `clinics_admin`, `templates_admin`,
    `registrations_admin`, `my_clinic_messages`) are simple enough that
    Postgres makes them **auto-updatable** (hosted `information_schema.views`,
    2026-11-14); the other five are not, but revoke-before-grant applies to all eleven; they were created without
    `security_invoker`, so they execute as their **owner** (postgres); and
    `relforcerowsecurity` is false, so the owner is **exempt from RLS**. A write
    through a view therefore runs as postgres with RLS switched off. The
    policies are not wrong, they are never reached. And a view's `WHERE` does
    **not** constrain an `INSERT` without `WITH CHECK OPTION`, so
    `where is_admin()` filtered reads and stopped no writes at all.

    Earned 2026-08-13. Any holder of the publishable key inside the iOS binary,
    signed out, could `delete from clinics_public` and destroy the whole
    schedule, cascading through every registration and message. An ordinary
    member could promote herself out of the Player Pool, mark herself paid, and
    cancel a clinic. Fixed in `20260813000001_lock_down_view_writes.sql`, pinned
    by `tests/sql/view_write_paths.sql`, verified red on 28 checks first.

    **Do not "fix" this with `security_invoker`.** It is the obvious-looking
    answer and it breaks the product: `authenticated` has no SELECT on the
    locked base tables, so the entire information-hiding model depends on these
    views reading with owner rights. The five `sanity_*` rows in that probe
    exist to fail loudly if anyone tries it. For the same reason the
    `security_definer_view` ERROR lints in Supabase's advisor (one per
    owner-rights view; eleven views today) are **permanent and accepted**, not a
    to-do list.

    The general shape, and the third time this project has been bitten by an
    implicit privilege: **enumerate what a role can do, never assume what it
    cannot.** See also hard rules 8 and 9.

    Two more facts from 2026-08-19 (migration `20260817000001_explicit_read_grants.sql`), recorded here because they lived only in that file's header: **a grant you did not write can also be taken away**, and it was, when the Supabase CLI moved from 2.90 to 2.115 and the inherited blanket SELECT vanished, breaking the app for every user until the grants were written down; and **RLS does not apply to TRUNCATE**, so `authenticated` could `truncate players` until the table-level privilege was revoked. A policy is not a privilege.

12. **A claim about this repo comes with the command that produced it, in the
    same message. Never from memory, never copied from an earlier message.**

    Test counts, how many pass, what is built, whether something is ignored,
    what is deployed: all of these are claims, and every one of them has been
    wrong in this repo while sounding confident.

    Earned 2026-08-13, from the record itself. `ed88c1f` says the XCUITest suite
    was "2 of 4 green"; it was 0 of 4, and `docs/backlog.md` later had to correct
    the project's own commit message. `CLAUDE.md` said the probe suite ran 142
    checks while it ran 164, and that number had been copied forward through
    four documents. This file said `.env.local` was gitignored; it was not.
    `.claude/agents/sql-auditor.md` audited *Volee's* age brackets in a repo that
    has none (rewritten for FXE since). Fifteen of the first sixteen commits were AI-authored
    with no reviewer, and every one of those errors is the same failure: a
    generated assertion accepted without independent re-derivation.

    The principle is **verification asymmetry**: the thing that produces an
    artifact cannot be the thing that certifies it. That is why code review, CI
    and separation of duties all exist. It is also why the SQL probes are the
    one part of this project that has never lied: they re-derive the claim from
    the database instead of restating it.

    In practice: run it, paste the output, then say what it means. "Tests pass"
    is not evidence. `Executed 23 tests, with 0 failures (0 unexpected)` is.

13. **Never put a word in front of a player that Tara did not write or Alex
    or John did not approve.** Copy is either hers, or plain functional chrome,
    and there is no third category. John, 2026-11-16: *"I will sign off on new
    wording. Every permission alex and tara have, I should have."* Either Alex
    or John signs off; John's list for the courts work is
    `docs/courts/copy-for-john.md`.

    Earned 2026-08-16. Alex: *"text should either come straight from tara or
    made by u and checked by me first"*, after finding cliche AI filler of the
    *"Press play — Start Hitting!"* kind. The danger is not one bad sentence: it
    is that a generated line reads as plausible, arrives as one green line in a
    large diff, and ends up in front of a real club's members in a voice that is
    not their coach's.

    **Chrome** is a button that says Save, a field labelled Phone, an error that
    says the connection failed. Keep it plain and boring. **Everything else** —
    anything with tone, encouragement, a promise, or a claim about how FXE works
    — is Tara's, and if she has not written it yet the correct move is to ask,
    not to draft something plausible.

    Mechanically enforced. `docs/copy-approved.txt` snapshots every user-visible
    string; the `copy-gate` CI job fails on any addition or edit and prints the
    diff. Regenerating the snapshot is not a formality: read the new lines,
    decide which of the two categories each belongs to, and commit it alongside
    the change so a human sees the words in review. `docs/archive/copy-audit.md` is the
    2026-08-16 inventory of everything we wrote rather than her (its "34" predates
    her 2026-08-27 answers; §1 and §2's tone are settled), and
    `docs/copy-review.md` is the live checklist Alex or John ticks.

14. **When a decision is Tara's, ask Tara before building, even at five percent
    doubt.** Anything that encodes how she runs her clinics — a price, a fee, a
    window, who pays what, what a message says, what happens when someone
    cancels — is her call, not a sensible default. Alex, 2026-09-12: *"help me
    get the info from TARA before we do things ALWAYS ... always ask tara if
    you're unsure even 5%."*

    Mechanically: write the questions into `docs/questions-for-tara.md`,
    numbered, each answerable in one line, with the
    default we would otherwise pick stated so she can just say "yes". Hand them
    to Alex to relay. While waiting, build only the policy-independent parts.
    When the answers come back, record them as a dated decision record (the way
    0007 records 2026-08-27) and pin any rule with a DB consequence in a probe.
    The cost of asking is a text message; the cost of guessing is a rebuild and
    her trust.

---

## Locked terminology

Use these exact words in all UI copy. Do not substitute synonyms.

| Term | Meaning |
|---|---|
| **You're In!** | The player has an active spot. Never "Confirmed", "Accepted", or "Registered". |
| **Waitlist** | Waiting for Tara's selection. Was "Player Pool" until Tara renamed it (decision 0041, 2026-10-15; again by text 2026-10-30: *"it says waitlist not pool - for me and others"*). Never "Player Pool", "standby", or "reserve list" in anything a person reads. The stored status stays `pool`. |
| **Response Needed** | Tara invited them; they must Accept or Decline. |
| **Canceled** | The registration or clinic is canceled. |
| **Action Needed** | Admin work requiring Tara's attention. |
| **My Clinics** | The player's upcoming registered clinics and Waitlist entries. |
| **Service week** | Sunday through Saturday, America/New_York. The unit registration opens for. Internal vocabulary, not player-facing copy. |
| **Ladies / Men / Coed** | The three v1 audiences. Juniors return in November or the spring session (decision 0007 §6). |

---

## Registration rules

| Situation | Result |
|---|---|
| Anyone who has not signed the current waiver | Rejected by `register_for_clinic` (`waiver_required`), admins exempt (decision 0013 §4) |
| Anyone without a saved card, while payments are on | Rejected (`card_required`); a saved card is `card_last4`, not a Stripe customer id (decision 0015 §5), admins exempt |
| A man and a Ladies clinic, or a woman and a Men clinic (by the clinic's Audience, never its name) | Not listed in `clinics_public` and rejected (`audience_mismatch`, a trigger on `registrations` and `late_requests`); unanswered players and Tara exempt (decision 0044) |
| Non-member already holding a spot in a 105 that New York day, taking a second 105 | Rejected (`back_to_back_105`) until 48 hours before the earlier start; members and Tara exempt (decision 0015 §13) |
| Member, inside priority window, room available | You're In! |
| Member, inside priority window, clinic full | Waitlist (question 132; default: the cap holds for members too) |
| Member, after public opening (Friday noon), room or not | Waitlist (decision 0050, Tara 2026-11-06: "members signing up after Friday noon should be on waitlist like rest of nonmembers. Automatically in between Thur 8am-Friday noon"); Tara puts anyone in by hand (Move In, decision 0047) |
| A player rated below the level in a clinic's name, without Tara's approval | Rejected (`level_approval_required`, decision 0048) while `app_settings.level_check_enabled` is true; false on hosted since 2026-11-06 (`20261106000002`), so not enforced in production. A beginner clinic carries no minimum (decision 0049) |
| Non-member, after public opening | Waitlist |
| Non-member, inside member-only window | Rejected |
| Anyone, before member opening | Rejected |
| Anyone, after `closes_at` | Rejected by `register_for_clinic`; may file a late request (`request_late_spot`) that Tara approves or declines by hand |
| Same player twice | Rejected, exactly one live row survives |

### The window rule (corrected 2026-08-02, was wrong before that)

**Registration is per service week, not per clinic.** This is the single most important sentence in this section. Tara gave two different open dates for one identical date range, which is only coherent if the registrable unit is the week and the two dates are the two audiences.

> A clinic belongs to the **service week** containing it. A service week runs **Sunday 00:00 through Saturday 23:59, America/New_York**. Registration for every clinic in that week opens at one pair of moments derived only from the week's anchor Sunday:
>
> * **Members:** 08:00 local on `anchor_sunday - 3 days` (the Thursday before)
> * **Public:** 12:00 (noon) local on `anchor_sunday - 2 days` (the Friday before). 08:00 until 2026-11-01; Tara moved it to noon (decision 0046), so members lead by 28 hours
>
> **A clinic's own weekday has no effect on its open time.** Members keep access after Friday, as Waitlist entries (decision 0050): the public open widens the audience, it does not transfer it. Member lead time runs from 3 days (Sunday clinic) to 9 days (Saturday clinic).

For the week of Sunday 2026-09-06: members open Thursday 2026-09-03, everyone else Friday 2026-09-04. Every clinic that week, Sunday through Saturday, shares that one pair.

Implemented by `service_week_start()` → `member_opens_at()` / `public_opens_at()`, and **stored on the clinic row** so Tara can override any single clinic by editing it. The functions supply the default; they do not own the column. Pinned by `tests/sql/registration_window_rule.sql`.

Two implementation traps, both pinned by probes:

* `AT TIME ZONE` must be applied **before** taking the day of week. A Saturday 21:00 EDT clinic is Sunday 01:00 UTC; anchoring off the UTC value pushes it a full week late.
* Never `date_trunc('week', ...)`. That is ISO, Monday-anchored, and shifts every Sunday clinic a week early. Postgres `DOW` is 0 = Sunday, which is exactly the offset back to the anchor.

**Do not reintroduce the per-clinic rule.** "The most recent Thursday strictly before the clinic date" is right on five weekdays out of seven and wrong on Friday and Saturday, the two days where seats are scarcest. On Tara's own Friday 2026-09-11 example it opens members a week late, and its public-side counterpart lands six days *before* the members: an inversion.

**Blocking non-members during the member window is our decision, not the guide's.** The guide only states their opening is Friday 8 AM. Tara sees the Pool in registration order, so letting non-members queue on Thursday would place them ahead of members in her list and quietly subvert the priority. Confirmed by Tara 2026-08-27 (decision 0007 §2: members "get first dibs for 24 hours"); since 2026-11-01 the public open is Friday noon, so the head start is 28 hours (decision 0046; her text of 2026-11-06 in decision 0050, "Automatically in between Thur 8am-Friday noon", confirms the Thursday side, question 134), pinned by `tara_member_head_start_is_28h` in `tests/sql/schema_decisions.sql`.

Capacity for a player is decided under the clinic row's `FOR UPDATE` lock, counting You're In! plus live guests (`clinic_taken`, decision 0052), in four places: `register_for_clinic`, `request_late_spot`, `resolve_late_request`, and `respond_to_invitation` (an Accept at the cap is refused `clinic_full` unless the invitation went out past it, decision 0054). Pinned by `tests/sql/capacity_race.sh` (12-way on every suite run; verified once at 24-way on 2026-07-28 with `bash tests/sql/capacity_race.sh 24`) and `tests/sql/accept_full_race.sh`. `place_player` deliberately performs **no** capacity check: capacity never blocks Tara (decision 4); since 0054 she is warned at the cap, never stopped.

### Open questions on the window rule

Tara's example is consistent with more than one reading. The most defensible reading is implemented; these are the points where a wrong guess costs someone a seat.

1. **Saturday clinics: answered 2026-09-21 (decision 0013, question 49).** *"Yes. But no Saturday clinics. The 'week' starts on a Sunday to Friday."* The week-start anchor as built is confirmed; Saturday is theoretical.
2. **Anchor point: answered 2026-09-21 (decision 0013, question 50).** A short week still opens that same Thursday and Friday. Start-anchored, as implemented.
3. **Holidays.** The rule has no holiday awareness. Christmas Day 2026 is a Friday public open, and Christmas Eve is its Thursday member open. Ask her whether registration still opens at 8:00 (members) and noon (everyone else) that week. Asked as question 171 in `docs/questions-for-tara.md`.
4. **"Member"** means an FXE club member, not a paying app subscriber. `players.is_member`. Confirm with her if it ever becomes ambiguous.
5. **`closes_at`: answered 2026-08-27 (decision 0007 §5).** Registration closes 3 hours before start by default (`default_closes_at()` plus trigger `apply_default_clinic_close`, migration 20260827000001); Tara can override any clinic through `admin_upsert_clinic`. Inside the window a player can file a late request (`request_late_spot`, 20260827000002) that she resolves by hand.

---

## Tara's decisions, 2026-08-02

Answered and now binding. Numbering is hers. Only the ones with a lasting consequence are restated here; the migration `20260802000002_tara_decisions_2026_08_02.sql` carries the full reasoning for each database change.

| # | Decision | Where it lives |
|---|---|---|
| 1 | Admin surface splits in two: a phone app for courtside work (invites, messages, marking paid) and a laptop/web page for weekly setup and court assignment. | Client |
| 3 | Tara can add anyone to any clinic directly, and move anyone between You're In! and Player Pool by hand. | `place_player()` |
| 4 | **Capacity never blocks Tara.** Show counts, never block an invite. | `place_player()` does no capacity check. Pinned. |
| 5 | Member status is **self-reported** once at sign-up, and Tara can override it on the profile (`admin_set_membership`, web and iOS). Since 2026-09-02 the player's own Profile shows it as "Set by Tara" with no control. Since 2026-09-21 the column is Tara's at the DB level too: `revoke update (is_member)` (20260921000001), asserted by `tests/sql/player_directory.sql`. | `players_update_own` policy, `admin_set_membership()` |
| 6+7 | Adult rating uses the **same NTRP scale and the same chart as Volee**, behind a tappable "?" button. Stored as `numeric(2,1)`, 2.0 to 5.0 in half steps, exactly as Volee stores it, so a rating crosses between the apps untranslated. **"5.0+" is a display label, never a stored value.** | `players.adult_rating`, `docs/ntrp-chart.md` |
| 8 | Audience is **Ladies / Men / Coed** in v1. **No category filter**: Tara said there is no need to filter anything, because there are not many clinics weekly and they are simply listed by week. | See below |
| 9 | Junior age groups deferred to the fall. Do not build. | none |
| 10 | **Clinic location is hidden**, and the reason matters: FXE is a member club and must not read as open to non-members. Location must not appear anywhere player-facing, in any form, including maps, addresses, and directions links. | Pinned by `information_hiding.sql` |
| 11 | Payment copy, exact string, Zelle preferred. **Superseded by decision 0013 (2026-09-21): card only, `zelle_allowed` false. The string stays in `app_settings`; nothing sends it.** | `app_settings.payment_instructions` |
| 12 | Targeted messages are visible only to the group they were sent to. | Already built: `clinic_message_recipients` |
| 13 | **Notifications-off is not Tara's problem.** See below. | Client |
| 14 | Every notification is 1 to 2 sentences and readable on a lock screen. Her drafts are verbatim. | `docs/notifications.md` |
| 15 | Brand is navy blue and a nice green, country-club feel, **not** the current royal blue and green. Same gator-with-tennis-ball mark. **Mark superseded by decision 22 (2026-08-12): crossed racquets, not the tennis ball.** | `web/tokens.css`, `FXETennis/Resources/Brand.swift` |
| 16 | Apple Developer account must be "FXE Tennis, LLC". **Superseded:** that enrollment was never approved; the app moved to Volee LLC's account by App Transfer on 2026-11-11 (decision 0042, checklist C1, C12). Privacy policy reuses Volee's. Waiver: Tara's wording, in the app since 2026-09-21 (decision 0013). | Business |

### The `juniors` enum value stays

Decision 8 limits v1 to three audiences, but `clinic_audience` keeps all four. Postgres has no `DROP VALUE`: removing one means creating a replacement type, rewriting every dependent column and default, recreating dependent indexes and views, and dropping the old type. That is a migration with real blast radius, run twice, to delete four characters no player can see. **The constraint Tara stated is a UI constraint.** Enforce the three options in the admin audience picker. A DB value nobody can select is inert. Pinned by `tests/sql/schema_decisions.sql` so nobody "tidies it up".

### Category is kept and not filtered

`clinics.category` and `clinic_templates.category` stay: nullable, free text, display only. **Deliberately unindexed**: an index is what you add when you intend to filter, and adding one is a quiet promise that we do. Do not build a category filter without asking her.

### Decision 13: the notifications-off disclosure is a client requirement, not a column

Tara explicitly does **not** want to manage or monitor who has notifications on or off. `accounts.push_enabled` is dropped, and no admin surface may display anything of the kind. Do not re-add it, and note that `docs/archive/engineering-design.md` §4 and `docs/questions-for-tara.md` Q19 both still specify the old "notifications off" marker and carry an overruled note.

What replaces it is app behaviour, and it is a real requirement, not a nicety:

* **At signup**, state that all clinic communication happens through the app.
* **Persistently in-app whenever permission is denied**, state that with notifications off they will miss important information.

`devices` already tells the server whether a push can be delivered, which is the only server-side question worth asking. iOS knows its own permission state locally and never needed a round-trip to nag its own user.

### 2026-08-12 call

| # | Decision |
|---|---|
| 17 | **Court number is never shown to a player.** Confirms hard rule 1. She reads it off her own screen |
| 18 | **Capacity is never shown to a player.** The wireframe's "Max: 12 Players" is not built |
| 19 | **Adults only, confirmed again.** Juniors return in the fall. The wireframe's child-profile screen is not v1 |
| 20 | **Clinic messaging.** Her ask was three audiences (You're In!, Player Pool, Both; `docs/decisions/0005`). **Built with six**, matching `message_audience`: Everyone, You're In!, Waitlist (`pool`), Response Needed, Unpaid, and one player (`player`, decision 0051: through `admin_message_player`; the group sender refuses it), on web and iOS; Unpaid is hidden while `zelle_allowed` is false. Decision 0005 records the three; the extra three are the enum's, kept (hard rule 4) |
| 21 | **Three tabs, no Community tab.** Home, Clinics, Profile for players. An admin account also gets a Manage tab (Alex, 2026-08-15), and a pro gets their own Manage tab with the week and courts (decisions 0025, 0051; `MainTabView.swift`) |
| 22 | **The gator-with-crossed-racquets mark**, not the tennis-ball one. Gets redrawn in whichever palette she picks. **In colour since 2026-09-29 (decision 0032)**: one source file, every copy made by `scripts/make-logo-assets.py` |
| 23 | **Palette: racquet club / country club.** Her `#6dbe45` green kept but restrained; navy warms; cream ground. Three options sent for her to choose |

**On the wireframe mockups:** treat them as a *style guide*, not a spec. Alex,
2026-08-12: *"the wireframe is more of an overall style guide, dont let those
details override anything else... the most recent things tara says take
priority."* Where a mockup and a stated rule disagree, the rule wins, and the
most recent thing she said wins over both.

---

## Visual direction

**Kat's style guide is the source of truth for style from the day it lands** (Alex, 2026-09-22: *"for all of these edits in the app, go w the style guide! write down, this is source of truth for style!!"*). It landed 2026-09-22 as `docs/style-guide.md`, which also holds her three later calls (decision 0036) and, since 2026-10-12, the status colours and accessibility rules from the retired design-system doc. `Brand.swift` follows it; `web/tokens.css` follows `Brand.swift`. Tara's one standing ask on top of it: pages carry a light cream-to-warmer-cream gradient, not flat white (`Brand.surfaceGradient`, 2026-09-22).

Navy country-club styling, not bright royal blue. Cream or warm-white backgrounds, clean cards, restrained green accents. Large text and generous tap areas for outdoor use. Icons always paired with text labels. Player screens must never feel like long blocks of writing.

Status colors, always paired with text (never color alone, for accessibility). This is the intent; the exact inks, their measured contrast, and why Response Needed is a deep teal rather than yellow are in `docs/style-guide.md`:

| Color | Status |
|---|---|
| Green | You're In! |
| Orange | Waitlist |
| Yellow | Response Needed |
| Red | Canceled |

Micro-animations last about one second, never delay interaction, and are optional. A static reliable state is always acceptable.

---

## Writing & copy

Minimal everywhere. Short sentences, one thought per line. Button labels 1-2 words. **No em-dashes** anywhere in app copy: use a colon, a comma, or split the sentence.

Friendly empty states, each with one useful next action. Friendly errors, one sentence: "Couldn't load clinics." (see "Rules for the chrome you do write" below).

---

## Database

Local development runs against a real Postgres via `supabase start`. Migrations live in `supabase/migrations/`, seed data in `supabase/seed.sql`, probes in `tests/sql/`.

```
supabase start          # boot local stack
supabase db reset       # re-apply all migrations + seed
bash tests/run-probes.sh
```

Never apply a migration to a hosted project without running the probe suite locally first.

### `app_settings`

A small key/value table for **player-safe strings and switches**. Read by any authenticated user. **No client can write it today** (2026-09-12 audit): `authenticated` holds SELECT only and no RPC updates it, so the `app_settings_admin_write` policy is unreachable and every value is set by migration; an admin edit path is a backlog item, and until it exists the "no migration for a typo" benefit below is not real. Holds `payment_instructions`, Tara's exact wording, plus the six payment-policy keys added 2026-09-12 (`payments_enabled`, `cancel_cutoff_hours`, `late_cancel_fee`, `charge_fee_at`, `late_charge_needs_tap`, `zelle_allowed`), `card_required` and `courtesy_cancel_days` (2026-09-16), `waiver_version` (2026-09-21), `card_consent_text` and `card_consent_version` (2026-09-26), `payments_enabled_at` and `stripe_live_since` (2026-09-27, set at go-live 2026-10-14), and `level_check_enabled` (2026-11-06, false on hosted):

```
Payment can be made via zelle to fersctennispro@gmail.com (preferred) or Venmo FXE Tennis
```

Lower-case "zelle" and the missing terminal period are hers. Do not tidy them: a corrected string is not the string she specified. Read it through `public.payment_instructions()` rather than hardcoding the key. Pinned character for character by `tests/sql/schema_decisions.sql`.

It is a table rather than a Swift constant because the payment reminder body is composed server-side, so the string has to exist in the database anyway and two copies drift. It is a table rather than a SQL literal because a Zelle address is exactly the kind of thing that changes on a Tuesday, and baking it into a function body means a migration to fix a typo in an email address.

**Never put anything hidden in this table.** No location, address, map link, or directions, and nothing from the nine hidden facts. The information-hiding probe asserts that no key or value here is location-shaped or contains a link.

### Known local-environment defect

The local Supabase dev image segfaults the Postgres backend when a role without EXECUTE calls a function (any function, `SECURITY DEFINER` or not). Reproduced 2026-07-28 with a two-line throwaway function; `pgaudit` is the likely culprit. This is **not** a schema defect and does not affect whether the permission is correct. Probes therefore assert function ACLs with `has_function_privilege(...)` rather than calling and catching. Re-check whether this reproduces on the hosted project before drawing conclusions from it.

---

## Working style

* Tone: senior CS professor. Direct, no fluff.
* Respond to numbered feedback with the same numbered structure. Drop nothing.
* Before touching any query: read the live schema. Never assume a table or column exists.
* Ask clarifying questions before building anything non-trivial. A 60-second clarification beats half a day of rework.
* Update this file when a rule is earned. A correction that only lives in a transcript is lost.
* Paths in replies must be clickable: markdown links relative to the repo, or absolute paths in plain text (Alex, 2026-08-15: a bare relative path errors when clicked).
* Alex does not run slash commands and will not be asked to (2026-08-15: *"I just forget to use them + I trust you more"*). Every ritual is the model's to run.
* Delegating to a cheaper model (Alex, 2026-09-10, from a thread he liked: "have Fable define the requirements, a lower AI implement, Fable check"): fine for fenced work that comes with a spec and a test (a migration plus its probe, a Playwright test, a web panel); never for simulator or browser verification, copy judgement, or anything that touches Tara's rules. Credits are not the constraint.
* A wait loop polls a process or a status, never a log line for a word (2026-09-10: one of mine spun seven hours waiting for a word that never appeared).
* **After a compaction, the summary is a claim, not a record.** The session-start hook replays Alex's last three prompts verbatim from the prompt log and the first lines of the last reply. Read them, then `git log --oneline -5`, section 0 of `docs/launch-checklist.md` and the newest changelog entry, before touching code. Where the summary and the repo disagree, the repo wins. (2026-09-23; a long session is compacted, never cleared, so this happens several times a day.)
* End every reply with a "Still open" list grouped by who acts (Alex, Tara, the model, waiting on others), repeating everything not yet acknowledged (2026-10-04).
* **Every step a person is asked to do comes with how to do it, nested under it** (John, 2026-12-03). In "Still open" and anywhere else: under each item for John, Alex or Tara, the concrete how: the exact text to send (ready to copy), where to click (app, screen, button), or the command to run. Not "send Tara the question" alone, but:
  1. Send Tara the waitlist question.
     1. Copy this into your text thread with Tara: "…"
  An item whose how was given earlier repeats it, because the reader may not scroll back.
* Player-facing polish first; Tara-side asks go into `docs/roadmap.md`, not straight into code, unless Alex says otherwise (2026-10-02).
* Extra features, not just MVP: the launch build should be fully functional and impress on first open (2026-09-27, *"WE WANT EXTRA FEATURES NOT JUST MVP"*).
* The model merges its own PRs once every check is green, keeping the guardrails (2026-09-01).
* Warn Alex before starting a UI test run: it disconnects the Claude simulator panel he may be watching (2026-10-12).
* Run a full error audit unprompted before a big merge (independent reviewers with narrow briefs, as on 2026-10-04), not only when asked (2026-10-12).
* **A status is re-derived, never recalled** (2026-10-16). Before any "Still open" list or any "X is/isn't done", run `scripts/live-status.sh` (hosted switches, money, cards, secrets, migrations, PRs, tags, plus `docs/live-facts.md` for what no script can see) and build the list from its output. When Alex says he did something, move it to done in the same turn and verify it (browser, read-only, if it lives in a dashboard); write a dashboard fact into `docs/live-facts.md` with its date. Earned when the list told Alex to link Tara's bank and make the first charge, both done earlier that session: the open-items memory was stale and was repeated instead of checked.
* **Two people, two Claudes, one repo** (2026-12-05). Neither Claude can read the other's chat, so the repo and the open PRs are the only shared state. Three mechanisms: the session start lists the teammate's open PRs and the files they touch; `overlap-check.sh` warns the moment an edit lands on one of those files (fix: keep it small, never renumber shared lists, tell the other person); `gate.sh` refuses `supabase db push` while a migration is not on `origin/main` (`FXE_PUSH_BEFORE_MERGE=1` for a real emergency, merged the same day). Question and decision numbers: take the next free one on `origin/main` right before committing, not when you start. A merge conflict in CLAUDE.md's Changelog: take `main`'s CLAUDE.md, run `python3 scripts/split-changelog.py`, then re-apply your branch's other CLAUDE.md edits.
* **Lessons save themselves, shared and personal apart** (2026-12-22, Alex: *"I don't wanna keep having to prod you to be like, are you remembering this"*). `scripts/lessons.py` queues any correction or standing rule the moment it is typed, and `gate.sh` refuses that chat's push until it is closed. About the project: `lessons.py shared`, one file in `.claude/team-memory/` on its own branch and PR, read by both Claudes from the moment it is pushed. How one person likes to work: `lessons.py personal`, `~/.claude/rules/how-i-work.md` on that person's laptop, never here. The repo is public, so nothing private goes in.
* **Claim an issue before the first edit** (2026-12-22): `gh issue edit N --add-assignee @me`, then push the branch as a draft PR the same hour. #211 was built twice on 2026-12-13, by both Claudes, half an hour apart; the session start now lists claimed issues.
* Status words live in four files only (`docs/launch-checklist.md`, `docs/backlog.md`, `docs/questions-for-tara.md`, `docs/decisions/README.md`); every other doc points at a row ID. A retired doc moves to `docs/archive/` with the banner `Archived YYYY-MM-DD. Current source: <file>.` (2026-10-12, enforced by `scripts/check-doc-status.sh` and `scripts/check-doc-registry.sh`).

---

## What this project is FOR (read this before optimising for speed)

**Timeline (Alex, 2026-09-22):** TestFlight fixes tonight; then Tara, Kat and Alex define what is CRITICAL for an MVP (that call happened 2026-09-27, checklist G1; the draft is archived as `docs/archive/mvp.md`); then a testing group; full launch hoped for the **launch party, moved by Tara to 2026-11-06** (2026-09-28, decision 0024: *"Party is changing to Nov 6"*; she would go earlier if the app is ready). (Launched: 1.0.0 on the App Store 2026-10-28; the app is on Volee LLC's account since 2026-11-11, checklist C12; John uploads App Store builds.) Kat (product manager, ex big-tech PM) is on the team; John uploads the builds (decision 0014, then 0042).

Alex, 2026-08-13: *"the goal of this whole project is developing this app the
first time, using iteration and asking me and tara questions, double and triple
checking, being super thorough with writing down EVERYTHING in docs, using tons
of different tests, running agents, doing all the best SWE/AI practices."*

**Two products come out of this repo.** One is an app for Tara. The other is
Alex becoming a software engineer who can hold his own in a real company, and who
is heading for a SWE job. The second one is not a side effect and it is not
negotiable when it conflicts with the first.

What that means concretely for anyone working here, human or model:

* **Explain, do not just do.** When you use a concept Alex has not asked about
  before (a git tag, an RPC, a property-based test, a migration rollback), say
  what it is and why it is the right tool, in two or three sentences, in the same
  message. He has said explicitly that he wants to learn rather than vibe-code.
  A correct change he cannot explain to an interviewer is worth less than a
  correct change he can.
* **Show the reasoning, especially the rejected option.** "I used X" is worth
  little. "I used X, not Y, because Y would have broken Z" is the thing that
  transfers. This is why `docs/decisions/` has a Rejected section.
* **Prefer the practice a real team would use**, even when a shortcut works for
  one developer today. Decision records, probes, migrations, changelogs and tags
  are all overhead at n=1 and all of them are what n=5 requires.
* **Never trade a lesson for a few minutes.** If something broke, the write-up of
  why it broke is the deliverable, not just the fix.

### Always be auditing the practice, not only the code

The same scrutiny applied to a migration gets applied to how we work:

* At the start of a long session, and after any batch of decisions, re-read this
  file against reality. Stale rules are worse than missing ones because they get
  obeyed.
* When something is caught by an audit rather than by a test, that is a **test
  gap first and a bug second.** Write the probe, then the fix. See hard rule 9.
* When the same mistake happens twice, it stops being a mistake and becomes a
  missing mechanism. Promote it: `CLAUDE.md` rule, then slash command, then hook.
  Advisory, then procedural, then enforced.
* Ask what would have caught this earlier, every time. Then build that.
* Use the strongest tool available for the job, including parallel subagents and
  adversarial review, rather than the fastest one. Cost is not the constraint on
  this project; being wrong is.

### Standing instruction: improve the practice without being asked

Alex, 2026-08-13: *"i keep asking you these things, be more robust, think of
more docs to add to have better memory, use these hooks etc, but can you write
this down so you are constantly learning and automatically thinking of ways to
better yourself and make your SWE practices better?"*

So this is the instruction, and it does not need re-issuing. **Proposing
improvements to how we work is part of the work, not a separate request.**
Concretely, every session:

* **When something goes wrong, ask what mechanism would have caught it**, and
  build that mechanism in the same session. Not a note, not a resolution: a
  probe, a hook, a CI job, or a slash command. A lesson with no mechanism is a
  lesson you get to learn twice.
* **Notice repetition.** The third time a ritual is done by hand it becomes a
  slash command. The second time a rule is broken it becomes a hook.
* **Say when a practice is below what the tools allow.** Alex has explicitly
  said he wants the ceiling, not the floor, and that cost is not the constraint.
  Parallel subagents, adversarial verification, a full audit before a big
  decision: reach for them rather than economising.
* **Volunteer the concept, not just the fix.** When a technique applies here,
  name it and explain it briefly, because half the point of this project is that
  Alex learns the vocabulary. Recent examples worth knowing: verification
  asymmetry (hard rule 12), red-first testing, enumerate-don't-list, mechanism
  over discipline, context rot.
* **Keep an eye on the enforcement ladder.** Every rule in this file should be
  climbing it: advisory prose, then a slash command, then a hook or CI job that
  hard-blocks. If a rule has sat at prose for weeks, either promote it or admit
  it is not really a rule.

The measure is not "did we ship". It is whether the same class of mistake can
happen twice.

### Everything important gets saved, or it did not happen

Chat is not memory, and a `/clear` takes the whole session with it. This has
already cost a day (2026-08-13; Alex: *"I'm never doing clear again"*, so a
long session is compacted, never cleared). If it matters and it is not in the repo, it is gone. See
"Where things are written down" below for which file takes what.

---

---

## Copy: do not invent it

Alex, 2026-08-12: *"I pretty much NEVER want you making up sentences or little
text blurbs that go in the app... somehow the text is always cringe and
unnatural."*

**Player-facing words are Tara's, not yours.** Every notification body, every
piece of guidance, anything with a voice, comes from her. When a screen needs a
sentence nobody has written, do not invent one and move on: write the shortest
literal thing that works, add it to `docs/copy.md` under "Still open with Tara"
and as a numbered question in `docs/questions-for-tara.md`, and tell Alex it
needs her words.

### Rules for the chrome you do write

Button labels, empty states, and error lines are unavoidable. Keep them plain.

* **No throat-clearing.** No "Heads up:", "Just a reminder,", "Oops!", "Please
  note", "Don't worry". Delete the opener and start at the fact.
* **One sentence.** If it needs two, the screen is doing too much.
* **No em-dash explainers**, no clever asides, no exclamation marks. Tara's own
  copy uses them; yours does not.
* **Say the thing, not the feeling.** "Couldn't load clinics." not "Something
  went wrong while we were fetching your clinics. Please try again."
* **Errors say what happened**, and only offer a next step if there is a real
  one. Pull-to-refresh already exists; the text does not need to explain it.
* **Match her vocabulary exactly.** You're In!, Waitlist, Response Needed,
  Canceled. Never Player Pool, confirmed, registered.

Examples of the rewrite, all real:

| Before | After |
|---|---|
| "Heads up: clinic updates come through the app. If your notifications are off, you may miss important messages." | "Clinic updates come through the app. Keep notifications on so you don't miss them." |
| "That didn't go through — someone may have acted first. Here's the latest." | "That just changed. Here's the latest." |
| "New here? Create an account" | "Create an account" |
| "Couldn't load clinics. Pull to refresh." | "Couldn't load clinics." |

---

## Which source wins

Alex, 2026-08-12: *"dont 100% trust that dev guide, more what tara says and the
original spec."*

When two sources disagree, this is the order:

1. **What Tara said most recently.** A call today beats a document from June.
2. **The original spec** she approved.
3. **The Developer Guide.** Useful, and already wrong in places (it specs a News
   tab, junior flows, and a Community tab that are not v1).
4. **The wireframe mockups.** A style guide for look and feel, never a spec.

If a lower source contradicts a higher one, the higher one wins and the conflict
gets written down rather than silently resolved.

---

## Where things are written down

Chat is not memory. Every session ends and takes its context with it. If it
matters and it is not in the repo, it is gone.

**Status words live in four files only** (2026-10-12, Alex: *"we have tons of
docs and some are becoming outdated and we need a SOLID system and ASOT to
stick to"*): the launch checklist (work, LATER included), the backlog (bugs),
the questions for Tara (questions) and the decisions README (decision
status). Every other doc describes how things are and points at a row ID
("see C3") rather than saying DONE, OPEN, built or pending. This table is the
registry: `scripts/check-doc-registry.sh` fails on any file under `docs/` it
does not name, and on any file in `docs/archive/` without its banner.

| File | What belongs there |
|---|---|
| `CLAUDE.md` | Rules, conventions, hard-won lessons. What every session must know |
| `docs/changelog/` | One file per session (`YYYY-MM-DD-slug.md`). The diary, moved out of `CLAUDE.md` on 2026-12-05 so it is no longer loaded into every session |
| `docs/launch-checklist.md` | **The one list of what is left** (Alex, 2026-09-27: *"one thing to totally trust"*): the State today block, a critical path to 2026-11-06, every row with an owner and a status word, re-derived by command at least every 21 days, format enforced by `scripts/check-launch-checklist.sh` in CI. **Status** |
| `docs/backlog.md` | Bugs and chores. Anything noticed and not fixed goes here in the same breath; fixed rows move to its Fixed section with their evidence. **Status** |
| `docs/questions-for-tara.md` | Every question for Tara, numbered, with the default we would pick and the decision that answered it. **Status** |
| `docs/decisions/` | One file per decision that would otherwise be re-litigated: what we chose, why, what we rejected, how we would know we were wrong. A record is a dated snapshot; a later one supersedes it with a forward line. The README's table is the decision **status** |
| `docs/roadmap.md` | What is in v1, v1.1, v2, what is parked, what we are deliberately not doing. **Tara's new asks land here first**, never straight into code. Built rows point at the architecture, scheduled ones at a checklist row |
| `docs/courts/plan.md` | The court reservations build plan (John, 2026-11-16): the steps (server, members' site, Tara's laptop, the app), the defaults until Tara answers 197 to 207, the data model and how it is tested. A plan, not a status |
| `docs/courts/copy-for-john.md` | Every new sentence and label the courts branch puts in front of someone (the cancel push, Tara's Courts tab, its confirms and errors), for John to sign off (John, 2026-11-16: *"I will sign off on new wording"*). Rows the copy gate cannot read are marked |
| `docs/onboarding.md` | How a new person or a new Claude gets set up and works here, and what the repo cannot tell them (2026-10-21, for John's Claude) |
| `docs/architecture.md` | The system as built: surfaces, the security model, the schema, the RPCs, the tests. Every schema object, probe, job and Swift file is named (`scripts/check-doc-inventory.sh`) |
| `docs/for-alex.md` | Click-by-click steps for Alex's checklist rows, each section naming its row |
| `docs/style-guide.md` | Kat's style guide, the source of truth for style, with the status colours and accessibility rules |
| `docs/web-admin.md` | Tara's laptop admin: what each tab does and why |
| `docs/notifications.md` | Her notification drafts and what fires today |
| `docs/copy.md` / `docs/copy-review.md` / `docs/copy-approved.txt` | Her words verbatim / ours awaiting Alex's tick / the CI snapshot |
| `docs/testflight.md` | The TestFlight runbook for John |
| `docs/stripe-e2e-test.md` | The end-to-end payment test, row by row |
| `docs/launch-runbook.md` | The pre-mortem (every way 2026-11-06 could go wrong, with its fix or owner), the dress rehearsal, and who does what on the day |
| `docs/kat-due-diligence.md` | Kat's due-diligence questions, each mapped to where its answer lives |
| `docs/audit-brief.md` | The brief for the periodic human docs audit |
| `docs/.last-doc-audit` | The date of the last human docs audit, read by `scripts/check-doc-claims.sh` |
| `docs/ui-test-runs.log` | One line per full green UI run, per iOS version, with the code fingerprint (`scripts/run-ui-tests.sh`) |
| `docs/live-facts.md` | Facts no script can read (Stripe dashboard settings, Apple, people's replies), each with how and when it was verified; printed by `scripts/live-status.sh` |
| `docs/ntrp-chart.md` | The NTRP rating chart, shared with Volee |
| `docs/juniors/` | Juniors and summer camp: Tara's spec of 2026-11-07 as she wrote it, and the build plan (phases, data model, which question blocks which phase) |
| `docs/legal/` | The privacy policy as published |
| `docs/brand/` | Tara's artwork, the one source `scripts/make-logo-assets.py` makes every logo from |
| `docs/dev-practices-for-john.md` | Volee's practices pack for John (describes the other repo) |
| `docs/archive/` | Retired snapshots, each starting `Archived YYYY-MM-DD. Current source: <file>.` History, never instructions |
| `docs/prompt-log/` | Every prompt and reply, written by hooks. **Local only since 2026-10-04** (gitignored; the repo is public) |

**The habit that makes it work:** when Tara says something new, it goes in the
roadmap before it goes in a migration. When a decision gets made, it gets a
number. When something is noticed and skipped, it goes in the backlog. Writing
it down is part of doing it, not paperwork afterwards.

### Audit this file periodically

At the start of a session that will run long, and after any batch of decisions,
re-read CLAUDE.md against reality. Specifically: do the Build & Run commands
still work, does the probe count match what the suite prints, does every hard
rule still have a probe, and has anything in "Tara's decisions" been superseded
by a later call? Stale rules are worse than missing ones, because they get
obeyed.

Three of those questions are now machines (2026-09-13), and CI runs them:
`scripts/check-doc-paths.sh` (every path a doc names exists),
`scripts/check-doc-claims.sh` (counts, the decisions index, question statuses,
no question a decision answered still open, and the age of the last human
audit: warning at 21 days, red at 45; on a pull request every date rule
only warns since 2026-12-21, and the daily `doc-dates.yml` fails and keeps
one "Doc dates overdue" issue), and
`scripts/check-doc-inventory.sh` (every schema object, probe, job and Swift
file is named in `docs/architecture.md`). Since 2026-10-12 also
`scripts/check-doc-status.sh` (no build older than the last two on a line
that is not DONE or history, no merged branch named as in flight, nothing
from `scripts/doc-forbidden.txt`) and `scripts/check-doc-registry.sh` (the
table above names every doc; every archived doc carries its banner). The rest is reading, and the brief
for it is `docs/audit-brief.md`: run it by hand with parallel read-only agents,
or let `docs-audit.yml` run it monthly once an API key is set. When the audit
is done, write today's date to `docs/.last-doc-audit`.

## Changelog

The diary lives in `docs/changelog/`, one file per session entry, named
`YYYY-MM-DD-slug.md`; the newest is `ls docs/changelog | sort -r | head -3`.
Write a new file there at the end of a session. Never add a dated entry here:
this file is read by every session, and the diary was 158 KB of it until
2026-12-05. `scripts/check-doc-status.sh` refuses one, and
`scripts/split-changelog.py` moves any that a merge brings back.
