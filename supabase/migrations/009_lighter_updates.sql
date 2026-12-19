-- Lets open boards fetch only what changed. Run once in Supabase > SQL Editor, after
-- 008_previews.sql. Nothing already there is changed.
begin;

create index tickets_changed_idx on public.tickets (board_id, updated_at);

-- Adding or deleting a file counts as a change to its ticket, so open boards can ask
-- for only the tickets that changed and still show the right number of files.
create function public.attachments_touch_ticket() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    if old.ready then update tickets set updated_at = now() where id = old.ticket_id; end if;
  elsif new.ready and not old.ready then
    update tickets set updated_at = now() where id = new.ticket_id;
  end if;
  return null;
end $$;
create trigger attachments_touch_ticket after update or delete on public.ticket_attachments
  for each row execute function public.attachments_touch_ticket();

-- Also says when the team's people last changed, so their pictures are only
-- fetched again when they need to be.
create or replace function public.my_access() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'billing_enabled',      a.billing_enabled,
    'team_id',              t.id,
    'team_name',            t.name,
    'owner_id',             t.owner_id,
    'people_at',            t.people_at,
    'is_owner',             coalesce(t.owner_id = auth.uid(), false),
    'plan',                 p.id,
    'seats',                p.seats,
    'max_boards',           p.boards,
    'can_add_board',        can_add_board(),
    'status',               s.status,
    'current_period_end',   s.current_period_end,
    'cancel_at_period_end', coalesce(s.cancel_at_period_end, false)
  )
  from app_settings a
  left join teams t on t.id = my_team()
  left join lateral team_plan(t.id) p on t.id is not null
  left join subscriptions s on s.team_id = t.id;
$$;

revoke execute on function public.attachments_touch_ticket() from public, anon, authenticated;

commit;
