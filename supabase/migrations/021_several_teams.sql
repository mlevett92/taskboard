-- Lets one account be in several teams, each with its own boards, people, files and plan.
-- Run once in Supabase > SQL Editor, after 020_column_order.sql. The website that's online
-- now keeps working afterwards. Then update the server functions, and put the new website
-- online last (see README).

-- Being in a team is now one row for each person in each team.
alter table public.tickets drop constraint tickets_assignee_id_fkey;
alter table public.notifications drop constraint notifications_user_id_fkey;
alter table public.team_members drop constraint team_members_pkey;
alter table public.team_members add primary key (team_id, user_id);
create index team_members_user_idx on public.team_members (user_id, joined_at);
alter table public.tickets add constraint tickets_assignee_id_fkey
  foreign key (team_id, assignee_id) references public.team_members (team_id, user_id);
alter table public.notifications add constraint notifications_user_id_fkey
  foreign key (team_id, user_id) references public.team_members (team_id, user_id) on delete cascade;
-- And one person can own more than one.
alter table public.teams drop constraint teams_owner_id_key;
create index teams_owner_idx on public.teams (owner_id);

create or replace function public.my_teams() returns setof uuid
language sql stable security definer set search_path = public as $$
  select team_id from team_members where user_id = auth.uid() and not banned();
$$;

create or replace function public.my_team() returns uuid
language sql stable security definer set search_path = public as $$
  select case when h.asked is null
    then (select m.team_id from team_members m where m.user_id = auth.uid() order by m.joined_at, m.team_id limit 1)
    else (select m.team_id from team_members m where m.user_id = auth.uid() and m.team_id::text = h.asked) end
  from (select nullif(nullif(current_setting('request.headers', true), '')::json ->> 'x-team', '') as asked) h
  where not banned();
$$;

create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from teams where id = my_team() and owner_id = auth.uid());
$$;

create or replace function public.can_edit_board(board uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from boards b join teams t on t.id = b.team_id
    where b.id = board and b.team_id in (select my_teams()) and b.deleted_at is null and t.suspended_at is null
      and ((team_plan(b.team_id)).id <> 'free'
           or (t.owner_id = auth.uid() and b.id = (select o.id from boards o where o.team_id = b.team_id and o.deleted_at is null
                                      order by o.created_at, o.id limit 1))));
$$;

create or replace function public.comments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  select user_id, name into new.author_id, new.author_name from team_members where user_id = auth.uid() and team_id = new.team_id;
  new.created_at := now();
  return new;
end $$;

create or replace function public.queue_email(people uuid[], about uuid, what text, words text) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members; m team_members; day timestamptz := now() - interval '24 hours';
begin
  select * into actor from team_members where user_id = auth.uid()
    and team_id = coalesce((select t.team_id from tickets t where t.id = about), my_team());
  if not found then return; end if;
  perform 1 from teams where id = actor.team_id for no key update;  -- one at a time, so the limits hold
  delete from notifications where team_id = actor.team_id and created_at < now() - interval '7 days';
  for m in select * from team_members x
    where x.user_id = any (people) and x.team_id = actor.team_id and x.user_id <> actor.user_id and x.email_me
  loop
    -- Over a limit, only the email is skipped. The ticket or comment is still saved.
    if what = 'owner' then
      continue when exists (select 1 from email_log where email = m.email and kind = what and created_at > now() - interval '1 hour');
    else
      -- Giving someone the same ticket again within 10 minutes isn't news.
      continue when what = 'assigned' and exists (select 1 from email_log
        where email = m.email and kind = what and ticket_id = about and created_at > now() - interval '10 minutes');
      continue when (select count(*) from email_log where email = m.email and kind <> 'invite' and created_at > day) >= 40;
      continue when (select count(*) from email_log where team_id = actor.team_id and kind <> 'invite' and created_at > day) >= 200;
    end if;
    insert into notifications (team_id, user_id, ticket_id, kind, actor_name, body)
      values (m.team_id, m.user_id, about, what, actor.name, words);
    perform log_email(m.team_id, m.email, what, about);
  end loop;
end $$;

