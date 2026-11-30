-- 20261201000001_juniors_payment_kinds.sql
--
-- Juniors phase 2 (decision 0063): two new kinds of fee in the one ledger,
-- for a school-year session sign-up and for a drop-in. Alone in its own file
-- because a value added to an enum cannot be used in the transaction that
-- adds it; 20261201000002 uses them.
--
-- Nothing reads these values yet except 20261201000002. The adult fee kinds
-- (clinic_fee, late_cancel, no_show, refund) are unchanged.

alter type public.payment_kind add value if not exists 'session_fee';
alter type public.payment_kind add value if not exists 'dropin_fee';
