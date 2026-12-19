-- A colour for each board. Run once in Supabase > SQL Editor, after
-- 003_profiles.sql. Existing boards start grey.
begin;

alter table public.boards add column colour text not null default 'grey'
  check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey'));
grant insert (colour), update (colour) on public.boards to authenticated;

-- The summary now includes the colour, so it has to be made again.
drop function public.my_boards();
create function public.my_boards() returns table (
  id uuid, name text, created_at timestamptz, last_activity timestamptz,
  total int, backlog int, todo int, doing int, review int, done int,
  can_edit boolean, can_delete boolean, colour text
)
language sql stable security invoker set search_path = public as $$
  select b.id, b.name, b.created_at,
         greatest(b.updated_at, max(t.updated_at)),
         count(t.id)::int,
         (count(*) filter (where t.status = 'backlog'))::int,
         (count(*) filter (where t.status = 'todo'))::int,
         (count(*) filter (where t.status = 'doing'))::int,
         (count(*) filter (where t.status = 'review'))::int,
         (count(*) filter (where t.status = 'done'))::int,
         can_edit_board(b.id),
         is_owner() or coalesce(b.created_by = auth.uid(), false),
         b.colour
  from boards b
  left join tickets t on t.board_id = b.id
  group by b.id
  order by 4 desc, b.created_at desc;
$$;
revoke execute on function public.my_boards() from public, anon, authenticated;
grant execute on function public.my_boards() to authenticated;

commit;
