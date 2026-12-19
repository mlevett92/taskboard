-- Attachments on tickets. Run once in Supabase > SQL Editor, after
-- 006_archive.sql. Nothing already there is changed.
begin;

alter table public.plans add column storage_mb int check (storage_mb > 0);  -- room for attachments
update public.plans set storage_mb = case id when 'free' then 50 when 'team2' then 500 when 'team8' then 2048 when 'team15' then 5120 else 10240 end;
alter table public.plans alter column storage_mb set not null;
grant select (storage_mb) on public.plans to authenticated;

-- Files on a ticket. The file itself is in Supabase Storage, in the private
-- "attachments" bucket, at <team id>/<attachment id>. A row is added first, which
-- checks the limits, and is marked ready once the file has arrived.
create table public.ticket_attachments (
  id            uuid primary key default gen_random_uuid(),
  ticket_id     uuid not null references public.tickets on delete cascade,
  team_id       uuid not null references public.teams on delete cascade,  -- copied from the ticket
  uploaded_by   uuid default auth.uid() references auth.users on delete set null,
  uploader_name text not null default '',
  name          text not null check (char_length(trim(name)) between 1 and 200 and name !~ '[[:cntrl:]/\\\u202a-\u202e\u2066-\u2069]'),
  size          bigint not null check (size between 1 and 10485760),
  ready         boolean not null default false,
  created_at    timestamptz not null default now()
);
create index ticket_attachments_ticket_idx on public.ticket_attachments (ticket_id, created_at);
create index ticket_attachments_team_idx on public.ticket_attachments (team_id);
alter table public.ticket_attachments enable row level security;

create policy "read team attachments" on public.ticket_attachments
  for select to authenticated using (team_id = (select public.my_team()));
create policy "add team attachments" on public.ticket_attachments
  for insert to authenticated
  with check (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));
create policy "owner or uploader deletes attachments" on public.ticket_attachments
  for delete to authenticated
  using (team_id = (select public.my_team()) and ((select public.is_owner()) or uploaded_by = (select auth.uid())));

-- --------------------------------------------------------------- attachments
-- The space a team uses: every file really stored for it, including ones waiting
-- to be cleared away, plus files on their way. Counting the stored files means
-- nobody can get more room by giving a false size.
create function public.storage_used(team uuid) returns bigint
language sql stable security definer set search_path = public as $$
  select coalesce((select sum((o.metadata->>'size')::bigint) from storage.objects o
                    where o.bucket_id = 'attachments' and o.name like team || '/%'), 0)::bigint
       + coalesce((select sum(a.size) from ticket_attachments a
                    where a.team_id = team and not a.ready
                      and not exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = team || '/' || a.id)), 0)::bigint;
$$;
create function public.storage_max(team uuid) returns bigint
language sql stable security definer set search_path = public as $$
  select (team_plan(team)).storage_mb * 1048576::bigint;
$$;
create function public.my_storage() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('used', storage_used(my_team()), 'max', storage_max(my_team()));
$$;

create function public.attachments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for update;  -- one at a time, so the limits hold
  delete from ticket_attachments where team_id = new.team_id and not ready and created_at < now() - interval '1 hour';
  if (select count(*) from ticket_attachments where ticket_id = new.ticket_id) >= 20 then
    raise exception 'A ticket can have up to 20 files.';
  end if;
  if (select count(*) from ticket_attachments where team_id = new.team_id and uploaded_by = auth.uid() and not ready) >= 10 then
    raise exception 'Too many files are being added at once. Please try again later.';
  end if;
  if storage_used(new.team_id) + new.size > storage_max(new.team_id) then
    raise exception 'There isn''t enough room left in your team''s file storage.';
  end if;
  select user_id, name into new.uploaded_by, new.uploader_name from team_members where user_id = auth.uid();
  new.id := gen_random_uuid(); new.ready := false; new.created_at := now();
  return new;
end $$;
create trigger attachments_before_insert before insert on public.ticket_attachments
  for each row execute function public.attachments_before_insert();

