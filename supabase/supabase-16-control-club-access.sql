-- Kiibo Control, database part 16. Run ONCE in the Supabase SQL Editor, AFTER Kiibo Studios parts 12 and 13.

-- one call that gives Control everything about a club's access: codes, counts, sport and blocked people
create or replace function public.admin_club_access(p_club uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_platform_admin() then raise exception 'Not allowed'; end if;
  delete from public.club_blocks where until < now();
  return (select jsonb_build_object(
      'code', c.join_code, 'password', s.password, 'password_version', c.password_version, 'sport', c.sport,
      'members', (select count(*) from public.club_members x where x.club_id = c.id and x.status = 'active'),
      'pending_role', (select count(*) from public.club_members x where x.club_id = c.id and x.status = 'active' and coalesce(x.approved, false) = false and x.role <> 'owner'),
      'blocked', coalesce((select jsonb_agg(jsonb_build_object('user_id', b.user_id, 'email', p.email, 'name', p.full_name, 'until', b.until) order by b.until desc)
                           from public.club_blocks b left join public.profiles p on p.id = b.user_id where b.club_id = c.id), '[]'::jsonb))
    from public.clubs c left join public.club_secrets s on s.club_id = c.id where c.id = p_club);
end $$;

-- remove someone from a club and block them from it (default 30 days, then the record disappears)
create or replace function public.admin_block_member(p_club uuid, p_user uuid, p_days int default 30) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_platform_admin() then raise exception 'Not allowed'; end if;
  if exists (select 1 from public.platform_admins where user_id = p_user) then raise exception 'You cannot block a platform owner'; end if;
  if exists (select 1 from public.club_members where club_id = p_club and user_id = p_user and role = 'owner') then
    raise exception 'That person owns the club. Change the owner first.'; end if;
  delete from public.club_members where club_id = p_club and user_id = p_user;
  insert into public.club_blocks (club_id, user_id, until, created_by)
  values (p_club, p_user, now() + make_interval(days => greatest(1, least(coalesce(p_days, 30), 365))), auth.uid())
  on conflict (club_id, user_id) do update set until = excluded.until, created_by = excluded.created_by;
  insert into public.audit_log (club_id, user_id, action, detail)
  values (p_club, auth.uid(), 'admin_block', (select email from public.profiles where id = p_user));
end $$;

revoke all on function public.admin_club_access(uuid) from public, anon;
revoke all on function public.admin_block_member(uuid, uuid, int) from public, anon;
grant execute on function public.admin_club_access(uuid) to authenticated;
grant execute on function public.admin_block_member(uuid, uuid, int) to authenticated;
-- set_club_password, regenerate_club_code, unblock_member and admin_set_club_sport (parts 12 and 13) already allow platform owners.
