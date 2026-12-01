-- 20261202000001_clinic_message_photos.sql
--
-- Tara, 2026-11-23: "able to add pictures to the message board for a
-- clinic." John approved it for the next app update, with these rules:
--
--   * A private bucket, clinic-photos: 1 MB per file, image/jpeg only (the
--     apps compress to about 1600 px JPEG before upload). Object names are
--     <clinic_id>/<random uuid>.jpg.
--   * Only Tara uploads or deletes. Nobody updates an object (no policy, so
--     RLS refuses it). anon gets nothing: every policy is TO authenticated.
--   * clinic_messages.photo_paths text[], default none, no limit on how
--     many (John, 2026-12-01).
--   * send_clinic_message gains p_photo_paths text[] default null (null or
--     empty is no photos). Every path must name an object in clinic-photos
--     under "<p_clinic>/" (photo_not_found), appear once in the array
--     (photo_duplicate) and be on no other message (photo_in_use). The
--     three-argument function is dropped,
--     so the call the 1.0.x apps and the website make (three named
--     arguments) resolves to this one with p_photo_paths null: two
--     overloads would make that call ambiguous (as cancel_clinic,
--     20261125000002).
--   * Reading a photo: Tara, or a signed-in account that sees a message
--     carrying it through my_clinic_messages, the same audience rule as the
--     board itself (can_read_clinic_photo). A photo uploaded and not yet
--     sent is Tara's alone. Pros are not given the board.
--   * my_clinic_messages appends photo_paths; its WHERE is unchanged.
--     Tara has no read path for a clinic's messages today (none exists in
--     any view or RPC), so there is nothing else to extend.
--   * Not built: removing old photos (retention is its own decision).
--
-- HOSTED PUSH: storage.objects and storage.buckets belong to
-- supabase_storage_admin, not postgres. This file only inserts a bucket row
-- and creates policies on storage.objects; it never alters either table.
-- Watch the `supabase db push` output for "must be owner of table objects":
-- if it appears, the push stops before the ledger is stamped and nothing
-- else in this file has run (one transaction). It applied as postgres on the
-- local stack (CLI 2.90.0, postgres 17.6.1.155).
--
-- Body of send_clinic_message copied from 20261130000004; only the lines
-- marked 20261202000001 differ. Pinned by tests/sql/clinic_photos.sql.

