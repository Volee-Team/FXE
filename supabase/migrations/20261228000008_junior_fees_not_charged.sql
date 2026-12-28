-- 20261228000008_junior_fees_not_charged.sql
--
-- Junior fees Tara could charge now and has not, one row per class day, for
-- Action Needed. An adult clinic has had this since 20260927100003 ("ended, not
-- charged yet"); a junior fee showed only inside its own session's page.
--
-- A drop-in counts once its class has ended (that is when Charge appears). A
-- session sign-up can be charged at any time (decision 0063); it counts once
-- the session's first class has ended, and is listed under that day.
--
-- Left out, so that every row can be cleared by charging: a fee of zero, a
-- card fee on its way or taken, a decline (admin_junior_fees_to_follow_up has
-- it, and Resolved ends it), a refunded fee, a family with no card saved, and
-- the second booking of one class (20261228000006).

create or replace function public.admin_junior_fees_not_charged()
returns table (session_id uuid, name text, class_date date, children integer, amount_cents integer)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  if not public.payments_enabled() then return; end if;
  return query
    select j.id, coalesce(nullif(btrim(j.title), ''), g.name), b.class_date,
           count(distinct b.player_id)::integer, sum(b.price_cents)::integer
      from (select s.session_id, s.player_id, s.account_id, s.price_cents, s.id as signup_id, null::uuid as dropin_id,
                   (select min(x) from public.junior_session_dates(s.session_id) x) as class_date
              from public.junior_session_signups s
             where s.status = 'in' and s.price_cents > 0 and s.paid_at is null
            union all
            select d.session_id, d.player_id, d.account_id, d.price_cents, null, d.id, d.class_date
              from public.junior_dropins d
             where d.status = 'approved' and d.price_cents > 0 and d.paid_at is null) b
      join public.junior_sessions j on j.id = b.session_id
      join public.junior_programs g on g.id = j.program_id
      join public.accounts a on a.id = b.account_id and a.stripe_customer_id is not null and a.card_last4 is not null
     where public.junior_class_ends_at(j.id, b.class_date) <= now()
       and public.junior_fee_state(b.signup_id, b.dropin_id) = 'not_charged'
       and not public.junior_one_class_fee_taken(j.id, b.player_id)
     group by j.id, g.name, b.class_date
     order by b.class_date, 2, j.id;
end;
$$;
revoke all on function public.admin_junior_fees_not_charged() from public, anon;
grant execute on function public.admin_junior_fees_not_charged() to authenticated;
