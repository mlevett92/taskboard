-- Limits on how much one team can store and how many emails everyone together can send, so
-- one account can't fill the database or use up the day's emails for everybody.
-- Run once in Supabase > SQL Editor, after 021_several_teams.sql. The website works with or
-- without it. A team that already has more than a limit keeps everything, but can't add more.

-- To allow more emails, for example after moving to a bigger Resend plan:
--   update app_settings set emails_a_day = 1000;
alter table public.app_settings add column emails_a_day int not null default 80 check (emails_a_day > 0);
create index ticket_comments_team_idx on public.ticket_comments (team_id);

create or replace function public.keep_room(have bigint, most int, things text) returns void
language plpgsql immutable set search_path = public as $$
begin
  if have >= most then
    raise exception 'Your team has % %, which is the most allowed. Delete some you don''t need first.', to_char(most, 'FM999,999'), things;
  end if;
end $$;

create or replace function public.emails_used_up() returns boolean
language sql stable security definer set search_path = public as $$
  select (select count(*) from email_log where created_at > now() - interval '24 hours') >= (select emails_a_day from app_settings);
$$;

create or replace function public.boards_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.team_id := my_team();
    if new.team_id is null then raise exception 'Join or create a team first.'; end if;
    perform 1 from teams where id = new.team_id for update;  -- one at a time, so the limit holds
    if not can_add_board() then raise exception 'Board limit reached'; end if;
    perform keep_room((select count(*) from boards where team_id = new.team_id), 100, 'boards, counting the bin');
  end if;
  new.updated_at := now();
  return new;
end $$;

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

create or replace function public.comments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for no key update;  -- one at a time, so the limit holds
  perform keep_room((select count(*) from ticket_comments where team_id = new.team_id), 10000, 'comments');
  select user_id, name into new.author_id, new.author_name from team_members where user_id = auth.uid() and team_id = new.team_id;
  new.created_at := now();
  return new;
end $$;

create or replace function public.steps_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.body := trim(regexp_replace(new.body, '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team() for update;
    if not found then raise exception 'Ticket not found'; end if;
    if (select count(*) from ticket_steps where ticket_id = new.ticket_id) >= 50 then
      raise exception 'A checklist can have up to 50 steps.';
    end if;
    perform 1 from teams where id = new.team_id for no key update;
    perform keep_room((select count(*) from ticket_steps where team_id = new.team_id), 20000, 'checklist steps');
    new.created_at := clock_timestamp();
  else
    new.id := old.id; new.ticket_id := old.ticket_id; new.team_id := old.team_id; new.created_at := old.created_at;
  end if;
  return new;
end $$;

create or replace function public.attachments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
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
  new.id := gen_random_uuid(); new.ready := false; new.created_at := now();
  return new;
end $$;

create or replace function public.queue_email(people uuid[], about uuid, what text, words text) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members; m team_members; day timestamptz := now() - interval '24 hours';
begin
  select * into actor from team_members where user_id = auth.uid()
    and team_id = coalesce((select t.team_id from tickets t where t.id = about), my_team());
  if not found then return; end if;
  perform 1 from teams where id = actor.team_id for no key update;  -- one at a time, so the limits hold
  delete from notifications where team_id = actor.team_id and created_at < now() - interval '7 days';
  for m in select * from team_members x
    where x.user_id = any (people) and x.team_id = actor.team_id and x.user_id <> actor.user_id and x.email_me
  loop
    -- Over a limit, only the email is skipped. The ticket or comment is still saved.
    continue when emails_used_up();
    if what = 'owner' then
      continue when exists (select 1 from email_log where email = m.email and kind = what and created_at > now() - interval '1 hour');
    else
      -- Giving someone the same ticket again within 10 minutes isn't news.
      continue when what = 'assigned' and exists (select 1 from email_log
        where email = m.email and kind = what and ticket_id = about and created_at > now() - interval '10 minutes');
      continue when (select count(*) from email_log where email = m.email and kind <> 'invite' and created_at > day) >= 40;
      continue when (select count(*) from email_log where team_id = actor.team_id and kind <> 'invite' and created_at > day) >= 200;
      -- No one person can use up more than half of what everyone shares.
      continue when (select count(*) from email_log where sender = actor.user_id and created_at > day) >= (select emails_a_day / 2 from app_settings);
    end if;
    insert into notifications (team_id, user_id, ticket_id, kind, actor_name, body)
      values (m.team_id, m.user_id, about, what, actor.name, words);
    perform log_email(m.team_id, m.email, what, about);
  end loop;
end $$;

create or replace function public.add_invite(invite_email text) returns uuid
language plpgsql security definer set search_path = public as $$
declare team uuid := my_team(); addr text := lower(trim(coalesce(invite_email, ''))); used int; new_id uuid; day timestamptz := now() - interval '24 hours';
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  if addr !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or char_length(addr) > 254 then raise exception 'Enter a valid email address.'; end if;
  perform 1 from teams where id = team for update;
  if exists (select 1 from team_members where team_id = team and email = addr) then
    raise exception 'That person is already in your team.';
  end if;
  select (select count(*) from team_members where team_id = team)
       + (select count(*) from team_invites where team_id = team and email <> addr and expires_at > now()) into used;
  if used >= (team_plan(team)).seats then
    raise exception 'Your team is full. Choose a bigger plan to add more people.';
  end if;
  -- Limits, so this can't be used to send spam. Two teams may be inviting the same person.
  perform pg_advisory_xact_lock(hashtext('invite:' || addr));
  if (select count(*) from email_log where email = addr and kind = 'invite' and team_id = team and created_at > day) >= 3
     or (select count(*) from email_log where email = addr and kind = 'invite' and created_at > day) >= 5 then
    raise exception 'That address has been sent enough invitations for today. Try again tomorrow.';
  end if;
  if (select count(*) from email_log where (sender = auth.uid() or team_id = team) and kind = 'invite' and created_at > day) >= 30 then
    raise exception 'You''ve sent 30 invitations in the last day, which is the most allowed. Try again tomorrow.';
  end if;
  if emails_used_up() then raise exception 'Kanbarn has sent all the emails it can for today. Try again tomorrow.'; end if;
  perform log_email(team, addr, 'invite', null);
  insert into team_invites (team_id, email) values (team, addr)
    on conflict (team_id, email) do update set created_at = now(), expires_at = now() + interval '14 days'
    returning id into new_id;
  return new_id;
end $$;

-- Neither is for the website to call.
revoke execute on function public.keep_room(bigint, int, text), public.emails_used_up() from public, anon, authenticated;
