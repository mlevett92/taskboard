-- Adds importing from Jira: adds many tickets at once, without emailing anyone about them.
-- Run once in Supabase > SQL Editor, after 017_checklists.sql, before putting the new website
-- online (importing doesn't work without it).
create or replace function public.tickets_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('kanbarn.importing', true), '') = 'yes' then return null; end if;  -- see import_tickets
  if new.assignee_id is not null and (tg_op = 'INSERT' or new.assignee_id is distinct from old.assignee_id) then
    perform queue_email(array[new.assignee_id], new.id, 'assigned', '');
  end if;
  return null;
end $$;

-- Adds up to 100 tickets at once, for the import from Jira. It runs as the person using
-- it, so the usual rules decide what they can add. Nobody is emailed about these:
-- tickets_email() looks for the setting, which only lasts for this call.
create function public.import_tickets(to_board uuid, items jsonb) returns int
language plpgsql set search_path = public as $$
declare added int;
begin
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) > 100 then
    raise exception 'Up to 100 tickets can be added at a time.';
  end if;
  perform set_config('kanbarn.importing', 'yes', true);
  insert into tickets (board_id, title, description, status, priority, assignee, assignee_id, due_date, label_ids)
    select to_board, i->>'title', coalesce(i->>'description', ''), i->>'status', i->>'priority', coalesce(i->>'assignee', ''),
           (i->>'assignee_id')::uuid, (i->>'due_date')::date,
           array(select x::uuid from jsonb_array_elements_text(coalesce(i->'label_ids', '[]')) x)
      from jsonb_array_elements(items) with ordinality as list(i, at) order by at;
  get diagnostics added = row_count;
  perform set_config('kanbarn.importing', '', true);
  return added;
end $$;

revoke execute on function public.import_tickets(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.import_tickets(uuid, jsonb) to authenticated;
