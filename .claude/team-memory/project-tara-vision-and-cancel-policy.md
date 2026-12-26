---
name: project-tara-vision-and-cancel-policy
description: "Tara's cancellation and payment policy checked 2026-12-26 (3-hour cutoff, full fee, no courtesy, card only, her tap charges) and her long-term vision (whole-club app, court reservations, white-label to other clubs)"
metadata: 
  node_type: memory
  type: project
  originSessionId: 9072dbe0-404d-42e8-9fee-5349a35247ad
  modified: 2026-09-21T19:02:37.796Z
---

Exact words are in the repo: `docs/decisions/0010`, `0012`, `0013` and `docs/roadmap.md` ("The dream, in Tara's words"). This file is the shape, not the source.

- **Cancellation (2026-09-21, decision 0013):** cutoff 3 hours before the clinic (same as the registration close). Inside it the cancel goes through, is late, and the full fee applies every time. **No courtesy** ("NOT DOING THIS ANYMORE"); the 90-day window is a setting at 0, kept so it is reversible. The note is optional. No-shows: full fee.
- **Money:** the card is the only way to pay ("Everyone using the app has to input a credit card"); Zelle/Venmo controls hidden behind `zelle_allowed = false`. Every attendee's card is charged after the clinic by **her tap** on that person's Charge button (decision 0037; "app does nothing automatically w payments"). Adult clinics are charged only after they end; a junior session by her tap any time after sign-up, a drop-in after class (decisions 0063, 0069). Refunds are on her laptop. Payments are on since 2026-10-14, so a saved card is required to register or accept; Tara and the pros are exempt (0040).
- **Final Updates (2026-09-26, decision 0015):** a card with a permission box ("I give permission for my card to be charged") is asked at Register or Accept, after the clinic list (decision 0041); consent kept 90 days after deletion; a "card on file" means a saved card, not a Stripe customer. Her rule against non-members holding two 105s the same day has been off since 2026-11-25 (*"let's allow them to register for both 105's"*), kept behind `double_105_rule_enabled`. Board report: members/non-members attended, collected, 10% of what was collected by card, before Stripe's fee, less refunds (question 73, decision 0040). Home lists your clinics then what is open to you; Zelle wording is gone.
- **Waiver:** her Adult Tennis Participation Waiver (Sept 2026) is signed in the app before the first spot; account deletion keeps history.
- **Courts:** the server and Tara's Courts tab are built and switched off (`courts_live` false, decision 0058). Members' screens are J12, the terms are J6, her open questions start at 197. The club still uses reservemycourt.com.
- **The dream:** everything on the app: pay for treats, a barcode at the pool entrance, merch, cabana bookings, "truly comprehensive", then white-label to other clubs.
- **Stripe:** live since 2026-10-14 (A9, A10); Tara owns the account (A7).

**Why:** These shape what the schema should grow into (club-level, not tennis-only) and what must never be hard-coded to FXE.

**How to apply:** Treat clinics as one product line of a club app; keep FXE-specific strings in settings; never reintroduce the courtesy or Zelle path without her word; courts follow decision 0058 and J12; do not build the pool, merch or cabanas until the terms are agreed (J6), but do not design them out.
