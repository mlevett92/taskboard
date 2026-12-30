-- Mentions: naming a team-mate with @ in a comment emails them.
-- Run once in Supabase > SQL Editor, after 022_limits.sql. Deploy the notify function first,
-- as the old one doesn't know about mentions, and put the new website online afterwards.

alter table public.ticket_comments add column mentions uuid[] not null default '{}';
grant insert (mentions) on public.ticket_comments to authenticated;

alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check check (kind in ('assigned', 'comment', 'mention', 'owner'));

create or replace function public.comments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for no key update;  -- one at a time, so the limit holds
  perform keep_room((select count(*) from ticket_comments where team_id = new.team_id), 10000, 'comments');
  select user_id, name into new.author_id, new.author_name from team_members where user_id = auth.uid() and team_id = new.team_id;
  -- Only people in the team can be mentioned, each once.
  new.mentions := array(select m.user_id from team_members m where m.team_id = new.team_id and m.user_id = any(new.mentions) order by m.user_id);
  new.created_at := now();
  return new;
end $$;

-- Anyone mentioned is told so. Otherwise a comment goes to whoever the ticket is for,
-- whoever made it, and everyone who has already commented on it. Nobody gets both.
create or replace function public.comments_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform queue_email(new.mentions, new.ticket_id, 'mention', new.body);
  perform queue_email(array(
    select p from unnest((select array[t.assignee_id, t.created_by] from tickets t where t.id = new.ticket_id)
      || array(select c.author_id from ticket_comments c where c.ticket_id = new.ticket_id)) p
     where p <> all (new.mentions)), new.ticket_id, 'comment', new.body);
  return null;
end $$;
