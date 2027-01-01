-- Lets people email tickets to a board: each board can have its own address, for its team only
-- or for anyone. Run once in Supabase > SQL Editor, after 036_board_codes.sql, before putting
-- the new website online. The website you have now works with it. Then deploy the email-in
-- function and set up Cloudflare (see "Tickets by email" in README.md).

-- Boards that take tickets by email. The address is the one in public/config.js with the
-- board's code and `key` after a plus: board+bp-3f9c…@example.com. Only `key` counts, so an
-- address still works after the code changes. `anyone` is whether people outside the team can
-- use it. refused_why says why the latest email was turned away, never who sent it. No
-- policies: the website uses board_email() and set_board_email(), which check who's asking,
-- so this needs no trigger for suspended teams.
create table public.board_emails (
  board_id    uuid primary key references public.boards on delete cascade,
  team_id     uuid not null references public.teams on delete cascade,
  key         text not null unique default left(replace(gen_random_uuid()::text, '-', ''), 12),
  is_on       boolean not null default true,
  anyone      boolean not null default false,
  refused_at  timestamptz,
  refused_why text
);
create index board_emails_team_idx on public.board_emails (team_id);
alter table public.board_emails enable row level security;

-- Emails that became tickets, kept for two days for the limits, and so that one delivered
-- twice only makes one. Not linked to boards, as deleting one must not reset the count.
create table public.emailed_tickets (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  board_id   uuid not null,
  sender     text not null,
  message_id text not null,
  created_at timestamptz not null default now()
);
create index emailed_tickets_team_idx on public.emailed_tickets (team_id, created_at);
alter table public.emailed_tickets enable row level security;

-- The board an email from someone outside its team is for, while email_ticket() adds it.
-- Nobody is logged in then, so my_team() is empty. Never set for anyone who is.
create function public.emailed_to() returns uuid
language sql stable set search_path = public as $$
  select case when auth.uid() is null then nullif(current_setting('kanbarn.emailed_to', true), '')::uuid end;
$$;

-- These three are the same as before, but also let in an email from outside the team.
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
  if tg_op = 'UPDATE' and new.column_id is distinct from old.column_id then new.moved_at := now(); end if;
  -- Only finished tickets stay archived, so reopening one brings it back.
  new.archived := new.archived and new.status = 'done';
  new.updated_at := now();
  return new;
end $$;
create or replace function public.attachments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and (team_id = my_team() or board_id = emailed_to());
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for update;  -- one at a time, so the limits hold
  delete from ticket_attachments where team_id = new.team_id and not ready and created_at < now() - interval '1 hour';
  if (select count(*) from ticket_attachments where ticket_id = new.ticket_id) >= 20 then
    raise exception 'A ticket can have up to 20 files.';
  end if;
  perform keep_room((select count(*) from ticket_attachments where team_id = new.team_id), 2000, 'files');
  if (select count(*) from ticket_attachments where team_id = new.team_id and uploaded_by = auth.uid() and not ready) >= 10 then
    raise exception 'Too many files are being added at once. Please try again later.';
  end if;
  if storage_used(new.team_id) + new.size > storage_max(new.team_id) then
    raise exception 'There isn''t enough room left in your team''s file storage.';
  end if;
  select user_id, name into new.uploaded_by, new.uploader_name from team_members where user_id = auth.uid() and team_id = new.team_id;
  if emailed_to() is not null then new.uploader_name := current_setting('kanbarn.emailed_by'); end if;
  new.id := gen_random_uuid(); new.ready := false; new.created_at := now();
  insert into private_files (path, team_id, user_id)
    select new.team_id || '/' || new.id, new.team_id, b.private_to from tickets t join boards b on b.id = t.board_id
     where t.id = new.ticket_id and b.private_to is not null;
  return new;
