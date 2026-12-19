-- Teams and team plans. Run once in Supabase > SQL Editor, after 001_boards.sql
-- (or after the version of schema.sql that had one account per person).
-- Everyone who has boards becomes the owner of a team called "My team" that
-- holds those boards, with ticket numbers kept. Nothing is deleted.
begin;

drop policy "read own subscription" on public.subscriptions;
drop policy "read own boards" on public.boards;
drop policy "add own boards" on public.boards;
drop policy "rename own boards" on public.boards;
drop policy "delete own boards" on public.boards;
drop policy "read own tickets" on public.tickets;
drop policy "add own tickets" on public.tickets;
drop policy "edit own tickets" on public.tickets;
drop policy "delete own tickets" on public.tickets;
drop trigger boards_before_write on public.boards;
drop trigger tickets_before_write on public.tickets;
drop function public.boards_before_write();
drop function public.tickets_before_write();
drop function public.my_boards();
drop function public.my_access();
drop function public.has_access();
alter table public.app_settings drop column trial_days;  -- the free plan replaces the trial

-- ------------------------------------------------------------------- plans
-- What each plan allows. Prices are per team, per year, in pence. Put each
-- plan's Stripe price ID in stripe_price_id before switching payments on.
create table public.plans (
  id              text primary key,
  seats           int  not null check (seats > 0),
  boards          int  not null check (boards > 0),
  price_pence     int  not null check (price_pence >= 0),
  stripe_price_id text unique
);
insert into public.plans (id, seats, boards, price_pence) values
  ('free', 1, 1, 0), ('team2', 2, 50, 199), ('team8', 8, 50, 499), ('team15', 15, 50, 999), ('team20', 20, 50, 1499);
alter table public.plans enable row level security;
create policy "read plans" on public.plans for select to authenticated using (true);

-- ------------------------------------------------------------------- teams
-- Everyone belongs to at most one team. The owner pays, adds and removes people.
create table public.teams (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null unique references auth.users on delete cascade,
  name       text not null check (char_length(name) between 1 and 80),
  created_at timestamptz not null default now()
);
create table public.team_members (
  user_id   uuid primary key references auth.users on delete cascade,
  team_id   uuid not null references public.teams on delete cascade,
  name      text not null check (char_length(name) between 1 and 60),
  email     text not null,
  joined_at timestamptz not null default now()
);
create index team_members_team_idx on public.team_members (team_id, joined_at);
create table public.team_invites (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  email      text not null check (email = lower(email) and char_length(email) <= 254),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '14 days',
  unique (team_id, email)
);
create index team_invites_email_idx on public.team_invites (email);
alter table public.teams enable row level security;
alter table public.team_members enable row level security;
alter table public.team_invites enable row level security;

insert into public.teams (owner_id, name)
  select u.id, 'My team' from auth.users u
  where exists (select 1 from public.boards b where b.user_id = u.id)
     or exists (select 1 from public.subscriptions s where s.user_id = u.id);
insert into public.team_members (user_id, team_id, name, email)
  select u.id, t.id, left(coalesce(nullif(split_part(u.email, '@', 1), ''), 'Owner'), 60), lower(coalesce(u.email, ''))
  from public.teams t join auth.users u on u.id = t.owner_id;

-- Subscriptions move from a person to their team, on the 2-account plan.
alter table public.subscriptions rename to old_subscriptions;
alter table public.old_subscriptions drop constraint subscriptions_pkey;
alter table public.old_subscriptions drop constraint subscriptions_stripe_customer_id_key;

-- ----------------------------------------------------------- subscriptions
-- One per team. Written only by the server (Stripe webhook and checkout).
create table public.subscriptions (
  team_id                uuid primary key references public.teams on delete cascade,
  plan                   text references public.plans,
  stripe_customer_id     text unique,
  stripe_subscription_id text,
  status                 text not null,
  current_period_end     timestamptz,
  cancel_at_period_end   boolean not null default false,
  updated_at             timestamptz not null default now()
);
alter table public.subscriptions enable row level security;
insert into public.subscriptions
  (team_id, plan, stripe_customer_id, stripe_subscription_id, status, current_period_end, cancel_at_period_end, updated_at)
  select t.id, 'team2', s.stripe_customer_id, s.stripe_subscription_id, s.status, s.current_period_end, s.cancel_at_period_end, s.updated_at
  from public.old_subscriptions s join public.teams t on t.owner_id = s.user_id;
