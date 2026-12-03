create or replace function public.junior_request_dropins(p_session uuid, p_child uuid, p_dates date[])
returns table (dropin_id uuid, class_date date, status text, price_cents integer)
language plpgsql security definer set search_path = public, pg_temp
as $$
#variable_conflict use_column
declare
  c   public.players;
  j   public.junior_sessions;
  m   boolean;
  d   date;
  v_price integer;
begin
  c := public.junior_own_child(p_child);
  perform public.junior_require_waiver(p_child);
  perform public.junior_require_card(auth.uid());

  select * into j from public.junior_sessions where id = p_session for share;
  if not found or j.status = 'draft'
     or not exists (select 1 from public.junior_programs g where g.id = j.program_id and g.active) then   -- L5
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;
  if j.status = 'canceled' then
    raise exception 'session_canceled' using errcode = 'P0001';
  end if;
  -- Any time once published (Tara, 2026-12-01, question 176: "Drop ins
  -- anytime"); her approval is the gate. Was: from public_opens_at.
  if p_dates is null or cardinality(p_dates) = 0 then
    raise exception 'dates_required' using errcode = '22023';
  end if;
  if cardinality(p_dates) > 60 then
    raise exception 'too_many_dates' using errcode = '22023';
  end if;
  if exists (select 1 from public.junior_session_signups s
              where s.session_id = p_session and s.player_id = p_child and s.status = 'in') then
    raise exception 'already_signed_up' using errcode = 'P0001';
  end if;

  foreach d in array p_dates loop
    if d is null or not public.junior_is_class_date(p_session, d) then
      raise exception 'not_a_class_date' using errcode = 'P0001';
    end if;
    if now() >= public.junior_class_starts_at(p_session, d) then
      raise exception 'class_started' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.junior_dropins x
                where x.session_id = p_session and x.player_id = p_child
                  and x.class_date = d and x.status = 'declined') then
      raise exception 'dropin_declined' using errcode = 'P0001';
    end if;
  end loop;

  m := public.family_is_member(c.account_id);
  v_price := case when m then j.dropin_member_price_cents else j.dropin_nonmember_price_cents end;
  -- A date already asked for or approved is left as it is: a second tap
  -- changes nothing (hard rule 3).
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  select p_session, p_child, auth.uid(), x.d, 'requested', m, v_price
    from (select distinct unnest(p_dates) as d) x
  on conflict (session_id, player_id, class_date) where status in ('requested', 'approved') do nothing;

  return query
    select x.id, x.class_date, x.status, x.price_cents
      from public.junior_dropins x
     where x.session_id = p_session and x.player_id = p_child
       and x.class_date = any (p_dates) and x.status in ('requested', 'approved')
     order by x.class_date;
end;
$$;