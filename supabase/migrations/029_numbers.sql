-- Adds the Numbers tab to the admin page: sign-ups each week, and how many teams go on to use
-- Kanbarn, as totals only. Run once in Supabase > SQL Editor, after 028_search.sql. Without it
-- only that tab doesn't work, so it can go before or after the new website.

begin;

-- How Kanbarn is doing, for the Numbers tab: totals only, never whose they are. Weeks start
-- on Monday, UK time: the latest 12, or fewer if nobody had signed up yet. An account counts
-- once its email address is confirmed. A team has used it if it ever added a ticket, even one
-- since deleted. week_on and month_on count the teams started that week which changed
-- something at least 7 or 30 days after they started, and are null until all of them could have.
create function public.admin_numbers() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare this_week date := date_trunc('week', now() at time zone 'Europe/London')::date;
begin
  perform must_be_admin();
  return (
    with people as materialized (
      select date_trunc('week', u.created_at at time zone 'Europe/London')::date as week from auth.users u where u.email_confirmed_at is not null
    ), groups as materialized (
      select date_trunc('week', t.created_at at time zone 'Europe/London')::date as week, t.created_at, t.changed_at, t.suspended_at is null as open,
             exists (select 1 from boards b where b.team_id = t.id and b.ticket_counter > 0) as used
        from teams t
    ), weeks as (
      select this_week - 7 * n as week, ((this_week - 7 * n + 7)::timestamp at time zone 'Europe/London') as ends
        from generate_series(0, 11) n
       where this_week - 7 * n >= (select min(p.week) from people p)
    )
    select jsonb_build_object(
      'signups', (select count(*) from people),
      'teams', (select count(*) from groups),
      'used', (select count(*) from groups g where g.used),
      'active_week', (select count(*) from groups g where g.open and g.changed_at > now() - interval '7 days'),
      'active_month', (select count(*) from groups g where g.open and g.changed_at > now() - interval '30 days'),
      'weeks', coalesce((select jsonb_agg(jsonb_build_object('week', w.week,
          'signups', (select count(*) from people p where p.week = w.week),
          'teams', c.teams, 'used', c.used,
          'week_on', case when w.ends + interval '7 days' <= now() then c.week_on end,
          'month_on', case when w.ends + interval '30 days' <= now() then c.month_on end) order by w.week desc)
        from weeks w cross join lateral (
          select count(*) as teams, count(*) filter (where g.used) as used,
                 count(*) filter (where g.open and g.changed_at >= g.created_at + interval '7 days') as week_on,
                 count(*) filter (where g.open and g.changed_at >= g.created_at + interval '30 days') as month_on
            from groups g where g.week = w.week) c), '[]'::jsonb)));
end $$;

revoke execute on function public.admin_numbers() from public, anon;
grant execute on function public.admin_numbers() to authenticated;

commit;
