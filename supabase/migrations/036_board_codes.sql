-- Gives every board its own ticket code, so a ticket on Board Portal is BP-12 instead of
-- TKT-012. The code comes from the board's name, and people can change it in Board settings.
-- Ticket numbers and links stay the same. Run once in Supabase > SQL Editor, after
-- 035_small_things.sql, before putting the new website online (the old website works with it,
-- but the new one can't change a board's settings without it). Then deploy the notify and
-- remind functions again, which write the codes in emails and Slack.

alter table public.boards add column code text;  -- goes before its ticket numbers: see boards_before_write

-- The code a board gets from its name: the first letters of up to four words (Board Portal is
-- BP), or the start of a single word (Marketing is MAR). codeFrom() in public/app.js shows
-- people the same one as they type: change both together.
create function public.code_from(name text) returns text
language sql immutable set search_path = public as $$
  with words as (
    select upper(m[1]) as word, n
      from regexp_matches(regexp_replace(normalize($1, NFKD), '[\u0300-\u036f''’]', '', 'g'), '[A-Za-z0-9]+', 'g') with ordinality x (m, n)
  ), firsts as (select left(regexp_replace(string_agg(left(word, 1), '' order by n), '^[0-9]+', ''), 4) as code from words)
  select case when length(code) > 1 then code
              else coalesce((select left(word, 3) from words where word ~ '^[A-Z]' order by n limit 1), 'TKT') end
    from firsts;
$$;
-- The code itself if no other board in the team has it, or the next one: BP, BP2, BP3. It
-- counts the bin and other people's private boards, so the website must never say which board
-- had it. freeCode() in public/app.js does the same with the boards this person can see.
create function public.free_code(team uuid, wanted text, this_board uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare stem text := regexp_replace(wanted, '[0-9]+$', ''); n int := coalesce(substring(wanted from '[0-9]+$')::int, 1); try text := wanted;
begin
  if n > 900 then n := 1; end if;
  while exists (select 1 from boards b where b.team_id = team and b.code = try and b.id <> this_board) loop
    n := n + 1;
    try := left(stem, 6 - length(n::text)) || n;
  end loop;
  return try;
end $$;

-- Boards already here. The team's own go first, so none of them gets a number on the end
-- because of a private one or one in the bin. Nothing else about them changes, so the
-- triggers, which would mark them all as just updated, are off meanwhile.
alter table public.boards disable trigger user;
do $$
declare b record;
begin
  for b in select id, team_id, name from public.boards order by team_id, private_to is not null, deleted_at is not null, created_at, id loop
    update public.boards set code = public.free_code(b.team_id, public.code_from(b.name), b.id) where id = b.id;
  end loop;
end $$;
alter table public.boards enable trigger user;
alter table public.boards alter column code set not null,
  add constraint boards_code_check check (code ~ '^[A-Z][A-Z0-9]{0,5}$');
create unique index boards_code_idx on public.boards (team_id, code);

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
  -- Its code comes from its name unless someone chooses one. Renaming it changes nothing, so
  -- codes in old emails still match.
  if tg_op = 'INSERT' or new.code is distinct from old.code then
    new.code := coalesce(nullif(upper(trim(new.code)), ''), code_from(new.name));
    if new.code !~ '^[A-Z][A-Z0-9]{0,5}$' then raise exception 'A ticket code is up to 6 letters and numbers, starting with a letter.'; end if;
    perform 1 from teams where id = new.team_id for update;  -- one at a time, so no two boards get the same
    new.code := free_code(new.team_id, new.code, new.id);
  end if;
  new.updated_at := now();
  return new;
end $$;

-- The rest only adds the code to what's already there.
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
      select m.user_id, m.email, m.name, m.joined_at, t.team_id, t.due_date, t.num, t.title, t.board_id, b.name as board, b.code,
             row_number() over (partition by m.user_id order by t.due_date, b.name, t.num) as place
        from tickets t join boards b on b.id = t.board_id join teams g on g.id = t.team_id
        join team_members m on m.team_id = t.team_id and m.user_id = t.assignee_id
       where t.due_date in (today - 1, today + 1) and t.status <> 'done' and b.deleted_at is null
         and (b.private_to is null or b.private_to = m.user_id)
         and g.suspended_at is null and m.email_me and not exists (select 1 from banned_people x where x.user_id = m.user_id))
    select d.user_id, (array_agg(d.email order by d.joined_at))[1] as email, (array_agg(d.name order by d.joined_at))[1] as name,
           (array_agg(d.team_id order by d.joined_at))[1] as team_id, count(*)::int as total,
           jsonb_agg(jsonb_build_object('late', d.due_date < today, 'num', d.num, 'title', d.title, 'board_id', d.board_id, 'board', d.board, 'code', d.code) order by d.place)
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
create or replace function public.claim_slack(teams uuid[]) returns table (team_id uuid, url text, items jsonb)
language sql security definer set search_path = public as $$
  with due as (
    update slack_messages s set sent_at = now() from slack_connections c, teams t
     where s.team_id = any ($1) and s.sent_at is null and s.created_at > now() - interval '1 day'
       and c.team_id = s.team_id and c.url is not null and coalesce(c.wait_until, now()) <= now()
       and t.id = s.team_id and t.suspended_at is null
    returning s.*, c.url as to_url)
  select d.team_id, d.to_url, jsonb_agg(jsonb_build_object('id', d.id, 'kind', d.kind, 'actor', d.actor_name, 'whom', d.whom,
      'tickets', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'num', k.num, 'title', k.title, 'board_id', b.id, 'board', b.name, 'code', b.code) order by k.num), '[]')
                  from tickets k join boards b on b.id = k.board_id
                  where k.id = any (d.tickets) and b.deleted_at is null and b.private_to is null and (d.kind <> 'done' or k.status = 'done'))) order by d.created_at, d.id)
    from due d group by d.team_id, d.to_url;