create or replace function public.attachments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for update;  -- one at a time, so the limits hold
  delete from ticket_attachments where team_id = new.team_id and not ready and created_at < now() - interval '1 hour';
  if (select count(*) from ticket_attachments where ticket_id = new.ticket_id) >= 20 then
    raise exception 'A ticket can have up to 20 files.';
  end if;
  if (select count(*) from ticket_attachments where team_id = new.team_id and uploaded_by = auth.uid() and not ready) >= 10 then
    raise exception 'Too many files are being added at once. Please try again later.';
  end if;
  if storage_used(new.team_id) + new.size > storage_max(new.team_id) then
    raise exception 'There isn''t enough room left in your team''s file storage.';
  end if;
  select user_id, name into new.uploaded_by, new.uploader_name from team_members where user_id = auth.uid() and team_id = new.team_id;
  new.id := gen_random_uuid(); new.ready := false; new.created_at := now();
  return new;
end $$;

create or replace function public.can_store_file(path text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from ticket_attachments a join tickets t on t.id = a.ticket_id
    where path = a.team_id || '/' || a.id and a.team_id in (select my_teams()) and a.uploaded_by = auth.uid() and not a.ready
      and can_edit_board(t.board_id) and storage_used(a.team_id) <= storage_max(a.team_id));
$$;

create or replace function public.is_stray(path text) returns boolean
language sql stable security definer set search_path = public as $$
  select split_part(path, '/', 1) in (select my_teams()::text)
    and not exists (select 1 from ticket_attachments a where path = a.team_id || '/' || a.id);
$$;

create or replace function public.members_before_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update tickets set assignee = old.name, assignee_id = null where assignee_id = old.user_id and team_id = old.team_id;
  update ticket_comments set author_name = old.name where author_id = old.user_id and team_id = old.team_id;
  update ticket_attachments set uploader_name = old.name where uploaded_by = old.user_id and team_id = old.team_id;
  return old;
end $$;

create or replace function public.add_member(team uuid, person_name text, addr text) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into team_members (user_id, team_id, name, email) values (auth.uid(), team, left(trim(person_name), 60), addr);
  update team_members m set colour = x.colour, picture = x.picture
    from (select o.colour, o.picture from team_members o where o.user_id = auth.uid() and o.team_id <> team order by o.joined_at limit 1) x
   where m.user_id = auth.uid() and m.team_id = team;
end $$;

create or replace function public.make_owner(member uuid) returns void
language plpgsql security definer set search_path = public as $$
declare team uuid;
begin
  select id into team from teams where id = my_team() and owner_id = auth.uid() for update;
  if not found then raise exception 'Only the team owner can do that.'; end if;
  if member = auth.uid() then raise exception 'You already own this team.'; end if;
  if not exists (select 1 from team_members where user_id = member and team_id = team) then
    raise exception 'That person isn''t in your team.';
  end if;
  perform pg_advisory_xact_lock(hashtext('owner:' || member));
  if (select count(*) from teams where owner_id = member) >= 3 then
    raise exception 'That person already owns 3 teams, which is the most allowed.';
  end if;
  update teams set owner_id = member where id = team;
  perform queue_email(array[member], null, 'owner', '');
end $$;

