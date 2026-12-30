-- Slack: a team's owner can connect a Slack channel, and Kanbarn posts updates to it.
-- Run once in Supabase > SQL Editor, after 023_mentions.sql. Deploy slack-connect and notify
-- first, and put the new website online afterwards.

-- The Slack channel a team's updates go to. `url` is the secret address Slack gives for
-- posting to it: anyone who has it can post, so only server code reads this table, and
-- the website asks my_slack(). When Slack stops taking messages the address is
-- forgotten and `problem` says why, until the owner connects again.
create table public.slack_connections (
  team_id      uuid primary key references public.teams on delete cascade,
  url          text check (url ~ '^https://hooks\.slack\.com/services/[A-Za-z0-9]+/[A-Za-z0-9]+/[A-Za-z0-9]+$'),
  channel      text not null check (char_length(channel) <= 100),
  workspace    text not null check (char_length(workspace) <= 100),
  settings_url text check (settings_url ~ '^https://[a-z0-9.-]+\.slack\.com/'),
  problem      text check (problem in ('removed', 'archived', 'blocked')),
  tell_assigned boolean not null default true,
  tell_comment  boolean not null default true,
  tell_done     boolean not null default true,
  tell_new      boolean not null default false,
  wait_until   timestamptz,  -- Slack asked us to slow down
  connected_at timestamptz not null default now(),
  check ((url is null) = (problem is not null))
);
alter table public.slack_connections enable row level security;

