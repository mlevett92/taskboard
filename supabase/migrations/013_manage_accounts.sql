-- Lets site admins ban people and make teams free for life. Run once in Supabase >
-- SQL Editor, after 012_admin.sql. Nothing already there is changed.
begin;

alter table public.teams add column free_plan text references public.plans check (free_plan <> 'free');  -- free for life, at this size

-- People who may not use the website. Their login is kept, so the same email address
-- can't be used to sign up again.
create table public.banned_people (
  user_id   uuid primary key references auth.users on delete cascade,
  banned_at timestamptz not null default now()
);
alter table public.banned_people enable row level security;

revoke all on public.banned_people from anon, authenticated;

create function public.banned() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from banned_people where user_id = auth.uid());
$$;
create or replace function public.my_team() returns uuid
language sql stable security definer set search_path = public as $$
  select team_id from team_members where user_id = auth.uid() and not banned();
$$;
create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from teams where owner_id = auth.uid()) and not banned();
$$;
create or replace function public.team_plan(team uuid) returns public.plans
language sql stable security definer set search_path = public as $$
  select p.* from plans p where p.id = case
    when not coalesce((select billing_enabled from app_settings), false) then 'team20'
    else coalesce((select t.free_plan from teams t where t.id = team),
                  (select s.plan from subscriptions s
                   where s.team_id = team and s.status in ('active', 'trialing', 'past_due')), 'free')
  end;
$$;
create or replace function public.my_access() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'billing_enabled',      a.billing_enabled,
    'team_id',              t.id,
    'team_name',            t.name,
    'owner_id',             t.owner_id,
    'people_at',            t.people_at,
    'banned',               banned(),
    'free_for_life',        t.free_plan is not null,
    'suspended',            t.suspended_at is not null,
    'site_admin',           exists (select 1 from site_admins where user_id = auth.uid()),
    'is_owner',             coalesce(t.owner_id = auth.uid(), false),
    'plan',                 p.id,
    'seats',                p.seats,
    'max_boards',           p.boards,
    'can_add_board',        can_add_board(),
    'status',               s.status,
    'current_period_end',   s.current_period_end,
    'cancel_at_period_end', coalesce(s.cancel_at_period_end, false)
  )
  from app_settings a
  left join teams t on t.id = my_team()
  left join lateral team_plan(t.id) p on t.id is not null
  left join subscriptions s on s.team_id = t.id;
$$;

-- A banned person belongs to no team (see my_team), so stop them starting or joining one.
create function public.stop_if_banned() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if banned() then raise exception 'This account has been banned.'; end if;
  return new;
end $$;
create trigger a_stop_if_banned before insert on public.teams
  for each row execute function public.stop_if_banned();
create trigger a_stop_if_banned before insert on public.team_members
  for each row execute function public.stop_if_banned();

create or replace function public.my_admin() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('admin', exists (select 1 from site_admins where user_id = auth.uid()), 'verified', is_admin(),
    'billing', (select billing_enabled from app_settings));
$$;
drop function public.admin_teams(text, int);
create function public.admin_teams(search text, page int) returns table (id uuid, name text, owner_name text, owner_email text,
  owner_id uuid, owner_banned boolean, owner_admin boolean, people int, boards int, plan text, free_for_life boolean, status text, ending boolean,
  storage bigint, created_at timestamptz, active_at timestamptz, suspended_at timestamptz, total bigint)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare q text := lower(trim(coalesce(search, '')));
begin
  perform must_be_admin();
  return query
    with hits as (
      select t.*, count(*) over () as n from teams t
      where q = '' or position(q in lower(t.name)) > 0
         or exists (select 1 from team_members m where m.team_id = t.id and (position(q in m.email) > 0 or position(q in lower(m.name)) > 0))
      order by t.changed_at desc, t.id
      limit 50 offset 50 * greatest(coalesce(page, 0), 0))
    select h.id, h.name, coalesce(o.name, ''), coalesce(o.email, ''), h.owner_id,
      exists (select 1 from banned_people x where x.user_id = h.owner_id), exists (select 1 from site_admins x where x.user_id = h.owner_id),
      (select count(*) from team_members m where m.team_id = h.id)::int,
      (select count(*) from boards b where b.team_id = h.id and b.deleted_at is null)::int,
      -- the team's own plan, even while payments are off and everyone has the largest
      coalesce(h.free_plan, case when s.status in ('active', 'trialing', 'past_due') then s.plan end, 'free'), h.free_plan is not null,
      s.status, coalesce(s.cancel_at_period_end, false), storage_used(h.id), h.created_at, h.changed_at, h.suspended_at, h.n
    from hits h left join team_members o on o.user_id = h.owner_id left join subscriptions s on s.team_id = h.id
    order by h.changed_at desc, h.id;
