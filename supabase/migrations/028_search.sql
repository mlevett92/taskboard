-- Adds searching for tickets on every board at once.
-- Run once in Supabase > SQL Editor, after 027_private_boards.sql, before you put the new
-- website online. The old website works with it.

begin;

-- Finds tickets on every board the person can open, for the search page. It runs as them, so
-- row level security leaves out boards in the bin and other people's private ones. A ticket
-- needs every word somewhere in its title, description, person or labels, or a word that's
-- its number (14, 014, #14, TKT-014 or TKT 14). Gives the best 100, and how many there are.
create function public.search_tickets(words text) returns table (
  id uuid, board_id uuid, num int, title text, status text, column_name text,
  priority text, due_date date, archived boolean, total int
)
language sql stable security invoker set search_path = public as $$
  with asked as materialized (
    select w, (regexp_match(w, '^(?:tkt-|#)?0*([0-9]{1,9})$'))[1]::int as n
      from regexp_split_to_table(regexp_replace(lower(left(words, 100)), '\mtkt[\s-]*(?=[0-9])', 'tkt-', 'g'), '\s+') w
     where w <> ''
  ), found as (
    select t.*, exists (select 1 from asked a where a.n = t.num) as by_number,
           not exists (select 1 from asked a where strpos(lower(t.title), a.w) = 0) as by_title
      from tickets t
      left join team_members m on m.team_id = t.team_id and m.user_id = t.assignee_id
      cross join lateral (
        select lower(concat_ws(E'\n', t.title, t.description, coalesce(m.name, t.assignee),
          (select string_agg(l.name, E'\n') from labels l where l.id = any (t.label_ids)))) as said
      ) x
     where exists (select 1 from asked)
       and not exists (select 1 from asked a where a.n is distinct from t.num and strpos(x.said, a.w) = 0)
  )
  select f.id, f.board_id, f.num, f.title, f.status, c.name, f.priority, f.due_date, f.archived, (count(*) over ())::int
    from found f left join board_columns c on c.id = f.column_id
   order by f.by_number desc, f.by_title desc, f.status = 'done', f.archived, f.updated_at desc, f.id
   limit 100;
$$;

revoke execute on function public.search_tickets(text) from public, anon;
grant execute on function public.search_tickets(text) to authenticated;

commit;
