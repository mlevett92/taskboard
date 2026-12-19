-- Site admins, suspending a team, and error reports. Run once in Supabase > SQL
-- Editor, after 011_email_limits.sql. Nothing already there is changed. Then make
-- yourself an admin: see "The admin page" in README.md.
begin;

alter table public.teams add column suspended_at timestamptz;  -- set by a site admin

-- ------------------------------------------------------------- site admins
-- The people who run the website, not a team. Nobody can be added from the website:
-- it takes a line of SQL (see README). No policies on any of these tables. The admin
-- page only uses the admin_ functions below.
create table public.site_admins (
  user_id  uuid primary key references auth.users on delete cascade,
  added_at timestamptz not null default now()
);
-- What admins have changed. Kept even if the admin's login is deleted.
create table public.admin_log (
  id          uuid primary key default gen_random_uuid(),
  admin_id    uuid references auth.users on delete set null,
  admin_email text not null,
  action      text not null,
  about       text not null,
  reason      text not null default '',
  created_at  timestamptz not null default now()
);
create index admin_log_created_idx on public.admin_log (created_at);
-- Things that went wrong on people's screens. The same problem is one row, counted.
create table public.error_reports (
  id          uuid primary key default gen_random_uuid(),
  fingerprint text not null unique,
  message     text not null,
  place       text not null,
  page        text not null,
  browser     text not null,
  signed_in   boolean not null,
  times       int not null default 1,
  first_seen  timestamptz not null default now(),
  last_seen   timestamptz not null default now(),
  fixed_at    timestamptz
);
create index error_reports_seen_idx on public.error_reports (last_seen);
create table public.error_people (
  error_id uuid not null references public.error_reports on delete cascade,
  user_id  uuid not null references auth.users on delete cascade,
  primary key (error_id, user_id)
);
alter table public.site_admins enable row level security;
alter table public.admin_log enable row level security;
alter table public.error_reports enable row level security;
alter table public.error_people enable row level security;

revoke all on public.site_admins, public.admin_log, public.error_reports, public.error_people from anon, authenticated;

-- A site admin can suspend a team. It can still read and download everything.
create function public.suspended() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from teams where id = my_team() and suspended_at is not null);
$$;

create or replace function public.can_edit_board(board uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from boards b
    where b.id = board and b.team_id = my_team() and b.deleted_at is null and not suspended()
      and ((team_plan(b.team_id)).id <> 'free'
           or (is_owner() and b.id = (select o.id from boards o where o.team_id = b.team_id and o.deleted_at is null
                                      order by o.created_at, o.id limit 1))));
$$;
create or replace function public.can_add_board() returns boolean
language sql stable security definer set search_path = public as $$
  select my_team() is not null and not suspended()
    and ((team_plan(my_team())).id <> 'free' or is_owner())
    and (select count(*) from boards where team_id = my_team() and deleted_at is null) < (team_plan(my_team())).boards;
$$;
create or replace function public.stray_files() returns setof text
language plpgsql security definer set search_path = public as $$
begin
  if suspended() then return; end if;
  delete from boards where team_id = my_team() and deleted_at <= now() - interval '30 days';  -- their time in the bin is up
  delete from ticket_attachments where team_id = my_team() and not ready and created_at < now() - interval '1 hour';
  return query select o.name from storage.objects o
    where o.bucket_id = 'attachments' and o.name like my_team() || '/%'
      and not exists (select 1 from ticket_attachments a where o.name = a.team_id || '/' || a.id)
    limit 500;
end $$;
create or replace function public.my_access() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'billing_enabled',      a.billing_enabled,
    'team_id',              t.id,
    'team_name',            t.name,
    'owner_id',             t.owner_id,
    'people_at',            t.people_at,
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

-- Stops every change by a suspended team, however it's made. People can still leave,
-- edit their own profile and delete their account: changes that follow from those
-- happen inside other triggers, which is what pg_trigger_depth() checks.
create function public.stop_if_suspended() returns trigger
language plpgsql security definer set search_path = public as $$
declare team uuid := my_team();
begin
  if tg_table_name = 'team_members' then team := new.team_id; end if;
  if auth.uid() is not null and pg_trigger_depth() = 1
     and exists (select 1 from teams where id = team and suspended_at is not null) then
    raise exception 'This team is suspended, so nothing in it can be changed.';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
