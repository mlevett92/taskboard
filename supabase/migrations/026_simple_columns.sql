-- Makes every column on a board work the same way. To do, In progress, Review and Done become
-- ordinary columns, so any column can be renamed, coloured, marked as finished, moved or deleted.
-- Run once in Supabase > SQL Editor, after 025_ticket_extras.sql, just before you put the new
-- website online: until then, the old one lists the four usual columns twice.

begin;

alter table public.board_columns add column colour text not null default 'blue'
  check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey'));

-- Existing boards: add the four usual columns and put their tickets in them. The triggers
-- are off meanwhile, so nothing is emailed, sent to Slack or added to a ticket's history.
alter table public.board_columns disable trigger user;
alter table public.boards disable trigger user;
alter table public.tickets disable trigger user;

update public.board_columns set colour = case status when 'todo' then 'orange' when 'doing' then 'blue' when 'review' then 'teal' else 'purple' end;

insert into public.board_columns (board_id, team_id, name, status, colour, created_at)
  select b.id, b.team_id, u.name, u.status, u.colour, b.created_at + u.at * interval '1 millisecond'
    from public.boards b
    cross join (values (1, 'To do', 'todo', 'orange'), (2, 'In progress', 'doing', 'blue'), (3, 'Review', 'review', 'teal'), (4, 'Done', 'done', 'purple')) as u (at, name, status, colour);

update public.tickets t set column_id = c.id
  from public.board_columns c
 where t.column_id is null and t.status <> 'backlog' and c.board_id = t.board_id and c.status = t.status
   and c.name = case t.status when 'todo' then 'To do' when 'doing' then 'In progress' when 'review' then 'Review' else 'Done' end;

-- Every board keeps the order its columns were shown in.
do $$
declare b record; usual text[] := array['To do', 'In progress', 'Review', 'Done']; everything text[]; list text[]; x text; at int;
begin
  for b in select id, column_order from public.boards loop
    everything := array(select c.id::text from public.board_columns c where c.board_id = b.id
      order by array_position(array['todo', 'doing', 'review', 'done'], c.status),
               case when c.status = 'done' then c.name = any (usual) else c.name <> all (usual) end, c.created_at, c.id);
    list := '{}';
    foreach x in array b.column_order loop
      select c.id::text into x from public.board_columns c
        where c.board_id = b.id and (c.id::text = x or c.name = case x when 'todo' then 'To do' when 'doing' then 'In progress' when 'review' then 'Review' when 'done' then 'Done' end);
      if x is not null and x <> all (list) then list := list || x; end if;
    end loop;
    for at in 1 .. cardinality(everything) loop
      if everything[at] <> all (list) then
        if at = 1 then list := everything[1] || list;
        else
          list := list[1:array_position(list, everything[at - 1])] || everything[at] || list[array_position(list, everything[at - 1]) + 1:];
        end if;
      end if;
    end loop;
    update public.boards set column_order = list where id = b.id;
  end loop;
end $$;

alter table public.board_columns enable trigger user;
alter table public.boards enable trigger user;
alter table public.tickets enable trigger user;

-- The column a ticket belongs in when only its status is known, or its own has been deleted:
-- one with that status, or else the first that's finished or unfinished to match.
create function public.column_for(board uuid, wanted text) returns uuid
language sql stable security definer set search_path = public as $$
  select c.id from board_columns c join boards b on b.id = c.board_id
   where c.board_id = board and (c.status = 'done') = (wanted = 'done')
   order by c.status = wanted desc, coalesce(array_position(b.column_order, c.id::text), 99), c.created_at, c.id
   limit 1;
$$;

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
  end if;
  -- Labels must be this board's, each once, five at most.
  if tg_op = 'INSERT' or new.label_ids is distinct from old.label_ids then
    new.label_ids := array(select l.id from labels l where l.board_id = new.board_id and l.id = any(new.label_ids) order by l.created_at, l.id);
    if cardinality(new.label_ids) > 5 then raise exception 'A ticket can have up to 5 labels.'; end if;
  end if;
  -- A ticket is in the backlog or in a column, which decides its status. One that's given only
  -- a status, or whose column has been deleted, goes in the column that suits it best.
  if new.column_id is not null and (tg_op = 'INSERT' or new.column_id is distinct from old.column_id) then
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

