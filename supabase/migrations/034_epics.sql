-- Adds epics and sub-tasks. There are three levels: an epic, its tickets, and their sub-tasks.
-- All three are rows in tickets, so they have comments, files, history and search already.
-- Run once in Supabase > SQL Editor, after 033_import_comments.sql, before putting the new
-- website online (the new website needs it to archive finished tickets and to add sub-tasks).

alter table public.tickets
  add column epic       boolean not null default false,   -- an epic: a group of tickets, in no column and either open or done
  add column parent_id  uuid references public.tickets on delete set null,  -- the epic it's in, or the ticket it's a sub-task of
  add column colour     text not null default 'purple'    -- only epics show it
             check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey')),
  add column parts      int not null default 0,           -- how many tickets or sub-tasks belong to it, and
  add column parts_done int not null default 0;           -- how many are finished: see tickets_count_parts
create index tickets_parent_idx on public.tickets (parent_id) where parent_id is not null;
grant insert (epic, colour, parent_id), update (epic, colour, parent_id) on public.tickets to authenticated;

-- The levels are checked here.
create or replace function public.tickets_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
declare above tickets;
begin
  if tg_op = 'INSERT' then
    update boards set ticket_counter = ticket_counter + 1
     where id = new.board_id and team_id = my_team()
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
  -- Only finished tickets stay archived, so reopening one brings it back.
  new.archived := new.archived and new.status = 'done';
  new.updated_at := now();
  return new;
end $$;

-- Keeps how many tickets or sub-tasks belong to each, and how many are finished, which also
-- marks the one above as changed for open boards. It runs once for each statement, and the
-- lock comes first, so the count includes a team-mate's change from a moment ago.
create function public.tickets_count_parts() returns trigger
language plpgsql security definer set search_path = public as $$
declare ids uuid[];
begin
  if tg_op = 'INSERT' then
    select array_agg(distinct n.parent_id) into ids from now_rows n where n.parent_id is not null;
  elsif tg_op = 'DELETE' then
    select array_agg(distinct w.parent_id) into ids from was_rows w where w.parent_id is not null;
  else
    select array_agg(distinct x.id) into ids from now_rows n join was_rows w on w.id = n.id
      cross join lateral (values (n.parent_id), (w.parent_id)) x(id)
     where x.id is not null and (n.parent_id is distinct from w.parent_id or (n.status = 'done') <> (w.status = 'done'));
  end if;
  if ids is null then return null; end if;
  perform 1 from tickets where id = any (ids) order by id for no key update;
  update tickets p set parts = c.n, parts_done = c.d
    from (select x.id, count(t.id) as n, count(t.id) filter (where t.status = 'done') as d
            from unnest(ids) x(id) left join tickets t on t.parent_id = x.id group by x.id) c
   where p.id = c.id and (p.parts, p.parts_done) is distinct from (c.n, c.d);
  return null;
end $$;
create trigger tickets_count_parts_new after insert on public.tickets
  referencing new table as now_rows for each statement execute function public.tickets_count_parts();
create trigger tickets_count_parts_change after update on public.tickets
  referencing old table as was_rows new table as now_rows for each statement execute function public.tickets_count_parts();
create trigger tickets_count_parts_gone after delete on public.tickets
  referencing old table as was_rows for each statement execute function public.tickets_count_parts();

-- Finishing an epic counts too, though it has no column.
create or replace function public.tickets_finished_email() returns trigger
language plpgsql security definer set search_path = public as $$
declare g record;
begin
  for g in select n.created_by, (array_agg(n.id order by n.num))[1] as first, count(*) - 1 as others
      from now_rows n join was_rows w on w.id = n.id
     where n.status = 'done' and w.status <> 'done' and (n.column_id is distinct from w.column_id or n.epic)
       and n.created_by is not null and n.created_by is distinct from auth.uid()
       -- Finishing the same ticket again within 10 minutes isn't news.
       and not exists (select 1 from email_log l where l.kind = 'finished' and l.ticket_id = n.id and l.created_at > now() - interval '10 minutes')
     group by n.team_id, n.board_id, n.created_by
  loop perform queue_email(array[g.created_by], g.first, 'finished', case when g.others > 0 then g.others::text else '' end); end loop;
  return null;
end $$;

