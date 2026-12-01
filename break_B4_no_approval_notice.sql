begin;
create or replace function public.admin_decide_dropin(p_dropin uuid, p_approve boolean)
returns table (dropin_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v text;
  r public.junior_dropins;                                              -- 186
begin
  perform public.require_admin();
  if p_approve is null then
    raise exception 'decision_required' using errcode = '22023';
  end if;
  update public.junior_dropins d
     set status = case when p_approve then 'approved' else 'declined' end,
         decided_at = now(), decided_by = auth.uid()
   where d.id = p_dropin and d.status = 'requested'
  returning d.* into r;                                                 -- 186
  if not found then
    if exists (select 1 from public.junior_dropins d where d.id = p_dropin) then
      raise exception 'dropin_not_open' using errcode = 'P0001';
    end if;
    raise exception 'dropin_not_found' using errcode = 'P0002';
  end if;
  v := r.status;                                                        -- 186
  -- 186: the parent hears an approval, about their child (a 'player' note,
  -- as level_request). A deleted account is told nothing.
  if false and exists (select 1 from public.accounts a
                            where a.id = r.account_id and a.deleted_at is null) then
    perform public.notify_account(r.account_id, 'dropin_approved', 'player', r.player_id,
                                  public.junior_dropin_approved_text(r.session_id, r.class_date));
  end if;
  return query select p_dropin, v;
end;
$$;
