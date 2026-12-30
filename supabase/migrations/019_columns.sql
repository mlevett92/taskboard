-- Lets each board have up to 10 columns of its own, beside To do, In progress, Review and Done,
-- and lists people from a Jira import so the team's owner can invite them.
-- Run once in Supabase > SQL Editor, after 018_import.sql, before putting the new website
-- online (boards won't load without it).
-- Extra columns on a board, up to 10, beside To do, In progress, Review and Done. Each
-- counts as one of those four (status), so everything else can go on using tickets.status.
create table public.board_columns (
  id         uuid primary key default gen_random_uuid(),
  board_id   uuid not null references public.boards on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the board
  name       text not null check (char_length(name) between 1 and 30),
  status     text not null check (status in ('todo', 'doing', 'review', 'done')),
  created_at timestamptz not null default now()
);
create unique index board_columns_name_idx on public.board_columns (board_id, lower(name));
create index board_columns_team_idx on public.board_columns (team_id);
alter table public.board_columns enable row level security;
-- The extra column a ticket is in, if any. tickets_before_write keeps it and status in step.
alter table public.tickets add column column_id uuid references public.board_columns on delete set null;
create index tickets_column_idx on public.tickets (column_id);

create policy "read team columns" on public.board_columns
  for select to authenticated
  using (team_id = (select public.my_team()) and board_id <> all ((select public.binned_boards())::uuid[]));
create policy "add team columns" on public.board_columns
  for insert to authenticated with check (public.can_edit_board(board_id));
create policy "edit team columns" on public.board_columns
  for update to authenticated using (public.can_edit_board(board_id)) with check (public.can_edit_board(board_id));
create policy "delete team columns" on public.board_columns
  for delete to authenticated using (public.can_edit_board(board_id));

-- The same tidying as labels_before_write, for columns.
create function public.columns_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.name := trim(regexp_replace(new.name, '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    select team_id into new.team_id from boards where id = new.board_id and team_id = my_team() for update;
    if not found then raise exception 'Board not found'; end if;
    if (select count(*) from board_columns where board_id = new.board_id) >= 10 then
      raise exception 'A board can have up to 10 extra columns.';
    end if;
    new.created_at := clock_timestamp();
  else
    new.board_id := old.board_id; new.team_id := old.team_id; new.created_at := old.created_at;
    perform 1 from boards where id = new.board_id for update;
  end if;
  if lower(new.name) in ('backlog', 'to do', 'in progress', 'review', 'done')
     or exists (select 1 from board_columns where board_id = new.board_id and lower(name) = lower(new.name) and id <> new.id) then
    raise exception 'This board already has a column with that name.';
  end if;
  return new;
end $$;
create trigger columns_before_write before insert or update on public.board_columns
  for each row execute function public.columns_before_write();

-- When a column counts as something else, so do its tickets.
create function public.columns_after_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status <> old.status then update tickets set status = new.status where column_id = new.id; end if;
  return null;
end $$;
create trigger columns_after_update after update on public.board_columns
  for each row execute function public.columns_after_update();

create or replace function public.tickets_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
declare counts_as text;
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
  -- Labels must be this board's, each once, five at most.
  if tg_op = 'INSERT' or new.label_ids is distinct from old.label_ids then
    new.label_ids := array(select l.id from labels l where l.board_id = new.board_id and l.id = any(new.label_ids) order by l.created_at, l.id);
    if cardinality(new.label_ids) > 5 then raise exception 'A ticket can have up to 5 labels.'; end if;
  end if;
  -- A column decides the status. Changing only the status takes the ticket out of it.
  if new.column_id is not null then
    select status into counts_as from board_columns where id = new.column_id and board_id = new.board_id;
    if not found then raise exception 'That column isn''t on this board.'; end if;
    if tg_op = 'INSERT' or new.column_id is distinct from old.column_id then new.status := counts_as;
    elsif new.status <> counts_as then new.column_id := null; end if;
  end if;
  -- Only finished tickets stay archived, so reopening one brings it back.
  new.archived := new.archived and new.status = 'done';
  new.updated_at := now();
  return new;
end $$;

create or replace function public.import_tickets(to_board uuid, items jsonb) returns int
language plpgsql set search_path = public as $$
declare added int;
begin
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) > 100 then
    raise exception 'Up to 100 tickets can be added at a time.';
  end if;
  perform set_config('kanbarn.importing', 'yes', true);
  insert into tickets (board_id, title, description, status, priority, assignee, assignee_id, due_date, column_id, label_ids)
    select to_board, i->>'title', coalesce(i->>'description', ''), i->>'status', i->>'priority', coalesce(i->>'assignee', ''),
           (i->>'assignee_id')::uuid, (i->>'due_date')::date, (i->>'column_id')::uuid,
           array(select x::uuid from jsonb_array_elements_text(coalesce(i->'label_ids', '[]')) x)
      from jsonb_array_elements(items) with ordinality as list(i, at) order by at;
  get diagnostics added = row_count;
  perform set_config('kanbarn.importing', '', true);
  return added;
end $$;

create trigger mark_changed after insert or update or delete on public.board_columns
  for each row execute function public.mark_changed();
create trigger a_stop_if_suspended before insert or update or delete on public.board_columns
  for each row execute function public.stop_if_suspended();

revoke all on public.board_columns from public, anon, authenticated;
grant select, delete on public.board_columns to authenticated;
grant insert (board_id, name, status) on public.board_columns to authenticated;
grant update (name, status) on public.board_columns to authenticated;
grant select, insert, update, delete on public.board_columns to service_role;
grant insert (column_id), update (column_id) on public.tickets to authenticated;
revoke execute on function public.columns_before_write(), public.columns_after_update() from public, anon, authenticated;

-- People named on tickets imported from Jira who aren't in the team yet, for the owner to
-- invite. email is filled in when they're invited, so accept_invite() knows who has joined.
create table public.expected_people (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  name       text not null check (char_length(name) between 1 and 60),
  email      text check (email = lower(email) and char_length(email) <= 254),
  created_at timestamptz not null default now()
);
create unique index expected_people_name_idx on public.expected_people (team_id, lower(name));
alter table public.expected_people enable row level security;

create policy "owner reads expected people" on public.expected_people
  for select to authenticated using (team_id = (select public.my_team()) and (select public.is_owner()));

-- Lists people from an import for the owner to invite. Anyone already listed, or in the
-- team under that name, is skipped. Nobody is emailed.
create function public.expect_people(names text[]) returns void
language plpgsql security definer set search_path = public as $$
declare team uuid := my_team();
begin
  if team is null then raise exception 'You''re not in a team.'; end if;
  perform 1 from teams where id = team for update;
  insert into expected_people (team_id, name)
    select team, n from (select distinct on (lower(x)) x as n from (select left(trim(regexp_replace(y, '\s+', ' ', 'g')), 60) as x from unnest(names) y) tidy
                          where x <> '' order by lower(x)) list
     where not exists (select 1 from team_members m where m.team_id = team and lower(m.name) = lower(n))
    on conflict do nothing;
  if (select count(*) from expected_people where team_id = team) > 100 then
    raise exception 'Up to 100 people can be waiting for an invitation.';
  end if;
end $$;
-- Notes the address someone is being invited at. add_invite() does the inviting.
create function public.expect_at(person uuid, addr text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  update expected_people set email = lower(trim(addr)) where id = person and team_id = my_team();
  if not found then raise exception 'That person isn''t on the list any more.'; end if;
end $$;
create function public.forget_person(person uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  delete from expected_people where id = person and team_id = my_team();
end $$;

create or replace function public.accept_invite(invite uuid, person_name text) returns uuid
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
  -- Someone named on imported tickets now gets those tickets.
  update tickets t set assignee_id = auth.uid() from expected_people e
   where e.team_id = team and e.email = my_email and t.team_id = team and t.assignee_id is null and lower(t.assignee) = lower(e.name);
  delete from expected_people where team_id = team and email = my_email;
  return team;
end $$;

create trigger mark_changed after insert or update or delete on public.expected_people
  for each row execute function public.mark_changed();
create trigger a_stop_if_suspended before insert or update or delete on public.expected_people
  for each row execute function public.stop_if_suspended();

revoke all on public.expected_people from public, anon, authenticated;
grant select on public.expected_people to authenticated;
grant select, insert, update, delete on public.expected_people to service_role;
revoke execute on function public.expect_people(text[]), public.expect_at(uuid, text), public.forget_person(uuid) from public, anon, authenticated;
grant execute on function public.expect_people(text[]), public.expect_at(uuid, text), public.forget_person(uuid) to authenticated;