drop table public.old_subscriptions;

-- Boards and tickets move to the team.
drop index public.boards_user_idx;
alter table public.boards add column team_id uuid references public.teams on delete cascade;
update public.boards b set team_id = t.id from public.teams t where t.owner_id = b.user_id;
alter table public.boards alter column team_id set not null;
alter table public.boards drop constraint boards_user_id_fkey;
alter table public.boards alter column user_id drop not null;
alter table public.boards rename column user_id to created_by;
alter table public.boards add constraint boards_created_by_fkey foreign key (created_by) references auth.users on delete set null;
create index boards_team_idx on public.boards (team_id, created_at);

alter table public.tickets add column team_id uuid references public.teams on delete cascade;
update public.tickets t set team_id = b.team_id from public.boards b where b.id = t.board_id;
alter table public.tickets alter column team_id set not null;
alter table public.tickets drop constraint tickets_user_id_fkey;
alter table public.tickets alter column user_id drop not null;
alter table public.tickets rename column user_id to created_by;
alter table public.tickets add constraint tickets_created_by_fkey foreign key (created_by) references auth.users on delete set null;
create index tickets_team_idx on public.tickets (team_id, status);

-- ------------------------------------------------------------ who can do what
create function public.my_team() returns uuid
language sql stable security definer set search_path = public as $$
  select team_id from team_members where user_id = auth.uid();
$$;
create function public.is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from teams where owner_id = auth.uid());
$$;

-- The plan a team is on right now. While payments are switched off everyone has
-- the largest one. Without a live subscription a team is on the free plan.
create function public.team_plan(team uuid) returns public.plans
language sql stable security definer set search_path = public as $$
  select p.* from plans p where p.id = case
    when not coalesce((select billing_enabled from app_settings), false) then 'team20'
    else coalesce((select s.plan from subscriptions s
                   where s.team_id = team and s.status in ('active', 'trialing', 'past_due')), 'free')
  end;
$$;

-- On the free plan only the owner can make changes, and only on the oldest
-- board. That matters when a paid plan ends: nothing is deleted, the rest
-- becomes read-only.
create function public.can_edit_board(board uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from boards b
    where b.id = board and b.team_id = my_team()
      and ((team_plan(b.team_id)).id <> 'free'
           or (is_owner() and b.id = (select o.id from boards o where o.team_id = b.team_id
                                      order by o.created_at, o.id limit 1))));
$$;
create function public.can_add_board() returns boolean
language sql stable security definer set search_path = public as $$
  select my_team() is not null
    and ((team_plan(my_team())).id <> 'free' or is_owner())
    and (select count(*) from boards where team_id = my_team()) < (team_plan(my_team())).boards;
$$;

create policy "read own team" on public.teams
  for select to authenticated using (id = (select public.my_team()));
create policy "read own team members" on public.team_members
  for select to authenticated using (team_id = (select public.my_team()));
create policy "owner reads invites" on public.team_invites
  for select to authenticated using (team_id = (select public.my_team()) and (select public.is_owner()));
create policy "owner reads subscription" on public.subscriptions
  for select to authenticated using (team_id = (select public.my_team()) and (select public.is_owner()));

-- Reading always works, so people can download their data after a plan ends.
create policy "read team boards" on public.boards
  for select to authenticated using (team_id = (select public.my_team()));
create policy "add team boards" on public.boards
  for insert to authenticated with check (team_id = (select public.my_team()) and created_by = (select auth.uid()));
create policy "rename team boards" on public.boards
  for update to authenticated using (public.can_edit_board(id)) with check (team_id = (select public.my_team()));
create policy "owner or creator deletes boards" on public.boards
  for delete to authenticated
  using (team_id = (select public.my_team()) and ((select public.is_owner()) or created_by = (select auth.uid())));