-- An epic's history says Open and Finished instead of a column.
create or replace function public.tickets_history() returns trigger
language plpgsql security definer set search_path = public as $$
declare g record;
begin
  insert into ticket_history (ticket_id, team_id, actor_id, actor_name, kind, was, became)
    select n.id, n.team_id, auth.uid(), coalesce((select m.name from team_members m where m.user_id = auth.uid() and m.team_id = n.team_id), ''), x.kind, x.was, x.became
      from now_rows n join was_rows w on w.id = n.id
      cross join lateral (
        select 1 as at, 'moved' as kind, place_name(w.status, w.column_id) as was, place_name(n.status, n.column_id) as became
          where (n.status, n.column_id) is distinct from (w.status, w.column_id) and not n.epic
        union all select 1, 'moved', case w.status when 'done' then 'Finished' else 'Open' end, case n.status when 'done' then 'Finished' else 'Open' end
          where n.epic and w.epic
        -- Someone leaving the team keeps their name on the ticket, so that isn't a change.
        union all select 2, 'assigned', w.assignee, n.assignee
          where n.assignee_id is distinct from w.assignee_id and not (n.assignee_id is null and n.assignee <> '')
        union all select 3, 'due', coalesce(w.due_date::text, ''), coalesce(n.due_date::text, '')
          where n.due_date is distinct from w.due_date) x
     where x.was <> x.became or x.kind = 'assigned'
     order by n.num, x.at;
  if not found then return null; end if;
  delete from ticket_history h using (
    select o.id from now_rows n cross join lateral (select y.id from ticket_history y where y.ticket_id = n.id order by y.created_at desc, y.id offset 50) o) spare
   where h.id = spare.id;
  for g in select distinct team_id from now_rows loop
    delete from ticket_history h where h.id in (select y.id from ticket_history y where y.team_id = g.team_id order by y.created_at desc, y.id offset 20000);
  end loop;
  return null;
end $$;

-- Imports can bring epics.
create or replace function public.import_tickets(to_board uuid, items jsonb) returns int
language plpgsql set search_path = public as $$
declare ids uuid[]; s record; made_step uuid;
begin
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) > 100 then
    raise exception 'Up to 100 tickets can be added at a time.';
  end if;
  perform set_config('kanbarn.importing', 'yes', true);
  with made as (
    insert into tickets (board_id, title, description, status, priority, assignee, assignee_id, due_date, column_id, label_ids, epic, colour)
      select to_board, i->>'title', coalesce(i->>'description', ''), i->>'status', i->>'priority', coalesce(i->>'assignee', ''),
             (i->>'assignee_id')::uuid, (i->>'due_date')::date, (i->>'column_id')::uuid,
             array(select x::uuid from jsonb_array_elements_text(coalesce(i->'label_ids', '[]')) x),
             coalesce((i->>'epic')::boolean, false), coalesce(i->>'colour', 'purple')
        from jsonb_array_elements(items) with ordinality as list(i, at) order by at
      returning id, num)
  select array_agg(id order by num) into ids from made;
  -- Tickets are numbered in the order they came, which is how each finds its checklist.
  for s in select ids[at] as ticket, step->>'body' as body, coalesce((step->>'done')::boolean, false) as done
             from jsonb_array_elements(items) with ordinality as list(i, at),
                  jsonb_array_elements(coalesce(i->'steps', '[]')) with ordinality as steps(step, n) order by at, n
  loop
    insert into ticket_steps (ticket_id, body) values (s.ticket, s.body) returning id into made_step;
    if s.done then update ticket_steps set done = true where id = made_step; end if;
  end loop;
  perform set_config('kanbarn.importing', '', true);
  return coalesce(cardinality(ids), 0);
end $$;

-- Links up to 200 imported tickets to the epic or ticket they belong to, once they're all in,
-- and makes epics of any that should be. Each item is { ticket, epic } or { ticket, parent }.
-- It runs as the person using it. One that's already part of something is left alone, and so
-- is one that wouldn't fit, as people may have moved things since. Returns how many changed.
create function public.link_tickets(to_board uuid, items jsonb) returns int
language plpgsql set search_path = public as $$
declare i jsonb; changed int := 0;
begin
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) > 200 then
    raise exception 'Up to 200 tickets can be linked at a time.';
  end if;
  perform set_config('kanbarn.importing', 'yes', true);
  for i in select x from jsonb_array_elements(items) with ordinality as list(x, at) order by coalesce((x->>'epic')::boolean, false) desc, at loop
    begin
      if coalesce((i->>'epic')::boolean, false) then
        update tickets set epic = true, colour = coalesce(i->>'colour', colour)
         where id = (i->>'ticket')::uuid and board_id = to_board and not epic and parent_id is null;
      else
        update tickets set parent_id = (i->>'parent')::uuid
         where id = (i->>'ticket')::uuid and board_id = to_board and not epic and parent_id is null and i->>'parent' is not null;
      end if;
      if found then changed := changed + 1; end if;
    exception when raise_exception then null;
    end;
  end loop;
  perform set_config('kanbarn.importing', '', true);
  return changed;
end $$;