create trigger a_stop_if_suspended before update of name, owner_id on public.teams
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert on public.team_members
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update on public.team_invites
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.boards
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.tickets
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_comments
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_attachments
  for each row execute function public.stop_if_suspended();

-- ---------------------------------------------------------- the admin page
-- Being on the list isn't enough: the person must also have entered a code from their
-- authenticator app, which Supabase records in the sign-in as level "aal2".
create function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from site_admins where user_id = auth.uid()) and coalesce(auth.jwt() ->> 'aal', '') = 'aal2';
$$;
create function public.my_admin() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('admin', exists (select 1 from site_admins where user_id = auth.uid()), 'verified', is_admin());
$$;
create function public.must_be_admin() returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'Only site admins can do that.' using errcode = '42501'; end if;
end $$;

-- None of these return the names of boards, or anything from tickets, comments or files.
create function public.admin_teams(search text, page int) returns table (id uuid, name text, owner_name text, owner_email text,
  people int, boards int, plan text, status text, storage bigint, created_at timestamptz, active_at timestamptz, suspended_at timestamptz, total bigint)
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
    select h.id, h.name, coalesce(o.name, ''), coalesce(o.email, ''),
      (select count(*) from team_members m where m.team_id = h.id)::int,
      (select count(*) from boards b where b.team_id = h.id and b.deleted_at is null)::int,
      (team_plan(h.id)).id, s.status, storage_used(h.id), h.created_at, h.changed_at, h.suspended_at, h.n
    from hits h left join team_members o on o.user_id = h.owner_id left join subscriptions s on s.team_id = h.id
    order by h.changed_at desc, h.id;
end $$;
create function public.admin_team(team uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform must_be_admin();
  return (select jsonb_build_object(
    'people', (select jsonb_agg(jsonb_build_object('name', m.name, 'email', m.email, 'joined_at', m.joined_at, 'owner', m.user_id = t.owner_id) order by m.joined_at, m.user_id)
               from team_members m where m.team_id = t.id),
    'tickets', (select count(*) from tickets k where k.team_id = t.id),
    'files', (select count(*) from ticket_attachments a where a.team_id = t.id and a.ready),
    'invites', (select count(*) from team_invites i where i.team_id = t.id and i.expires_at > now()),
    'emails_today', (select count(*) from email_log e where e.team_id = t.id and e.created_at > now() - interval '24 hours'),
    'current_period_end', s.current_period_end, 'cancel_at_period_end', coalesce(s.cancel_at_period_end, false))
    from teams t left join subscriptions s on s.team_id = t.id where t.id = team);
end $$;
create function public.log_admin(what text, about_what text, why text) returns void
language sql security definer set search_path = public as $$
  insert into admin_log (admin_id, admin_email, action, about, reason)
    select u.id, coalesce(u.email, ''), what, left(about_what, 200), left(trim(coalesce(why, '')), 300) from auth.users u where u.id = auth.uid();
$$;
create function public.admin_suspend(team uuid, suspend boolean, why text) returns void
language plpgsql security definer set search_path = public as $$
declare team_name text;
begin
  perform must_be_admin();
  if suspend and trim(coalesce(why, '')) = '' then raise exception 'Give a reason, so there''s a record of why.'; end if;
  -- changed_at tells the team's open pages to fetch what they may do again.
  update teams t set suspended_at = case when suspend then now() end, changed_at = now()
   where t.id = team and (t.suspended_at is not null) <> suspend returning t.name into team_name;
  if not found then raise exception 'That team has already been changed. Reload the page.'; end if;
  perform log_admin(case when suspend then 'Suspended a team' else 'Lifted a suspension' end, team_name, why);
end $$;

-- Error reports. Anyone can send one, signed in or not, so the text is cleaned and cut
-- short here, and there's a limit on new ones. Nothing people typed should be kept.
create function public.clean_report(words text, most int) returns text
language sql immutable set search_path = public as $$
  select left(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(left(coalesce(words, ''), 2000),
    '[[:cntrl:]]+', ' ', 'g'),
    '"[^"]*("|$)', '"…"', 'g'),
    '(^|[^[:alnum:]])''(?![A-Za-z0-9_.$-]{1,40}'')[^'']*(''|$)', '\1''…''', 'g'),
    '[^[:space:]@]+@[^[:space:]@]+', '[email]', 'g'),
    '[0-9a-f]{8}-[0-9a-f-]{27}', '[id]', 'gi'),
    '[0-9]{5,}', '[number]', 'g'), most);
