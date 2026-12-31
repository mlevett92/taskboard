-- Adds private boards, which only the person who made them can see, and sharing one with the
-- team later. Every board there already stays shared.
-- Run once in Supabase > SQL Editor, after 026_simple_columns.sql, before you put the new
-- website online. The old website works with it.

begin;

alter table public.boards add column private_to uuid;   -- the only person who can see it, or null for the whole team
alter table public.boards add constraint boards_private_to_fkey
  foreign key (team_id, private_to) references public.team_members (team_id, user_id);
grant insert (private_to) on public.boards to authenticated;

-- Files on private boards, stored or on their way, and who can see them. Storage has only a
-- file's path to go on, and a file outlives its ticket until it's cleared away, so this is
-- what keeps it from the rest of the team. No policies: the website can't see this table.
create table public.private_files (
  path    text primary key,
  team_id uuid not null references public.teams on delete cascade,
  user_id uuid not null
);
create index private_files_team_idx on public.private_files (team_id);
alter table public.private_files enable row level security;
revoke all on public.private_files from anon, authenticated;
grant select, insert, update, delete on public.private_files to service_role;

-- Nobody can edit a private board but the person it's private to. On the free plan the owner's
-- oldest board doesn't count other people's private ones.
create or replace function public.can_edit_board(board uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from boards b join teams t on t.id = b.team_id
    where b.id = board and b.team_id in (select my_teams()) and b.deleted_at is null and t.suspended_at is null
      and (b.private_to is null or b.private_to = auth.uid())
      and ((team_plan(b.team_id)).id <> 'free'
           or (t.owner_id = auth.uid() and b.id = (select o.id from boards o where o.team_id = b.team_id and o.deleted_at is null
                                        and (o.private_to is null or o.private_to = t.owner_id)
                                      order by o.created_at, o.id limit 1))));
$$;

