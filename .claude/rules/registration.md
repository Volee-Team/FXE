---
paths:
  - "**/supabase/**"
  - "**/tests/**"
  - "**/web/**"
  - "**/FXETennis/**"
---

# Who gets in, and when sign-up opens

Moved out of `CLAUDE.md` on 2026-12-23, word for word.

## Registration rules

| Situation | Result |
|---|---|
| Anyone who has not signed the current waiver | Rejected by `register_for_clinic` (`waiver_required`), admins exempt (decision 0013 §4) |
| Anyone without a saved card, while payments are on | Rejected (`card_required`); a saved card is `card_last4`, not a Stripe customer id (decision 0015 §5), admins exempt |
| A man and a Ladies clinic, or a woman and a Men clinic (by the clinic's Audience, never its name) | Not listed in `clinics_public` and rejected (`audience_mismatch`, a trigger on `registrations` and `late_requests`); unanswered players and Tara exempt (decision 0044) |
| Non-member already holding a spot in a 105 that New York day, taking a second 105 | Rejected (`back_to_back_105`) until 48 hours before the earlier start; members and Tara exempt (decision 0015 §13). Only while `app_settings.double_105_rule_enabled` is true; false on hosted since 2026-11-25 (`20261125000001`, Tara: she decides who does both), so not enforced in production |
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

Capacity for a player is decided under the clinic row's `FOR UPDATE` lock, counting You're In! plus live guests (`clinic_taken`, decision 0052), in four places: `register_for_clinic`, `request_late_spot`, `resolve_late_request` (Tara is told it is full and may put the player in anyway, `p_even_if_full`, decision 0072), and `respond_to_invitation` (an Accept at the cap is refused `clinic_full` unless the invitation went out past it, decision 0054). Pinned by `tests/sql/capacity_race.sh` (12-way on every suite run; verified once at 24-way on 2026-07-28 with `bash tests/sql/capacity_race.sh 24`) and `tests/sql/accept_full_race.sh`. `place_player` deliberately performs **no** capacity check: capacity never blocks Tara (decision 4); since 0054 she is warned at the cap, never stopped.

### Open questions on the window rule

Tara's example is consistent with more than one reading. The most defensible reading is implemented; these are the points where a wrong guess costs someone a seat.

1. **Saturday clinics: answered 2026-09-21 (decision 0013, question 49).** *"Yes. But no Saturday clinics. The 'week' starts on a Sunday to Friday."* The week-start anchor as built is confirmed; Saturday is theoretical.
2. **Anchor point: answered 2026-09-21 (decision 0013, question 50).** A short week still opens that same Thursday and Friday. Start-anchored, as implemented.
3. **Holidays.** The rule has no holiday awareness. Christmas Day 2026 is a Friday public open, and Christmas Eve is its Thursday member open. Ask her whether registration still opens at 8:00 (members) and noon (everyone else) that week. Asked as question 171 in `docs/questions-for-tara.md`.
4. **"Member"** means an FXE club member, not a paying app subscriber. `players.is_member`. Confirm with her if it ever becomes ambiguous.
5. **`closes_at`: answered 2026-08-27 (decision 0007 §5).** Registration closes 3 hours before start by default (`default_closes_at()` plus trigger `apply_default_clinic_close`, migration 20260827000001); Tara can override any clinic through `admin_upsert_clinic`. Inside the window a player can file a late request (`request_late_spot`, 20260827000002) that she resolves by hand.
