-- Adds checklists: small steps inside a ticket that can be ticked off, up to 50 each.
-- Run once in Supabase > SQL Editor, after 016_labels.sql, before putting the new website
-- online (checklists and downloads don't work without it).
alter table public.tickets
  add column steps      smallint not null default 0,  -- how long its checklist is, and
  add column steps_done smallint not null default 0;  -- how much is ticked: see steps_after_write

-- A ticket's checklist, in the order the steps were added.
create table public.ticket_steps (
  id         uuid primary key default gen_random_uuid(),
  ticket_id  uuid not null references public.tickets on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the ticket
  body       text not null check (char_length(body) between 1 and 200),
  done       boolean not null default false,
  created_at timestamptz not null default now()
);
create index ticket_steps_ticket_idx on public.ticket_steps (ticket_id, created_at);
create index ticket_steps_team_idx on public.ticket_steps (team_id);
alter table public.ticket_steps enable row level security;

-- Anyone who can edit a board can change the checklists on its tickets. Looking for the
-- ticket hides them while the board is in the bin.
create policy "read team steps" on public.ticket_steps
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));
create policy "add team steps" on public.ticket_steps
  for insert to authenticated
  with check (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));
create policy "edit team steps" on public.ticket_steps
  for update to authenticated
  using (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)))
  with check (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));
create policy "delete team steps" on public.ticket_steps
  for delete to authenticated
  using (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));

-- Tidies a checklist step, copies the team from the ticket and keeps to the limit.
-- Locking the ticket makes two people adding steps at once take turns.
create function public.steps_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.body := trim(regexp_replace(new.body, '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team() for update;
    if not found then raise exception 'Ticket not found'; end if;
    if (select count(*) from ticket_steps where ticket_id = new.ticket_id) >= 50 then
      raise exception 'A checklist can have up to 50 steps.';
    end if;
    new.created_at := clock_timestamp();
  else
    new.id := old.id; new.ticket_id := old.ticket_id; new.team_id := old.team_id; new.created_at := old.created_at;
  end if;
  return new;
end $$;
create trigger steps_before_write before insert or update on public.ticket_steps
  for each row execute function public.steps_before_write();

-- Keeps the ticket's totals right, which also marks it as changed for open boards. The
-- lock comes first, so the count includes a team-mate's tick from a moment ago.
create function public.steps_after_write() returns trigger
language plpgsql security definer set search_path = public as $$
declare about uuid := case when tg_op = 'DELETE' then old.ticket_id else new.ticket_id end;
begin
  perform 1 from tickets where id = about for update;
  if found then
    update tickets set steps = c.n, steps_done = c.d
      from (select count(*) n, count(*) filter (where done) d from ticket_steps where ticket_id = about) c
     where id = about;
  end if;
  return null;
end $$;
create trigger steps_after_write after insert or update or delete on public.ticket_steps
  for each row execute function public.steps_after_write();
create trigger mark_changed after insert or update or delete on public.ticket_steps
  for each row execute function public.mark_changed();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_steps
  for each row execute function public.stop_if_suspended();

revoke all on public.ticket_steps from anon, authenticated;
revoke execute on function public.steps_before_write(), public.steps_after_write() from public, anon, authenticated;
grant select, delete on public.ticket_steps to authenticated;
grant insert (ticket_id, body) on public.ticket_steps to authenticated;
grant update (body, done) on public.ticket_steps to authenticated;
grant select, insert, update, delete on public.ticket_steps to service_role;
