-- Upgrade for projects that already ran the FIRST version of schema.sql
-- (one board per person). Run once in Supabase > SQL Editor.
-- Every existing person gets one board called "My board" holding their tickets
-- and keeping their ticket numbers. Safe to run inside a single transaction.
begin;

create table public.boards (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null default auth.uid() references auth.users on delete cascade,
  name           text not null check (char_length(name) between 1 and 80),
  ticket_counter int  not null default 0,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create index boards_user_idx on public.boards (user_id, created_at);
alter table public.boards enable row level security;

create policy "read own boards" on public.boards
  for select to authenticated using (user_id = auth.uid());
create policy "add own boards" on public.boards
  for insert to authenticated with check (user_id = auth.uid() and public.has_access());
create policy "rename own boards" on public.boards
  for update to authenticated
  using (user_id = auth.uid() and public.has_access())
  with check (user_id = auth.uid() and public.has_access());
create policy "delete own boards" on public.boards
  for delete to authenticated using (user_id = auth.uid());

create function public.boards_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if (select count(*) from boards where user_id = new.user_id) >= 50 then
      raise exception 'Board limit reached (50 boards)';
    end if;
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger boards_before_write before insert or update on public.boards
  for each row execute function public.boards_before_write();

-- Move existing tickets onto one board per person.
insert into public.boards (user_id, name, ticket_counter)
  select user_id, 'My board', ticket_counter from public.profiles;

alter table public.tickets add column board_id uuid references public.boards on delete cascade;
update public.tickets t set board_id = (select b.id from public.boards b where b.user_id = t.user_id);
alter table public.tickets alter column board_id set not null;

alter table public.tickets drop constraint tickets_user_id_num_key;
alter table public.tickets add constraint tickets_board_id_num_key unique (board_id, num);
drop index public.tickets_user_idx;
create index tickets_board_idx on public.tickets (board_id, num);

create or replace function public.tickets_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    update boards set ticket_counter = ticket_counter + 1
     where id = new.board_id and user_id = new.user_id
    returning ticket_counter into new.num;
    if not found then
      raise exception 'Board not found';
    end if;
  else
    new.num := old.num;
    new.user_id := old.user_id;
    new.board_id := old.board_id;
  end if;
  new.updated_at := now();
  return new;
end $$;

drop table public.profiles;

create function public.my_boards() returns table (
  id uuid, name text, created_at timestamptz, last_activity timestamptz,
  total int, backlog int, todo int, doing int, review int, done int
)
language sql stable security invoker set search_path = public as $$
  select b.id, b.name, b.created_at,
         greatest(b.updated_at, max(t.updated_at)),
         count(t.id)::int,
         (count(*) filter (where t.status = 'backlog'))::int,
         (count(*) filter (where t.status = 'todo'))::int,
         (count(*) filter (where t.status = 'doing'))::int,
         (count(*) filter (where t.status = 'review'))::int,
         (count(*) filter (where t.status = 'done'))::int
  from boards b
  left join tickets t on t.board_id = b.id
  where b.user_id = auth.uid()
  group by b.id
  order by 4 desc, b.created_at desc;
$$;

revoke all on public.boards, public.tickets from anon, authenticated;
grant select, delete on public.boards, public.tickets to authenticated;
grant insert (name) on public.boards to authenticated;
grant update (name) on public.boards to authenticated;
grant insert (board_id, title, description, status, priority, assignee) on public.tickets to authenticated;
grant update (title, description, status, priority, assignee) on public.tickets to authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on function public.has_access(), public.my_access(), public.my_boards() to authenticated;

commit;
