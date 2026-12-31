-- Nobody becomes an admin by signing up.
--
-- bootstrap_first_admin (20260828000001) made one typed-in email, Tara's, an
-- admin the moment an account was created with it, in every database built from
-- these migrations. Its work is done here: Tara has been in since the launch.
-- Left standing, it is a way in. Another club's copy (decision 0074) would make
-- Tara its admin. And sign-up asks nobody to prove an address (decision 0011),
-- so if that account were ever deleted, whoever typed the address next was an
-- admin.
--
-- The same is true of any email a setting could name, so no setting replaces
-- it. A new club's coach signs up, says they are in, and is made an admin by
-- account id (clubs/README.md), as John was (20261211000006).
--
-- FXE: no account changes. If an admin ever deletes their account and signs up
-- again, they come back as a member until that step is done for them.
--
-- Undo: a new migration with the function and trigger from 20260828000001.

drop trigger if exists bootstrap_first_admin on public.accounts;
drop function if exists public.bootstrap_first_admin();
