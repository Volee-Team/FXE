drop index payments_one_live_dropin_fee; drop index payments_one_live_charge; drop index payments_one_live_session_fee;
do $$ declare r record; begin for r in select oid::regprocedure::text s from pg_proc where proname in('junior_has_live_fee','junior_one_class_fee_taken') loop execute 'drop function '||r.s||' cascade'; end loop; end $$;
create function junior_has_live_fee(uuid,uuid) returns boolean language sql as 'select false';
create function junior_one_class_fee_taken(uuid,uuid) returns boolean language sql as 'select false';
grant execute on function junior_has_live_fee(uuid,uuid), junior_one_class_fee_taken(uuid,uuid) to authenticated;
