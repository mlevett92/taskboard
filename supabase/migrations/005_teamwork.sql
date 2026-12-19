-- Due dates, comments, notification emails, changing your name, handing over a
-- team and live updates. Run once in Supabase > SQL Editor, after
-- 004_board_colours.sql. Nothing is deleted.
begin;

alter table public.teams
  add column changed_at timestamptz not null default now(),
  add column people_at timestamptz not null default now();
alter table public.team_members add column email_me boolean not null default true;
alter table public.tickets
  add column assignee_id uuid references public.team_members on delete set null,
  add column due_date date;
create index tickets_assignee_idx on public.tickets (assignee_id);

-- Link tickets to people by the name already on them. A name that nobody in the
-- team has is kept as it is. If two people share one, the first to join gets it.
alter table public.tickets disable trigger tickets_before_write;
update public.tickets t set assignee_id = (
  select m.user_id from public.team_members m
  where m.team_id = t.team_id and lower(trim(m.name)) = lower(trim(t.assignee))
  order by m.joined_at limit 1)
where t.assignee <> '';
alter table public.tickets enable trigger tickets_before_write;

-- What people say on a ticket. author_name is used once the person has left.
create table public.ticket_comments (
  id          uuid primary key default gen_random_uuid(),
  ticket_id   uuid not null references public.tickets on delete cascade,
  team_id     uuid not null references public.teams on delete cascade,  -- copied from the ticket
  author_id   uuid default auth.uid() references auth.users on delete set null,
  author_name text not null default '',
  body        text not null check (char_length(trim(body)) between 1 and 2000),
  created_at  timestamptz not null default now()
);
create index ticket_comments_ticket_idx on public.ticket_comments (ticket_id, created_at);
alter table public.ticket_comments enable row level security;

-- Emails waiting to go out. The database adds a row when something happens and
-- the notify function sends it, so nobody can send an email for something that
-- didn't happen. No policies: the website can't see or change this table.
create table public.notifications (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  user_id    uuid not null references public.team_members on delete cascade,  -- who to email
  ticket_id  uuid references public.tickets on delete cascade,
  kind       text not null check (kind in ('assigned', 'comment', 'owner')),
  actor_name text not null,
  body       text not null default '',
  created_at timestamptz not null default now(),
  sent_at    timestamptz
);
create index notifications_waiting_idx on public.notifications (team_id, created_at) where sent_at is null;
alter table public.notifications enable row level security;

create policy "read team comments" on public.ticket_comments
  for select to authenticated using (team_id = (select public.my_team()));
create policy "add team comments" on public.ticket_comments
  for insert to authenticated
  with check (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));
create policy "owner or author deletes comments" on public.ticket_comments
  for delete to authenticated
  using (team_id = (select public.my_team()) and ((select public.is_owner()) or author_id = (select auth.uid())));

create or replace function public.tickets_before_write() returns trigger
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
  -- A ticket can only be given to someone in the team.
  if new.assignee_id is not null and (tg_op = 'INSERT' or new.assignee_id is distinct from old.assignee_id) then
    select name into new.assignee from team_members where user_id = new.assignee_id and team_id = new.team_id;
    if not found then raise exception 'That person isn''t in your team.'; end if;
  end if;
  new.updated_at := now();
  return new;
end $$;

-- ------------------------------------------------- comments, emails, updates
create function public.comments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  select user_id, name into new.author_id, new.author_name from team_members where user_id = auth.uid();
  new.created_at := now();
  return new;
end $$;
create trigger comments_before_insert before insert on public.ticket_comments
  for each row execute function public.comments_before_insert();

-- Adds an email for each person, unless they caused it or have emails off.
create function public.queue_email(people uuid[], about uuid, what text, words text) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members;
begin
  select * into actor from team_members where user_id = auth.uid();
  if not found then return; end if;
  delete from notifications where team_id = actor.team_id and created_at < now() - interval '7 days';
  insert into notifications (team_id, user_id, ticket_id, kind, actor_name, body)
    select m.team_id, m.user_id, about, what, actor.name, words
    from team_members m
    where m.user_id = any (people) and m.team_id = actor.team_id and m.user_id <> actor.user_id and m.email_me;
