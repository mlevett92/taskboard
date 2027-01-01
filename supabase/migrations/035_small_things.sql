-- Adds start dates, covers, reactions, following, saved filters and when a ticket last moved.
-- Deploy the notify function first, which has the new email for people following a ticket. Then
-- run this once in Supabase > SQL Editor, after 034_epics.sql, and then put the new website
-- online: without this, its comments don't load and tickets can't be saved.

alter table public.tickets
  add column start_date date,  -- when work on it is planned to begin, never after due_date
  add column cover      uuid,  -- the file its cover is a copy of: see ticket_covers
  add column moved_at   timestamptz not null default now();  -- when it last changed column. Cards that stay put fade
grant insert (start_date), update (start_date) on public.tickets to authenticated;
-- From the history where there is any. Nothing else about the tickets changes, so the
-- triggers, which would mark them all as just updated, are off while it's filled in.
alter table public.tickets disable trigger user;
update public.tickets t set moved_at = coalesce((select max(h.created_at) from public.ticket_history h where h.ticket_id = t.id and h.kind = 'moved'), t.created_at);
alter table public.tickets enable trigger user;

alter table public.ticket_history drop constraint ticket_history_kind_check,
  add constraint ticket_history_kind_check check (kind in ('moved', 'assigned', 'due', 'start'));
alter table public.notifications drop constraint notifications_kind_check,
  add constraint notifications_kind_check check (kind in ('assigned', 'comment', 'mention', 'owner', 'finished', 'joined', 'followed'));

-- What people think of a comment, each person once for each emoji. The emojis are also in
-- REACTIONS in public/app.js: change both together.
create table public.comment_reactions (
  comment_id uuid not null references public.ticket_comments on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the comment
  user_id    uuid not null default auth.uid(),
  emoji      text not null check (emoji in ('👍', '❤️', '🎉', '😂', '👀', '✅')),
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id, emoji),
  constraint comment_reactions_user_id_fkey foreign key (team_id, user_id) references public.team_members (team_id, user_id) on delete cascade
);
create index comment_reactions_person_idx on public.comment_reactions (team_id, user_id);
alter table public.comment_reactions enable row level security;

-- People who asked to hear about a ticket that isn't theirs. Each person sees only their own.
create table public.ticket_followers (
  ticket_id  uuid not null references public.tickets on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the ticket
  user_id    uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  primary key (ticket_id, user_id),
  constraint ticket_followers_user_id_fkey foreign key (team_id, user_id) references public.team_members (team_id, user_id) on delete cascade
);
create index ticket_followers_person_idx on public.ticket_followers (team_id, user_id);
alter table public.ticket_followers enable row level security;

-- The picture along the top of a card: a small copy of one of the ticket's files, made by the
-- website. It's here and not in tickets so that loading a board doesn't load them all again.
-- Changed only by set_cover() and clear_cover(), and gone once the file is deleted.
create table public.ticket_covers (
  ticket_id     uuid primary key references public.tickets on delete cascade,
  attachment_id uuid not null unique references public.ticket_attachments on delete cascade,
  team_id       uuid not null references public.teams on delete cascade,
  picture       text not null check (char_length(picture) <= 30000 and picture ~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$')
);
create index ticket_covers_team_idx on public.ticket_covers (team_id);
alter table public.ticket_covers enable row level security;

-- Filters each person has saved for themselves, up to 20 in a team. One that uses a label or
-- an epic only makes sense on its board, so it goes with them. The rest work on every board.
create table public.saved_filters (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  user_id    uuid not null default auth.uid(),
  name       text not null check (char_length(name) between 1 and 40),
  words      text not null default '' check (char_length(words) <= 100),
  priority   text not null default '' check (priority in ('', 'Urgent', 'High', 'Medium', 'Low')),
  person     text not null default '' check (char_length(person) <= 80),   -- as in the person filter: an ID, 'none' or 'left:' and a name
  label_id   uuid references public.labels on delete cascade,
  epic_id    uuid references public.tickets on delete cascade,
  no_epic    boolean not null default false,
  board_id   uuid references public.boards on delete cascade,   -- set by filters_before_insert, or null for every board
  created_at timestamptz not null default now(),
  constraint saved_filters_user_id_fkey foreign key (team_id, user_id) references public.team_members (team_id, user_id) on delete cascade
);
create unique index saved_filters_name_idx on public.saved_filters (team_id, user_id, lower(name));
create index saved_filters_label_idx on public.saved_filters (label_id) where label_id is not null;
create index saved_filters_epic_idx on public.saved_filters (epic_id) where epic_id is not null;
create index saved_filters_board_idx on public.saved_filters (board_id) where board_id is not null;
alter table public.saved_filters enable row level security;

-- Reactions follow their comment, and covers their ticket: looking for it hides them while the
-- board is in the bin or private. People can only add and take away their own reactions.
create policy "read team reactions" on public.comment_reactions
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.ticket_comments c where c.id = comment_id));
create policy "add own reactions" on public.comment_reactions
  for insert to authenticated
  with check (user_id = (select auth.uid())
    and public.can_edit_board((select t.board_id from public.ticket_comments c join public.tickets t on t.id = c.ticket_id where c.id = comment_id)));