$$;

-- Dropped first, as what it returns has changed.
drop function public.my_boards();
create function public.my_boards() returns table (
  id uuid, name text, created_at timestamptz, last_activity timestamptz,
  total int, backlog int, todo int, doing int, review int, done int,
  can_edit boolean, can_delete boolean, colour text, archived int, columns jsonb, private boolean, epics int, code text
)
language sql stable security invoker set search_path = public as $$
  with filled as (select t.column_id, count(*) as n from tickets t where t.column_id is not null and not t.archived group by 1)
  select b.id, b.name, b.created_at,
         greatest(b.updated_at, max(t.updated_at)),
         (count(t.id) filter (where not t.archived and not t.epic))::int,
         (count(*) filter (where t.status = 'backlog'))::int,
         (count(*) filter (where t.status = 'todo' and not t.epic))::int,
         (count(*) filter (where t.status = 'doing'))::int,
         (count(*) filter (where t.status = 'review'))::int,
         (count(*) filter (where t.status = 'done' and not t.archived and not t.epic))::int,
         can_edit_board(b.id),
         is_owner() or b.private_to is not null or coalesce(b.created_by = auth.uid(), false),
         b.colour,
         (count(*) filter (where t.archived))::int,
         -- those with tickets in, in order: name, colour and how many
         (select coalesce(jsonb_agg(jsonb_build_object('name', c.name, 'colour', c.colour, 'tickets', f.n)
                                    order by coalesce(array_position(b.column_order, c.id::text), 99), c.created_at, c.id), '[]')
            from board_columns c join filled f on f.column_id = c.id where c.board_id = b.id),
         b.private_to is not null,   -- to the person asking: nobody else gets the row
         (count(*) filter (where t.epic and not t.archived))::int,
         b.code
  from boards b
  left join tickets t on t.board_id = b.id
  group by b.id
  order by 4 desc, b.created_at desc;
$$;

-- A ticket's number can be asked for with its board's code: BP-14, BP14 or BP 14. TKT-014 still
-- finds that number on any board.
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
        select lower(b.code) as code, lower(concat_ws(E'\n', t.title, t.description, coalesce(m.name, t.assignee),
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

grant insert (code), update (code) on public.boards to authenticated;
revoke execute on function public.code_from(text), public.free_code(uuid, text, uuid), public.my_boards() from public, anon, authenticated;
grant execute on function public.my_boards() to authenticated;
