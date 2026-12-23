-- Once courts are live, a member Tara marks Non-member could no longer see or
-- cancel a booking they already had, and it kept the court. Seeing and
-- canceling your own then needs only your account. Before that nothing
-- changes: only a tester gets in. Booking still needs court_require_member.

create function public.court_require_booker()
returns uuid
language plpgsql stable
set search_path = public, pg_temp as $$
begin
  if coalesce(public.court_setting('courts_live'), 'false') <> 'true' then
    return public.court_require_member();
  end if;
  if not exists (select 1 from public.accounts where id = auth.uid() and deleted_at is null) then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  return auth.uid();
end; $$;
revoke all on function public.court_require_booker() from public, anon, authenticated;

create or replace function public.cancel_court_booking(p_booking uuid)
returns void
language plpgsql volatile security definer
set search_path = public, pg_temp as $$
declare v_uid uuid := public.court_require_booker();
begin
  update public.court_bookings
     set status = 'canceled', canceled_at = now(), canceled_by = v_uid
   where id = p_booking and account_id = v_uid
     and status = 'booked' and starts_at > now();
  if not found then
    raise exception 'not_cancelable' using errcode = 'P0001';
  end if;
end; $$;

create or replace function public.my_court_bookings()
returns table (
  id uuid, court integer, court_name text,
  starts_at timestamptz, ends_at timestamptz, playing_with text
)
language plpgsql stable security definer
set search_path = public, pg_temp as $$
declare v_uid uuid := public.court_require_booker();
begin
  return query
  select b.id, b.court::integer, c.name, b.starts_at, b.ends_at, b.playing_with
    from public.court_bookings b
    join public.courts c on c.number = b.court
   where b.account_id = v_uid and b.status = 'booked' and b.ends_at > now()
   order by b.starts_at;
end; $$;
