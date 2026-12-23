# 2026-12-22: a private note that did not load is never saved over

Audit 2026-12-21, S3. On Tara's phone, a player's page read the private note
and, when the read failed, showed an empty box. Save deletes a note saved
empty, or replaced the old one with whatever she had typed.

`PrivateNoteDraft` now holds what the server has, nil until it was read. No
box and no Save button until then; "Couldn't load the note." and Try again
instead. A read that lands late no longer replaces typing, and words typed
while a save is on its way stay unsaved. The laptop already refused to open
the box on a failed read.

Tests: `PrivateNoteDraftTests` (5).