create policy "delete own reactions" on public.comment_reactions
  for delete to authenticated using (team_id = (select public.my_team()) and user_id = (select auth.uid()));
create policy "read team covers" on public.ticket_covers
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));

-- What someone follows, and the filters they've saved, are only theirs to see. Following needs
-- no more than being able to open the ticket.
create policy "read own follows" on public.ticket_followers
  for select to authenticated
  using (team_id = (select public.my_team()) and user_id = (select auth.uid()) and exists (select 1 from public.tickets t where t.id = ticket_id));
create policy "follow tickets" on public.ticket_followers
  for insert to authenticated
  with check (user_id = (select auth.uid()) and exists (select 1 from public.tickets t where t.id = ticket_id));
create policy "stop following" on public.ticket_followers
  for delete to authenticated using (team_id = (select public.my_team()) and user_id = (select auth.uid()));
create policy "read own filters" on public.saved_filters
  for select to authenticated using (team_id = (select public.my_team()) and user_id = (select auth.uid()));
create policy "save own filters" on public.saved_filters
  for insert to authenticated with check (team_id = (select public.my_team()) and user_id = (select auth.uid()));
create policy "delete own filters" on public.saved_filters
  for delete to authenticated using (team_id = (select public.my_team()) and user_id = (select auth.uid()));

-- Reactions, follows and saved filters take their team, and whose they are, from the database.
create function public.reactions_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from ticket_comments where id = new.comment_id and team_id = my_team();
  if not found then raise exception 'Comment not found'; end if;
  perform 1 from teams where id = new.team_id for no key update;  -- one at a time, so the limit holds
  perform keep_room((select count(*) from comment_reactions where team_id = new.team_id), 20000, 'reactions');
  new.user_id := auth.uid(); new.created_at := now();
  return new;
end $$;
create trigger reactions_before_insert before insert on public.comment_reactions
  for each row execute function public.reactions_before_insert();
create function public.followers_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for no key update;
  perform keep_room((select count(*) from ticket_followers where team_id = new.team_id), 20000, 'followed tickets');
  new.user_id := auth.uid(); new.created_at := now();
  return new;
end $$;
create trigger followers_before_insert before insert on public.ticket_followers
  for each row execute function public.followers_before_insert();
-- A filter with a label or an epic belongs to their board, which has to be one the person can see.
create function public.filters_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare places uuid[];
begin
  new.team_id := my_team(); new.user_id := auth.uid(); new.created_at := now(); new.board_id := null;
  new.name := trim(regexp_replace(new.name, '\s+', ' ', 'g')); new.words := trim(new.words);
  if new.team_id is null then raise exception 'Join or create a team first.'; end if;
  if new.label_id is not null or new.epic_id is not null then
    places := array(select board_id from labels where id = new.label_id union select board_id from tickets where id = new.epic_id and epic);
    if cardinality(places) <> 1 or not exists (select 1 from boards where id = places[1] and team_id = new.team_id and id <> all (hidden_boards()))
       or (new.label_id is not null and not exists (select 1 from labels where id = new.label_id))
       or (new.epic_id is not null and not exists (select 1 from tickets where id = new.epic_id and epic)) then
      raise exception 'That label or epic has been deleted.';
    end if;
    new.board_id := places[1];
  end if;
  if new.words = '' and new.priority = '' and new.person = '' and new.label_id is null and new.epic_id is null and not new.no_epic then
    raise exception 'Choose a filter to save first.';
  end if;
  perform 1 from teams where id = new.team_id for no key update;
  if (select count(*) from saved_filters where team_id = new.team_id and user_id = new.user_id) >= 20 then
    raise exception 'You can save up to 20 filters. Delete one first.';
  end if;
  if exists (select 1 from saved_filters where team_id = new.team_id and user_id = new.user_id and lower(name) = lower(new.name)) then
    raise exception 'You already have a filter with that name.';
  end if;
  return new;
end $$;
create trigger filters_before_insert before insert on public.saved_filters
  for each row execute function public.filters_before_insert();

-- Puts a small copy of one of a ticket's pictures along the top of its card, in place of any
-- there already, and takes it off again.
create function public.set_cover(attachment uuid, new_picture text) returns void
language plpgsql security definer set search_path = public as $$
declare f ticket_attachments;
begin
  select a.* into f from ticket_attachments a join tickets t on t.id = a.ticket_id
   where a.id = attachment and a.ready and a.team_id = my_team() and can_edit_board(t.board_id);
  if not found then raise exception 'That picture has been deleted, or you can''t change this ticket.'; end if;
  perform 1 from teams where id = f.team_id for no key update;
  if not exists (select 1 from ticket_covers where ticket_id = f.ticket_id) then
    perform keep_room((select count(*) from ticket_covers where team_id = f.team_id), 200, 'cover pictures');
  end if;
  insert into ticket_covers (ticket_id, attachment_id, team_id, picture) values (f.ticket_id, f.id, f.team_id, new_picture)
    on conflict (ticket_id) do update set attachment_id = excluded.attachment_id, picture = excluded.picture;