end $$;
create or replace function public.admin_team(team uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform must_be_admin();
  return (select jsonb_build_object(
    'people', (select jsonb_agg(jsonb_build_object('id', m.user_id, 'name', m.name, 'email', m.email, 'joined_at', m.joined_at, 'owner', m.user_id = t.owner_id,
                 'banned', exists (select 1 from banned_people x where x.user_id = m.user_id), 'admin', exists (select 1 from site_admins x where x.user_id = m.user_id)) order by m.joined_at, m.user_id)
               from team_members m where m.team_id = t.id),
    'tickets', (select count(*) from tickets k where k.team_id = t.id),
    'files', (select count(*) from ticket_attachments a where a.team_id = t.id and a.ready),
    'invites', (select count(*) from team_invites i where i.team_id = t.id and i.expires_at > now()),
    'emails_today', (select count(*) from email_log e where e.team_id = t.id and e.created_at > now() - interval '24 hours'),
    'current_period_end', s.current_period_end, 'cancel_at_period_end', coalesce(s.cancel_at_period_end, false))
    from teams t left join subscriptions s on s.team_id = t.id where t.id = team);
end $$;
create function public.note_admin(by_admin uuid, what text, about_what text, why text) returns void
language sql security definer set search_path = public as $$
  insert into admin_log (admin_id, admin_email, action, about, reason)
    select u.id, coalesce(u.email, ''), what, left(about_what, 200), left(trim(coalesce(why, '')), 300) from auth.users u where u.id = by_admin;
$$;
create or replace function public.log_admin(what text, about_what text, why text) returns void
language sql security definer set search_path = public as $$
  select note_admin(auth.uid(), what, about_what, why);
$$;
-- Bans someone, or lifts a ban. It works straight away: my_team() and is_owner() stop
-- counting them, and Supabase ends their sign-ins and refuses new ones.
create function public.admin_ban(person uuid, ban boolean, why text) returns void
language plpgsql security definer set search_path = public as $$
declare addr text;
begin
  perform must_be_admin();
  if ban and trim(coalesce(why, '')) = '' then raise exception 'Give a reason, so there''s a record of why.'; end if;
  select coalesce(email, '') into addr from auth.users where id = person;
  if not found then raise exception 'That account has been deleted.'; end if;
  if exists (select 1 from site_admins where user_id = person) then raise exception 'Site admins can''t be banned.'; end if;
  if ban then insert into banned_people (user_id) values (person) on conflict do nothing;
  else delete from banned_people where user_id = person; end if;
  if not found then raise exception 'That has already been done. Reload the page.'; end if;
  -- Not 'infinity': Supabase's sign-in server can't read it.
  update auth.users set banned_until = case when ban then now() + interval '100 years' end where id = person;
  if ban then delete from auth.sessions where user_id = person; end if;
  perform log_admin(case when ban then 'Banned an account' else 'Lifted a ban' end, addr, why);
end $$;

-- Gives a team a plan for nothing, for as long as it exists, or takes it away (null).
-- It's kept apart from subscriptions, which only Stripe's webhook writes.
create function public.set_free_plan(by_admin uuid, team uuid, new_plan text, why text) returns void
language plpgsql security definer set search_path = public as $$
declare t teams; used int; room int;
begin
  if trim(coalesce(why, '')) = '' then raise exception 'Give a reason, so there''s a record of why.'; end if;
  select * into t from teams where id = team for update;
  if not found then raise exception 'That team has been deleted.'; end if;
  if t.free_plan is not distinct from new_plan then raise exception 'That has already been done. Reload the page.'; end if;
  if new_plan is not null then
    select seats into room from plans where id = new_plan and id <> 'free';
    if not found then raise exception 'Choose a size.'; end if;
    select (select count(*) from team_members m where m.team_id = t.id) + (select count(*) from team_invites i where i.team_id = t.id and i.expires_at > now()) into used;
    if used > room then raise exception 'That size is too small. The team has % people, counting invitations.', used; end if;
  end if;
  update teams set free_plan = new_plan, changed_at = now() where id = t.id;
  perform note_admin(by_admin, case when new_plan is null then 'Ended free for life' when t.free_plan is null then 'Made a team free for life' else 'Changed a free-for-life size' end,
    t.name || case when new_plan is null then '' else ', up to ' || room || ' people' end, why);
end $$;
create function public.admin_set_plan(team uuid, new_plan text, why text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform must_be_admin();
  -- The admin-account function deals with these, because Stripe has to be told too.
  if exists (select 1 from subscriptions s where s.team_id = team and s.status in ('active', 'trialing', 'past_due')) then
    raise exception 'This team is paying through Stripe. Reload the page and try again.';
  end if;
  perform set_free_plan(auth.uid(), team, new_plan, why);
end $$;

revoke execute on function public.banned(), public.stop_if_banned(), public.admin_teams(text, int), public.note_admin(uuid, text, text, text),
  public.admin_ban(uuid, boolean, text), public.set_free_plan(uuid, uuid, text, text), public.admin_set_plan(uuid, text, text) from public, anon, authenticated;
grant execute on function public.admin_teams(text, int), public.admin_ban(uuid, boolean, text), public.admin_set_plan(uuid, text, text) to authenticated;
grant execute on function public.set_free_plan(uuid, uuid, text, text), public.note_admin(uuid, text, text, text) to service_role;

commit;
