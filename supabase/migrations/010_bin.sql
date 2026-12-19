-- A bin for deleted boards. Run once in Supabase > SQL Editor, after
-- 009_lighter_updates.sql. Nothing already there is changed.
begin;

alter table public.boards add column deleted_at timestamptz;  -- in the bin since then
alter table public.boards add column deleted_by uuid references auth.users on delete set null;

-- Boards in the bin. Their tickets are hidden everywhere until the board is put back.
create function public.binned_boards() returns uuid[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from boards where team_id = my_team() and deleted_at is not null;
$$;

create or replace function public.can_edit_board(board uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from boards b
    where b.id = board and b.team_id = my_team() and b.deleted_at is null
      and ((team_plan(b.team_id)).id <> 'free'
           or (is_owner() and b.id = (select o.id from boards o where o.team_id = b.team_id and o.deleted_at is null
                                      order by o.created_at, o.id limit 1))));
$$;
create or replace function public.can_add_board() returns boolean
language sql stable security definer set search_path = public as $$
  select my_team() is not null
    and ((team_plan(my_team())).id <> 'free' or is_owner())
    and (select count(*) from boards where team_id = my_team() and deleted_at is null) < (team_plan(my_team())).boards;
$$;

alter policy "read team boards" on public.boards
  using (team_id = (select public.my_team()) and deleted_at is null);
alter policy "read team tickets" on public.tickets
  using (team_id = (select public.my_team()) and board_id <> all ((select public.binned_boards())::uuid[]));
alter policy "delete team tickets" on public.tickets
  using (team_id = (select public.my_team()) and (public.can_edit_board(board_id) or (select public.is_owner()))
         and board_id <> all ((select public.binned_boards())::uuid[]));
alter policy "read team comments" on public.ticket_comments
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));
alter policy "read team attachments" on public.ticket_attachments
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));
alter policy "owner or author deletes comments" on public.ticket_comments
  using (team_id = (select public.my_team()) and ((select public.is_owner()) or author_id = (select auth.uid()))
         and exists (select 1 from public.tickets t where t.id = ticket_id));
alter policy "owner or uploader deletes attachments" on public.ticket_attachments
  using (team_id = (select public.my_team()) and ((select public.is_owner()) or uploaded_by = (select auth.uid()))
         and exists (select 1 from public.tickets t where t.id = ticket_id));
-- Boards are deleted through delete_board() from now on.
drop policy "owner or creator deletes boards" on public.boards;
revoke delete on public.boards from authenticated;

-- ------------------------------------------------------------ the boards bin
-- Deleting a board moves it here for 30 days. After that stray_files() removes it
-- for good, the next time anyone in the team opens the site.
create function public.delete_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update boards set deleted_at = now(), deleted_by = auth.uid()
   where id = board and team_id = my_team() and deleted_at is null and (is_owner() or created_by = auth.uid());
  if not found then raise exception 'That board has already been deleted, or it isn''t yours to delete.'; end if;
end $$;
-- The owner sees every board in the bin. Other people see the ones they made.
create function public.my_bin() returns table (id uuid, name text, colour text, tickets int, deleted_at timestamptz, deleted_by text, ends_at timestamptz)
language sql stable security definer set search_path = public as $$
  select b.id, b.name, b.colour, (select count(*) from tickets t where t.board_id = b.id)::int,
         b.deleted_at, coalesce(m.name, ''), b.deleted_at + interval '30 days'
  from boards b left join team_members m on m.user_id = b.deleted_by and m.team_id = b.team_id
  where b.team_id = my_team() and b.deleted_at > now() - interval '30 days' and (is_owner() or b.created_by = auth.uid())
  order by b.deleted_at desc, b.id;
$$;
create function public.restore_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform 1 from teams where id = my_team() for update;  -- one at a time, so the limit holds
  perform 1 from boards where id = board and team_id = my_team() and deleted_at > now() - interval '30 days'
    and (is_owner() or created_by = auth.uid());
  if not found then raise exception 'That board isn''t in the bin any more.'; end if;
  if not can_add_board() then raise exception 'Your team''s plan doesn''t have room for another board.'; end if;
  update boards set deleted_at = null, deleted_by = null where id = board;
end $$;
-- Only the owner can skip the 30 days.
create function public.purge_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  delete from boards where id = board and team_id = my_team() and deleted_at is not null;
  if not found then raise exception 'That board isn''t in the bin any more.'; end if;
end $$;

create or replace function public.stray_files() returns setof text
language plpgsql security definer set search_path = public as $$
begin
  delete from boards where team_id = my_team() and deleted_at <= now() - interval '30 days';  -- their time in the bin is up
  delete from ticket_attachments where team_id = my_team() and not ready and created_at < now() - interval '1 hour';
  return query select o.name from storage.objects o
    where o.bucket_id = 'attachments' and o.name like my_team() || '/%'
      and not exists (select 1 from ticket_attachments a where o.name = a.team_id || '/' || a.id)
    limit 500;
end $$;

revoke execute on function public.binned_boards(), public.delete_board(uuid), public.my_bin(), public.restore_board(uuid), public.purge_board(uuid) from public, anon, authenticated;
grant execute on function public.binned_boards(), public.delete_board(uuid), public.my_bin(), public.restore_board(uuid), public.purge_board(uuid) to authenticated;

commit;
