-- clinic_photos.sql
--
-- Tara, 2026-11-23: "able to add pictures to the message board for a
-- clinic." John's rules (2026-12-01, two rounds), from which every expected
-- value below was worked out by hand, not read off the migration:
--
--   1. A private bucket, clinic-photos: 1 MB per file, image/jpeg only.
--   2. No client inserts into it: photos enter through the
--      clinic-photo-upload function (which strips GPS; tests/photos/run.sh).
--      Tara deletes; nobody updates; nobody but the storage admin touches
--      the bucket row itself.
--   3. A message carries any number of photos (clinic_messages.photo_paths).
--   4. send_clinic_message(..., p_photo_paths default null): every path is an
--      object in clinic-photos under "<clinic>/", the clinic id compared
--      without regard to case (photo_not_found), once per message
--      (photo_duplicate), on no other message (photo_in_use). The
--      three-argument call the old apps make still works.
--   5. A photo is read by Tara (any storage operation), by an account that
--      sees its message on my_clinic_messages, and by a pro for a message on
--      their board (pro_clinic_messages); those two only by downloading
--      (object.get_authenticated), never by signing a URL or listing. A
--      photo not yet sent is Tara's alone.
--   6. pro_clinic_messages(clinic): every audience but Unpaid and one
--      player, sent once the clinic was published, never a juniors clinic
--      (decision 0061: a pro sees a child only from phase 3); newest first;
--      id, body, sent_at, photo_paths.
--   7. Photos go 90 days after their clinic ends: expired_clinic_photos(),
--      for the service role's nightly purge (tests/photos/run.sh deletes).
--
-- Fixtures: on FAR, Maria is You're In! and Ken is on the Waitlist; Rob is
-- on OTHER only; Casey is the seeded pro. Objects are inserted as the owner,
-- as the upload function does with the service role. Storage operations are
-- set as the Storage API sets them (names found by real requests against
-- the local Storage API, 2026-12-01; see the migration).
--
-- Expected: every row reads PASS.

begin;

create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;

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

-- Run a statement as an account under a storage operation; 'ok' or the
-- error text. The role is put back to the owner either way.
create function pg_temp.try(acct uuid, stmt text, op text default '') returns text language plpgsql as $f$
declare v text := 'ok';
begin
  perform set_config('storage.operation', coalesce(op, ''), true);
  begin
    perform pg_temp.act(acct);
    execute stmt;
  exception when others then
    v := sqlerrm;
  end;
  perform set_config('role', 'postgres', true);
  perform set_config('storage.operation', '', true);
  return v;
end $f$;

