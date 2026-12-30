-- Lets people put a board's columns in any order.
-- Run once in Supabase > SQL Editor, after 019_columns.sql, before putting the new website
-- online (boards won't show their extra columns or live updates without it).
-- The order of a board's columns, once someone has moved one: 'todo', 'doing', 'review' and
-- 'done', and the IDs of its own. The website ignores any it doesn't know and slots in any missing.
alter table public.boards add column column_order text[] not null default '{}'
  check (cardinality(column_order) <= 20 and char_length(array_to_string(column_order, ',')) <= 800);
grant update (column_order) on public.boards to authenticated;
