-- A pro's note on a walk-in who is already in the app was saved and shown to
-- nobody. It comes with the drop-in now, as the last column.

drop function public.admin_junior_dropins(uuid);
create function public.admin_junior_dropins(p_session uuid default null)
returns table (dropin_id uuid, session_id uuid, program_name text, class_date date, starts_at timestamptz,
               child_id uuid, child_first_name text, child_last_name text, age int,
               parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text,
               status text, was_member boolean, price_cents integer, price_set_by_admin boolean,
               no_show boolean, fee_state text, payment_id uuid, failure_code text, requested_at timestamptz, decided_at timestamptz,
               walkin_note text)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select d.id, j.id, g.name, d.class_date, public.junior_class_starts_at(j.id, d.class_date),
           p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.id, a.first_name, a.last_name, a.phone,
           d.status, d.was_member, d.price_cents, d.price_set_by_admin, d.no_show,
           public.junior_fee_state(null, d.id), f.id, f.failure_code, d.requested_at, d.decided_at,
           (select w.note from public.junior_walkins w
             where w.dropin_id = d.id and w.removed_at is null and w.note <> ''
             order by w.added_at desc, w.id limit 1)
      from public.junior_dropins d
      join public.junior_sessions j on j.id = d.session_id
      join public.junior_programs g on g.id = j.program_id
      join public.players p  on p.id = d.player_id
      join public.accounts a on a.id = d.account_id
      left join lateral (select x.id, x.failure_code from public.payments x
                          where x.junior_dropin_id = d.id and x.kind <> 'refund'
                            and x.replaced_at is null   -- the fee that stands, as junior_fee_state reads it
                          order by x.created_at desc, x.id desc limit 1) f on true
     where p_session is null or d.session_id = p_session
     order by d.class_date, (d.status = 'requested') desc, p.last_name, p.first_name, d.requested_at;
end;
$$;

revoke all on function public.admin_junior_dropins(uuid) from public, anon, authenticated;
grant execute on function public.admin_junior_dropins(uuid) to authenticated;
