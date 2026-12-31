-- tests/size/seed.sql: a club the size of the real one, on top of the seed.
--
-- LOCAL ONLY (scripts/size-check.sh runs it, then resets). The seed has six
-- clinics, so a list cut at 12 looked complete until Tara scrolled
-- (2026-12-26). Sizes counted on hosted 2026-12-28, and this makes more of
--   523 accounts, 653 players (130 children), 170 clinics (139 past, 31 ahead, a third
--   canceled), 2,458 registrations (at most 67 in one clinic, 15 waiting, 58
--   for one player), 1,039 payments, 7,475 notices (at most 540 for one).
-- Every person here is made up.
\set ON_ERROR_STOP on
begin;
select setseed(0.28);
set local session_replication_role = replica;   -- no pushes, no welcome notices

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at,
                        confirmation_token, recovery_token, email_change_token_new, email_change)
select ('5a000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated',
       'authenticated', 'size' || i || '@fxe.test', crypt('password', gen_salt('bf', 4)), now(), now(), now(), '', '', '', ''
  from generate_series(1, 700) i;

insert into public.accounts (id, first_name, last_name, email, phone, account_type, role, created_at, card_brand, card_last4, card_added_at, stripe_customer_id)
select ('5a000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid,
       (array['Anna','Beth','Cara','Dora','Ella','Fay','Greg','Hank','Ivan','Jack'])[1 + i % 10], 'Size' || i,
       'size' || i || '@fxe.test', '704-555-' || lpad((1000 + i)::text, 4, '0'), 'adult', 'member', now() - (i || ' hours')::interval,
       case when i % 4 > 0 then 'visa' end, case when i % 4 > 0 then '4242' end, case when i % 4 > 0 then now() end, case when i % 4 > 0 then 'cus_size' || i end
  from generate_series(1, 700) i;

insert into public.players (id, account_id, kind, first_name, last_name, adult_rating, is_member, gender, created_at)
select ('5b000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, a.id, 'adult', a.first_name, a.last_name,
       2.0 + 0.5 * (i % 7), i % 3 > 0, case when i % 3 > 0 then 'female' else 'male' end::player_gender, a.created_at
  from generate_series(1, 700) i join public.accounts a on a.email = 'size' || i || '@fxe.test';

insert into public.players (id, account_id, kind, first_name, last_name, date_of_birth, is_member)
select ('5c000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid, ('5a000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid,
       'junior', 'Kid' || i, 'Size' || i, current_date - (365 * (5 + i % 12)) - i, i % 3 > 0
  from generate_series(1, 150) i;

insert into public.waiver_acceptances (account_id, version, legal_name, email)
select a.id, w.version, a.first_name || ' ' || a.last_name, a.email from public.accounts a, public.current_waiver() w where a.email like 'size%';

-- 240 clinics, five a week, from 40 weeks ago to seven ahead; every fifth was
-- canceled and put up again under the same name, as Tara does.
insert into public.clinics (id, name, audience, category, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, closes_at,
                            internal_capacity, status, canceled_at, member_price_cents, nonmember_price_cents, published_at)
select ('5d000000-0000-0000-0000-' || lpad(i::text, 12, '0'))::uuid,
       (array['Ladies 3.0+','Coed Cardio','Men''s 3.0+','Ladies 105','Coed Doubles'])[1 + i % 5],
       (array['ladies','coed','men','ladies','coed'])[1 + i % 5]::clinic_audience, 'Clinic', s, s + interval '1 hour', 60,
       public.member_opens_at(s), public.public_opens_at(s), s - interval '3 hours', 12 + i % 20,
       case when i % 5 = 0 then 'canceled' else 'published' end::clinic_status, case when i % 5 = 0 then s - interval '2 days' end, 1800, 2300, s - interval '9 days'
  from generate_series(1, 240) i,
       lateral (select ((date_trunc('day', now() at time zone 'America/New_York') - interval '280 days' + ((i * 7 / 5) || ' days')::interval + interval '9 hours'
                         + ((i % 4) || ' hours')::interval) at time zone 'America/New_York') as s) t;

-- About 15 people a clinic, 70 in the busiest; people come to what their
-- gender allows. Player 1 is in as many as she can be.
insert into public.registrations (clinic_id, player_id, status, source, registered_at, canceled_at, price_cents_charged, was_member, duration_minutes, paid)
select c.id, p.id, st::registration_status, 'self', c.member_opens_at + (rn || ' minutes')::interval,
       case when st = 'canceled' then c.starts_at - interval '1 day' end, case when p.is_member then 1800 else 2300 end, p.is_member, 60, false
  from (select c.*, row_number() over (order by starts_at) as k from public.clinics c where c.id::text like '5d%') c
  cross join lateral (
    select p.*, row_number() over (order by (p.last_name <> 'Size1'), md5(p.id::text || c.id::text)) as rn
      from public.players p where p.id::text like '5b%' and (c.audience = 'coed' or p.gender = case c.audience when 'men' then 'male' else 'female' end::player_gender)) p
  cross join lateral (select case when p.rn <= c.internal_capacity then case when p.rn % 9 = 4 then 'canceled' else 'in' end else 'pool' end as st) x
 where p.rn <= case when c.k % 40 = 0 then 70 else 8 + c.k % 16 end;

insert into public.payments (registration_id, account_id, kind, amount_cents, status, stripe_payment_intent_id, livemode, created_at)
select r.id, p.account_id, 'clinic_fee', r.price_cents_charged, case when random() < 0.01 then 'failed' else 'succeeded' end::payment_status,
       'pi_size_' || r.id, true, c.ends_at + interval '1 hour'
  from public.registrations r join public.players p on p.id = r.player_id join public.clinics c on c.id = r.clinic_id
 where r.status = 'in' and c.status = 'published' and c.ends_at < now() - interval '2 days' and c.id::text like '5d%';
update public.registrations r set paid = true from public.payments x where x.registration_id = r.id and x.status = 'succeeded' and x.stripe_payment_intent_id like 'pi_size%';

insert into public.notifications (account_id, type, entity_type, entity_id, body, created_at, read_at)
select a.id, 'clinic_message', 'clinic', ('5d000000-0000-0000-0000-' || lpad((1 + i % 240)::text, 12, '0'))::uuid, 'Notice ' || i, now() - (i || ' hours')::interval,
       case when i > 5 then now() end
  from public.accounts a, generate_series(1, 12) i where a.email like 'size%';
insert into public.notifications (account_id, type, entity_type, entity_id, body, created_at, read_at)
select '11111111-1111-1111-1111-111111111111', 'player_canceled', 'clinic', ('5d000000-0000-0000-0000-' || lpad((1 + i % 240)::text, 12, '0'))::uuid,
       'Anna Size' || i || ' canceled', now() - (i || ' hours')::interval, case when i > 25 then now() end from generate_series(1, 1100) i;
commit;
analyze;
select 'accounts ' || (select count(*) from accounts) || ', players ' || (select count(*) from players) || ', clinics ' || (select count(*) from clinics)
  || ', registrations ' || (select count(*) from registrations) || ' (most in one ' || (select max(n) from (select count(*) n from registrations group by clinic_id) x)
  || ', for one player ' || (select max(n) from (select count(*) n from registrations group by player_id) x) || '), payments ' || (select count(*) from payments)
  || ', notices ' || (select count(*) from notifications) as size;
