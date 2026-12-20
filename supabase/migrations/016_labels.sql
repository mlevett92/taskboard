-- Adds labels: each board has its own, and a ticket can have up to 5.
-- Run once in Supabase > SQL Editor, after 015_storage_limit.sql, before putting the new
-- website online (the board won't load without it).
alter table public.tickets add column label_ids uuid[] not null default '{}';  -- this board's labels, kept tidy by tickets_before_write

-- Labels, such as "Bug" or "Client A". Each board has its own, up to 20. A ticket lists
-- the ones it has in tickets.label_ids, which the database keeps tidy.
create table public.labels (
  id         uuid primary key default gen_random_uuid(),
  board_id   uuid not null references public.boards on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the board
  name       text not null check (char_length(name) between 1 and 30),
  colour     text not null default 'grey'
             check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey')),
  created_at timestamptz not null default now()
);
create unique index labels_name_idx on public.labels (board_id, lower(name));
create index labels_team_idx on public.labels (team_id);
alter table public.labels enable row level security;

-- Labels follow their board: hidden while it's in the bin, changed by anyone who can edit it.
create policy "read team labels" on public.labels
  for select to authenticated
  using (team_id = (select public.my_team()) and board_id <> all ((select public.binned_boards())::uuid[]));
create policy "add team labels" on public.labels
  for insert to authenticated with check (public.can_edit_board(board_id));
create policy "edit team labels" on public.labels
  for update to authenticated using (public.can_edit_board(board_id)) with check (public.can_edit_board(board_id));
create policy "delete team labels" on public.labels
  for delete to authenticated using (public.can_edit_board(board_id));

-- Tidies the name, copies the team from the board and keeps names and the limit unique.
-- Locking the board row makes two people adding labels at once take turns.
create function public.labels_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.name := trim(regexp_replace(new.name, '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    select team_id into new.team_id from boards where id = new.board_id and team_id = my_team() for update;
    if not found then raise exception 'Board not found'; end if;
    if (select count(*) from labels where board_id = new.board_id) >= 20 then
      raise exception 'A board can have up to 20 labels.';
    end if;
    new.created_at := now();
  else
    new.board_id := old.board_id; new.team_id := old.team_id; new.created_at := old.created_at;
    perform 1 from boards where id = new.board_id for update;
  end if;
  if exists (select 1 from labels where board_id = new.board_id and lower(name) = lower(new.name) and id <> new.id) then
    raise exception 'This board already has a label with that name.';
  end if;
  return new;
end $$;
create trigger labels_before_write before insert or update on public.labels
  for each row execute function public.labels_before_write();

-- A deleted label comes off its tickets, which also tells open boards they changed.
-- When the whole board is going, its tickets are going too, so there's nothing to do.
create function public.labels_after_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from boards where id = old.board_id) then
    update tickets set label_ids = array_remove(label_ids, old.id) where board_id = old.board_id and old.id = any(label_ids);
  end if;
  return null;
end $$;
create trigger labels_after_delete after delete on public.labels
  for each row execute function public.labels_after_delete();
create trigger mark_changed after insert or update or delete on public.labels
  for each row execute function public.mark_changed();
create trigger a_stop_if_suspended before insert or update or delete on public.labels
  for each row execute function public.stop_if_suspended();

-- The ticket check, now also tidying labels.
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
  -- Labels must be this board's, each once, five at most.
  if tg_op = 'INSERT' or new.label_ids is distinct from old.label_ids then
    new.label_ids := array(select l.id from labels l where l.board_id = new.board_id and l.id = any(new.label_ids) order by l.created_at, l.id);
    if cardinality(new.label_ids) > 5 then raise exception 'A ticket can have up to 5 labels.'; end if;
  end if;
  -- Only finished tickets stay archived, so reopening one brings it back.
  new.archived := new.archived and new.status = 'done';
  new.updated_at := now();
  return new;
end $$;

revoke all on public.labels from anon, authenticated;
revoke execute on function public.labels_before_write(), public.labels_after_delete() from public, anon, authenticated;
grant insert (label_ids) on public.tickets to authenticated;
grant update (label_ids) on public.tickets to authenticated;
grant select, delete on public.labels to authenticated;
grant insert (board_id, name, colour) on public.labels to authenticated;
grant update (name, colour) on public.labels to authenticated;
grant select, insert, update, delete on public.labels to service_role;
