-- Two more emails: a ticket's maker is told when someone else finishes it, and a team's owner is
-- told when someone joins. Run once in Supabase > SQL Editor, after 029_numbers.sql. Deploy
-- notify FIRST: the old one would tell an owner they'd just been given their own team.
-- The new website can go before or after.

begin;

alter table public.notifications drop constraint notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('assigned', 'comment', 'mention', 'owner', 'finished', 'joined'));

drop function public.queue_email(uuid[], uuid, text, text);
-- Adds an email for each person, unless they caused it or have emails off. The team is the
-- ticket's, or `in_team`, or the one that's open.
create function public.queue_email(people uuid[], about uuid, what text, words text, in_team uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members; m team_members; day timestamptz := now() - interval '24 hours';
begin
  select * into actor from team_members where user_id = auth.uid()
    and team_id = coalesce((select t.team_id from tickets t where t.id = about), in_team, my_team());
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

-- Whoever made a ticket is told when someone else finishes it. It runs once for each change, so
-- finishing 50 together is one email about the first, with how many others in its body. Ticking
-- Finished on a whole column doesn't move its tickets, so that emails nobody.
create function public.tickets_finished_email() returns trigger
language plpgsql security definer set search_path = public as $$
declare g record;
begin
  for g in select n.created_by, (array_agg(n.id order by n.num))[1] as first, count(*) - 1 as others
      from now_rows n join was_rows w on w.id = n.id
     where n.status = 'done' and w.status <> 'done' and n.column_id is distinct from w.column_id
       and n.created_by is not null and n.created_by is distinct from auth.uid()
       -- Finishing the same ticket again within 10 minutes isn't news.
       and not exists (select 1 from email_log l where l.kind = 'finished' and l.ticket_id = n.id and l.created_at > now() - interval '10 minutes')
     group by n.team_id, n.board_id, n.created_by
  loop perform queue_email(array[g.created_by], g.first, 'finished', case when g.others > 0 then g.others::text else '' end); end loop;
  return null;
end $$;
create trigger tickets_finished_email after update on public.tickets
  referencing old table as was_rows new table as now_rows for each statement execute function public.tickets_finished_email();

-- The same as before, with the email to the owner at the end.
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
  -- Named, as the team that's open may be another one.
  perform queue_email(array(select owner_id from teams where id = team), null, 'joined', '', team);
  return team;
end $$;

revoke execute on function public.queue_email(uuid[], uuid, text, text, uuid), public.tickets_finished_email() from public, anon, authenticated;

commit;
