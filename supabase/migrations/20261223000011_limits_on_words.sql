-- send_clinic_message refuses an empty message and one over 2,000 characters,
-- as every other message of Tara's does.
--
-- Names stop at 60 characters and an account's phone at 40, the lengths
-- children and walk-ins already have. Cut, not refused, as add_my_child does,
-- and only when the column is written: a constraint would make an unrelated
-- update of an old long row fail.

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
  if btrim(coalesce(p_body, ''), E' \t\r\n') = '' then
    raise exception 'message_empty' using errcode = 'P0001';
  end if;
  if length(p_body) > 2000 then
    raise exception 'message_too_long' using errcode = 'P0001';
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

create function public.cut_long_names()
returns trigger
language plpgsql set search_path = public, pg_temp
as $$
begin
  new.first_name := left(new.first_name, 60);
  new.last_name  := left(new.last_name, 60);
  return new;
end;
$$;
create function public.cut_long_phone()
returns trigger
language plpgsql set search_path = public, pg_temp
as $$
begin
  new.phone := left(new.phone, 40);
  return new;
end;
$$;
create trigger cut_long_names before insert or update of first_name, last_name on public.accounts
  for each row execute function public.cut_long_names();
create trigger cut_long_names before insert or update of first_name, last_name on public.players
  for each row execute function public.cut_long_names();
create trigger cut_long_phone before insert or update of phone on public.accounts
  for each row execute function public.cut_long_phone();
revoke all on function public.cut_long_names() from public, anon, authenticated;
revoke all on function public.cut_long_phone() from public, anon, authenticated;