create policy "read team tickets" on public.tickets
  for select to authenticated using (team_id = (select public.my_team()));
create policy "add team tickets" on public.tickets
  for insert to authenticated with check (public.can_edit_board(board_id));
create policy "edit team tickets" on public.tickets
  for update to authenticated using (public.can_edit_board(board_id)) with check (public.can_edit_board(board_id));
create policy "delete team tickets" on public.tickets
  for delete to authenticated
  using (team_id = (select public.my_team()) and (public.can_edit_board(board_id) or (select public.is_owner())));

create function public.boards_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.team_id := my_team();
    if new.team_id is null then raise exception 'Join or create a team first.'; end if;
    perform 1 from teams where id = new.team_id for update;  -- one at a time, so the limit holds
    if not can_add_board() then raise exception 'Board limit reached'; end if;
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger boards_before_write before insert or update on public.boards
  for each row execute function public.boards_before_write();

-- Ticket numbers (TKT-001, TKT-002...) are handed out by the database, one
-- counter per board, so two people can never create the same number. A ticket
-- can only be added to a board that belongs to the team of the person adding it.
create function public.tickets_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    update boards set ticket_counter = ticket_counter + 1
     where id = new.board_id and team_id = my_team()
    returning ticket_counter, team_id into new.num, new.team_id;
    if not found then
      raise exception 'Board not found';
    end if;
    new.created_by := auth.uid();
  else
    new.num := old.num;
    new.team_id := old.team_id;
    new.board_id := old.board_id;
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger tickets_before_write before insert or update on public.tickets
  for each row execute function public.tickets_before_write();

