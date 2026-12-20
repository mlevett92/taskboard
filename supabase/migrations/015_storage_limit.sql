-- Gives each team 100 MB for files while payments are switched off, instead of 10 GB.
-- Once payments are on, each plan has its own size again. No files are deleted: a team
-- already over 100 MB keeps them, but can't add more until it has room.
-- Run once in Supabase > SQL Editor, after 014_server_access.sql.
create or replace function public.storage_max(team uuid) returns bigint
language sql stable security definer set search_path = public as $$
  select case when (select billing_enabled from app_settings) then (team_plan(team)).storage_mb else 100 end * 1048576::bigint;
$$;