end $$;
create function public.tickets_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.assignee_id is not null and (tg_op = 'INSERT' or new.assignee_id is distinct from old.assignee_id) then
    perform queue_email(array[new.assignee_id], new.id, 'assigned', '');
  end if;
  return null;
end $$;
create trigger tickets_email after insert or update of assignee_id on public.tickets
  for each row execute function public.tickets_email();
-- A comment goes to whoever the ticket is for, whoever made it, and everyone
-- who has already commented on it.
create function public.comments_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform queue_email(
    (select array[t.assignee_id, t.created_by] from tickets t where t.id = new.ticket_id)
      || array(select c.author_id from ticket_comments c where c.ticket_id = new.ticket_id),
    new.ticket_id, 'comment', new.body);
  return null;
end $$;
create trigger comments_email after insert on public.ticket_comments
  for each row execute function public.comments_email();

-- When someone leaves, their tickets and comments keep their last name.
create function public.members_before_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update tickets set assignee = old.name, assignee_id = null where assignee_id = old.user_id;
  update ticket_comments set author_name = old.name where author_id = old.user_id;
  return old;
end $$;
create trigger members_before_delete before delete on public.team_members
  for each row execute function public.members_before_delete();

-- Live updates. Any change marks the team as changed, and Supabase Realtime
-- tells that team's open pages, which then fetch what's new under the usual rules.
create function public.mark_changed() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update teams set changed_at = now(), people_at = case when tg_table_name = 'team_members' then now() else people_at end
   where id = case when tg_op = 'DELETE' then old.team_id else new.team_id end
     and (changed_at is distinct from now() or (tg_table_name = 'team_members' and people_at is distinct from now()));
  return null;
end $$;
create trigger mark_changed after insert or update or delete on public.boards
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.tickets
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.ticket_comments
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.team_members
  for each row execute function public.mark_changed();
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.teams;
  end if;
end $$;

-- Hands the team to someone else in it. The plan and the card stay with the
-- team, and the old owner becomes a member.
create function public.make_owner(member uuid) returns void
language plpgsql security definer set search_path = public as $$
declare team uuid;
begin
  select id into team from teams where owner_id = auth.uid() for update;
  if not found then raise exception 'Only the team owner can do that.'; end if;
  if member = auth.uid() then raise exception 'You already own this team.'; end if;
  if not exists (select 1 from team_members where user_id = member and team_id = team) then
    raise exception 'That person isn''t in your team.';
  end if;
  update teams set owner_id = member where id = team;
  perform queue_email(array[member], null, 'owner', '');
end $$;

drop function public.save_profile(text, text);
create function public.save_profile(new_name text, new_colour text, new_picture text, new_email_me boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if trim(coalesce(new_name, '')) = '' then raise exception 'Enter your name.'; end if;
  update team_members set name = left(trim(new_name), 60), colour = new_colour, picture = new_picture, email_me = new_email_me
   where user_id = auth.uid();
  if not found then raise exception 'Join or create a team first.'; end if;
end $$;
create or replace function public.my_access() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'billing_enabled',      a.billing_enabled,
    'team_id',              t.id,
    'team_name',            t.name,
    'owner_id',             t.owner_id,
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

revoke all on public.ticket_comments, public.notifications from anon, authenticated;
grant insert (assignee_id, due_date), update (assignee_id, due_date) on public.tickets to authenticated;
grant select, delete on public.ticket_comments to authenticated;
grant insert (ticket_id, body) on public.ticket_comments to authenticated;
revoke execute on function public.comments_before_insert(), public.queue_email(uuid[], uuid, text, text), public.tickets_email(),
  public.comments_email(), public.members_before_delete(), public.mark_changed(), public.make_owner(uuid),
  public.save_profile(text, text, text, boolean) from public, anon, authenticated;
grant execute on function public.make_owner(uuid), public.save_profile(text, text, text, boolean) to authenticated;

commit;