end $$;
create or replace function public.queue_slack(team uuid, what text, whom_name text, about uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members; fresh uuid[];
begin
  if not exists (select 1 from slack_connections c where c.team_id = team and c.url is not null and case what
      when 'assigned' then c.tell_assigned when 'comment' then c.tell_comment when 'done' then c.tell_done else c.tell_new end) then return; end if;
  select * into actor from team_members where user_id = auth.uid() and team_id = team;
  if not found then
    if emailed_to() is null then return; end if;
    actor.name := current_setting('kanbarn.emailed_by');   -- someone outside the team
  end if;
  perform 1 from teams where id = team for no key update;  -- one at a time, so the limit holds
  delete from slack_messages where team_id = team and created_at < now() - interval '2 days';
  if (select count(*) from slack_messages where team_id = team and created_at > now() - interval '24 hours') >= 200 then return; end if;
  -- The same thing again within 10 minutes isn't news. Private boards are never mentioned.
  fresh := array(select x from unnest(about) x where can_see_ticket(null, x) and not exists (select 1 from slack_messages m
    where m.team_id = team and m.kind = what and m.actor_id = actor.user_id and m.whom = whom_name
      and x = any (m.tickets) and m.created_at > now() - interval '10 minutes'));
  if cardinality(fresh) = 0 then return; end if;
  insert into slack_messages (team_id, kind, actor_id, actor_name, whom, tickets) values (team, what, actor.user_id, actor.name, whom_name, fresh);
end $$;

-- ---------------------------------------------------------- tickets by email
-- A board's email settings, for anyone who can change the board.
create function public.board_email(board uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare e board_emails;
begin
  if not exists (select 1 from boards where id = board and team_id = my_team()) or not can_edit_board(board) then raise exception 'You can''t change this board.'; end if;
  select * into e from board_emails where board_id = board;
  return jsonb_build_object('on', coalesce(e.is_on, false), 'anyone', coalesce(e.anyone, false), 'key', e.key, 'refused_at', e.refused_at, 'refused_why', e.refused_why);
end $$;
-- Changes them. `fresh` gives the board a new address, and the old one stops working. Turning
-- it off keeps the address, so forwarding set up elsewhere works again if it's turned back on.
create function public.set_board_email(board uuid, turn_on boolean, let_anyone boolean, fresh boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform board_email(board);   -- checks who's asking
  insert into board_emails as e (board_id, team_id, is_on, anyone) values (board, my_team(), turn_on, let_anyone)
    on conflict (board_id) do update set is_on = turn_on, anyone = let_anyone,
      key = case when fresh then excluded.key else e.key end,
      refused_at = case when fresh then null else e.refused_at end, refused_why = case when fresh then null else e.refused_why end;
  return board_email(board);
end $$;

-- Makes the rest of this request run as this person, in this team, so that every usual rule
-- applies to them. With no person, as nobody. Only for the server code below.
create function public.act_as(person uuid, team uuid) returns void
language plpgsql set search_path = public as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(person::text, ''), true),
          set_config('request.headers', case when person is null then '' else jsonb_build_object('x-team', team)::text end, true);
end $$;

-- Turns an email into a ticket, for the email-in function. `verified` is whether the address
-- it says it's from was proved (DMARC): without that it never counts as someone in the team.
-- Someone who can edit the board adds the ticket as themselves. Anyone else needs the board's
-- `anyone` switch, and the ticket says who it's from. `files` is a list of { name, size }.
-- Returns { refused }, { again } for an email that's been here before, or the ticket and where
-- to put its files: each has a place, `n`, in the list it was given.
create function public.email_ticket(to_key text, sender text, sender_name text, verified boolean, subject text, words text, message text, files jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  box board_emails; home boards; person uuid; made tickets; why text; said text; f record; place uuid; puts jsonb := '[]'; missed text[] := '{}';
  addr text := left(lower(trim(coalesce(sender, ''))), 254); day timestamptz := now() - interval '24 hours'; most int;
  who text := trim(regexp_replace(coalesce(sender_name, ''), '[[:space:][:cntrl:]\u202a-\u202e\u2066-\u2069]+', ' ', 'g'));
  title text := trim(regexp_replace(coalesce(subject, ''), '[[:space:][:cntrl:]]+', ' ', 'g'));
  body text := trim(regexp_replace(coalesce(words, ''), E'\r\n?', E'\n', 'g'), E' \t\n'); tail text := '';
begin
  select * into box from board_emails where key = to_key and is_on;
  if not found then return jsonb_build_object('refused', 'There''s no board at this address.'); end if;
  perform 1 from teams where id = box.team_id for update;   -- one at a time, so the limits hold
  select * into home from boards where id = box.board_id;
  delete from emailed_tickets where created_at < now() - interval '2 days';
  if exists (select 1 from emailed_tickets e where e.board_id = home.id and e.message_id = left(message, 300)) then return jsonb_build_object('again', true); end if;

  if verified then
    select m.user_id into person from team_members m join auth.users u on u.id = m.user_id
     where m.team_id = home.team_id and lower(u.email) = addr and u.email_confirmed_at is not null;
    perform act_as(person, home.team_id);
    if person is not null and not can_edit_board(home.id) then person := null; end if;
  end if;
  if person is null then
    if not box.anyone then
      said := 'This board only takes emails from people in its team, sent from the address they log in to Kanbarn with.';
      why := case when verified then 'It wasn''t from the login address of someone who can change this board.' else 'We couldn''t be sure who sent it.' end;
    else
      -- It has to be a board that can be changed at all: not in the bin, suspended or read-only.
      perform act_as(coalesce(home.private_to, (select owner_id from teams where id = home.team_id)), home.team_id);
      if not can_edit_board(home.id) then said := 'This board can''t take any tickets at the moment.'; why := 'Nothing could be added to this board.'; end if;
    end if;
    perform act_as(null, null);
    who := left(coalesce(nullif(who, ''), nullif(addr, ''), 'Someone'), 60);
    perform set_config('kanbarn.emailed_to', home.id::text, true), set_config('kanbarn.emailed_by', who, true);
    tail := E'\n\nEmailed by ' || who || case when addr = '' then ' (no address)' when verified then ' (' || addr || ')' else ' (' || addr || ', not verified)' end;
  end if;
  if exists (select 1 from banned_people b join auth.users u on u.id = b.user_id where lower(u.email) = addr) then
    said := 'This board can''t take emails from you.'; why := 'Its sender is banned from Kanbarn.';
  end if;
  if said is null and (select count(*) from emailed_tickets e where e.team_id = home.team_id and e.sender = addr and e.created_at > day) >= 50 then
    said := 'You''ve sent this team 50 emails in a day, which is the most allowed. Please try again tomorrow.'; why := 'Its sender had already sent 50 in a day.';
  elsif said is null and (select count(*) from emailed_tickets e where e.team_id = home.team_id and e.created_at > day) >= 200 then
    said := 'This board can''t take any more emails today. Please try again tomorrow.'; why := 'Your team had already had 200 in a day, which is the most allowed.';
  end if;

  if said is null then
    -- Files that can't be added are listed at the end, so leave room for that.
    most := 4000 - char_length(tail) - case when jsonb_array_length(files) > 0 then 500 else 0 end;
    if char_length(body) > most then body := left(body, most - 1) || '…'; end if;
    begin
      insert into tickets (board_id, title, description)
        values (home.id, case when title = '' then 'Email with no subject' when char_length(title) > 140 then left(title, 139) || '…' else title end, trim(body || tail, E'\n')) returning * into made;
    exception when raise_exception then
      why := sqlerrm; said := case when person is null then 'This board can''t take any more tickets at the moment.' else sqlerrm end;
    end;
  end if;
  if said is not null then
    update board_emails set refused_at = now(), refused_why = why where board_id = home.id;
    return jsonb_build_object('refused', said);
  end if;
  insert into emailed_tickets (team_id, board_id, sender, message_id) values (home.team_id, home.id, addr, left(message, 300));
  for f in select x.v ->> 'name' as name, (x.v ->> 'size')::bigint as size, x.n::int - 1 as n from jsonb_array_elements(files) with ordinality x(v, n) loop
    begin
      if f.n >= 10 then raise exception 'Too many'; end if;
      insert into ticket_attachments (ticket_id, name, size) values (made.id, f.name, f.size) returning id into place;
      puts := puts || jsonb_build_object('n', f.n, 'id', place, 'path', made.team_id || '/' || place);
    exception when raise_exception or check_violation then missed := missed || f.name;
    end;
  end loop;
  return jsonb_build_object('ticket', made.id, 'team', made.team_id, 'files', puts, 'missed', to_jsonb(missed));
end $$;
-- Called once its files have been stored. Shows those that arrived, and lists the rest in the
-- description, so nobody thinks an email came without any.
create function public.finish_email_files(ticket uuid, missed text[]) returns void
language plpgsql security definer set search_path = public as $$
declare line text;
begin
  update ticket_attachments a set ready = true, size = (o.metadata->>'size')::bigint
    from storage.objects o
   where a.ticket_id = ticket and not a.ready and o.bucket_id = 'attachments' and o.name = a.team_id || '/' || a.id;
  if cardinality(missed) = 0 then return; end if;
  line := 'Files that couldn''t be added: ' || array_to_string(missed, ', ');
  if char_length(line) > 490 then line := left(line, 489) || '…'; end if;
  update tickets t set description = trim(left(t.description, 4000 - 2 - char_length(line)) || E'\n\n' || line, E'\n') where t.id = ticket;
end $$;

revoke all on public.board_emails, public.emailed_tickets from anon, authenticated;
grant select, insert, update, delete on public.board_emails, public.emailed_tickets to service_role;
revoke execute on function public.emailed_to(), public.board_email(uuid), public.set_board_email(uuid, boolean, boolean, boolean), public.act_as(uuid, uuid),
  public.email_ticket(text, text, text, boolean, text, text, text, jsonb), public.finish_email_files(uuid, text[]) from public, anon, authenticated;
grant execute on function public.board_email(uuid), public.set_board_email(uuid, boolean, boolean, boolean) to authenticated;
grant execute on function public.email_ticket(text, text, text, boolean, text, text, text, jsonb), public.finish_email_files(uuid, text[]) to service_role;  -- server code only
