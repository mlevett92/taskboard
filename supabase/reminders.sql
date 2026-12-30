-- Sends the due date reminders each morning. Run once in Supabase > SQL Editor, after
-- deploying the remind function (see README). Running it again is harmless.
-- For another project, change the address to your own project's.
--
-- It calls the function every hour from 7am to 10am UTC. The database sends each person one
-- email a day at most, so the later calls only catch any that couldn't be sent.
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule('due-date-reminders', '5 7-10 * * *',
  $$ select net.http_post(url := 'https://zexaljotirmoidvlvdma.supabase.co/functions/v1/remind', timeout_milliseconds := 30000) $$);

-- To stop them:   select cron.unschedule('due-date-reminders');
