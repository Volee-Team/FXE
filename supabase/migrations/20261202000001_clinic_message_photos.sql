-- 20261202000001_clinic_message_photos.sql
--
-- Tara, 2026-11-23: "able to add pictures to the message board for a
-- clinic." John approved it for the next app update, with these rules:
--
--   * A private bucket, clinic-photos: 1 MB per file, image/jpeg only (the
--     apps compress to about 1600 px JPEG before upload). Object names are
--     <clinic_id>/<random uuid>.jpg.
--   * No client role inserts into it, Tara included (there is no insert
--     policy): photos enter only through the clinic-photo-upload edge
--     function, which checks is_admin() as the caller, keeps only the
--     markers that describe the image and a plain JFIF APP0, drops every
--     other APPn and COM segment (EXIF GPS: where FXE plays is hidden fact
--     10, hard rule 1), refuses any other marker, and writes with the
--     service role. Tara
--     deletes. Nobody updates an object or touches a bucket row (no policy
--     on either, so RLS refuses it). Every policy is TO authenticated.
--   * clinic_messages.photo_paths text[], default none, no limit on how
--     many (John, 2026-12-01).
--   * send_clinic_message gains p_photo_paths text[] default null (null or
--     empty is no photos). Every path must name an object in clinic-photos
--     under "<p_clinic>/", the clinic id compared in lower case so an iOS
--     UUID string still matches (photo_not_found), appear once in the array
--     (photo_duplicate) and be on no other message (photo_in_use). Each
--     object is locked FOR KEY SHARE while the message is written, so a
--     delete in flight either finishes first (photo_not_found) or waits.
--     The three-argument function is dropped, so the call the 1.0.x apps
--     and the website make (three named arguments) resolves to this one
--     with p_photo_paths null: two overloads would make that call ambiguous
--     (as cancel_clinic, 20261125000002).
--   * Reading a photo (can_read_clinic_photo): Tara, under any storage
--     operation; a signed-in account that sees a message carrying it through
--     my_clinic_messages (the board's own audience rule); a pro for a
--     message on the pros' board. The last two only by downloading it
--     (Storage API operation object.get_authenticated), never by signing a
--     URL (a signed URL works for anyone who has it, for as long as it
--     lives), listing a folder or reading its info. A photo uploaded and not
--     yet sent is Tara's alone.
--   * The pros' board (John, 2026-12-01: "make a message board for the
--     pros. also let them see photos"): pro_clinic_messages(clinic): every
--     audience but Unpaid (a pro never sees money, decision 0025) and one
--     player (admin_message_player tells no pro), sent since the clinic was
--     published, never a juniors clinic (decision 0061); newest first; id,
--     body, sent_at and photo_paths, nothing else. One rule, pro_board_messages(), read by
--     both the board and the photo check.
--   * my_clinic_messages appends photo_paths; its WHERE is unchanged.
--     Tara has no read path for a clinic's messages today (none exists in
--     any view or RPC), so there is nothing else to extend.
--   * Photos go 90 days after their clinic ends (John, 2026-12-01: "yeah 90
--     days works"); the message and its photo_paths stay, so the apps can
--     show "Photo removed". expired_clinic_photos() names them, for the
--     service role only; the clinic-photo-purge edge function removes them
--     through the Storage API, called by the nightly retention job with
--     PHOTO_PURGE_TOKEN (not the service role key).
--
-- STORAGE OPERATION NAMES. Found 2026-12-01 by real requests against the
-- local Storage API (storage-api v1.84.25, storage migration 74), logging
-- current_setting('storage.operation') from a policy:
--   GET /object/<bucket>/<path>, GET /object/authenticated/...  storage.object.get_authenticated
--   HEAD /object/authenticated/...                              object.head_authenticated_info
--   GET /object/info/authenticated/...                          object.get_authenticated_info
--   POST /object/sign/<bucket>/<path>                           storage.object.sign
--   POST /object/sign/<bucket> (several)                        storage.object.sign_many
--   POST /object/upload/sign/...                                storage.object.sign_upload_url
--   POST /object/list/<bucket>                                  storage.object.list
--   POST /object/<bucket>/<path> (also with x-upsert)           storage.object.upload
--   PUT /object/<bucket>/<path>                                 storage.object.upload_update
--   POST /object/move                                           storage.object.move
--   DELETE /object/<bucket> (several)                           storage.object.delete_many
-- Some carry the "storage." prefix and some do not, so the check removes it
-- before comparing (as storage.allow_any_operation does). Hosted runs storage
-- migration 80; its names could differ. Every way this can be wrong refuses
-- a player (an unknown name, a missing setting, a renamed download) and
-- never exposes a photo: the only name that admits a player is the one
-- above. If players cannot see photos after the push, compare the hosted
-- download's operation name with it.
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
      if not starts_with(lower(v_path), lower(p_clinic::text) || '/') then
        raise exception 'photo_not_found' using errcode = 'P0002';
      end if;
      -- FOR KEY SHARE: a delete of this object in flight is waited for, and
      -- then the row is gone (photo_not_found); a delete that starts later
      -- waits for this message to commit.
      perform 1 from storage.objects o
       where o.bucket_id = 'clinic-photos' and o.name = v_path
         for key share;
      if not found then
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

-- The pros' board ---------------------------------------------------------------
-- The one rule for which messages are on the pros' board, read by the board
-- and by the photo check. Internal: no client calls it. Every message but an
-- Unpaid one (a pro never sees money, decision 0025) and one to one player,
-- sent since the clinic was published, including messages sent before pros
-- were notified of them (20261130000004): Tara, via John, "every pro sees
-- every clinic message". Never a juniors clinic: decision 0061, a pro sees a
-- child only from phase 3, on a day the child is rostered.
create or replace function public.pro_board_messages()
 returns setof public.clinic_messages
 language sql
 stable
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
  select m.*
    from public.clinic_messages m
    join public.clinics c on c.id = m.clinic_id
   where public.is_pro()
     and m.audience not in ('unpaid', 'player')
     and c.audience <> 'juniors'
     and m.sent_at >= c.published_at;  -- null while a draft: never true
$function$;

revoke all on function public.pro_board_messages() from public, anon, authenticated;

create or replace function public.pro_clinic_messages(p_clinic uuid)
 returns table (id uuid, body text, sent_at timestamptz, photo_paths text[])
 language plpgsql
 stable
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
begin
  perform public.require_pro();
  return query
    select m.id, m.body, m.sent_at, m.photo_paths
      from public.pro_board_messages() m
     where m.clinic_id = p_clinic
     order by m.sent_at desc, m.id desc;
end;
$function$;

revoke all on function public.pro_clinic_messages(uuid) from public, anon;
grant execute on function public.pro_clinic_messages(uuid) to authenticated;

-- Who reads a photo --------------------------------------------------------------
-- Owner rights, so it can read the board's base tables for the caller
-- (auth.uid() is still the caller's): the board's own audience rule, not a
-- second copy of it. A player or a pro only under the download operation
-- (see STORAGE OPERATION NAMES above); a missing setting is ''.
create or replace function public.can_read_clinic_photo(p_name text)
 returns boolean
 language sql
 stable
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
  select public.is_admin()
      or (regexp_replace(coalesce(current_setting('storage.operation', true), ''), '^storage\.', '')
            = 'object.get_authenticated'
          and (exists (select 1 from public.my_clinic_messages m
                        where p_name = any (m.photo_paths))
               or exists (select 1 from public.pro_board_messages() m
                           where p_name = any (m.photo_paths))));
$function$;

revoke all on function public.can_read_clinic_photo(text) from public, anon;
grant execute on function public.can_read_clinic_photo(text) to authenticated;

-- Ninety days --------------------------------------------------------------------
-- Every object in the bucket whose clinic ended more than 90 days ago, sent
-- or not, for the service role's nightly purge (clinic-photo-purge).
create or replace function public.expired_clinic_photos(p_limit integer default 100)
 returns setof text
 language sql
 stable
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
  select o.name
    from storage.objects o
    join public.clinics c on c.id::text = lower(split_part(o.name, '/', 1))
   where o.bucket_id = 'clinic-photos'
     and c.ends_at < now() - interval '90 days'
   order by o.name
   limit greatest(p_limit, 0);
$function$;

revoke all on function public.expired_clinic_photos(integer) from public, anon, authenticated;
grant execute on function public.expired_clinic_photos(integer) to service_role;

-- The policies on storage.objects (RLS is already on). No INSERT policy: a
-- photo enters only through clinic-photo-upload, with the service role. No
-- UPDATE policy: nobody rewrites, renames or upserts over a photo. ----------
drop policy if exists clinic_photos_read   on storage.objects;
drop policy if exists clinic_photos_upload on storage.objects;
drop policy if exists clinic_photos_delete on storage.objects;

create policy clinic_photos_read on storage.objects
  for select to authenticated
  using (bucket_id = 'clinic-photos' and public.can_read_clinic_photo(name));

create policy clinic_photos_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'clinic-photos' and public.is_admin());