-- The bucket ---------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('clinic-photos', 'clinic-photos', false, 1048576, array['image/jpeg'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- The column ---------------------------------------------------------------
alter table public.clinic_messages
  add column photo_paths text[] not null default '{}';
comment on column public.clinic_messages.photo_paths is
  'Object names in the clinic-photos bucket (20261202000001).';

-- Sending --------------------------------------------------------------------
drop function if exists public.send_clinic_message(uuid, message_audience, text);

create or replace function public.send_clinic_message(p_clinic uuid, p_audience message_audience, p_body text,
                                                      p_photo_paths text[] default null)
 returns clinic_messages
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare m public.clinic_messages; r record;
  v_told uuid[] := '{}';  -- 20261130000004: accounts already told
  v_published boolean;    -- 20261130000004
  v_photos text[] := coalesce(p_photo_paths, '{}');  -- 20261202000001
  v_path   text;                                     -- 20261202000001
begin
  perform public.require_admin();
  if p_audience::text = 'player' then
    raise exception 'invalid_audience' using errcode = 'P0001';
  end if;

  -- 20261202000001: the photos. One lock for every send that carries a
  -- photo, so two sends naming the same object cannot both pass the
  -- photo_in_use check (only Tara sends, so it never waits in practice).
  if cardinality(v_photos) > 0 then
    -- A null names no object (and count(distinct) would skip it below).
    if array_position(v_photos, null) is not null then
      raise exception 'photo_not_found' using errcode = 'P0002';
    end if;
    if (select count(distinct x) from unnest(v_photos) x) <> cardinality(v_photos) then
      raise exception 'photo_duplicate' using errcode = 'P0001';
    end if;
    perform pg_advisory_xact_lock(hashtext('public.clinic_messages.photo_paths'));
    foreach v_path in array v_photos loop
      if v_path is null
         or not starts_with(v_path, p_clinic::text || '/')
         or not exists (select 1 from storage.objects o
                         where o.bucket_id = 'clinic-photos' and o.name = v_path) then
        raise exception 'photo_not_found' using errcode = 'P0002';
      end if;
    end loop;
    if exists (select 1 from public.clinic_messages cm where cm.photo_paths && v_photos) then
      raise exception 'photo_in_use' using errcode = 'P0001';
    end if;
  end if;

  insert into public.clinic_messages (clinic_id, audience, body, photo_paths)  -- 20261202000001
  values (p_clinic, p_audience, p_body, v_photos)
  returning * into m;

  for r in
    select reg.player_id, p.account_id
      from public.registrations reg
      join public.players p on p.id = reg.player_id
     where reg.clinic_id = p_clinic
       and reg.status <> 'canceled'
       and (
         p_audience = 'everyone'
         or (p_audience = 'in'              and reg.status = 'in')
         or (p_audience = 'pool'            and reg.status = 'pool')
         or (p_audience = 'response_needed' and reg.status = 'response_needed')
         or (p_audience = 'unpaid'          and reg.paid = false and reg.status = 'in')
       )
  loop
    if p_audience <> 'everyone' then
      insert into public.clinic_message_recipients (message_id, player_id)
      values (m.id, r.player_id) on conflict do nothing;
    end if;
    -- 20261130000004: one notice per account, not per player.
    if not (r.account_id = any (v_told)) then
      perform public.notify_account(r.account_id, 'clinic_message', 'clinic', p_clinic, p_body);
      v_told := v_told || r.account_id;
    end if;
  end loop;

  -- 20261130000004: every pro gets every clinic message (Tara, via John,
  -- 2026-11-27: "every pro sees every clinic message"), once per account; a
  -- pro already told as a player is not told twice. Not Unpaid (a pro never
  -- sees money, decision 0025), not a draft, not a deleted account.
  select published_at is not null into v_published from public.clinics where id = p_clinic;
  if coalesce(v_published, false) and p_audience <> 'unpaid' then
    for r in
      select a.id as account_id
        from public.accounts a
       where a.role::text = 'pro' and a.deleted_at is null
         and not (a.id = any (v_told))
    loop
      perform public.notify_account(r.account_id, 'clinic_message', 'clinic', p_clinic, p_body);
    end loop;
  end if;

  return m;
end;
$function$;

revoke all on function public.send_clinic_message(uuid, message_audience, text, text[]) from public, anon;
grant execute on function public.send_clinic_message(uuid, message_audience, text, text[]) to authenticated;

-- The player's board -----------------------------------------------------------
-- From 20261118000002 with photo_paths appended; the WHERE is unchanged.
create or replace view public.my_clinic_messages as
 SELECT id,
    clinic_id,
    body,
    audience,
    sent_at,
    photo_paths
   FROM clinic_messages m
  WHERE audience = 'everyone'::message_audience AND (EXISTS ( SELECT 1
           FROM registrations r
             JOIN players p ON p.id = r.player_id
          WHERE r.clinic_id = m.clinic_id AND p.account_id = auth.uid() AND p.kind = 'adult'::player_kind
            AND r.status <> 'canceled'::registration_status)) OR (EXISTS ( SELECT 1
           FROM clinic_message_recipients cr
             JOIN players p ON p.id = cr.player_id
          WHERE cr.message_id = m.id AND p.account_id = auth.uid() AND p.kind = 'adult'::player_kind));

revoke all on public.my_clinic_messages from public, anon, authenticated;
grant select on public.my_clinic_messages to authenticated;

-- Who reads a photo --------------------------------------------------------------
-- Owner rights, so it can read my_clinic_messages' base tables for the caller
-- (auth.uid() is still the caller's): the board's own audience rule, not a
-- second copy of it.
create or replace function public.can_read_clinic_photo(p_name text)
 returns boolean
 language sql
 stable
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
  select public.is_admin()
      or exists (select 1 from public.my_clinic_messages m
                  where p_name = any (m.photo_paths));
$function$;

revoke all on function public.can_read_clinic_photo(text) from public, anon;
grant execute on function public.can_read_clinic_photo(text) to authenticated;

-- The policies on storage.objects (RLS is already on; no UPDATE policy) ----------
drop policy if exists clinic_photos_read   on storage.objects;
drop policy if exists clinic_photos_upload on storage.objects;
drop policy if exists clinic_photos_delete on storage.objects;

create policy clinic_photos_read on storage.objects
  for select to authenticated
  using (bucket_id = 'clinic-photos' and public.can_read_clinic_photo(name));

create policy clinic_photos_upload on storage.objects
  for insert to authenticated
  with check (bucket_id = 'clinic-photos' and public.is_admin());

create policy clinic_photos_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'clinic-photos' and public.is_admin());