-- Boards whose tickets are hidden everywhere: those in the bin, until they're put back, and
-- other people's private ones. The policies that used the old name follow it to the new one.
alter function public.binned_boards() rename to hidden_boards;
create or replace function public.hidden_boards() returns uuid[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from boards
   where team_id = my_team() and (deleted_at is not null or private_to <> auth.uid());
$$;

create or replace function public.delete_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update boards set deleted_at = now(), deleted_by = auth.uid()
   where id = board and team_id = my_team() and deleted_at is null
     and case when private_to is null then is_owner() or created_by = auth.uid() else private_to = auth.uid() end;
  if not found then raise exception 'That board has already been deleted, or it isn''t yours to delete.'; end if;
end $$;

-- It gives one more column, so it has to be made again.
drop function public.my_bin();
create function public.my_bin() returns table (id uuid, name text, colour text, tickets int, deleted_at timestamptz, deleted_by text, ends_at timestamptz, private boolean)
language sql stable security definer set search_path = public as $$
  select b.id, b.name, b.colour, (select count(*) from tickets t where t.board_id = b.id)::int,
         b.deleted_at, coalesce(m.name, ''), b.deleted_at + interval '30 days', b.private_to is not null
  from boards b left join team_members m on m.user_id = b.deleted_by and m.team_id = b.team_id
  where b.team_id = my_team() and b.deleted_at > now() - interval '30 days'
    and case when b.private_to is null then is_owner() or b.created_by = auth.uid() else b.private_to = auth.uid() end
  order by b.deleted_at desc, b.id;
$$;

create or replace function public.restore_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform 1 from teams where id = my_team() for update;  -- one at a time, so the limit holds
  perform 1 from boards where id = board and team_id = my_team() and deleted_at > now() - interval '30 days'
    and case when private_to is null then is_owner() or created_by = auth.uid() else private_to = auth.uid() end;
  if not found then raise exception 'That board isn''t in the bin any more.'; end if;
  if not can_add_board() then raise exception 'Your team''s plan doesn''t have room for another board.'; end if;
  update boards set deleted_at = null, deleted_by = null where id = board;
end $$;

create or replace function public.purge_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() and not exists (select 1 from boards where id = board and private_to = auth.uid()) then
    raise exception 'Only the team owner can do that.';
  end if;
  delete from boards where id = board and team_id = my_team() and deleted_at is not null
    and (private_to is null or private_to = auth.uid());
  if not found then raise exception 'That board isn''t in the bin any more.'; end if;
end $$;

-- Shows a private board to the whole team. There's no way back: people may be using it.
create function public.share_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform 1 from teams where id = my_team() for update;  -- so a file being added now isn't left hidden
  if not can_edit_board(board) then raise exception 'That board can''t be shared.'; end if;
  update boards set private_to = null where id = board and team_id = my_team() and private_to = auth.uid();
  if not found then raise exception 'That board is already shared with your team.'; end if;
  delete from private_files f using ticket_attachments a join tickets t on t.id = a.ticket_id
   where t.board_id = board and f.path = a.team_id || '/' || a.id;
end $$;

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
    if exists (select 1 from boards where id = new.board_id and private_to <> new.assignee_id) then
      raise exception 'Nobody else can see this board, so its tickets can only be given to you.';
    end if;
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

-- Whether a ticket's board is shared with the team, or private to this person.
create function public.can_see_ticket(person uuid, ticket uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from tickets t join boards b on b.id = t.board_id
                  where t.id = ticket and (b.private_to is null or b.private_to = person));
$$;

create or replace function public.comments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for no key update;  -- one at a time, so the limit holds
  perform keep_room((select count(*) from ticket_comments where team_id = new.team_id), 10000, 'comments');
  select user_id, name into new.author_id, new.author_name from team_members where user_id = auth.uid() and team_id = new.team_id;
  -- Only people in the team who can see the ticket can be mentioned, each once.
  new.mentions := array(select m.user_id from team_members m where m.team_id = new.team_id and m.user_id = any(new.mentions)
      and can_see_ticket(m.user_id, new.ticket_id) order by m.user_id);
  new.created_at := now();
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
      and (about is null or can_see_ticket(x.user_id, about))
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

create or replace function public.comments_before_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.body is distinct from old.body then new.edited_at := now(); end if;
  if new.mentions is distinct from old.mentions then
    new.mentions := array(select m.user_id from team_members m where m.team_id = new.team_id and m.user_id = any(new.mentions)
      and can_see_ticket(m.user_id, new.ticket_id) order by m.user_id);
  end if;
  return new;
end $$;

create or replace function public.queue_slack(team uuid, what text, whom_name text, about uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members; fresh uuid[];
begin
  if not exists (select 1 from slack_connections c where c.team_id = team and c.url is not null and case what
      when 'assigned' then c.tell_assigned when 'comment' then c.tell_comment when 'done' then c.tell_done else c.tell_new end) then return; end if;
  select * into actor from team_members where user_id = auth.uid() and team_id = team;
  if not found then return; end if;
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

create or replace function public.claim_reminders(at timestamptz default now())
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
         and (b.private_to is null or b.private_to = m.user_id)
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
  insert into private_files (path, team_id, user_id)
    select new.team_id || '/' || new.id, new.team_id, b.private_to from tickets t join boards b on b.id = t.board_id
     where t.id = new.ticket_id and b.private_to is not null;
  return new;
end $$;

-- Whether a file is from someone else's private board.
create function public.hidden_file(path text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from private_files f where f.path = $1 and f.user_id is distinct from auth.uid());
$$;

create or replace function public.stray_files() returns setof text
language plpgsql security definer set search_path = public as $$
begin
  if suspended() then return; end if;
  delete from boards where team_id = my_team() and deleted_at <= now() - interval '30 days';  -- their time in the bin is up
  delete from ticket_attachments where team_id = my_team() and not ready and created_at < now() - interval '1 hour';
  delete from private_files f where f.team_id = my_team()
    and not exists (select 1 from ticket_attachments a where f.path = a.team_id || '/' || a.id)
    and not exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = f.path);
  return query select o.name from storage.objects o
    where o.bucket_id = 'attachments' and o.name like my_team() || '/%' and not hidden_file(o.name)
      and not exists (select 1 from ticket_attachments a where o.name = a.team_id || '/' || a.id)
    limit 500;
end $$;

create or replace function public.is_stray(path text) returns boolean
language sql stable security definer set search_path = public as $$
  select split_part(path, '/', 1) in (select my_teams()::text) and not hidden_file(path)
    and not exists (select 1 from ticket_attachments a where path = a.team_id || '/' || a.id);
$$;

-- When someone leaves, their private boards become private to the team's owner.
create or replace function public.members_before_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update tickets set assignee = old.name, assignee_id = null where assignee_id = old.user_id and team_id = old.team_id;
  update ticket_comments set author_name = old.name where author_id = old.user_id and team_id = old.team_id;
  update ticket_attachments set uploader_name = old.name where uploaded_by = old.user_id and team_id = old.team_id;
  update ticket_history set actor_name = old.name where actor_id = old.user_id and team_id = old.team_id;
  update boards b set private_to = t.owner_id from teams t
   where t.id = old.team_id and b.team_id = t.id and b.private_to = old.user_id and t.owner_id <> old.user_id;
  update private_files f set user_id = t.owner_id from teams t
   where t.id = old.team_id and f.team_id = t.id and f.user_id = old.user_id;
  return old;
end $$;

create or replace function public.accept_invite(invite uuid, person_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare team uuid; my_email text;
begin
  if banned() then raise exception 'This account has been banned.'; end if;
  if trim(coalesce(person_name, '')) = '' then raise exception 'Enter your name.'; end if;
  select i.team_id, i.email into team, my_email
    from team_invites i join auth.users u on lower(u.email) = i.email
   where i.id = invite and u.id = auth.uid() and u.email_confirmed_at is not null and i.expires_at > now();
  if team is null then raise exception 'That invitation has ended. Ask the team owner for a new one.'; end if;
  perform 1 from teams where id = team for update;
  if exists (select 1 from team_members where team_id = team and user_id = auth.uid()) then
    raise exception 'You''re already in that team.';
  end if;
  if (select count(*) from team_members where team_id = team) >= (team_plan(team)).seats then
    raise exception 'That team is full. Ask its owner to choose a bigger plan.';
  end if;
  perform add_member(team, person_name, my_email);
  delete from team_invites where id = invite;
  -- Someone named on imported tickets now gets those tickets, except on private boards.
  update tickets t set assignee_id = auth.uid() from expected_people e
   where e.team_id = team and e.email = my_email and t.team_id = team and t.assignee_id is null and lower(t.assignee) = lower(e.name)
     and not exists (select 1 from boards b where b.id = t.board_id and b.private_to is not null);
  delete from expected_people where team_id = team and email = my_email;
  return team;
end $$;

create or replace function public.claim_slack(teams uuid[]) returns table (team_id uuid, url text, items jsonb)
language sql security definer set search_path = public as $$
  with due as (
    update slack_messages s set sent_at = now() from slack_connections c, teams t
     where s.team_id = any ($1) and s.sent_at is null and s.created_at > now() - interval '1 day'
       and c.team_id = s.team_id and c.url is not null and coalesce(c.wait_until, now()) <= now()
       and t.id = s.team_id and t.suspended_at is null
    returning s.*, c.url as to_url)
  select d.team_id, d.to_url, jsonb_agg(jsonb_build_object('id', d.id, 'kind', d.kind, 'actor', d.actor_name, 'whom', d.whom,
      'tickets', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'num', k.num, 'title', k.title, 'board_id', b.id, 'board', b.name) order by k.num), '[]')
                  from tickets k join boards b on b.id = k.board_id
                  where k.id = any (d.tickets) and b.deleted_at is null and b.private_to is null and (d.kind <> 'done' or k.status = 'done'))) order by d.created_at, d.id)
    from due d group by d.team_id, d.to_url;
