-- Keeps who emailed a ticket in its own place instead of at the end of the description, so
-- the website can show it as a note and nobody can edit it. Run once in Supabase > SQL Editor,
-- after 037_email_tickets.sql, before putting the new website online. The website you have
-- now works with it, but doesn't show the note.

alter table public.tickets add column emailed_by text check (char_length(emailed_by) <= 400);  -- who sent it, if it came by email. Only email_ticket() sets it

-- Tickets already here from outside the team: move that line out of their descriptions.
update public.tickets t set emailed_by = left(x.m[2], 400),
    description = trim(regexp_replace(t.description, '(^|\n\n)Emailed by ([^\n]+ \([^\n]*\))(?=$|\n\nFiles that couldn''t be added: [^\n]*$)', ''), E'\n')
  from (select id, regexp_match(description, '(^|\n\n)Emailed by ([^\n]+ \([^\n]*\))(?=$|\n\nFiles that couldn''t be added: [^\n]*$)') as m from public.tickets where created_by is null) x
 where x.id = t.id and x.m is not null;

-- The same as before, but it keeps the sender separately.
create or replace function public.email_ticket(to_key text, sender text, sender_name text, verified boolean, subject text, words text, message text, files jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  box board_emails; home boards; person uuid; made tickets; why text; said text; f record; place uuid; puts jsonb := '[]'; missed text[] := '{}';
  addr text := left(lower(trim(coalesce(sender, ''))), 254); day timestamptz := now() - interval '24 hours'; most int;
  who text := trim(regexp_replace(coalesce(sender_name, ''), '[[:space:][:cntrl:]\u202a-\u202e\u2066-\u2069]+', ' ', 'g'));
  title text := trim(regexp_replace(coalesce(subject, ''), '[[:space:][:cntrl:]]+', ' ', 'g'));
  body text := trim(regexp_replace(coalesce(words, ''), E'\r\n?', E'\n', 'g'), E' \t\n'); sent_by text;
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
    sent_by := who || case when addr = '' then ' (no address)' when verified then ' (' || addr || ')' else ' (' || addr || ', not verified)' end;
  else
    select m.name into sent_by from team_members m where m.user_id = person and m.team_id = home.team_id;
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
    most := 4000 - case when jsonb_array_length(files) > 0 then 500 else 0 end;
    if char_length(body) > most then body := left(body, most - 1) || '…'; end if;
    begin
      insert into tickets (board_id, emailed_by, title, description)
        values (home.id, sent_by, case when title = '' then 'Email with no subject' when char_length(title) > 140 then left(title, 139) || '…' else title end, body) returning * into made;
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

-- The same as before, but it also finds tickets by who emailed them.
create or replace function public.search_tickets(words text) returns table (
  id uuid, board_id uuid, num int, title text, status text, column_name text,
  priority text, due_date date, archived boolean, total int, epic boolean
)
language sql stable security invoker set search_path = public as $$
  with asked as materialized (
    select w, n, lead(n) over (order by place) as next_n from (
    select w, place, (regexp_match(w, '^(?:tkt-|#)?0*([0-9]{1,9})$'))[1]::int as n
      from regexp_split_to_table(regexp_replace(lower(left(words, 100)), '\mtkt[\s-]*(?=[0-9])', 'tkt-', 'g'), '\s+') with ordinality x (w, place)
     where w <> '') y
  ), found as (
    select t.*, exists (select 1 from asked a where a.n = t.num or (starts_with(a.w, x.code) and ltrim(substr(a.w, length(x.code) + 1), '-0') = t.num::text)) as by_number,
           not exists (select 1 from asked a where strpos(lower(t.title), a.w) = 0) as by_title
      from tickets t join boards b on b.id = t.board_id
      left join team_members m on m.team_id = t.team_id and m.user_id = t.assignee_id
      cross join lateral (
        select lower(b.code) as code, lower(concat_ws(E'\n', t.title, t.description, t.emailed_by, coalesce(m.name, t.assignee),
          (select string_agg(l.name, E'\n') from labels l where l.id = any (t.label_ids)))) as said
      ) x
     where exists (select 1 from asked)
       and not exists (select 1 from asked a where a.n is distinct from t.num and strpos(x.said, a.w) = 0
         and not (starts_with(a.w, x.code) and (ltrim(substr(a.w, length(x.code) + 1), '-0') = t.num::text or (a.w = x.code and a.next_n is not distinct from t.num))))
  )
  select f.id, f.board_id, f.num, f.title, f.status, c.name, f.priority, f.due_date, f.archived, (count(*) over ())::int, f.epic
    from found f left join board_columns c on c.id = f.column_id
   order by f.by_number desc, f.by_title desc, f.status = 'done', f.archived, f.updated_at desc, f.id
   limit 100;
$$;
