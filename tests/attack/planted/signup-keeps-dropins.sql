drop function junior_signup_covers_dropins(uuid,uuid) cascade;
create function junior_signup_covers_dropins(uuid,uuid) returns void language sql as 'select';
grant execute on function junior_signup_covers_dropins(uuid,uuid) to authenticated;