create or replace function public.create_team(team_name text, person_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare new_team uuid; my_email text;
begin
  select lower(email) into my_email from auth.users where id = auth.uid();
  if my_email is null then raise exception 'Please sign in again.'; end if;
  if banned() then raise exception 'This account has been banned.'; end if;
  if trim(coalesce(team_name, '')) = '' or trim(coalesce(person_name, '')) = '' then
    raise exception 'Enter a team name and your name.';
  end if;
  perform pg_advisory_xact_lock(hashtext('owner:' || auth.uid()));  -- one at a time, so the limit holds
  if (select count(*) from teams where owner_id = auth.uid()) >= 3 then
    raise exception 'You already own 3 teams, which is the most allowed.';
  end if;
  if exists (select 1 from teams where owner_id = auth.uid() and suspended_at is not null) then
    raise exception 'One of your teams is suspended, so you can''t create another.';
  end if;
  if exists (select 1 from teams where owner_id = auth.uid() and lower(name) = lower(left(trim(team_name), 80))) then
    raise exception 'You already have a team with that name.';
  end if;
  insert into teams (owner_id, name) values (auth.uid(), left(trim(team_name), 80)) returning id into new_team;
  perform add_member(new_team, person_name, my_email);
  return new_team;
end $$;

create or replace function public.rename_team(new_name text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  if trim(coalesce(new_name, '')) = '' then raise exception 'Enter a team name.'; end if;
  update teams set name = left(trim(new_name), 80) where id = my_team();
end $$;

create or replace function public.my_invites() returns table (id uuid, team_name text, invited_by text)
language sql stable security definer set search_path = public as $$
  select i.id, t.name, m.name
  from auth.users u
  join team_invites i on i.email = lower(u.email) and i.expires_at > now()
  join teams t on t.id = i.team_id
  join team_members m on m.user_id = t.owner_id and m.team_id = t.id
  where u.id = auth.uid() and u.email_confirmed_at is not null
  order by i.created_at desc;
$$;

create or replace function public.accept_invite(invite uuid, person_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare team uuid; my_email text;
begin
  if banned() then raise exception 'This account has been banned.'; end if;
  if trim(coalesce(person_name, '')) = '' then raise exception 'Enter your name.'; end if;
  select i.team_id, i.email into team, my_email
    from team_invites i join auth.users u on lower(u.email) = i.email
   where i.id = invite and u.id = auth.uid() and u.email_confirmed_at is not null and i.expires_at > now();
  if team is null then raise exception 'That invitation has ended. Ask the team owner for a new one.'; end if;
  perform 1 from teams where id = team for update;
  if exists (select 1 from team_members where team_id = team and user_id = auth.uid()) then
    raise exception 'You''re already in that team.';
  end if;
  if (select count(*) from team_members where team_id = team) >= (team_plan(team)).seats then
    raise exception 'That team is full. Ask its owner to choose a bigger plan.';
  end if;
  perform add_member(team, person_name, my_email);
  delete from team_invites where id = invite;
  -- Someone named on imported tickets now gets those tickets.
  update tickets t set assignee_id = auth.uid() from expected_people e
   where e.team_id = team and e.email = my_email and t.team_id = team and t.assignee_id is null and lower(t.assignee) = lower(e.name);
  delete from expected_people where team_id = team and email = my_email;
  return team;
end $$;

create or replace function public.leave_team() returns void
language plpgsql security definer set search_path = public as $$
begin
  if is_owner() then raise exception 'The owner can''t leave the team.'; end if;
  delete from team_members where user_id = auth.uid() and team_id = my_team();
end $$;

create or replace function public.save_profile(new_name text, new_colour text, new_picture text, new_email_me boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if trim(coalesce(new_name, '')) = '' then raise exception 'Enter your name.'; end if;
  if my_team() is null then raise exception 'Join or create a team first.'; end if;
  update team_members set name = left(trim(new_name), 60), colour = new_colour, picture = new_picture,
    email_me = case when team_id = my_team() then new_email_me else email_me end
   where user_id = auth.uid();
end $$;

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

create or replace function public.stop_if_suspended() returns trigger
language plpgsql security definer set search_path = public as $$
declare row jsonb := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end; team uuid;
begin
  -- The team the row is in. Rows being added don't always say yet, so then it's the one that's open.
  team := coalesce((row ->> case when tg_table_name = 'teams' then 'id' else 'team_id' end)::uuid, my_team());
  if auth.uid() is not null and pg_trigger_depth() = 1
     and exists (select 1 from teams where id = team and suspended_at is not null) then
    raise exception 'This team is suspended, so nothing in it can be changed.';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

create or replace function public.admin_teams(search text, page int) returns table (id uuid, name text, owner_name text, owner_email text,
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
    from hits h left join team_members o on o.user_id = h.owner_id and o.team_id = h.id left join subscriptions s on s.team_id = h.id
    order by h.changed_at desc, h.id;
end $$;

create function public.decline_invite(invite uuid) returns void
language sql security definer set search_path = public as $$
  delete from team_invites i using auth.users u
   where i.id = invite and u.id = auth.uid() and i.email = lower(u.email) and u.email_confirmed_at is not null;
$$;
create function public.board_team(board uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select team_id from boards where id = board and deleted_at is null and team_id in (select my_teams());
$$;

-- Reading teams, and files, covers every team someone is in.
alter policy "read own team" on public.teams using (id in (select public.my_teams()));
alter policy "team reads its files" on storage.objects
  using (bucket_id = 'attachments' and split_part(name, '/', 1) in (select public.my_teams()::text));
alter policy "team clears away stray files" on storage.objects
  using (bucket_id = 'attachments' and public.is_stray(name));

-- New functions can be run by anyone unless that's taken away.
revoke execute on function public.my_teams(), public.is_stray(text), public.add_member(uuid, text, text), public.board_team(uuid), public.decline_invite(uuid) from public, anon, authenticated;
grant execute on function public.my_teams(), public.is_stray(text), public.board_team(uuid), public.decline_invite(uuid) to authenticated;