create or replace function public.columns_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.name := trim(regexp_replace(new.name, '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    -- A new board's own columns are added by boards_after_insert, inside another trigger.
    select team_id into new.team_id from boards where id = new.board_id and (team_id = my_team() or pg_trigger_depth() > 1) for update;
    if not found then raise exception 'Board not found'; end if;
    if (select count(*) from board_columns where board_id = new.board_id) >= 14 then
      raise exception 'A board can have up to 14 columns.';
    end if;
    new.created_at := clock_timestamp();
  else
    new.board_id := old.board_id; new.team_id := old.team_id; new.created_at := old.created_at;
    perform 1 from boards where id = new.board_id for update;
    if (new.status = 'done') <> (old.status = 'done') then perform keep_column(old); end if;
  end if;
  if lower(new.name) = 'backlog'
     or exists (select 1 from board_columns where board_id = new.board_id and lower(name) = lower(new.name) and id <> new.id) then
    raise exception 'This board already has a column with that name.';
  end if;
  return new;
end $$;

-- Every board needs somewhere for finished tickets and somewhere for the rest, so the last
-- column of either kind can't be deleted or changed to the other.
create function public.keep_column(c public.board_columns) returns void
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from board_columns o where o.board_id = c.board_id and o.id <> c.id and (o.status = 'done') = (c.status = 'done')) then return; end if;
  if c.status = 'done' then raise exception 'A board needs at least one finished column.'; end if;
  raise exception 'A board needs at least one column that isn''t finished.';
end $$;

create function public.columns_before_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- When the whole board or team is going, its columns go too.
  perform 1 from boards b join teams t on t.id = b.team_id where b.id = old.board_id for update of b;
  if found then perform keep_column(old); end if;
  return old;
end $$;
create trigger columns_before_delete before delete on public.board_columns
  for each row execute function public.columns_before_delete();

-- A new column goes beside those like it: after the last with its status, or before the last
-- finished one. People can move it from there.
create function public.columns_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare ids text[]; kinds text[]; at int;
begin
  select array_agg(c.id::text order by c.rank, c.created_at, c.id), array_agg(c.status order by c.rank, c.created_at, c.id) into ids, kinds
    from (select o.*, coalesce(array_position(b.column_order, o.id::text), 99) as rank
            from board_columns o join boards b on b.id = o.board_id where o.board_id = new.board_id and o.id <> new.id) c;
  ids := coalesce(ids, '{}'); kinds := coalesce(kinds, '{}');
  at := case when new.status = 'done' then (array_positions(kinds, 'done'))[cardinality(array_positions(kinds, 'done'))] - 1
             else coalesce((array_positions(kinds, new.status))[cardinality(array_positions(kinds, new.status))], array_position(kinds, 'done') - 1) end;
  at := coalesce(at, cardinality(ids));
  update boards set column_order = ids[1:at] || new.id::text || ids[at + 1:] where id = new.board_id;
  return null;
end $$;
create trigger columns_after_insert after insert on public.board_columns
  for each row execute function public.columns_after_insert();

-- What a new board starts with.
create function public.boards_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into board_columns (board_id, name, status, colour)
    values (new.id, 'To do', 'todo', 'orange'), (new.id, 'In progress', 'doing', 'blue'), (new.id, 'Review', 'review', 'teal'), (new.id, 'Done', 'done', 'purple');
  return null;
end $$;
create trigger boards_after_insert after insert on public.boards
  for each row execute function public.boards_after_insert();

drop function public.my_boards();
create function public.my_boards() returns table (
  id uuid, name text, created_at timestamptz, last_activity timestamptz,
  total int, backlog int, todo int, doing int, review int, done int,
  can_edit boolean, can_delete boolean, colour text, archived int, columns jsonb
)
language sql stable security invoker set search_path = public as $$
  with filled as (select t.column_id, count(*) as n from tickets t where t.column_id is not null and not t.archived group by 1)
  select b.id, b.name, b.created_at,
         greatest(b.updated_at, max(t.updated_at)),
         (count(t.id) filter (where not t.archived))::int,
         (count(*) filter (where t.status = 'backlog'))::int,
         (count(*) filter (where t.status = 'todo'))::int,
         (count(*) filter (where t.status = 'doing'))::int,
         (count(*) filter (where t.status = 'review'))::int,
         (count(*) filter (where t.status = 'done' and not t.archived))::int,
         can_edit_board(b.id),
         is_owner() or coalesce(b.created_by = auth.uid(), false),
         b.colour,
         (count(*) filter (where t.archived))::int,
         -- those with tickets in, in order: name, colour and how many
         (select coalesce(jsonb_agg(jsonb_build_object('name', c.name, 'colour', c.colour, 'tickets', f.n)
                                    order by coalesce(array_position(b.column_order, c.id::text), 99), c.created_at, c.id), '[]')
            from board_columns c join filled f on f.column_id = c.id where c.board_id = b.id)
  from boards b
  left join tickets t on t.board_id = b.id
  group by b.id
  order by 4 desc, b.created_at desc;
$$;

grant insert (colour), update (colour) on public.board_columns to authenticated;
revoke execute on function public.my_boards(), public.column_for(uuid, text), public.keep_column(public.board_columns),
  public.columns_before_delete(), public.columns_after_insert(), public.boards_after_insert() from public, anon, authenticated;
grant execute on function public.my_boards() to authenticated;

commit;
