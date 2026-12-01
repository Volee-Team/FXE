-- clinic_photos.sql
--
-- Tara, 2026-11-23: "able to add pictures to the message board for a
-- clinic." John's rules (2026-12-01), from which every expected value below
-- was worked out by hand, not read off the migration:
--
--   1. A private bucket, clinic-photos: 1 MB per file, image/jpeg only.
--   2. Only Tara uploads or deletes; nobody updates; anon gets nothing.
--   3. A message carries any number of photos (clinic_messages.photo_paths).
--   4. send_clinic_message(..., p_photo_paths default null): every path is an
--      object in clinic-photos under "<clinic>/" (photo_not_found), once per
--      message (photo_duplicate), on no other message (photo_in_use). The
--      three-argument call the old apps make still works.
--   5. A photo is read by Tara, or by an account that sees the message
--      carrying it on its board (my_clinic_messages' audience rule). A photo
--      not yet sent is Tara's alone. Pros are not given the board.
--   6. my_clinic_messages ends with photo_paths.
--
-- Fixtures: on FAR, Maria is You're In! and Ken is on the Waitlist; Rob is
-- on OTHER only; Casey is the seeded pro. Uploads are rows inserted into
-- storage.objects (what the Storage API does, under the same policies).
--
-- Expected: every row reads PASS.

begin;

create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;

-- Act as an account (null: signed out).
create function pg_temp.act(acct uuid) returns void language plpgsql as $f$
begin
  if acct is null then
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    perform set_config('role', 'anon', true);
  else
    perform set_config('request.jwt.claims', json_build_object('sub', acct)::text, true);
    perform set_config('role', 'authenticated', true);
  end if;
end $f$;

-- Run a statement as an account; 'ok' or the error text. The role is put
-- back to the owner either way.
create function pg_temp.try(acct uuid, stmt text) returns text language plpgsql as $f$
declare v text := 'ok';
begin
  begin
    perform pg_temp.act(acct);
    execute stmt;
  exception when others then
    v := sqlerrm;
  end;
  perform set_config('role', 'postgres', true);
  return v;
end $f$;

-- How many of these objects an account can see in the bucket.
create function pg_temp.sees(acct uuid, names text[]) returns text language plpgsql as $f$
declare n int;
begin
  perform pg_temp.act(acct);
  select count(*) into n from storage.objects
   where bucket_id = 'clinic-photos' and name = any (names);
  perform set_config('role', 'postgres', true);
  return n::text;
end $f$;

grant execute on function pg_temp.act(uuid) to authenticated, anon;

do $$
declare
  TARA    constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA   constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN     constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB     constant uuid := '44444444-4444-4444-4444-444444444444';
  CASEY   constant uuid := '77777777-7777-7777-7777-777777777777';   -- the seeded pro
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  KEN_P   constant uuid := 'a0000000-0000-0000-0000-000000000002';
  ROB_P   constant uuid := 'a0000000-0000-0000-0000-000000000003';
  FAR     constant uuid := 'd0000000-0000-0000-0000-000000000002';
  OTHER   constant uuid := 'd0000000-0000-0000-0000-000000000001';
  F text := 'd0000000-0000-0000-0000-000000000002/';   -- FAR's prefix
  O text := 'd0000000-0000-0000-0000-000000000001/';   -- OTHER's prefix
  six text[]; v text; n int;
begin
  -- Fixtures ------------------------------------------------------------------
  delete from public.registrations where clinic_id in (FAR, OTHER);
  delete from public.clinic_messages where clinic_id in (FAR, OTHER);
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes) values
    (FAR,   MARIA_P, 'in',   'self', 1800, true,  60),
    (FAR,   KEN_P,   'pool', 'self', 1800, true,  60),
    (OTHER, ROB_P,   'in',   'self', 2300, false, 60);
  six := array[F || 's1.jpg', F || 's2.jpg', F || 's3.jpg', F || 's4.jpg', F || 's5.jpg', F || 's6.jpg'];
  insert into storage.objects (bucket_id, name)
  select 'clinic-photos', x from unnest(six) x;
  insert into storage.objects (bucket_id, name) values
    ('clinic-photos', F || 'all.jpg'),      -- for an everyone message
    ('clinic-photos', F || 'used.jpg'),     -- sent once, then reused
    ('clinic-photos', F || 'spare.jpg'),    -- never sent
    ('clinic-photos', O || 'other.jpg');    -- OTHER's photo
  -- The same name in another bucket is not a clinic photo.
  insert into storage.buckets (id, name, public) values ('probe-other', 'probe-other', false);
  insert into storage.objects (bucket_id, name) values ('probe-other', F || 'elsewhere.jpg');

  -- 1. The bucket -------------------------------------------------------------
  select public::text || '|' || file_size_limit::text || '|' || allowed_mime_types::text into v
    from storage.buckets where id = 'clinic-photos';
  insert into _probe_result values ('bucket_private_1mb_jpeg_only', 'false|1048576|{image/jpeg}', coalesce(v, 'NONE'));

  -- 2. Who uploads, updates, deletes (the resulting state, hard rule 9) ---------
  v := pg_temp.try(TARA, format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'clinic-photos', F || 'tara.jpg'));
  select count(*) into n from storage.objects where bucket_id = 'clinic-photos' and name = F || 'tara.jpg';
  insert into _probe_result values ('tara_can_upload', 'ok|1', v || '|' || n);

  v := pg_temp.try(MARIA, format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'clinic-photos', F || 'maria.jpg'));
  select count(*) into n from storage.objects where bucket_id = 'clinic-photos' and name = F || 'maria.jpg';
  insert into _probe_result values ('a_player_cannot_upload', '0', n::text);
  insert into _probe_result values ('a_player_upload_is_refused', 'refused',
    case when v = 'ok' then 'ALLOWED' else 'refused' end);

  v := pg_temp.try(CASEY, format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'clinic-photos', F || 'casey.jpg'));
  select count(*) into n from storage.objects where bucket_id = 'clinic-photos' and name = F || 'casey.jpg';
  insert into _probe_result values ('a_pro_cannot_upload', '0', n::text);

  v := pg_temp.try(null, format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'clinic-photos', F || 'anon.jpg'));
  select count(*) into n from storage.objects where bucket_id = 'clinic-photos' and name = F || 'anon.jpg';
  insert into _probe_result values ('anon_cannot_upload', '0', n::text);

  -- Nobody renames or rewrites an object, Tara included.
  perform pg_temp.try(TARA, format('update storage.objects set name = %L where bucket_id = %L and name = %L',
                                   F || 'renamed.jpg', 'clinic-photos', F || 'spare.jpg'));
  perform pg_temp.try(MARIA, format('update storage.objects set name = %L where bucket_id = %L and name = %L',
                                    F || 'renamed.jpg', 'clinic-photos', F || 'spare.jpg'));
  perform pg_temp.try(null, format('update storage.objects set name = %L where bucket_id = %L and name = %L',
                                   F || 'renamed.jpg', 'clinic-photos', F || 'spare.jpg'));
  select string_agg(name, ',' order by name) into v from storage.objects
   where bucket_id = 'clinic-photos' and name in (F || 'spare.jpg', F || 'renamed.jpg');
  insert into _probe_result values ('nobody_updates_an_object', F || 'spare.jpg', coalesce(v, 'NONE'));

  -- Deletes go through the Storage API, which sets this; RLS decides who.
  perform set_config('storage.allow_delete_query', 'true', true);
  perform pg_temp.try(MARIA, format('delete from storage.objects where bucket_id = %L and name = %L', 'clinic-photos', F || 'tara.jpg'));
  perform pg_temp.try(null,  format('delete from storage.objects where bucket_id = %L and name = %L', 'clinic-photos', F || 'tara.jpg'));
  select count(*) into n from storage.objects where bucket_id = 'clinic-photos' and name = F || 'tara.jpg';
  insert into _probe_result values ('a_player_and_anon_cannot_delete', '1', n::text);
  perform pg_temp.try(TARA,  format('delete from storage.objects where bucket_id = %L and name = %L', 'clinic-photos', F || 'tara.jpg'));
  select count(*) into n from storage.objects where bucket_id = 'clinic-photos' and name = F || 'tara.jpg';
  insert into _probe_result values ('tara_can_delete', '0', n::text);
  perform set_config('storage.allow_delete_query', 'false', true);

  -- 3. Sending ----------------------------------------------------------------
  -- The old apps' call: three named arguments, and three positional.
  v := pg_temp.try(TARA, format('select public.send_clinic_message(p_clinic => %L, p_audience => %L, p_body => %L)',
                                FAR, 'everyone', 'Probe named three'));
  select v || '|' || coalesce((select photo_paths::text from public.clinic_messages where body = 'Probe named three'), 'NONE') into v;
  insert into _probe_result values ('old_named_three_argument_call_works', 'ok|{}', v);
  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L)', FAR, 'everyone', 'Probe positional three'));
  select v || '|' || coalesce((select photo_paths::text from public.clinic_messages where body = 'Probe positional three'), 'NONE') into v;
  insert into _probe_result values ('old_positional_three_argument_call_works', 'ok|{}', v);
  select count(*) into n from pg_proc where proname = 'send_clinic_message' and pronamespace = 'public'::regnamespace;
  insert into _probe_result values ('exactly_one_send_clinic_message', '1', n::text);
  insert into _probe_result values ('anon_cannot_send', 'f',
    has_function_privilege('anon', 'public.send_clinic_message(uuid,message_audience,text,text[])', 'execute')::text::char(1));

  -- A player cannot send a photo message (state: no message).
  v := pg_temp.try(MARIA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'everyone', 'Probe maria photo', array[F || 'spare.jpg']));
  select count(*) into n from public.clinic_messages where body = 'Probe maria photo';
  insert into _probe_result values ('a_player_cannot_send_a_photo', 'not_authorized|0', v || '|' || n);

  -- Refusals, each leaving no message behind.
  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'everyone', 'Probe missing', array[F || 'nope.jpg']));
  select count(*) into n from public.clinic_messages where body = 'Probe missing';
  insert into _probe_result values ('missing_object_is_photo_not_found', 'photo_not_found|0', v || '|' || n);

  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'everyone', 'Probe wrong clinic', array[O || 'other.jpg']));
  select count(*) into n from public.clinic_messages where body = 'Probe wrong clinic';
  insert into _probe_result values ('another_clinics_photo_is_photo_not_found', 'photo_not_found|0', v || '|' || n);

  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'everyone', 'Probe other bucket', array[F || 'elsewhere.jpg']));
  select count(*) into n from public.clinic_messages where body = 'Probe other bucket';
  insert into _probe_result values ('another_buckets_object_is_photo_not_found', 'photo_not_found|0', v || '|' || n);

  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L::text[])', FAR, 'everyone', 'Probe null path', '{NULL}'));
  select count(*) into n from public.clinic_messages where body = 'Probe null path';
  insert into _probe_result values ('a_null_path_is_photo_not_found', 'photo_not_found|0', v || '|' || n);

  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'everyone', 'Probe duplicate', array[F || 'used.jpg', F || 'used.jpg']));
  select count(*) into n from public.clinic_messages where body = 'Probe duplicate';
  insert into _probe_result values ('a_duplicate_in_one_message_is_refused', 'photo_duplicate|0', v || '|' || n);

  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'everyone', 'Probe first use', array[F || 'used.jpg']));
  insert into _probe_result values ('a_photo_sends_once', 'ok', v);
  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'everyone', 'Probe second use', array[F || 'all.jpg', F || 'used.jpg']));
  select count(*) into n from public.clinic_messages where body = 'Probe second use';
  insert into _probe_result values ('a_photo_on_another_message_is_photo_in_use', 'photo_in_use|0', v || '|' || n);
  select count(*) into n from public.clinic_messages where (F || 'used.jpg') = any (photo_paths);
  insert into _probe_result values ('the_used_photo_is_on_one_message', '1', n::text);

  -- No limit on the number: six to You're In!, one to everyone.
  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'in', 'Probe six', six));
  select v || '|' || coalesce((select photo_paths::text from public.clinic_messages where body = 'Probe six'), 'NONE') into v;
  insert into _probe_result values ('six_photos_are_stored_in_order',
    'ok|{d0000000-0000-0000-0000-000000000002/s1.jpg,d0000000-0000-0000-0000-000000000002/s2.jpg,d0000000-0000-0000-0000-000000000002/s3.jpg,d0000000-0000-0000-0000-000000000002/s4.jpg,d0000000-0000-0000-0000-000000000002/s5.jpg,d0000000-0000-0000-0000-000000000002/s6.jpg}',
    v);
  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'everyone', 'Probe all', array[F || 'all.jpg']));
  insert into _probe_result values ('an_everyone_photo_sends', 'ok', v);
  select count(*) into n from public.notifications where account_id = MARIA and type = 'clinic_message' and body = 'Probe six';
  insert into _probe_result values ('a_photo_message_still_notifies', '1', n::text);

  -- 4. Who reads a photo -------------------------------------------------------
  insert into _probe_result values ('youre_in_sees_all_six_of_an_in_message', '6', pg_temp.sees(MARIA, six));
  insert into _probe_result values ('waitlist_sees_none_of_an_in_message', '0', pg_temp.sees(KEN, six));
  insert into _probe_result values ('waitlist_sees_an_everyone_photo', '1', pg_temp.sees(KEN, array[F || 'all.jpg']));
  insert into _probe_result values ('not_on_the_clinic_sees_nothing', '0',
    pg_temp.sees(ROB, six || array[F || 'all.jpg', F || 'used.jpg']));
  insert into _probe_result values ('a_pro_sees_nothing', '0',
    pg_temp.sees(CASEY, six || array[F || 'all.jpg', F || 'used.jpg']));
  insert into _probe_result values ('anon_sees_nothing', '0',
    pg_temp.sees(null, six || array[F || 'all.jpg', F || 'used.jpg', F || 'spare.jpg', O || 'other.jpg']));
  insert into _probe_result values ('tara_sees_an_unsent_photo', '1', pg_temp.sees(TARA, array[F || 'spare.jpg']));
  insert into _probe_result values ('a_player_cannot_see_an_unsent_photo', '0', pg_temp.sees(MARIA, array[F || 'spare.jpg']));
  insert into _probe_result values ('rob_cannot_see_his_clinics_unsent_photo', '0', pg_temp.sees(ROB, array[O || 'other.jpg']));
  insert into _probe_result values ('tara_sees_every_sent_photo', '8',
    pg_temp.sees(TARA, six || array[F || 'all.jpg', F || 'used.jpg']));

  -- Seeing a photo is not owning it: a player cannot delete one on her own
  -- board. (The earlier delete check used a photo she could not see, which
  -- the read policy alone refuses; a delete policy open to every member
  -- passed it.)
  perform set_config('storage.allow_delete_query', 'true', true);
  perform pg_temp.try(MARIA, format('delete from storage.objects where bucket_id = %L and name = any (%L::text[])', 'clinic-photos', six));
  perform pg_temp.try(KEN,   format('delete from storage.objects where bucket_id = %L and name = %L', 'clinic-photos', F || 'all.jpg'));
  perform set_config('storage.allow_delete_query', 'false', true);
  select count(*) into n from storage.objects
   where bucket_id = 'clinic-photos' and name = any (six || array[F || 'all.jpg']);
  insert into _probe_result values ('a_player_cannot_delete_a_photo_she_sees', '7', n::text);

  -- 5. The board -----------------------------------------------------------------
  perform pg_temp.act(MARIA);
  select photo_paths::text into v from public.my_clinic_messages where body = 'Probe all';
  perform set_config('role', 'postgres', true);
  insert into _probe_result values ('my_clinic_messages_shows_photo_paths',
    '{d0000000-0000-0000-0000-000000000002/all.jpg}', coalesce(v, 'NONE'));
  select string_agg(column_name::text, ',' order by ordinal_position) into v
    from information_schema.columns where table_schema = 'public' and table_name = 'my_clinic_messages';
  insert into _probe_result values ('photo_paths_is_the_last_column',
    'id,clinic_id,body,audience,sent_at,photo_paths', coalesce(v, 'NONE'));
  insert into _probe_result values ('board_grants_anon_none_authenticated_select_only', 'f|t|f|f|f',
    has_table_privilege('anon', 'public.my_clinic_messages', 'select')::text::char(1) || '|' ||
    has_table_privilege('authenticated', 'public.my_clinic_messages', 'select')::text::char(1) || '|' ||
    has_table_privilege('authenticated', 'public.my_clinic_messages', 'insert')::text::char(1) || '|' ||
    has_table_privilege('authenticated', 'public.my_clinic_messages', 'update')::text::char(1) || '|' ||
    has_table_privilege('authenticated', 'public.my_clinic_messages', 'delete')::text::char(1));

  -- 6. The read helper's grants (hard rule 11) -------------------------------------
  insert into _probe_result values ('helper_not_executable_by_anon', 'f',
    has_function_privilege('anon', 'public.can_read_clinic_photo(text)', 'execute')::text::char(1));
  insert into _probe_result values ('helper_executable_by_authenticated', 't',
    has_function_privilege('authenticated', 'public.can_read_clinic_photo(text)', 'execute')::text::char(1));
  select count(*) into n from pg_proc p, aclexplode(p.proacl) a
   where p.oid = 'public.can_read_clinic_photo(text)'::regprocedure and a.grantee = 0;
  insert into _probe_result values ('helper_public_holds_nothing', '0', n::text);
  select p.prosecdef::text::char(1) || '|' || coalesce(array_to_string(p.proconfig, ','), 'NONE') into v
    from pg_proc p where p.oid = 'public.can_read_clinic_photo(text)'::regprocedure;
  insert into _probe_result values ('helper_definer_with_search_path', 't|search_path=public, pg_temp', v);

  -- Only these three policies touch the bucket, none for UPDATE, none for anon.
  select string_agg(policyname || ':' || cmd || ':' || array_to_string(roles, ','), '|' order by policyname) into v
    from pg_policies where schemaname = 'storage' and tablename = 'objects'
     and (coalesce(qual, '') || coalesce(with_check, '')) like '%clinic-photos%';
  insert into _probe_result values ('the_bucket_has_exactly_three_policies',
    'clinic_photos_delete:DELETE:authenticated|clinic_photos_read:SELECT:authenticated|clinic_photos_upload:INSERT:authenticated',
    coalesce(v, 'NONE'));
end $$;

select check_name,
       case when expected = actual then 'PASS' else 'FAIL' end as result,
       expected, actual
  from _probe_result;

rollback;
