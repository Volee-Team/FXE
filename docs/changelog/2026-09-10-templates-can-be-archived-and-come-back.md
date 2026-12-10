# 2026-09-10

**2026-09-10** — **Templates can be archived, and come back.** `archived_at` had existed since 08-28 with nothing writing it; the only retirement was a delete (hard rule 4 says archive). `admin_set_template_archived` stamps once and restores; `templates_admin` now carries the column and no longer hides archived rows, so the web admin's new Templates card offers Archive, Show archived and Restore, and the picker lists only live ones. Probe `template_archive.sql`, 10 checks, red first. Browser suite: 10.