-- One-time codes that tie someone coming back from Slack to the owner and team that
-- started connecting. They work once, for 10 minutes.
create table public.slack_codes (
  code       text primary key,
  team_id    uuid not null references public.teams on delete cascade,
  user_id    uuid not null references auth.users on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.slack_codes enable row level security;

-- Updates for Slack, kept for two days so they can be counted. The tickets aren't linked,
-- as deleting one must not reset the count. One row can be about many tickets.
create table public.slack_messages (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  kind       text not null check (kind in ('assigned', 'comment', 'done', 'new', 'test')),
  actor_id   uuid,
  actor_name text not null,
  whom       text not null default '',  -- who a ticket was given to, or empty if they took it
  tickets    uuid[] not null default '{}',
  created_at timestamptz not null default now(),
  sent_at    timestamptz
);
create index slack_messages_team_idx on public.slack_messages (team_id, created_at);
alter table public.slack_messages enable row level security;

-- Adds an update for the team's Slack channel, if it has one and wants this kind. Over a
-- limit only the update is skipped: the ticket or comment is still saved.
create function public.queue_slack(team uuid, what text, whom_name text, about uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members; fresh uuid[];
begin
  if not exists (select 1 from slack_connections c where c.team_id = team and c.url is not null and case what
      when 'assigned' then c.tell_assigned when 'comment' then c.tell_comment when 'done' then c.tell_done else c.tell_new end) then return; end if;
  select * into actor from team_members where user_id = auth.uid() and team_id = team;
  if not found then return; end if;
  perform 1 from teams where id = team for no key update;  -- one at a time, so the limit holds
  delete from slack_messages where team_id = team and created_at < now() - interval '2 days';
  if (select count(*) from slack_messages where team_id = team and created_at > now() - interval '24 hours') >= 200 then return; end if;
  -- The same thing again within 10 minutes isn't news.
  fresh := array(select x from unnest(about) x where not exists (select 1 from slack_messages m
    where m.team_id = team and m.kind = what and m.actor_id = actor.user_id and m.whom = whom_name
      and x = any (m.tickets) and m.created_at > now() - interval '10 minutes'));
  if cardinality(fresh) = 0 then return; end if;
  insert into slack_messages (team_id, kind, actor_id, actor_name, whom, tickets) values (team, what, actor.user_id, actor.name, whom_name, fresh);
end $$;
-- Runs once for each change, however many tickets it's about, so moving 50 is one update.
create function public.tickets_slack() returns trigger
language plpgsql security definer set search_path = public as $$
declare g record; me uuid := auth.uid();
begin
  if coalesce(current_setting('kanbarn.importing', true), '') = 'yes' then return null; end if;  -- see import_tickets
  if tg_op = 'INSERT' then
    -- One update for each new ticket. If new ones aren't wanted, who it's for still might be.
    for g in select f.*, exists (select 1 from slack_connections c where c.team_id = f.team_id and c.tell_new) as tell from now_rows f loop
      if g.tell then perform queue_slack(g.team_id, 'new', '', array[g.id]);
      elsif g.assignee_id is not null then
        perform queue_slack(g.team_id, 'assigned', case when g.assignee_id = me then '' else g.assignee end, array[g.id]);
      end if;
    end loop;
  else
    for g in select n.team_id, array_agg(n.id order by n.num) as ids from now_rows n join was_rows w on w.id = n.id
      where n.status = 'done' and w.status <> 'done' group by n.team_id
    loop perform queue_slack(g.team_id, 'done', '', g.ids); end loop;
    for g in select n.team_id, n.assignee_id, min(n.assignee) as name, array_agg(n.id order by n.num) as ids from now_rows n join was_rows w on w.id = n.id
      where n.assignee_id is not null and n.assignee_id is distinct from w.assignee_id group by n.team_id, n.assignee_id
    loop perform queue_slack(g.team_id, 'assigned', case when g.assignee_id = me then '' else g.name end, g.ids); end loop;
  end if;
  return null;
end $$;
create trigger tickets_slack_new after insert on public.tickets
  referencing new table as now_rows for each statement execute function public.tickets_slack();
create trigger tickets_slack_change after update on public.tickets
  referencing old table as was_rows new table as now_rows for each statement execute function public.tickets_slack();
create function public.comments_slack() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform queue_slack(new.team_id, 'comment', '', array[new.ticket_id]);  -- never the words
  return null;
end $$;
create trigger comments_slack after insert on public.ticket_comments
  for each row execute function public.comments_slack();

-- ------------------------------------------------------------------- Slack
-- What the Team tab shows. It never includes the address. Everyone can see where their
-- work is sent, and only the owner gets the settings.
create function public.my_slack() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce((select jsonb_build_object('connected', c.url is not null, 'channel', c.channel, 'workspace', c.workspace)
    || case when is_owner() then jsonb_build_object('problem', c.problem, 'settings_url', c.settings_url, 'assigned', c.tell_assigned,
         'comment', c.tell_comment, 'done', c.tell_done, 'new', c.tell_new) else '{}' end
    from slack_connections c where c.team_id = my_team()), '{"connected": false}');
$$;
create function public.set_slack(assigned boolean, comment boolean, done boolean, new boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  update slack_connections set tell_assigned = $1, tell_comment = $2, tell_done = $3, tell_new = $4 where team_id = my_team();
  if not found then raise exception 'Slack isn''t connected any more.'; end if;
end $$;
-- Forgets the address and drops anything waiting. The rows stay, without the details, so
-- connecting again can't reset the count.
create function public.drop_slack_messages(team uuid) returns void
language sql security definer set search_path = public as $$
  update slack_messages set sent_at = now(), actor_name = '', whom = '' where team_id = team and sent_at is null;
$$;
create function public.disconnect_slack() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  delete from slack_connections where team_id = my_team();
  perform drop_slack_messages(my_team());
end $$;

-- The rest are for the server functions only (slack-connect and notify).
create function public.new_slack_code(person uuid, team uuid) returns text
language plpgsql security definer set search_path = public as $$
declare made text := 'slack-' || replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  delete from slack_codes where created_at < now() - interval '10 minutes' or (user_id = person and team_id = team);
  insert into slack_codes (code, team_id, user_id) values (made, team, person);
  return made;
end $$;
-- Uses up a code. Gives the team, or null if it's wrong, old, used or someone else's, or
-- if they've stopped being the owner.
create function public.use_slack_code(person uuid, given text) returns uuid
language sql security definer set search_path = public as $$
  with used as (delete from slack_codes where code = given and user_id = person returning team_id, created_at)
  select u.team_id from used u join teams t on t.id = u.team_id
   where u.created_at > now() - interval '10 minutes' and t.owner_id = person and t.suspended_at is null;
$$;
create function public.save_slack(team uuid, new_url text, new_channel text, new_workspace text, new_settings text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform drop_slack_messages(team);  -- nothing meant for the old channel goes to the new one
  insert into slack_connections (team_id, url, channel, workspace, settings_url)
    values (team, new_url, left(new_channel, 100), left(new_workspace, 100), new_settings)
    on conflict (team_id) do update set url = excluded.url, channel = excluded.channel, workspace = excluded.workspace,
      settings_url = excluded.settings_url, problem = null, wait_until = null, connected_at = now();
end $$;
-- The address, for a test message. Up to 5 an hour.
create function public.test_slack(team uuid) returns text
language plpgsql security definer set search_path = public as $$
declare found_url text;
begin
  perform 1 from teams where id = team for no key update;
  select url into found_url from slack_connections where team_id = team and url is not null;
  if not found then raise exception 'Slack isn''t connected any more.'; end if;
  if (select count(*) from slack_messages where team_id = team and kind = 'test' and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'You''ve sent enough test messages for now. Try again in an hour.';
  end if;
  insert into slack_messages (team_id, kind, actor_name, sent_at) values (team, 'test', '', now());
  return found_url;
end $$;
-- Claims what's waiting, so two calls at once can't send the same thing. Anything over a
-- day old is too late. Leaves out tickets since deleted, in the bin, or moved out of Done.
create function public.claim_slack(teams uuid[]) returns table (team_id uuid, url text, items jsonb)
language sql security definer set search_path = public as $$
  with due as (
    update slack_messages s set sent_at = now() from slack_connections c, teams t
     where s.team_id = any ($1) and s.sent_at is null and s.created_at > now() - interval '1 day'
       and c.team_id = s.team_id and c.url is not null and coalesce(c.wait_until, now()) <= now()
       and t.id = s.team_id and t.suspended_at is null
    returning s.*, c.url as to_url)
  select d.team_id, d.to_url, jsonb_agg(jsonb_build_object('id', d.id, 'kind', d.kind, 'actor', d.actor_name, 'whom', d.whom,
      'tickets', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'num', k.num, 'title', k.title, 'board_id', b.id, 'board', b.name) order by k.num), '[]')
                  from tickets k join boards b on b.id = k.board_id
                  where k.id = any (d.tickets) and b.deleted_at is null and (d.kind <> 'done' or k.status = 'done'))) order by d.created_at, d.id)
    from due d group by d.team_id, d.to_url;
$$;
-- Slack was busy or unreachable: try again after this many seconds. Only if the team
-- hasn't connected somewhere else, or disconnected, in the meantime.
create function public.retry_slack(team uuid, old_url text, ids uuid[], secs int) returns void
language plpgsql security definer set search_path = public as $$
begin
  update slack_connections set wait_until = now() + make_interval(secs => least(greatest(secs, 1), 86400)) where team_id = team and url = old_url;
  if found then update slack_messages set sent_at = null where team_id = team and id = any (ids); end if;
end $$;
-- Slack won't take any more: forget the address and tell the owner why.
create function public.stop_slack(team uuid, old_url text, why text) returns void
language plpgsql security definer set search_path = public as $$
begin
  update slack_connections set url = null, problem = why where team_id = team and url = old_url;
  if found then perform drop_slack_messages(team); end if;
end $$;

create trigger a_stop_if_suspended before insert or update or delete on public.slack_connections
  for each row execute function public.stop_if_suspended();
create trigger mark_changed after insert or delete or update of url, channel, workspace, problem, tell_assigned, tell_comment, tell_done, tell_new on public.slack_connections
  for each row execute function public.mark_changed();

-- Tells the website whether the team has Slack connected.
create or replace function public.my_access() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'billing_enabled',      a.billing_enabled,
    'teams',                (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'is_owner', x.owner_id = auth.uid()) order by lower(x.name), x.id), '[]')
                             from teams x where x.id in (select my_teams())),
    'team_id',              t.id,
    'team_name',            t.name,
    'owner_id',             t.owner_id,
    'people_at',            t.people_at,
    'banned',               banned(),
    'free_for_life',        t.free_plan is not null,
    'suspended',            t.suspended_at is not null,
    'site_admin',           exists (select 1 from site_admins where user_id = auth.uid()),
    'slack',                exists (select 1 from slack_connections c where c.team_id = t.id and c.url is not null),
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

