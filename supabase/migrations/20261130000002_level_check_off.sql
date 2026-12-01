-- 20261130000002_level_check_off.sql — decision 0048, switched off again.
--
-- 20261127000002 turned the level check back on (John, 2026-11-27, Tara's
-- next-update note: "only 4.0's or higher get in to 4.0+ clinic"). Tara,
-- relayed by John, 2026-11-30: she wants it taken off again. Same switch as
-- 20261106000002: while it is 'false', guard_clinic_level lets every
-- registration and late request through and the clinic lists show no level.
-- Approvals she has given are kept and count again when it is back on.

update public.app_settings set value = 'false' where key = 'level_check_enabled';