$$;
create function public.report_error(what text, place text, page text, browser text) returns void
language plpgsql security definer set search_path = public as $$
declare
  msg text := clean_report(what, 300); spot text := clean_report(place, 120); mark text; report uuid; person uuid := auth.uid();
begin
  if trim(msg) = '' then return; end if;
  mark := md5(msg || '|' || spot);
  delete from error_reports where last_seen < now() - interval '30 days';
  -- Signed-out visitors have their own limit, so they can't crowd out everyone else.
  if not exists (select 1 from error_reports where fingerprint = mark)
     and (select count(*) from error_reports where signed_in = (person is not null) and first_seen > now() - interval '1 hour') >= 50 then return; end if;
  insert into error_reports as e (fingerprint, message, place, page, browser, signed_in)
    values (mark, msg, spot, case when page ~ '^[a-z ]{1,30}$' then page else 'unknown' end,
            case when browser ~ '^[A-Za-z0-9 .]{1,60}$' then browser else 'unknown' end, person is not null)
    on conflict (fingerprint) do update set times = e.times + 1, last_seen = now(), fixed_at = null, browser = excluded.browser, page = excluded.page
    returning e.id into report;
  if person is not null then insert into error_people values (report, person) on conflict do nothing; end if;
end $$;
create function public.admin_errors() returns table (id uuid, message text, place text, page text, browser text, times int, people int,
  first_seen timestamptz, last_seen timestamptz, fixed_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform must_be_admin();
  return query select e.id, e.message, e.place, e.page, e.browser, e.times,
      (select count(*) from error_people p where p.error_id = e.id)::int, e.first_seen, e.last_seen, e.fixed_at
    from error_reports e where e.last_seen > now() - interval '30 days'
    order by (e.fixed_at is not null), e.last_seen desc, e.id limit 200;
end $$;
create function public.admin_fix_error(report uuid, fixed boolean) returns void
language plpgsql security definer set search_path = public as $$
declare msg text;
begin
  perform must_be_admin();
  update error_reports e set fixed_at = case when fixed then now() end where e.id = report returning e.message into msg;
  if not found then raise exception 'That error isn''t in the list any more.'; end if;
  perform log_admin(case when fixed then 'Marked an error as fixed' else 'Reopened an error' end, msg, '');
end $$;
create function public.admin_activity() returns table (admin_email text, action text, about text, reason text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform must_be_admin();
  return query select a.admin_email, a.action, a.about, a.reason, a.created_at from admin_log a order by a.created_at desc, a.id limit 200;
end $$;

revoke execute on function public.suspended(), public.stop_if_suspended(), public.is_admin(), public.my_admin(), public.must_be_admin(), public.admin_teams(text, int), public.admin_team(uuid),
  public.log_admin(text, text, text), public.admin_suspend(uuid, boolean, text), public.clean_report(text, int), public.report_error(text, text, text, text),
  public.admin_errors(), public.admin_fix_error(uuid, boolean), public.admin_activity() from public, anon, authenticated;
-- Each admin_ function checks for itself that the caller is an admin.
grant execute on function public.my_admin(), public.admin_teams(text, int), public.admin_team(uuid), public.admin_suspend(uuid, boolean, text),
  public.admin_errors(), public.admin_fix_error(uuid, boolean), public.admin_activity() to authenticated;
grant execute on function public.report_error(text, text, text, text) to anon, authenticated;

commit;
