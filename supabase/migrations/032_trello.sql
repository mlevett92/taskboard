-- Lets an import bring checklists, for importing from Trello.
-- Run once in Supabase > SQL Editor, after 031_contact.sql, before putting the new website
-- online (without it, tickets from Trello arrive without their checklists).

-- Adds up to 100 tickets at once, for the imports from Trello and Jira, with their
-- checklists. It runs as the person using it, so the usual rules decide what they can add.
-- Nobody is emailed about these: tickets_email() looks for the setting, which only lasts
-- for this call.
create or replace function public.import_tickets(to_board uuid, items jsonb) returns int
language plpgsql set search_path = public as $$
declare ids uuid[]; s record; made_step uuid;
begin
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) > 100 then
    raise exception 'Up to 100 tickets can be added at a time.';
  end if;
  perform set_config('kanbarn.importing', 'yes', true);
  with made as (
    insert into tickets (board_id, title, description, status, priority, assignee, assignee_id, due_date, column_id, label_ids)
      select to_board, i->>'title', coalesce(i->>'description', ''), i->>'status', i->>'priority', coalesce(i->>'assignee', ''),
             (i->>'assignee_id')::uuid, (i->>'due_date')::date, (i->>'column_id')::uuid,
             array(select x::uuid from jsonb_array_elements_text(coalesce(i->'label_ids', '[]')) x)
        from jsonb_array_elements(items) with ordinality as list(i, at) order by at
      returning id, num)
  select array_agg(id order by num) into ids from made;
  -- Tickets are numbered in the order they came, which is how each finds its checklist.
  for s in select ids[at] as ticket, step->>'body' as body, coalesce((step->>'done')::boolean, false) as done
             from jsonb_array_elements(items) with ordinality as list(i, at),
                  jsonb_array_elements(coalesce(i->'steps', '[]')) with ordinality as steps(step, n) order by at, n
  loop
    insert into ticket_steps (ticket_id, body) values (s.ticket, s.body) returning id into made_step;
    if s.done then update ticket_steps set done = true where id = made_step; end if;
  end loop;
  perform set_config('kanbarn.importing', '', true);
  return coalesce(cardinality(ids), 0);
end $$;
