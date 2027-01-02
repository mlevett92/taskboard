-- Lets people put tickets in any order within a column. Run once in Supabase > SQL Editor,
-- after 038_emailed_by.sql, before putting the new website online. The website you have now
-- works with it. Columns stay in order of priority until someone moves a ticket in them.

alter table public.tickets add column rank double precision check (rank > '-Infinity' and rank < 'Infinity');  -- where people have put it in its column, lowest first. Null goes by priority
grant update (rank) on public.tickets to authenticated;

-- Puts tickets in order within a column. It runs as the person using it, so the usual rules
-- apply, and leaves out any that a team-mate has just moved to another column.
create function public.arrange_tickets(col uuid, ids uuid[], ranks double precision[]) returns void
language plpgsql set search_path = public as $$
begin
  perform 1 from tickets where id = any (ids) order by id for no key update;   -- so two people arranging at once take turns
  update tickets t set rank = x.r from unnest(ids, ranks) x(id, r)
   where t.id = x.id and t.column_id = col and t.rank is distinct from x.r;
end $$;

revoke execute on function public.arrange_tickets(uuid, uuid[], double precision[]) from public, anon, authenticated;
grant execute on function public.arrange_tickets(uuid, uuid[], double precision[]) to authenticated;

-- The same as before, but a ticket loses its place when it changes column.
create or replace function public.tickets_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
declare above tickets;
begin
  if tg_op = 'INSERT' then
    update boards set ticket_counter = ticket_counter + 1
     where id = new.board_id and (team_id = my_team() or id = emailed_to())
    returning ticket_counter, team_id into new.num, new.team_id;
    if not found then
      raise exception 'Board not found';
    end if;
    perform keep_room((select count(*) from tickets where team_id = new.team_id), 5000, 'tickets');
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
    if exists (select 1 from boards where id = new.board_id and private_to <> new.assignee_id) then
      raise exception 'Nobody else can see this board, so its tickets can only be given to you.';
    end if;
  end if;
  -- Labels must be this board's, each once, five at most.
  if tg_op = 'INSERT' or new.label_ids is distinct from old.label_ids then
    new.label_ids := array(select l.id from labels l where l.board_id = new.board_id and l.id = any(new.label_ids) order by l.created_at, l.id);
    if cardinality(new.label_ids) > 5 then raise exception 'A ticket can have up to 5 labels.'; end if;
  end if;
  -- There are three levels: an epic, its tickets, and their sub-tasks. An epic stays one and
  -- belongs to nothing. Locking the one above makes two people linking tickets take turns.
  if tg_op = 'UPDATE' then new.epic := new.epic or old.epic; end if;
  if new.epic and new.parent_id is not null then raise exception 'An epic can''t be part of another ticket.'; end if;
  if new.parent_id is not null and (tg_op = 'INSERT' or new.parent_id is distinct from old.parent_id) then
    select * into above from tickets where id = new.parent_id and board_id = new.board_id and id <> new.id for no key update;
    if not found then raise exception 'That ticket isn''t on this board any more.'; end if;
    if not above.epic and (exists (select 1 from tickets where id = above.parent_id and not epic) or exists (select 1 from tickets where parent_id = new.id)) then
      raise exception 'A sub-task can''t have sub-tasks of its own.';
    end if;
  end if;
  -- A ticket is in the backlog or in a column, which decides its status. One that's given only
  -- a status, or whose column has been deleted, goes in the column that suits it best.
  if new.epic then
    new.column_id := null;
    new.status := case when new.status = 'done' then 'done' else 'todo' end;
  elsif new.column_id is not null and (tg_op = 'INSERT' or new.column_id is distinct from old.column_id) then
    select status into new.status from board_columns where id = new.column_id and board_id = new.board_id;
    if not found then raise exception 'That column isn''t on this board.'; end if;
  elsif new.status = 'backlog' then
    new.column_id := null;
  elsif new.status in ('todo', 'doing', 'review', 'done') and not exists (select 1 from board_columns where id = new.column_id and status = new.status) then
    new.column_id := column_for(new.board_id, new.status);
    new.status := coalesce((select status from board_columns where id = new.column_id), new.status);
  end if;
  if new.start_date > new.due_date and (tg_op = 'INSERT' or (new.start_date, new.due_date) is distinct from (old.start_date, old.due_date)) then
    raise exception 'A ticket can''t start after it''s due.';
  end if;
  -- Its place in the old column means nothing in the new one.
  if tg_op = 'UPDATE' and new.column_id is distinct from old.column_id then new.moved_at := now(); new.rank := null; end if;
  -- Only finished tickets stay archived, so reopening one brings it back.
  new.archived := new.archived and new.status = 'done';
  new.updated_at := now();
  return new;
end $$;