-- A copy stays part of the same epic or ticket.
create or replace function public.duplicate_ticket(ticket uuid) returns uuid
language plpgsql set search_path = public as $$
declare t tickets; made uuid;
begin
  select * into t from tickets where id = ticket;
  if not found then raise exception 'That ticket has been deleted.'; end if;
  insert into tickets (board_id, title, description, status, priority, label_ids, column_id, epic, colour, parent_id)
    values (t.board_id, left(t.title, 133) || ' (copy)', t.description, case when t.status = 'done' then 'todo' else t.status end,
            t.priority, t.label_ids, case when t.status <> 'done' then t.column_id end, t.epic, t.colour, t.parent_id)
    returning id into made;
  insert into ticket_steps (ticket_id, body)
    select made, s.body from ticket_steps s where s.ticket_id = t.id order by s.created_at, s.id;
  return made;
end $$;

-- Epics aren't counted with a board's tickets. These two return something new, so they're made again.
drop function public.my_boards();
create function public.my_boards() returns table (
  id uuid, name text, created_at timestamptz, last_activity timestamptz,
  total int, backlog int, todo int, doing int, review int, done int,
  can_edit boolean, can_delete boolean, colour text, archived int, columns jsonb, private boolean, epics int
)
language sql stable security invoker set search_path = public as $$
  with filled as (select t.column_id, count(*) as n from tickets t where t.column_id is not null and not t.archived group by 1)
  select b.id, b.name, b.created_at,
         greatest(b.updated_at, max(t.updated_at)),
         (count(t.id) filter (where not t.archived and not t.epic))::int,
         (count(*) filter (where t.status = 'backlog'))::int,
         (count(*) filter (where t.status = 'todo' and not t.epic))::int,
         (count(*) filter (where t.status = 'doing'))::int,
         (count(*) filter (where t.status = 'review'))::int,
         (count(*) filter (where t.status = 'done' and not t.archived and not t.epic))::int,
         can_edit_board(b.id),
         is_owner() or b.private_to is not null or coalesce(b.created_by = auth.uid(), false),
         b.colour,
         (count(*) filter (where t.archived))::int,
         -- those with tickets in, in order: name, colour and how many
         (select coalesce(jsonb_agg(jsonb_build_object('name', c.name, 'colour', c.colour, 'tickets', f.n)
                                    order by coalesce(array_position(b.column_order, c.id::text), 99), c.created_at, c.id), '[]')
            from board_columns c join filled f on f.column_id = c.id where c.board_id = b.id),
         b.private_to is not null,   -- to the person asking: nobody else gets the row
         (count(*) filter (where t.epic and not t.archived))::int
  from boards b
  left join tickets t on t.board_id = b.id
  group by b.id
  order by 4 desc, b.created_at desc;
$$;
drop function public.search_tickets(text);
create function public.search_tickets(words text) returns table (
  id uuid, board_id uuid, num int, title text, status text, column_name text,
  priority text, due_date date, archived boolean, total int, epic boolean
)
language sql stable security invoker set search_path = public as $$
  with asked as materialized (
    select w, (regexp_match(w, '^(?:tkt-|#)?0*([0-9]{1,9})$'))[1]::int as n
      from regexp_split_to_table(regexp_replace(lower(left(words, 100)), '\mtkt[\s-]*(?=[0-9])', 'tkt-', 'g'), '\s+') w
     where w <> ''
  ), found as (
    select t.*, exists (select 1 from asked a where a.n = t.num) as by_number,
           not exists (select 1 from asked a where strpos(lower(t.title), a.w) = 0) as by_title
      from tickets t
      left join team_members m on m.team_id = t.team_id and m.user_id = t.assignee_id
      cross join lateral (
        select lower(concat_ws(E'\n', t.title, t.description, coalesce(m.name, t.assignee),
          (select string_agg(l.name, E'\n') from labels l where l.id = any (t.label_ids)))) as said
      ) x
     where exists (select 1 from asked)
       and not exists (select 1 from asked a where a.n is distinct from t.num and strpos(x.said, a.w) = 0)
  )
  select f.id, f.board_id, f.num, f.title, f.status, c.name, f.priority, f.due_date, f.archived, (count(*) over ())::int, f.epic
    from found f left join board_columns c on c.id = f.column_id
   order by f.by_number desc, f.by_title desc, f.status = 'done', f.archived, f.updated_at desc, f.id
   limit 100;
$$;

revoke execute on function public.tickets_count_parts(), public.link_tickets(uuid, jsonb), public.my_boards(), public.search_tickets(text) from public, anon, authenticated;
grant execute on function public.link_tickets(uuid, jsonb), public.my_boards(), public.search_tickets(text) to authenticated;