-- ------------------------------------------------------------ team actions
-- People can't write to the team tables directly. These functions are the only
-- way in, and each checks who is asking.
create function public.create_team(team_name text, person_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare new_team uuid; my_email text;
begin
  select lower(email) into my_email from auth.users where id = auth.uid();
  if my_email is null then raise exception 'Please sign in again.'; end if;
  if my_team() is not null then raise exception 'You''re already in a team.'; end if;
  if trim(coalesce(team_name, '')) = '' or trim(coalesce(person_name, '')) = '' then
    raise exception 'Enter a team name and your name.';
  end if;
  insert into teams (owner_id, name) values (auth.uid(), left(trim(team_name), 80)) returning id into new_team;
  insert into team_members (user_id, team_id, name, email)
    values (auth.uid(), new_team, left(trim(person_name), 60), my_email);
  return new_team;
end $$;

create function public.rename_team(new_name text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  if trim(coalesce(new_name, '')) = '' then raise exception 'Enter a team name.'; end if;
  update teams set name = left(trim(new_name), 80) where owner_id = auth.uid();
end $$;

-- Called by the invite-member function, which then sends the email.
create function public.add_invite(invite_email text) returns uuid
language plpgsql security definer set search_path = public as $$
declare team uuid := my_team(); addr text := lower(trim(coalesce(invite_email, ''))); used int; new_id uuid;
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  if addr !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or char_length(addr) > 254 then raise exception 'Enter a valid email address.'; end if;
  perform 1 from teams where id = team for update;
  if exists (select 1 from team_members where team_id = team and email = addr) then
    raise exception 'That person is already in your team.';
  end if;
  select (select count(*) from team_members where team_id = team)
       + (select count(*) from team_invites where team_id = team and email <> addr and expires_at > now()) into used;
  if used >= (team_plan(team)).seats then
    raise exception 'Your team is full. Choose a bigger plan to add more people.';
  end if;
  insert into team_invites (team_id, email) values (team, addr)
    on conflict (team_id, email) do update set created_at = now(), expires_at = now() + interval '14 days'
    returning id into new_id;
  return new_id;
end $$;

create function public.cancel_invite(invite uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  delete from team_invites where id = invite and team_id = my_team();
end $$;

-- Invitations for the person asking. Only a confirmed email address counts, so
-- nobody can join by signing up with someone else's address.
create function public.my_invites() returns table (id uuid, team_name text, invited_by text)
language sql stable security definer set search_path = public as $$
  select i.id, t.name, m.name
  from auth.users u
  join team_invites i on i.email = lower(u.email) and i.expires_at > now()
  join teams t on t.id = i.team_id
  join team_members m on m.user_id = t.owner_id
  where u.id = auth.uid() and u.email_confirmed_at is not null
  order by i.created_at desc;
$$;

create function public.accept_invite(invite uuid, person_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare team uuid; my_email text;
begin
  if my_team() is not null then raise exception 'You''re already in a team.'; end if;
  if trim(coalesce(person_name, '')) = '' then raise exception 'Enter your name.'; end if;
  select i.team_id, i.email into team, my_email
    from team_invites i join auth.users u on lower(u.email) = i.email
   where i.id = invite and u.id = auth.uid() and u.email_confirmed_at is not null and i.expires_at > now();
  if team is null then raise exception 'That invitation has ended. Ask the team owner for a new one.'; end if;
  perform 1 from teams where id = team for update;
  if (select count(*) from team_members where team_id = team) >= (team_plan(team)).seats then
    raise exception 'That team is full. Ask its owner to choose a bigger plan.';
  end if;
  insert into team_members (user_id, team_id, name, email)
    values (auth.uid(), team, left(trim(person_name), 60), my_email);
  delete from team_invites where id = invite;
  return team;
end $$;

create function public.remove_member(member uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  if member = auth.uid() then raise exception 'The owner can''t be removed.'; end if;
  delete from team_members where user_id = member and team_id = my_team();
end $$;

create function public.leave_team() returns void
language plpgsql security definer set search_path = public as $$
begin
  if is_owner() then raise exception 'The owner can''t leave the team.'; end if;
  delete from team_members where user_id = auth.uid();
end $$;

-- ------------------------------------------------------- what the app shows
create function public.my_access() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'billing_enabled',      a.billing_enabled,
    'team_id',              t.id,
    'team_name',            t.name,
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

-- One row per board with ticket counts, newest activity first. Runs as the
-- caller, so the row level security above still applies.
create function public.my_boards() returns table (
  id uuid, name text, created_at timestamptz, last_activity timestamptz,
  total int, backlog int, todo int, doing int, review int, done int,
  can_edit boolean, can_delete boolean
)
language sql stable security invoker set search_path = public as $$
  select b.id, b.name, b.created_at,
         greatest(b.updated_at, max(t.updated_at)),
         count(t.id)::int,
         (count(*) filter (where t.status = 'backlog'))::int,
         (count(*) filter (where t.status = 'todo'))::int,
         (count(*) filter (where t.status = 'doing'))::int,
         (count(*) filter (where t.status = 'review'))::int,
         (count(*) filter (where t.status = 'done'))::int,
         can_edit_board(b.id),
         is_owner() or coalesce(b.created_by = auth.uid(), false)
  from boards b
  left join tickets t on t.board_id = b.id
  group by b.id
  order by 4 desc, b.created_at desc;
$$;

-- --------------------------------------------------------------- privileges
-- People may only set the columns listed here. Numbers, owners, teams and
-- timestamps are always set by the database.
revoke all on public.app_settings, public.plans, public.teams, public.team_members, public.team_invites,
  public.subscriptions, public.boards, public.tickets from anon, authenticated;
grant select (id, seats, boards, price_pence) on public.plans to authenticated;
grant select on public.teams, public.team_members, public.team_invites, public.subscriptions to authenticated;
grant select, delete on public.boards, public.tickets to authenticated;
grant insert (name) on public.boards to authenticated;
grant update (name) on public.boards to authenticated;
grant insert (board_id, title, description, status, priority, assignee) on public.tickets to authenticated;
grant update (title, description, status, priority, assignee) on public.tickets to authenticated;
-- Supabase lets signed-in people run new functions by default, so take that away
-- first. team_plan() stays private: it would answer for any team.
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.my_team(), public.is_owner(), public.can_edit_board(uuid), public.can_add_board(),
  public.my_access(), public.my_boards(), public.my_invites(),
  public.create_team(text, text), public.rename_team(text), public.add_invite(text), public.cancel_invite(uuid),
  public.accept_invite(uuid, text), public.remove_member(uuid), public.leave_team() to authenticated;

commit;
