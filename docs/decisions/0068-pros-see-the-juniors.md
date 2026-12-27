# 0068. Pros see the juniors' week and mark Came / No-show (2026-12-09)

**Point 5 overtaken (forward note added 2026-12-23):** Tara's laptop roster lists a session child's No-show dates since `20261211000002` (launch checklist J11).

Juniors phase 3, part 1. Amends decision 0061 (no child for a pro until
phase 3) for the session classes; Elite days follow in their own change
(launch checklist J10).

## Decision

1. **A pro's Manage tab lists each session class today and the six days
   after**, beside the clinics, from `pro_junior_week()`. Tara's spec,
   section 05: "Pros can see child names, ages and parent contact
   information; mark Came / No-show; see reported absences and
   cancellations ... Keep pending requests separate from confirmed
   attendees." Each child shows age, Session or Drop-In, Can't Attend when
   the parent reported it, and the parent's phone with Text and Call.
   Requested and Canceled drop-ins are listed apart, under the children
   coming. Declined dates are not shown, nor a request the parent took back
   before Tara answered, nor a canceled drop-in once the child is on that
   class again.
2. **Came / No-show on today's class, once it has started**
   (`pro_set_junior_no_show`), as a pro marks today's clinic. A session
   child's mark is a row in `junior_session_no_shows`, kept with its flag
   when set back to Came, with the last pro to set it (hard rule 4; no row
   means Came); a drop-in's is `junior_dropins.no_show`, the column Tara's
   own mark writes. A refusal about a row the pro may not mark is one word,
   `not_today`, as `pro_assign_court`'s are.
3. **Pros never touch money** (spec 05, "Only Tara controls money"). No
   price, paid flag or fee state reaches a pro. A drop-in no-show is billed
   the same as attending (spec 02), so the mark changes no amount. Once Tara
   has charged any drop-in on a class, every pro mark on that class is
   refused alike (`clinic_locked`, "Only Tara can change this."), as a
   charged clinic is: a lock on the charged row alone would tell a pro which
   family paid (the sql-auditor's finding, 2026-12-09).
5. **Tara does not see a session child's no-show yet.** Her roster lists
   Can't Attend, not the pros' marks (launch checklist J11).
4. **Tara is not a pro.** `pro_junior_week` asks `is_pro()`, like
   `pro_week`; she has her own rosters.

## Rejected

- **Locking only the charged drop-in.** It reveals who was charged.
- **Deleting the row when a pro sets Came back.** Hard rule 4.
- **One attendance table for sessions and drop-ins.** Drop-ins already carry
  `no_show`, read by Tara's laptop and her charge; a second copy would be
  two sources for one fact.
- **Showing Elite-day children in the same change.** A child on a juniors
  clinic is hidden by five guards that move together (`pro_week`,
  `pro_today`, the rounds, the courts, the clinic no-show), each pinned by
  `pro_role` r10. Half of them moved would show a child the pro cannot mark.
  Done on its own on 2026-12-11 (`20261211000001`, launch checklist J10):
  all five moved at once.

## How we would know we were wrong

A pro asks Tara for a parent's number, or marks a child on the wrong day,
or Tara sees a pro's mark change what a family pays.