-- Called once the file has been sent. Records its real size and shows it to the team.
create function public.finish_attachment(attachment uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update ticket_attachments a set ready = true, size = (o.metadata->>'size')::bigint
    from storage.objects o
   where a.id = attachment and a.uploaded_by = auth.uid() and a.team_id = my_team()
     and o.bucket_id = 'attachments' and o.name = a.team_id || '/' || a.id;
  if not found then raise exception 'That file didn''t arrive. Please add it again.'; end if;
end $$;

-- Deleting a ticket, board or attachment leaves its files behind, because the
-- database can't delete stored files itself. This lists the ones that no longer
-- belong to anything in the caller's team, and the website then deletes them.
create function public.stray_files() returns setof text
language plpgsql security definer set search_path = public as $$
begin
  delete from ticket_attachments where team_id = my_team() and not ready and created_at < now() - interval '1 hour';
  return query select o.name from storage.objects o
    where o.bucket_id = 'attachments' and o.name like my_team() || '/%'
      and not exists (select 1 from ticket_attachments a where o.name = a.team_id || '/' || a.id)
    limit 500;
end $$;

-- Supabase won't delete a login that owns stored files, so the delete-account
-- function calls this first. The files stay with the team.
create function public.release_files(person uuid) returns void
language sql security definer set search_path = public as $$
  update storage.objects set owner = null, owner_id = null where bucket_id = 'attachments' and owner_id = person::text;
$$;

-- A file can only be stored for a row its sender has just added, while there's
-- room. There is no update policy, so a stored file can never be swapped.
create function public.can_store_file(path text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from ticket_attachments a join tickets t on t.id = a.ticket_id
    where path = a.team_id || '/' || a.id and a.team_id = my_team() and a.uploaded_by = auth.uid() and not a.ready
      and can_edit_board(t.board_id) and storage_used(a.team_id) <= storage_max(a.team_id));
$$;

-- Files keep the name of someone who leaves, like their tickets and comments.
create or replace function public.members_before_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update tickets set assignee = old.name, assignee_id = null where assignee_id = old.user_id;
  update ticket_comments set author_name = old.name where author_id = old.user_id;
  update ticket_attachments set uploader_name = old.name where uploaded_by = old.user_id;
  return old;
end $$;
create trigger mark_changed after insert or update or delete on public.ticket_attachments
  for each row execute function public.mark_changed();

revoke all on public.ticket_attachments from anon, authenticated;
grant select, delete on public.ticket_attachments to authenticated;
grant insert (ticket_id, name, size) on public.ticket_attachments to authenticated;
revoke execute on function public.storage_used(uuid), public.storage_max(uuid), public.release_files(uuid), public.attachments_before_insert(),
  public.my_storage(), public.finish_attachment(uuid), public.stray_files(), public.can_store_file(text) from public, anon, authenticated;
grant execute on function public.my_storage(), public.finish_attachment(uuid), public.stray_files(), public.can_store_file(text) to authenticated;
grant execute on function public.release_files(uuid) to service_role;  -- server code only

-- The private place the files are kept. 10 MB each. Only pictures keep their type:
-- everything else is stored as plain data, so a browser never opens it as a page.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('attachments', 'attachments', false, 10485760, array['image/png', 'image/jpeg', 'image/gif', 'image/webp', 'application/octet-stream']);
create policy "team reads its files" on storage.objects
  for select to authenticated
  using (bucket_id = 'attachments' and split_part(name, '/', 1) = (select public.my_team())::text);
create policy "team adds files" on storage.objects
  for insert to authenticated with check (bucket_id = 'attachments' and public.can_store_file(name));
create policy "team clears away stray files" on storage.objects
  for delete to authenticated
  using (bucket_id = 'attachments' and split_part(name, '/', 1) = (select public.my_team())::text
         and not exists (select 1 from public.ticket_attachments a where objects.name = a.team_id || '/' || a.id));

commit;