$$;

create or replace function public.my_access() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'billing_enabled',      a.billing_enabled,
    'teams',                (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'is_owner', x.owner_id = auth.uid()) order by lower(x.name), x.id), '[]')
                             from teams x where x.id in (select my_teams())),
    'team_id',              t.id,
    'team_name',            t.name,
    'owner_id',             t.owner_id,
    'people_at',            t.people_at,
    'banned',               banned(),
    'free_for_life',        t.free_plan is not null,
    'suspended',            t.suspended_at is not null,
    'site_admin',           exists (select 1 from site_admins where user_id = auth.uid()),
    'slack',                exists (select 1 from slack_connections c where c.team_id = t.id and c.url is not null),
    'is_owner',             coalesce(t.owner_id = auth.uid(), false),
    'plan',                 p.id,
    'seats',                p.seats,
    'max_boards',           p.boards,
    'can_add_board',        can_add_board(),
    -- How many private boards the owner can't see, as they count towards the plan's limit.
    'others_private',       case when t.owner_id = auth.uid() then (select count(*) from boards b
                              where b.team_id = t.id and b.deleted_at is null and b.private_to <> auth.uid()) else 0 end,
    'status',               s.status,
    'current_period_end',   s.current_period_end,
    'cancel_at_period_end', coalesce(s.cancel_at_period_end, false)
  )
  from app_settings a
  left join teams t on t.id = my_team()
  left join lateral team_plan(t.id) p on t.id is not null
  left join subscriptions s on s.team_id = t.id;
