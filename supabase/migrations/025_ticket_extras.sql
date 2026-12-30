-- Editing comments, ticket history, duplicating a ticket and due date reminders.
-- Run once in Supabase > SQL Editor, after 024_slack.sql, and put the new website online
-- afterwards. Reminders also need the remind function and supabase/reminders.sql: see README.

alter table public.ticket_comments add column edited_at timestamptz;  -- when its words were last changed, if ever
create index tickets_due_idx on public.tickets (due_date) where due_date is not null;

-- What has happened to a ticket: moved, given to someone, or its due date changed. Written
-- only by tickets_history(). The words are kept as they were, so renaming or deleting a
-- column later doesn't change them. The oldest go first: 50 a ticket and 20,000 a team.
create table public.ticket_history (
  id         uuid primary key default gen_random_uuid(),
  ticket_id  uuid not null references public.tickets on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,
  actor_id   uuid references auth.users on delete set null,
  actor_name text not null default '',
  kind       text not null check (kind in ('moved', 'assigned', 'due')),
  was        text not null default '',   -- a column, a person or a date, or empty for none
  became     text not null default '',
  created_at timestamptz not null default clock_timestamp()
);
create index ticket_history_ticket_idx on public.ticket_history (ticket_id, created_at);
create index ticket_history_team_idx on public.ticket_history (team_id, created_at);
alter table public.ticket_history enable row level security;

-- Only the person who wrote a comment can change it, and only while they can edit the board.
create policy "author edits comments" on public.ticket_comments
  for update to authenticated
  using (author_id = (select auth.uid()) and public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)))
  with check (author_id = (select auth.uid()));
create policy "read team history" on public.ticket_history
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));

-- Changing a comment says when it was edited. Someone newly mentioned is told, and nobody else.
create function public.comments_before_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.body is distinct from old.body then new.edited_at := now(); end if;
  if new.mentions is distinct from old.mentions then
    new.mentions := array(select m.user_id from team_members m where m.team_id = new.team_id and m.user_id = any(new.mentions) order by m.user_id);
  end if;
  return new;
end $$;
create trigger comments_before_update before update on public.ticket_comments
  for each row execute function public.comments_before_update();
create function public.comments_edited_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform queue_email(array(select p from unnest(new.mentions) p where p <> all (old.mentions)), new.ticket_id, 'mention', new.body);
  return null;
end $$;
create trigger comments_edited_email after update of mentions on public.ticket_comments
  for each row execute function public.comments_edited_email();