-- How many of these objects an account can see in the bucket, under a
-- storage operation (a download, unless said otherwise).
create function pg_temp.sees(acct uuid, names text[], op text default 'storage.object.get_authenticated')
returns text language plpgsql as $f$
declare n int;
begin
  perform set_config('storage.operation', coalesce(op, ''), true);
  perform pg_temp.act(acct);
  select count(*) into n from storage.objects
   where bucket_id = 'clinic-photos' and name = any (names);
  perform set_config('role', 'postgres', true);
  perform set_config('storage.operation', '', true);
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
  OLD     constant uuid := 'd0000000-0000-0000-0000-000000000003';
  RECENT  constant uuid := 'd0000000-0000-0000-0000-000000000004';
  F text := 'd0000000-0000-0000-0000-000000000002/';   -- FAR's prefix
  O text := 'd0000000-0000-0000-0000-000000000001/';   -- OTHER's prefix
  six text[]; v text; n int; draft public.clinics; jr public.clinics;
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
    ('clinic-photos', F || 'unpaid.jpg'),   -- on an Unpaid message
    ('clinic-photos', 'D0000000-0000-0000-0000-000000000002/UPPER.jpg'),  -- an iOS-style upper-case id
    ('clinic-photos', O || 'other.jpg'),    -- OTHER's photo
    ('clinic-photos', 'd0000000-0000-0000-0000-000000000003/old.jpg'),
    ('clinic-photos', 'd0000000-0000-0000-0000-000000000004/recent.jpg');
  -- The same name in another bucket is not a clinic photo.
  insert into storage.buckets (id, name, public) values ('probe-other', 'probe-other', false), ('probe-empty', 'probe-empty', false);
  insert into storage.objects (bucket_id, name) values ('probe-other', F || 'elsewhere.jpg');
  -- OLD ended 90 days and a minute ago, RECENT a minute short of 90 (rule 7).
  update public.clinics set ends_at = now() - interval '90 days 1 minute', starts_at = now() - interval '90 days 1 hour 1 minute' where id = OLD;
  update public.clinics set ends_at = now() - interval '89 days 23 hours 59 minutes', starts_at = now() - interval '90 days 59 minutes' where id = RECENT;

  -- 1. The bucket -------------------------------------------------------------
  select public::text || '|' || file_size_limit::text || '|' || allowed_mime_types::text into v
    from storage.buckets where id = 'clinic-photos';
  insert into _probe_result values ('bucket_private_1mb_jpeg_only', 'false|1048576|{image/jpeg}', coalesce(v, 'NONE'));

  -- Nobody signed in or out changes, adds or removes a bucket (the state).
  -- Deletes as the Storage API runs them, so only RLS stands in the way.
  perform set_config('storage.allow_delete_query', 'true', true);
  foreach v in array array['M', 'A', 'T'] loop
    perform pg_temp.try(case v when 'M' then MARIA when 'T' then TARA end,
      'update storage.buckets set public = true, file_size_limit = null, allowed_mime_types = null where id = ''clinic-photos''');
    perform pg_temp.try(case v when 'M' then MARIA when 'T' then TARA end,
      'insert into storage.buckets (id, name, public) values (''probe-evil'', ''probe-evil'', true)');
    perform pg_temp.try(case v when 'M' then MARIA when 'T' then TARA end,
      'delete from storage.buckets where id = ''probe-empty''');
  end loop;
  perform set_config('storage.allow_delete_query', 'false', true);
  select public::text || '|' || file_size_limit::text || '|' || allowed_mime_types::text into v
    from storage.buckets where id = 'clinic-photos';
  insert into _probe_result values ('no_client_changes_the_bucket', 'false|1048576|{image/jpeg}', coalesce(v, 'NONE'));
  select count(*) into n from storage.buckets where id = 'probe-evil';
  insert into _probe_result values ('no_client_adds_a_bucket', '0', n::text);
  select count(*) into n from storage.buckets where id = 'probe-empty';
  insert into _probe_result values ('no_client_removes_a_bucket', '1', n::text);

  -- 2. Who uploads, updates, deletes (the resulting state, hard rule 9) ---------
  -- No client inserts, Tara included: photos come through the function.
  foreach v in array array['T', 'M', 'C', 'A'] loop
    perform pg_temp.try(case v when 'T' then TARA when 'M' then MARIA when 'C' then CASEY end,
      format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'clinic-photos', F || 'direct-' || v || '.jpg'),
      'storage.object.upload');
  end loop;
  select count(*) into n from storage.objects where bucket_id = 'clinic-photos' and name like F || 'direct-%';
  insert into _probe_result values ('no_client_inserts_tara_player_pro_or_anon', '0', n::text);

  -- Nobody renames or rewrites an object, Tara included.
  foreach v in array array['T', 'M', 'A'] loop
    perform pg_temp.try(case v when 'T' then TARA when 'M' then MARIA end,
      format('update storage.objects set name = %L where bucket_id = %L and name = %L',
             F || 'renamed.jpg', 'clinic-photos', F || 'spare.jpg'), 'storage.object.upload_update');
  end loop;
  select string_agg(name, ',' order by name) into v from storage.objects
   where bucket_id = 'clinic-photos' and name in (F || 'spare.jpg', F || 'renamed.jpg');
  insert into _probe_result values ('nobody_updates_an_object', F || 'spare.jpg', coalesce(v, 'NONE'));

  -- Deletes go through the Storage API, which sets this; RLS decides who.
  insert into storage.objects (bucket_id, name) values ('clinic-photos', F || 'doomed.jpg');
  perform set_config('storage.allow_delete_query', 'true', true);
  perform pg_temp.try(MARIA, format('delete from storage.objects where bucket_id = %L and name = %L', 'clinic-photos', F || 'doomed.jpg'), 'storage.object.delete_many');
  perform pg_temp.try(null,  format('delete from storage.objects where bucket_id = %L and name = %L', 'clinic-photos', F || 'doomed.jpg'), 'storage.object.delete_many');
  select count(*) into n from storage.objects where bucket_id = 'clinic-photos' and name = F || 'doomed.jpg';
  insert into _probe_result values ('a_player_and_anon_cannot_delete', '1', n::text);
  perform pg_temp.try(TARA,  format('delete from storage.objects where bucket_id = %L and name = %L', 'clinic-photos', F || 'doomed.jpg'), 'storage.object.delete_many');
  select count(*) into n from storage.objects where bucket_id = 'clinic-photos' and name = F || 'doomed.jpg';
  insert into _probe_result values ('tara_can_delete', '0', n::text);
  perform set_config('storage.allow_delete_query', 'false', true);

  -- 3. Sending ----------------------------------------------------------------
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

  -- An upper-case clinic id in the path (an iOS UUID) still belongs to FAR.
  v := pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'everyone', 'Probe upper',
                                array['D0000000-0000-0000-0000-000000000002/UPPER.jpg']));
  insert into _probe_result values ('an_upper_case_clinic_id_sends', 'ok', v);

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
  -- For the pros' board: an Unpaid message with a photo, a Waitlist one,
  -- and one to Maria alone.
  perform pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', FAR, 'unpaid', 'Probe unpaid', array[F || 'unpaid.jpg']));
  perform pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L)', FAR, 'pool', 'Probe pool'));
  perform pg_temp.try(TARA, format('select public.admin_message_player(%L, %L, %L)', MARIA_P, 'Probe one player', FAR));
  -- One transaction has one now(); spread the sends out so "newest first"
  -- has an answer. Forward from now(), not back: the seed published FAR a
  -- few seconds before this transaction, and published_at cannot be moved.
  update public.clinic_messages m set sent_at = now() + make_interval(mins => 11 - x.k)
    from (values ('Probe named three', 10), ('Probe positional three', 9), ('Probe first use', 8),
                 ('Probe upper', 7), ('Probe six', 6), ('Probe all', 5), ('Probe unpaid', 4),
                 ('Probe pool', 3), ('Probe one player', 2)) x(b, k)
   where m.body = x.b and m.clinic_id = FAR;

  -- 4. Who reads a photo, by downloading ----------------------------------------
  insert into _probe_result values ('youre_in_sees_all_six_of_an_in_message', '6', pg_temp.sees(MARIA, six));
  insert into _probe_result values ('waitlist_sees_none_of_an_in_message', '0', pg_temp.sees(KEN, six));
  insert into _probe_result values ('waitlist_sees_an_everyone_photo', '1', pg_temp.sees(KEN, array[F || 'all.jpg']));
  insert into _probe_result values ('the_upper_case_photo_is_read_by_its_name', '1',
    pg_temp.sees(MARIA, array['D0000000-0000-0000-0000-000000000002/UPPER.jpg']));
  insert into _probe_result values ('not_on_the_clinic_sees_nothing', '0',
    pg_temp.sees(ROB, six || array[F || 'all.jpg', F || 'used.jpg']));
  insert into _probe_result values ('anon_sees_nothing', '0',
    pg_temp.sees(null, six || array[F || 'all.jpg', F || 'used.jpg', F || 'spare.jpg', O || 'other.jpg']));
  insert into _probe_result values ('tara_sees_an_unsent_photo', '1', pg_temp.sees(TARA, array[F || 'spare.jpg']));
  insert into _probe_result values ('a_player_cannot_see_an_unsent_photo', '0', pg_temp.sees(MARIA, array[F || 'spare.jpg']));
  insert into _probe_result values ('rob_cannot_see_his_clinics_unsent_photo', '0', pg_temp.sees(ROB, array[O || 'other.jpg']));
  insert into _probe_result values ('tara_sees_every_sent_photo', '10',
    pg_temp.sees(TARA, six || array[F || 'all.jpg', F || 'used.jpg', F || 'unpaid.jpg', 'D0000000-0000-0000-0000-000000000002/UPPER.jpg']));

  -- Only a download: not a signed URL, a listing or an info read, and not
  -- with no operation at all (the failure mode is refusal).
  insert into _probe_result values ('a_player_reads_by_a_prefixless_download_name', '6', pg_temp.sees(MARIA, six, 'object.get_authenticated'));
  insert into _probe_result values ('a_player_cannot_sign_a_url', '0', pg_temp.sees(MARIA, six, 'storage.object.sign'));
  insert into _probe_result values ('a_player_cannot_sign_many', '0', pg_temp.sees(MARIA, six, 'storage.object.sign_many'));
  insert into _probe_result values ('a_player_cannot_list', '0', pg_temp.sees(MARIA, six, 'storage.object.list'));
  insert into _probe_result values ('a_player_cannot_read_info', '0', pg_temp.sees(MARIA, six, 'object.get_authenticated_info'));
  insert into _probe_result values ('a_player_with_no_operation_reads_nothing', '0', pg_temp.sees(MARIA, six, ''));
  insert into _probe_result values ('a_player_with_a_lookalike_operation_reads_nothing', '0',
    pg_temp.sees(MARIA, six, 'storage.object.get_authenticated.x'));
  insert into _probe_result values ('tara_can_sign', '1', pg_temp.sees(TARA, array[F || 'spare.jpg'], 'storage.object.sign'));
  insert into _probe_result values ('tara_reads_with_no_operation', '1', pg_temp.sees(TARA, array[F || 'spare.jpg'], ''));

  -- Seeing a photo is not owning it: a player cannot delete one she can
  -- download (the operation is one she may read under, so only the delete
  -- policy stands in the way).
  perform set_config('storage.allow_delete_query', 'true', true);
  perform pg_temp.try(MARIA, format('delete from storage.objects where bucket_id = %L and name = any (%L::text[])', 'clinic-photos', six), 'storage.object.get_authenticated');
  perform pg_temp.try(KEN,   format('delete from storage.objects where bucket_id = %L and name = %L', 'clinic-photos', F || 'all.jpg'), 'storage.object.get_authenticated');
  perform set_config('storage.allow_delete_query', 'false', true);
  select count(*) into n from storage.objects
   where bucket_id = 'clinic-photos' and name = any (six || array[F || 'all.jpg']);
  insert into _probe_result values ('a_player_cannot_delete_a_photo_she_sees', '7', n::text);

  -- 5. The pros' board ------------------------------------------------------------
  begin
    perform pg_temp.act(CASEY);
    select string_agg(t.body || ':' || cardinality(t.photo_paths), ' | ' order by t.ord) into v
      from public.pro_clinic_messages(FAR) with ordinality as t(id, body, sent_at, photo_paths, ord);
  exception when others then v := sqlerrm;
  end;
  perform set_config('role', 'postgres', true);
  insert into _probe_result values ('a_pro_reads_the_board_newest_first',
    'Probe pool:0 | Probe all:1 | Probe six:6 | Probe upper:1 | Probe first use:1 | Probe positional three:0 | Probe named three:0',
    coalesce(v, 'NONE'));
  select pg_get_function_result(to_regprocedure('public.pro_clinic_messages(uuid)')) into v;
  insert into _probe_result values ('the_pro_board_has_four_columns',
    'TABLE(id uuid, body text, sent_at timestamp with time zone, photo_paths text[])', coalesce(v, 'NONE'));

  insert into _probe_result values ('a_pro_downloads_an_in_messages_photos', '6', pg_temp.sees(CASEY, six));
  insert into _probe_result values ('a_pro_downloads_an_everyone_photo', '1', pg_temp.sees(CASEY, array[F || 'all.jpg']));
  insert into _probe_result values ('a_pro_cannot_see_an_unpaid_photo', '0', pg_temp.sees(CASEY, array[F || 'unpaid.jpg']));
  insert into _probe_result values ('a_pro_cannot_see_an_unsent_photo', '0', pg_temp.sees(CASEY, array[F || 'spare.jpg', O || 'other.jpg']));
  insert into _probe_result values ('a_pro_cannot_sign_a_url', '0', pg_temp.sees(CASEY, six, 'storage.object.sign'));
  insert into _probe_result values ('a_player_cannot_see_an_unpaid_photo_not_hers', '0', pg_temp.sees(KEN, array[F || 'unpaid.jpg']));

  -- A message sent while the clinic was a draft is not on it (nobody was
  -- told); one sent after it was published is.
  perform pg_temp.act(TARA);
  draft := public.admin_upsert_clinic(null, 'Probe Draft Board', 'coed', now() + interval '3 days', 60, 8, null, null, null, null, null);
  perform public.send_clinic_message(draft.id, 'everyone', 'Probe while draft');
  perform set_config('role', 'postgres', true);
  update public.clinic_messages set sent_at = now() - interval '1 minute' where body = 'Probe while draft';
  v := pg_temp.try(CASEY, format('select set_config(''probe.v'', coalesce((select string_agg(body, '' | '') from public.pro_clinic_messages(%L)), ''''), true)', draft.id));
  if v = 'ok' then v := current_setting('probe.v'); end if;
  insert into _probe_result values ('a_draft_clinics_message_is_not_on_the_pro_board', '', v);
  perform pg_temp.act(TARA);
  perform public.publish_clinic(draft.id);
  perform public.send_clinic_message(draft.id, 'everyone', 'Probe after publish');
  v := pg_temp.try(CASEY, format('select set_config(''probe.v'', coalesce((select string_agg(body, '' | '') from public.pro_clinic_messages(%L)), ''''), true)', draft.id));
  if v = 'ok' then v := current_setting('probe.v'); end if;
  insert into _probe_result values ('only_messages_sent_once_published_are', 'Probe after publish', v);

  -- A juniors clinic, published, with a photo message to everyone: not on
  -- a pro's board, and its photo not theirs to download.
  perform pg_temp.act(TARA);
  jr := public.admin_upsert_clinic(null, 'Probe Juniors Board', 'juniors', now() + interval '3 days', 60, 8, null, null, null, null, null);
  perform public.publish_clinic(jr.id);
  perform set_config('role', 'postgres', true);
  insert into storage.objects (bucket_id, name) values ('clinic-photos', jr.id::text || '/kid.jpg');
  perform pg_temp.try(TARA, format('select public.send_clinic_message(%L, %L, %L, %L)', jr.id, 'everyone', 'Probe juniors photo', array[jr.id::text || '/kid.jpg']));
  v := pg_temp.try(CASEY, format('select set_config(''probe.v'', coalesce((select string_agg(body, '' | '') from public.pro_clinic_messages(%L)), ''''), true)', jr.id));
  if v = 'ok' then v := current_setting('probe.v'); end if;
  insert into _probe_result values ('a_juniors_clinic_is_not_on_the_pro_board', '', v);
  insert into _probe_result values ('a_pro_cannot_see_a_juniors_clinics_photo', '0', pg_temp.sees(CASEY, array[jr.id::text || '/kid.jpg']));
  insert into _probe_result values ('tara_sees_the_juniors_photo', '1', pg_temp.sees(TARA, array[jr.id::text || '/kid.jpg']));

  insert into _probe_result values ('a_player_cannot_read_the_pro_board', 'not_authorized',
    pg_temp.try(MARIA, format('select * from public.pro_clinic_messages(%L)', FAR)));
  insert into _probe_result values ('tara_is_not_a_pro', 'not_authorized',
    pg_temp.try(TARA, format('select * from public.pro_clinic_messages(%L)', FAR)));
  insert into _probe_result values ('anon_cannot_run_the_pro_board', 'f',
    coalesce(has_function_privilege('anon', to_regprocedure('public.pro_clinic_messages(uuid)'), 'execute')::text::char(1), 'NONE'));

  -- 6. The board -----------------------------------------------------------------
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

  -- 7. Grants (hard rule 11) and the policies --------------------------------------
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

  -- Every policy on the two storage tables, whatever its name or bucket: a
  -- policy for another bucket, or one with no bucket in it, is still a door.
  select coalesce(string_agg(tablename || ':' || policyname || ':' || cmd || ':' || array_to_string(roles, ','), '|'
                             order by tablename, policyname), '') into v
    from pg_policies where schemaname = 'storage' and tablename in ('objects', 'buckets');
  insert into _probe_result values ('storage_has_exactly_these_policies',
    'objects:clinic_photos_delete:DELETE:authenticated|objects:clinic_photos_read:SELECT:authenticated',
    v);

  -- 8. Ninety days ------------------------------------------------------------------
  begin
    select coalesce(string_agg(x, ',' order by x), '') into v
      from public.expired_clinic_photos(1000) x
     where x like 'd0000000-0000-0000-0000-00000000000%';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('only_photos_of_a_clinic_ended_over_90_days_ago_expire',
    'd0000000-0000-0000-0000-000000000003/old.jpg', v);
  insert into _probe_result values ('expiry_is_the_service_roles_alone', 't|f|f',
    coalesce(has_function_privilege('service_role', to_regprocedure('public.expired_clinic_photos(integer)'), 'execute')::text::char(1), 'NONE') || '|' ||
    coalesce(has_function_privilege('authenticated', to_regprocedure('public.expired_clinic_photos(integer)'), 'execute')::text::char(1), 'NONE') || '|' ||
    coalesce(has_function_privilege('anon', to_regprocedure('public.expired_clinic_photos(integer)'), 'execute')::text::char(1), 'NONE'));

  -- 9. Last, because it changes the fixtures: a canceled registration loses
  -- the everyone photo it could see.
  update public.registrations set status = 'canceled' where clinic_id = FAR and player_id = KEN_P;
  insert into _probe_result values ('a_canceled_registration_loses_an_everyone_photo', '0', pg_temp.sees(KEN, array[F || 'all.jpg']));
end $$;

select check_name,
       case when expected = actual then 'PASS' else 'FAIL' end as result,
       expected, actual
  from _probe_result;

rollback;
