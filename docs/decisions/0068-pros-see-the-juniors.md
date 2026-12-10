# 0068. Pros see the juniors' week and mark Came / No-show (2026-12-09)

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
   coming. Declined dates are not shown.
2. **Came / No-show on today's class, once it has started**
   (`pro_set_junior_no_show`), as a pro marks today's clinic. A session
   child's mark is a row in `junior_session_no_shows` (no row means Came); a
   drop-in's is `junior_dropins.no_show`, the column Tara's own mark writes.
3. **Pros never touch money** (spec 05, "Only Tara controls money"). No
   price, paid flag or fee state reaches a pro. A drop-in no-show is billed
   the same as attending (spec 02), so the mark changes no amount; once Tara
   has charged a drop-in, a pro's mark is refused (`clinic_locked`, "Only
   Tara can change this."), as for a charged clinic.
4. **Tara is not a pro.** `pro_junior_week` asks `is_pro()`, like
   `pro_week`; she has her own rosters.

## Rejected

- **One attendance table for sessions and drop-ins.** Drop-ins already carry
  `no_show`, read by Tara's laptop and her charge; a second copy would be
  two sources for one fact.
- **Showing Elite-day children in the same change.** A child on a juniors
  clinic is hidden by five guards that move together (`pro_week`,
  `pro_today`, the rounds, the courts, the clinic no-show), each pinned by
  `pro_role` r10. Half of them moved would show a child the pro cannot mark.

## How we would know we were wrong

A pro asks Tara for a parent's number, or marks a child on the wrong day,
or Tara sees a pro's mark change what a family pays.