-- Notes what changed on tickets, once for each statement, so moving 50 is quick.
create function public.place_name(place text, own uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when own is not null then coalesce((select c.name from board_columns c where c.id = own), 'a deleted column')
    else case place when 'backlog' then 'Backlog' when 'todo' then 'To do' when 'doing' then 'In progress' when 'review' then 'Review' else 'Done' end end;
$$;
create function public.tickets_history() returns trigger
language plpgsql security definer set search_path = public as $$
declare g record;
begin
  insert into ticket_history (ticket_id, team_id, actor_id, actor_name, kind, was, became)
    select n.id, n.team_id, auth.uid(), coalesce((select m.name from team_members m where m.user_id = auth.uid() and m.team_id = n.team_id), ''), x.kind, x.was, x.became
      from now_rows n join was_rows w on w.id = n.id
      cross join lateral (
        select 1 as at, 'moved' as kind, place_name(w.status, w.column_id) as was, place_name(n.status, n.column_id) as became
          where (n.status, n.column_id) is distinct from (w.status, w.column_id)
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
create trigger tickets_history after update on public.tickets
  referencing old table as was_rows new table as now_rows for each statement execute function public.tickets_history();

-- Copies a ticket: its title, description, priority, labels and checklist, with nothing
-- ticked. Who it's for, its due date, files and comments aren't copied. It runs as the
-- person using it, so the usual rules decide whether they can.
create function public.duplicate_ticket(ticket uuid) returns uuid
language plpgsql set search_path = public as $$
declare t tickets; made uuid;
begin
  select * into t from tickets where id = ticket;
  if not found then raise exception 'That ticket has been deleted.'; end if;
  insert into tickets (board_id, title, description, status, priority, label_ids, column_id)
    values (t.board_id, left(t.title, 133) || ' (copy)', t.description, case when t.status = 'done' then 'todo' else t.status end,
            t.priority, t.label_ids, case when t.status <> 'done' then t.column_id end)
    returning id into made;
  insert into ticket_steps (ticket_id, body)
    select made, s.body from ticket_steps s where s.ticket_id = t.id order by s.created_at, s.id;
  return made;
end $$;

-- Due date reminders. The remind function calls this in the morning and sends one email to
-- each person listed: their tickets due tomorrow, and those that were due yesterday and
-- aren't done. Anyone may call that function, so everything is decided here: it lists
-- nobody outside 7am to noon in the UK, and nobody twice in a day. Reminders can use up to
-- half the emails everyone shares, chosen at random if there isn't room for them all.
create function public.claim_reminders(at timestamptz default now())
returns table (id uuid, email text, name text, total int, items jsonb)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare today date := (at at time zone 'Europe/London')::date; room bigint; p record; mark uuid;
begin
  if extract(hour from at at time zone 'Europe/London') not between 7 and 11 then return; end if;
  perform pg_advisory_xact_lock(hashtext('reminders'));   -- two calls at once take turns
  delete from email_log l where l.created_at < at - interval '2 days';
  select least(s.emails_a_day / 2 - (select count(*) from email_log l where l.kind = 'due' and l.created_at > at - interval '24 hours'),
               s.emails_a_day - (select count(*) from email_log l where l.created_at > at - interval '24 hours')) into room from app_settings s;
  for p in
    with due as (
      select m.user_id, m.email, m.name, m.joined_at, t.team_id, t.due_date, t.num, t.title, t.board_id, b.name as board,
             row_number() over (partition by m.user_id order by t.due_date, b.name, t.num) as place
        from tickets t join boards b on b.id = t.board_id join teams g on g.id = t.team_id
        join team_members m on m.team_id = t.team_id and m.user_id = t.assignee_id
       where t.due_date in (today - 1, today + 1) and t.status <> 'done' and b.deleted_at is null
         and g.suspended_at is null and m.email_me and not exists (select 1 from banned_people x where x.user_id = m.user_id))
    select d.user_id, (array_agg(d.email order by d.joined_at))[1] as email, (array_agg(d.name order by d.joined_at))[1] as name,
           (array_agg(d.team_id order by d.joined_at))[1] as team_id, count(*)::int as total,
           jsonb_agg(jsonb_build_object('late', d.due_date < today, 'num', d.num, 'title', d.title, 'board_id', d.board_id, 'board', d.board) order by d.place)
             filter (where d.place <= 20) as items
      from due d
     where not exists (select 1 from email_log l where l.sender = d.user_id and l.kind = 'due' and (l.created_at at time zone 'Europe/London')::date = today)
     group by d.user_id order by random() limit greatest(room, 0)
  loop
    insert into email_log (team_id, sender, email, kind, created_at) values (p.team_id, p.user_id, p.email, 'due', at) returning email_log.id into mark;
    id := mark; email := p.email; name := p.name; total := p.total; items := p.items;
    return next;
  end loop;
end $$;
-- Puts back reminders that couldn't be sent, so the next call tries them again.
create function public.release_reminders(ids uuid[]) returns void
language sql security definer set search_path = public as $$
  delete from email_log where id = any (ids) and kind = 'due';
$$;

-- When someone leaves, their tickets, comments, files and history keep their last name.
create or replace function public.members_before_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update tickets set assignee = old.name, assignee_id = null where assignee_id = old.user_id and team_id = old.team_id;
  update ticket_comments set author_name = old.name where author_id = old.user_id and team_id = old.team_id;
  update ticket_attachments set uploader_name = old.name where uploaded_by = old.user_id and team_id = old.team_id;
  update ticket_history set actor_name = old.name where actor_id = old.user_id and team_id = old.team_id;
  return old;
end $$;

create trigger a_stop_if_suspended before insert or update or delete on public.ticket_history
  for each row execute function public.stop_if_suspended();

revoke all on public.ticket_history from anon, authenticated;
grant select on public.ticket_history to authenticated;
grant update (body, mentions) on public.ticket_comments to authenticated;
grant select, insert, update, delete on public.ticket_history to service_role;
revoke execute on function public.comments_before_update(), public.comments_edited_email(), public.place_name(text, uuid), public.tickets_history(),
  public.duplicate_ticket(uuid), public.claim_reminders(timestamptz), public.release_reminders(uuid[]) from public, anon, authenticated;
grant execute on function public.duplicate_ticket(uuid) to authenticated;
grant execute on function public.claim_reminders(timestamptz), public.release_reminders(uuid[]) to service_role;  -- server code only
