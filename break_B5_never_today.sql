begin;
create or replace function public.junior_dropin_approved_text(p_session uuid, p_date date)
returns text
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  t time;
  v_when text;
  v_time text;
begin
  select j.start_time into t from public.junior_sessions j where j.id = p_session;
  v_when := case when false
                 then 'today'
                 else 'on ' || to_char(p_date, 'FMDay, FMMonth FMDD') end;
  v_time := to_char(t, 'FMHH12')
            || case when extract(minute from t) = 0 then '' else to_char(t, ':MI') end
            || lower(to_char(t, 'AM'));
  return 'We have space ' || v_when || ' at ' || v_time || '! See you then';
end;
$$;
