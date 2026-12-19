-- Limits on invitations and notification emails. Run once in Supabase > SQL Editor,
-- after 010_bin.sql. Nothing already there is changed.
begin;

-- Every invitation and notification email from the last day or two, so there can be
-- a limit on them. It isn't linked to teams, people or tickets on purpose: deleting
-- one of those must not reset the count. No policies: the website can't see it.
create table public.email_log (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null,
  sender     uuid not null,
  email      text not null,   -- who it was to
  kind       text not null,   -- 'invite', or the kind of notification
  ticket_id  uuid,
  created_at timestamptz not null default now()
);
create index email_log_created_idx on public.email_log (created_at);
create index email_log_email_idx on public.email_log (email, created_at);
create index email_log_team_idx on public.email_log (team_id, created_at);
alter table public.email_log enable row level security;

revoke all on public.email_log from anon, authenticated;

-- Counts an email towards the limits, and forgets those too old to matter.
create function public.log_email(team uuid, addr text, what text, about uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from email_log where id in
    (select id from email_log where created_at < now() - interval '2 days' for update skip locked);
  insert into email_log (team_id, sender, email, kind, ticket_id) values (team, auth.uid(), addr, what, about);
end $$;

create or replace function public.queue_email(people uuid[], about uuid, what text, words text) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members; m team_members; day timestamptz := now() - interval '24 hours';
begin
  select * into actor from team_members where user_id = auth.uid();
  if not found then return; end if;
  perform 1 from teams where id = actor.team_id for no key update;  -- one at a time, so the limits hold
  delete from notifications where team_id = actor.team_id and created_at < now() - interval '7 days';
  for m in select * from team_members x
    where x.user_id = any (people) and x.team_id = actor.team_id and x.user_id <> actor.user_id and x.email_me
  loop
    -- Over a limit, only the email is skipped. The ticket or comment is still saved.
    if what = 'owner' then
      continue when exists (select 1 from email_log where email = m.email and kind = what and created_at > now() - interval '1 hour');
    else
      -- Giving someone the same ticket again within 10 minutes isn't news.
      continue when what = 'assigned' and exists (select 1 from email_log
        where email = m.email and kind = what and ticket_id = about and created_at > now() - interval '10 minutes');
      continue when (select count(*) from email_log where email = m.email and kind <> 'invite' and created_at > day) >= 40;
      continue when (select count(*) from email_log where team_id = actor.team_id and kind <> 'invite' and created_at > day) >= 200;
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
  perform log_email(team, addr, 'invite', null);
  insert into team_invites (team_id, email) values (team, addr)
    on conflict (team_id, email) do update set created_at = now(), expires_at = now() + interval '14 days'
    returning id into new_id;
  return new_id;
end $$;

revoke execute on function public.log_email(uuid, text, text, uuid) from public, anon, authenticated;

commit;