end $$;
create function public.clear_cover(ticket uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from tickets t where t.id = ticket and t.team_id = my_team() and can_edit_board(t.board_id)) then
    raise exception 'That ticket has been deleted, or you can''t change it.';
  end if;
  delete from ticket_covers where ticket_id = ticket;
end $$;
-- Keeps tickets.cover right, which also marks the ticket as changed for open boards. Deleting
-- the file deletes its cover, and that comes here too.
create function public.covers_after_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then update tickets set cover = null where id = old.ticket_id and cover = old.attachment_id;
  else update tickets set cover = new.attachment_id where id = new.ticket_id; end if;
  return null;
end $$;
create trigger covers_after_write after insert or update or delete on public.ticket_covers
  for each row execute function public.covers_after_write();

-- The checks on dates, and noting when a ticket moves.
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
  if new.start_date > new.due_date and (tg_op = 'INSERT' or (new.start_date, new.due_date) is distinct from (old.start_date, old.due_date)) then
    raise exception 'A ticket can''t start after it''s due.';
  end if;
  if tg_op = 'UPDATE' and new.column_id is distinct from old.column_id then new.moved_at := now(); end if;
  -- Only finished tickets stay archived, so reopening one brings it back.
  new.archived := new.archived and new.status = 'done';
  new.updated_at := now();
  return new;
end $$;

-- Followers are told about comments, and when the ticket is finished.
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
  for g in select f.user_id, (array_agg(n.id order by n.num))[1] as first, count(*) - 1 as others
      from now_rows n join was_rows w on w.id = n.id join ticket_followers f on f.ticket_id = n.id
      join team_members m on m.team_id = f.team_id and m.user_id = f.user_id
     where n.status = 'done' and w.status <> 'done' and (n.column_id is distinct from w.column_id or n.epic)
       and f.user_id is distinct from n.created_by and f.user_id is distinct from auth.uid()
       and not exists (select 1 from email_log l where l.kind = 'followed' and l.ticket_id = n.id and l.email = m.email and l.created_at > now() - interval '10 minutes')
     group by n.team_id, n.board_id, f.user_id
  loop perform queue_email(array[g.user_id], g.first, 'followed', case when g.others > 0 then g.others::text else '' end); end loop;
  return null;
end $$;
create or replace function public.comments_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.source is not null then return null; end if;  -- imported, so it isn't news
  perform queue_email(new.mentions, new.ticket_id, 'mention', new.body);
  perform queue_email(array(
    select p from unnest((select array[t.assignee_id, t.created_by] from tickets t where t.id = new.ticket_id)
      || array(select c.author_id from ticket_comments c where c.ticket_id = new.ticket_id)
      || array(select f.user_id from ticket_followers f where f.ticket_id = new.ticket_id)) p
     where p <> all (new.mentions)), new.ticket_id, 'comment', new.body);
  return null;
end $$;

-- The start date is in the history too.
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
          where n.due_date is distinct from w.due_date
        union all select 4, 'start', coalesce(w.start_date::text, ''), coalesce(n.start_date::text, '')
          where n.start_date is distinct from w.start_date) x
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

-- Live updates and suspension. Covers change their ticket, and nobody else sees follows or
-- saved filters, so only reactions need the first.
create trigger mark_changed after insert or update or delete on public.comment_reactions
  for each row execute function public.mark_changed();
create trigger a_stop_if_suspended before insert or update or delete on public.comment_reactions
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_followers
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_covers
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.saved_filters
  for each row execute function public.stop_if_suspended();

revoke all on public.comment_reactions, public.ticket_followers, public.ticket_covers, public.saved_filters from anon, authenticated;
grant select, delete on public.comment_reactions, public.ticket_followers, public.saved_filters to authenticated;
grant insert (comment_id, emoji) on public.comment_reactions to authenticated;
grant insert (ticket_id) on public.ticket_followers to authenticated;
grant insert (name, words, priority, person, label_id, epic_id, no_epic) on public.saved_filters to authenticated;
grant select on public.ticket_covers to authenticated;
grant select, insert, update, delete on public.comment_reactions, public.ticket_followers, public.ticket_covers, public.saved_filters to service_role;
revoke execute on function public.reactions_before_insert(), public.followers_before_insert(), public.filters_before_insert(),
  public.covers_after_write(), public.set_cover(uuid, text), public.clear_cover(uuid) from public, anon, authenticated;
grant execute on function public.set_cover(uuid, text), public.clear_cover(uuid) to authenticated;
