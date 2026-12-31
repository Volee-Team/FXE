-- The first admin comes from a setting, used once, not from an email in code.
--
-- bootstrap_first_admin (20260828000001) made one typed-in email, Tara's, an
-- admin in every database built from these migrations. Another club's copy
-- (decision 0074) would have handed Tara the keys and its own coach none. And
-- it never expired: if that account were deleted, whoever signed up next with
-- the address would have been an admin.
--
-- Now: admin_settings.first_admin_email, which no client can read or write. The
-- account created with that email becomes an admin and the setting is deleted in
-- the same transaction. No setting, no promotion.
--
-- FXE: nothing to set. Tara and John are admins already, and this only looks at
-- accounts being created. If one of them ever deletes their account and signs up
-- again, put their email in the setting first.
-- A new club, once, just before its coach signs up:
--   insert into public.admin_settings (key, value) values ('first_admin_email', '<email>');
--
-- Undo: a new migration with the body from 20260828000001. No row is changed.

-- security definer: admin_settings has no client grant, and whoever creates an
-- account must not need one.
create or replace function public.bootstrap_first_admin()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  delete from public.admin_settings
   where key = 'first_admin_email'
     and btrim(value) <> ''
     and lower(btrim(value)) = lower(btrim(new.email));
  if found then
    new.role := 'admin';
  end if;
  return new;
end;
$$;

revoke all on function public.bootstrap_first_admin() from public, anon, authenticated;
