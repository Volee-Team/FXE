---
paths:
  - "**/supabase/**"
  - "**/web/**"
  - "**/FXETennis/**"
---

# What Tara decided in August 2026

Moved out of `CLAUDE.md` on 2026-12-23, word for word. Later decisions are in
`docs/decisions/`; the newest wins.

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