$$;

create or replace function public.board_team(board uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select team_id from boards where id = board and deleted_at is null and team_id in (select my_teams())
    and (private_to is null or private_to = auth.uid());
$$;

-- It gives one more column, so it has to be made again.
drop function public.my_boards();
create function public.my_boards() returns table (
  id uuid, name text, created_at timestamptz, last_activity timestamptz,
  total int, backlog int, todo int, doing int, review int, done int,
  can_edit boolean, can_delete boolean, colour text, archived int, columns jsonb, private boolean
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
         is_owner() or b.private_to is not null or coalesce(b.created_by = auth.uid(), false),
         b.colour,
         (count(*) filter (where t.archived))::int,
         -- those with tickets in, in order: name, colour and how many
         (select coalesce(jsonb_agg(jsonb_build_object('name', c.name, 'colour', c.colour, 'tickets', f.n)
                                    order by coalesce(array_position(b.column_order, c.id::text), 99), c.created_at, c.id), '[]')
            from board_columns c join filled f on f.column_id = c.id where c.board_id = b.id),
         b.private_to is not null   -- to the person asking: nobody else gets the row
  from boards b
  left join tickets t on t.board_id = b.id
  group by b.id
  order by 4 desc, b.created_at desc;
$$;

-- The rules for boards and stored files.
drop policy "read team boards" on public.boards;
create policy "read team boards" on public.boards
  for select to authenticated using (team_id = (select public.my_team()) and deleted_at is null
    and (private_to is null or private_to = (select auth.uid())));
drop policy "add team boards" on public.boards;
create policy "add team boards" on public.boards
  for insert to authenticated with check (team_id = (select public.my_team()) and created_by = (select auth.uid())
    and (private_to is null or private_to = (select auth.uid())));
drop policy "team reads its files" on storage.objects;
create policy "team reads its files" on storage.objects
  for select to authenticated
  using (bucket_id = 'attachments' and split_part(name, '/', 1) in (select public.my_teams()::text) and not public.hidden_file(name));

-- Supabase lets signed-in people run new functions by default, so take that away first.
revoke execute on function public.my_boards(), public.my_bin(), public.share_board(uuid), public.hidden_file(text), public.can_see_ticket(uuid, uuid) from public, anon, authenticated;
grant execute on function public.my_boards(), public.my_bin(), public.share_board(uuid), public.hidden_file(text) to authenticated;

commit;