-- The tables are closed to the website, and only these functions are open to it.
revoke all on public.slack_connections, public.slack_codes, public.slack_messages from anon, authenticated;
grant select, insert, update, delete on public.slack_connections, public.slack_codes, public.slack_messages to service_role;
revoke execute on function public.queue_slack(uuid, text, text, uuid[]),
  public.tickets_slack(),
  public.comments_slack(),
  public.my_slack(),
  public.set_slack(boolean, boolean, boolean, boolean),
  public.drop_slack_messages(uuid),
  public.disconnect_slack(),
  public.new_slack_code(uuid, uuid),
  public.use_slack_code(uuid, text),
  public.save_slack(uuid, text, text, text, text),
  public.test_slack(uuid),
  public.claim_slack(uuid[]),
  public.retry_slack(uuid, text, uuid[], int),
  public.stop_slack(uuid, text, text) from public, anon, authenticated;
grant execute on function public.my_slack(), public.set_slack(boolean, boolean, boolean, boolean), public.disconnect_slack() to authenticated;
grant execute on function public.new_slack_code(uuid, uuid), public.use_slack_code(uuid, text), public.save_slack(uuid, text, text, text, text), public.test_slack(uuid),
  public.claim_slack(uuid[]), public.retry_slack(uuid, text, uuid[], int), public.stop_slack(uuid, text, text) to service_role;  -- server code only
