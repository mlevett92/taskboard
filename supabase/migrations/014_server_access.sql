-- Lets the server functions (invitations, notification emails, payments, deleting accounts)
-- use the tables. Older Supabase projects allowed this by themselves; newer ones don't, and
-- every function then fails. Run once in Supabase > SQL Editor, after 013_manage_accounts.sql.
-- It's safe to run on any project, and gives visitors and signed-in people nothing new.
grant select, insert, update, delete on all tables in schema public to service_role;
