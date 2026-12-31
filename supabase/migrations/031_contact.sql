-- The contact page: keeps its messages, and the choices in its list, for the admin page. Run once
-- in Supabase > SQL Editor, after 030_more_emails.sql. Nothing already there is changed. Run it
-- before deploying the contact function and putting the new website online.

begin;

alter table public.app_settings add column contact_topics text[] not null default
  array['A question', 'Something isn''t working', 'An idea', 'My account', 'Something else'];  -- the list on the contact page

-- Messages from the contact page. They're also emailed to the support address, and `emailed`
-- says whether that worked. Deleted after two years, as the privacy policy says. No policies:
-- only the contact function adds them, and the admin page uses the admin_ functions.
create table public.contact_messages (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name) between 1 and 100),
  email      text not null check (char_length(email) <= 254),
  topic      text not null default '',   -- the choice's words, as it may be changed or removed later
  body       text not null check (char_length(body) between 1 and 5000),
  emailed    boolean not null default false,
  done_at    timestamptz,
  created_at timestamptz not null default now()
);
create index contact_messages_created_idx on public.contact_messages (created_at);
alter table public.contact_messages enable row level security;
revoke all on public.contact_messages from anon, authenticated;
grant select, insert, update, delete on public.contact_messages to service_role;

-- The contact page. contact_topics() is the choices in its list, which anyone can read.
create function public.contact_topics() returns text[]
language sql stable security definer set search_path = public as $$
  select contact_topics from app_settings;
$$;
-- Keeps a message, for the contact function, which has checked a person sent it. Says whether
-- to email it too: at most a quarter of the emails everyone shares, so it can't use them up.
-- A choice that's no longer in the list is left out, so nobody can make up their own.
create function public.save_contact(person text, addr text, about text, words text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  who text := trim(regexp_replace(coalesce(person, ''), '[[:space:][:cntrl:]]+', ' ', 'g')); mail text := trim(coalesce(addr, ''));
  said text := trim(coalesce(words, ''), E' \t\r\n'); day timestamptz := now() - interval '24 hours'; made contact_messages; send boolean;
begin
  if who = '' then raise exception 'Enter your name.'; end if;
  if char_length(who) > 100 then raise exception 'That name is too long. Use up to 100 characters.'; end if;
  if mail !~ '^[^@[:space:][:cntrl:]<>",;]+@[^@[:space:][:cntrl:]<>",;]+[.][^@[:space:][:cntrl:]<>",;]+$' or char_length(mail) > 254 then raise exception 'Enter a valid email address.'; end if;
  if said = '' then raise exception 'Write a message.'; end if;
  if char_length(said) > 5000 then raise exception 'That message is too long. Use up to 5,000 characters.'; end if;
  perform pg_advisory_xact_lock(hashtext('contact'));   -- one at a time, so the limits hold
  delete from contact_messages where created_at < now() - interval '2 years';
  if (select count(*) from contact_messages where lower(email) = lower(mail) and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'You''ve sent several messages in the last hour. Please wait a while before sending another.';
  end if;
  if (select count(*) from contact_messages where created_at > day) >= 100 or (select count(*) from contact_messages) >= 5000 then
    raise exception 'This form can''t take any more messages just now. Please email us instead.';
  end if;
  insert into contact_messages (name, email, topic, body)
    values (who, mail, coalesce((select t from unnest(contact_topics()) t where t = about), ''), said) returning * into made;
  send := not emails_used_up() and (select count(*) from email_log where kind = 'contact' and created_at > day) < (select greatest(emails_a_day / 4, 1) from app_settings);
  -- It has no team, and nobody is logged in, so both are blank IDs.
  if send then
    insert into email_log (team_id, sender, email, kind)
      values ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000000', 'support', 'contact');
  end if;
  return jsonb_build_object('id', made.id, 'name', made.name, 'email', made.email, 'topic', made.topic, 'body', made.body, 'send', send);
end $$;
create function public.admin_messages(show_done boolean, page int) returns table (id uuid, name text, email text, topic text, body text,
  emailed boolean, done_at timestamptz, created_at timestamptz, total bigint, waiting bigint)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform must_be_admin();
  return query select c.id, c.name, c.email, c.topic, c.body, c.emailed, c.done_at, c.created_at, count(*) over (),
      (select count(*) from contact_messages w where w.done_at is null and w.created_at > now() - interval '2 years')
    from contact_messages c where (show_done or c.done_at is null) and c.created_at > now() - interval '2 years'
    order by c.created_at desc, c.id limit 50 offset 50 * greatest(coalesce(page, 0), 0);
end $$;
-- The record of what admins do is kept for longer than messages, so it never says who one was from.
create function public.admin_message_done(message uuid, done boolean) returns void
language plpgsql security definer set search_path = public as $$
declare sent timestamptz;
begin
  perform must_be_admin();
  update contact_messages c set done_at = case when done then now() end where c.id = message returning c.created_at into sent;
  if not found then raise exception 'That message has already been deleted.'; end if;
  perform log_admin(case when done then 'Marked a message as dealt with' else 'Reopened a message' end, 'Sent ' || to_char(sent at time zone 'Europe/London', 'FMDD Mon YYYY, HH24:MI'), '');
end $$;
create function public.admin_delete_message(message uuid) returns void
language plpgsql security definer set search_path = public as $$
declare sent timestamptz;
begin
  perform must_be_admin();
  delete from contact_messages c where c.id = message returning c.created_at into sent;
  if not found then raise exception 'That message has already been deleted.'; end if;
  perform log_admin('Deleted a message', 'Sent ' || to_char(sent at time zone 'Europe/London', 'FMDD Mon YYYY, HH24:MI'), '');
end $$;
-- Changes the choices, in order. Blank lines and repeats are left out. Returns what was saved.
create function public.admin_set_topics(topics text[]) returns text[]
language plpgsql security definer set search_path = public as $$
declare list text[];
begin
  perform must_be_admin();
  select array_agg(x.t order by x.n) into list from (
    select distinct on (lower(c.t)) c.t, c.n from (
      select trim(regexp_replace(w, '[[:space:][:cntrl:]]+', ' ', 'g')) as t, n from unnest(topics) with ordinality u(w, n)) c
     where c.t <> '' order by lower(c.t), c.n) x;
  if list is null then raise exception 'Keep at least one choice.'; end if;
  if cardinality(list) > 20 then raise exception 'You can have up to 20 choices.'; end if;
  if exists (select 1 from unnest(list) t where char_length(t) > 60) then raise exception 'Each choice can be up to 60 characters.'; end if;
  update app_settings set contact_topics = list where contact_topics is distinct from list;
  if found then perform log_admin('Changed the contact page''s choices', array_to_string(list, ', '), ''); end if;
  return list;
end $$;

revoke execute on function public.contact_topics(), public.save_contact(text, text, text, text), public.admin_messages(boolean, int),
  public.admin_message_done(uuid, boolean), public.admin_delete_message(uuid), public.admin_set_topics(text[]) from public, anon, authenticated;
grant execute on function public.admin_messages(boolean, int), public.admin_message_done(uuid, boolean), public.admin_delete_message(uuid), public.admin_set_topics(text[]) to authenticated;
grant execute on function public.contact_topics() to anon, authenticated;
grant execute on function public.save_contact(text, text, text, text) to service_role;  -- server code only

commit;
