-- 20261228000013_tara_fixes_a_child.sql
--
-- Found on 2026-12-28 while trying to break the app.
--
-- 1. Nobody could fix a child's birthday or name once the junior waiver was
--    signed. The parent is told "Only Tara can change this child's name or
--    birthday now." (decision 0061, M3), and Tara had nothing to do it with.
--    A child added that day had a birthday two months back, was signed, and
--    so was outside every program's ages with no way out.
--    admin_update_child is her way; the laptop's Players list has the button.
--    The signature keeps the name and birthday as signed (m3g), untouched.
-- 2. A year typed with two numbers on the website ("17") is the year 17, and
--    it was saved: a child 2,009 years old. A birthday more than 100 years
--    back is refused like one in the future, for the parent and for Tara.
--    Still no other age limit (decision 0061 §3).
--
-- Undo: drop function admin_update_child, and both functions below from
-- 20261118000002.

create or replace function public.add_my_child(p_first_name text, p_last_name text, p_date_of_birth date)
returns table (id uuid, first_name text, last_name text, date_of_birth date)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_first text := left(btrim(coalesce(p_first_name, '')), 60);
  v_last  text := left(btrim(coalesce(p_last_name, '')), 60);
  v_id    uuid;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if v_first = '' or v_last = '' then
    raise exception 'name_required' using errcode = 'P0001';
  end if;
  if p_date_of_birth is null or p_date_of_birth > current_date
     or p_date_of_birth < current_date - interval '100 years' then
    raise exception 'invalid_birthday' using errcode = '22023';
  end if;
  -- Locks the account, so two taps on Add cannot make two copies, nor an
  -- eleventh child.
  perform 1 from public.accounts a
   where a.id = auth.uid() and a.deleted_at is null
   for update;
  if not found then
    raise exception 'account_not_found' using errcode = 'P0002';
  end if;
  -- L9: decision 0061's default, John's to change.
  if (select count(*) from public.players p
       where p.account_id = auth.uid() and p.kind = 'junior' and p.is_active) >= 10 then
    raise exception 'too_many_children' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.players p
              where p.account_id = auth.uid() and p.kind = 'junior' and p.is_active
                and lower(p.first_name) = lower(v_first) and lower(p.last_name) = lower(v_last)
                and p.date_of_birth = p_date_of_birth) then
    raise exception 'child_exists' using errcode = 'P0001';
  end if;

  insert into public.players (account_id, kind, first_name, last_name, date_of_birth)
  values (auth.uid(), 'junior', v_first, v_last, p_date_of_birth)
  returning players.id into v_id;

  update public.accounts a set account_type = 'both'
   where a.id = auth.uid() and a.account_type = 'adult';

  return query select p.id, p.first_name, p.last_name, p.date_of_birth
                 from public.players p where p.id = v_id;
end;
$$;

create or replace function public.update_my_child(p_child uuid, p_first_name text, p_last_name text, p_date_of_birth date)
returns table (id uuid, first_name text, last_name text, date_of_birth date)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_first text := left(btrim(coalesce(p_first_name, '')), 60);
  v_last  text := left(btrim(coalesce(p_last_name, '')), 60);
  v_old   public.players;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform 1 from public.accounts a where a.id = auth.uid() for update;
  select * into v_old from public.players p
   where p.id = p_child and p.account_id = auth.uid() and p.kind = 'junior' and p.is_active
   for update;
  if not found then
    raise exception 'not_your_child' using errcode = '42501';
  end if;
  if v_first = '' or v_last = '' then
    raise exception 'name_required' using errcode = 'P0001';
  end if;
  if p_date_of_birth is null or p_date_of_birth > current_date
     or p_date_of_birth < current_date - interval '100 years' then
    raise exception 'invalid_birthday' using errcode = '22023';
  end if;
  -- M3: once Tara has decided a program for this child, or a waiver has
  -- been signed for them, who the child is stays as it was: Tara corrects it.
  if (v_first, v_last, p_date_of_birth) is distinct from (v_old.first_name, v_old.last_name, v_old.date_of_birth)
     and (exists (select 1 from public.program_approvals a
                   where a.player_id = p_child and a.status in ('approved', 'declined'))
          or exists (select 1 from public.junior_waiver_acceptances w where w.player_id = p_child)) then
    raise exception 'child_locked' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.players p
              where p.account_id = auth.uid() and p.kind = 'junior' and p.is_active
                and p.id <> p_child
                and lower(p.first_name) = lower(v_first) and lower(p.last_name) = lower(v_last)
                and p.date_of_birth = p_date_of_birth) then
    raise exception 'child_exists' using errcode = 'P0001';
  end if;

  update public.players p
     set first_name = v_first, last_name = v_last, date_of_birth = p_date_of_birth
   where p.id = p_child;

  return query select p.id, p.first_name, p.last_name, p.date_of_birth
                 from public.players p where p.id = p_child;
end;
$$;

create or replace function public.admin_update_child(p_child uuid, p_first_name text, p_last_name text, p_date_of_birth date)
returns table (id uuid, first_name text, last_name text, date_of_birth date)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_first text := left(btrim(coalesce(p_first_name, '')), 60);
  v_last  text := left(btrim(coalesce(p_last_name, '')), 60);
  v_old   public.players;
  v_account uuid;
begin
  perform public.require_admin();
  -- The parent's account first, then the child, in update_my_child's order:
  -- a parent adding or editing a child and Tara wait for each other, so the
  -- child_exists check below cannot miss one that is not committed yet.
  select p.account_id into v_account from public.players p
   where p.id = p_child and p.kind = 'junior' and p.is_active;
  perform 1 from public.accounts a where a.id = v_account for update;
  select * into v_old from public.players p
   where p.id = p_child and p.kind = 'junior' and p.is_active and p.account_id = v_account
   for update;
  if not found then
    raise exception 'child_not_found' using errcode = 'P0002';
  end if;
  if v_first = '' or v_last = '' then
    raise exception 'name_required' using errcode = 'P0001';
  end if;
  if p_date_of_birth is null or p_date_of_birth > current_date
     or p_date_of_birth < current_date - interval '100 years' then
    raise exception 'invalid_birthday' using errcode = '22023';
  end if;
  if exists (select 1 from public.players p
              where p.account_id = v_old.account_id and p.kind = 'junior' and p.is_active
                and p.id <> p_child
                and lower(p.first_name) = lower(v_first) and lower(p.last_name) = lower(v_last)
                and p.date_of_birth = p_date_of_birth) then
    raise exception 'child_exists' using errcode = 'P0001';
  end if;

  update public.players p
     set first_name = v_first, last_name = v_last, date_of_birth = p_date_of_birth
   where p.id = p_child;

  return query select p.id, p.first_name, p.last_name, p.date_of_birth
                 from public.players p where p.id = p_child;
end;
$$;
comment on function public.admin_update_child(uuid, text, text, date) is
  'Admin-only. Tara corrects a child''s name or birthday, also after the '
  'waiver is signed, when the parent cannot (child_locked, decision 0061).';
revoke all on function public.admin_update_child(uuid, text, text, date) from public, anon;
grant execute on function public.admin_update_child(uuid, text, text, date) to authenticated;
