-- Lets an import bring comments from Trello and Jira, with who wrote them and when.
-- Run once in Supabase > SQL Editor, after 032_trello.sql, before putting the new website
-- online (without it, comments don't load).
alter table public.ticket_comments
  add column source text check (source in ('Trello', 'Jira')),  -- where an imported comment is from. Only import_comments() can set these
  add column source_id text check (char_length(source_id) between 1 and 200);
create unique index ticket_comments_source_idx on public.ticket_comments (ticket_id, source, source_id) where source is not null;

create or replace function public.comments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for no key update;  -- one at a time, so the limit holds
  perform keep_room((select count(*) from ticket_comments where team_id = new.team_id), 10000, 'comments');
  -- An imported comment keeps the name and date it came with, and is never anyone's here.
  if new.source is not null then new.author_id := null; new.mentions := '{}'; return new; end if;
  select user_id, name into new.author_id, new.author_name from team_members where user_id = auth.uid() and team_id = new.team_id;
  -- Only people in the team who can see the ticket can be mentioned, each once.
  new.mentions := array(select m.user_id from team_members m where m.team_id = new.team_id and m.user_id = any(new.mentions)
      and can_see_ticket(m.user_id, new.ticket_id) order by m.user_id);
  new.created_at := now();
  return new;
end $$;

create or replace function public.comments_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.source is not null then return null; end if;  -- imported, so it isn't news
  perform queue_email(new.mentions, new.ticket_id, 'mention', new.body);
  perform queue_email(array(
    select p from unnest((select array[t.assignee_id, t.created_by] from tickets t where t.id = new.ticket_id)
      || array(select c.author_id from ticket_comments c where c.ticket_id = new.ticket_id)) p
     where p <> all (new.mentions)), new.ticket_id, 'comment', new.body);
  return null;
end $$;

create or replace function public.comments_slack() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.source is not null then return null; end if;  -- imported, so it isn't news
  perform queue_slack(new.team_id, 'comment', '', array[new.ticket_id]);  -- never the words
  return null;
end $$;

-- Adds up to 200 comments from Trello or Jira to tickets on a board, with the names and
-- dates they came with, and returns how many were new. The website can't choose who wrote a
-- comment, so this can, but they're always marked with where they came from and never belong
-- to anyone here. Ones already on the ticket are skipped, so importing again fills the gaps.
create or replace function public.import_comments(to_board uuid, come_from text, items jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare added int;
begin
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) > 200 then
    raise exception 'Up to 200 comments can be added at a time.';
  end if;
  if come_from is null or come_from not in ('Trello', 'Jira') then raise exception 'Comments can only come from Trello or Jira.'; end if;
  if not can_edit_board(to_board) or not exists (select 1 from boards where id = to_board and team_id = my_team()) then
    raise exception 'You can''t add to that board.';
  end if;
  perform 1 from teams where id = my_team() for no key update;  -- two imports at once take turns
  insert into ticket_comments (ticket_id, author_name, body, created_at, source, source_id)
    select t.id, left(coalesce(nullif(trim(i->>'by'), ''), 'Someone in ' || come_from), 60), i->>'body',
           greatest(least((i->>'at')::timestamptz, now()), '2000-01-01'), come_from, i->>'id'
      from (select distinct on (x->>'ticket', x->>'id') x as i from jsonb_array_elements(items) x) list
      join tickets t on t.id = (i->>'ticket')::uuid and t.board_id = to_board
     where i->>'id' <> '' and i->>'at' <> ''
       and not exists (select 1 from ticket_comments c where c.ticket_id = t.id and c.source = come_from and c.source_id = i->>'id');
  get diagnostics added = row_count;
  return added;
end $$;
revoke execute on function public.import_comments(uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.import_comments(uuid, text, jsonb) to authenticated;
