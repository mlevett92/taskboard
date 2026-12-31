-- The contact page's messages and choices. Run on a fresh database: see CLAUDE.md.
\set QUIET 1
create function pg_temp.t(name text, ok boolean) returns text language sql as $$ select case when ok then 'PASS ' else 'FAIL ' end || name $$;
create function pg_temp.says(q text, words text) returns boolean language plpgsql as $$ begin execute q; return false; exception when others then return position(words in sqlerrm) > 0; end $$;
create function pg_temp.fails(q text) returns boolean language plpgsql as $$ begin execute q; return false; exception when others then return true; end $$;
insert into auth.users(id,email) values ('11111111-1111-1111-1111-111111111111','a@x.com'),('33333333-3333-3333-3333-333333333333','c@x.com');
insert into site_admins(user_id) values ('33333333-3333-3333-3333-333333333333');

-- visitors
set role anon;
select pg_temp.t('visitors can read the choices, and nothing else', cardinality(contact_topics())=5 and pg_temp.fails('select * from contact_messages') and pg_temp.fails('select * from app_settings') and pg_temp.fails($q$insert into contact_messages(name,email,body) values ('a','a@x.com','b')$q$) and pg_temp.fails($q$select save_contact('a','a@x.com','','b')$q$) and pg_temp.fails('select * from admin_messages(true,0)') and pg_temp.fails($q$select admin_set_topics(array['x'])$q$));
set role authenticated; set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111'; set request.jwt.claims = '{"aal":"aal2"}';
select pg_temp.t('nor can anyone logged in who is not an admin', pg_temp.fails('select * from contact_messages') and pg_temp.fails($q$select save_contact('a','a@x.com','','b')$q$) and pg_temp.says('select * from admin_messages(true,0)','Only site admins') and pg_temp.says($q$select admin_set_topics(array['x'])$q$,'Only site admins') and pg_temp.says('select admin_message_done(gen_random_uuid(),true)','Only site admins') and pg_temp.says('select admin_delete_message(gen_random_uuid())','Only site admins'));
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333'; set request.jwt.claims = '{"aal":"aal1"}';
select pg_temp.t('nor an admin without their code', pg_temp.says('select * from admin_messages(true,0)','Only site admins') and pg_temp.says($q$select admin_set_topics(array['x'])$q$,'Only site admins') and pg_temp.says('select admin_message_done(gen_random_uuid(),true)','Only site admins') and pg_temp.says('select admin_delete_message(gen_random_uuid())','Only site admins'));

-- sending
set role service_role; set request.jwt.claim.sub = ''; set request.jwt.claims = '';
select pg_temp.t('a message is kept, tidied, and to be emailed', (select r->>'name'='Ann Price' and r->>'email'='Ann@x.com' and r->>'topic'='An idea' and r->>'body'=E'Hello\n\nthere' and (r->>'send')::boolean from save_contact(E' Ann\n Price ',' Ann@x.com ','An idea',E'\n Hello\n\nthere \n') r));
select pg_temp.t('a made-up choice is left out, but not the message', save_contact('Ann','b@x.com','Buy pills','Hi')->>'topic'='' and save_contact('Ann','b@x.com',null,'Hi')->>'topic'='');
select pg_temp.t('missing or wrong details are explained', pg_temp.says($q$select save_contact(' ','a@x.com','','Hi')$q$,'your name') and pg_temp.says($q$select save_contact(repeat('a',101),'a@x.com','','Hi')$q$,'too long') and pg_temp.says($q$select save_contact('Ann','a@x.com',''  ,E' \n ')$q$,'Write a message') and pg_temp.says($q$select save_contact('Ann','a@x.com','',repeat('a',5001))$q$,'5,000') and pg_temp.says($q$select save_contact(null,null,null,null)$q$,'your name'));
select pg_temp.t('odd addresses are refused', bool_and(pg_temp.says(format('select save_contact(%L,%L,%L,%L)','Ann',a,'','Hi'),'valid email'))) from unnest(array['','nope','a@x','a b@x.com',E'a@x.com\nBcc: b@x.com','a@x.com,b@x.com','<a@x.com>',repeat('a',250)||'@x.com']) a;
select save_contact('Ann','many@x.com','','Hi') from generate_series(1,5) \g /dev/null
select pg_temp.t('five an hour from one address', pg_temp.says($q$select save_contact('Ann','MANY@x.com','','Hi')$q$,'last hour'));
select save_contact('Ann','p'||n||'@x.com','','Hi') from generate_series(1,12) n \g /dev/null
select pg_temp.t('once it has used a quarter of the shared emails, messages are only kept', not (save_contact('Ann','late@x.com','','Hi')->>'send')::boolean);
reset role;   -- the stand-in's service_role can't see past row level security, as the real one can
select pg_temp.t('and all of them are', (select count(*) from email_log where kind='contact')=20 and (select count(*) from contact_messages)=21);
 delete from email_log; insert into email_log(team_id,sender,email,kind) select gen_random_uuid(),gen_random_uuid(),'x','assigned' from generate_series(1,80); set role service_role;
select pg_temp.t('nor is one emailed once everyone''s are used up', not (save_contact('Ann','late@x.com','','Hi')->>'send')::boolean);
reset role; insert into contact_messages(name,email,body) select 'Bot','z@x.com','Hi' from generate_series(1,78); set role service_role;
select pg_temp.t('a hundred a day in all', pg_temp.says($q$select save_contact('Ann','new@x.com','','Hi')$q$,'email us instead'));
reset role; delete from contact_messages; delete from email_log; insert into contact_messages(name,email,body,created_at) values ('Old','old@x.com','Hi',now()-interval '3 years'),('Older','o@x.com','Hi',now()-interval '1 year'); set role service_role;
select save_contact('Ann','ann@x.com','An idea','Newest') \g /dev/null
reset role;
select pg_temp.t('messages go after two years', (select string_agg(name,',' order by created_at)='Older,Ann' from contact_messages));

-- the admin page
set role authenticated; set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333'; set request.jwt.claims = '{"aal":"aal2"}';
select pg_temp.t('admins see them, newest first', (select string_agg(name||':'||total||':'||waiting,',')='Ann:2:2,Older:2:2' from admin_messages(false,0)) and not exists(select 1 from admin_messages(true,1)));
select admin_message_done((select id from admin_messages(false,0) where name='Ann'),true) \g /dev/null
select pg_temp.t('one dealt with leaves the list, and can be shown', (select string_agg(name||waiting,',')='Older1' from admin_messages(false,0)) and (select count(*)=2 and count(done_at)=1 and min(waiting)=1 from admin_messages(true,0)));
select admin_message_done((select id from admin_messages(true,0) where name='Ann'),false) \g /dev/null
select pg_temp.t('and be reopened', (select count(*)=2 from admin_messages(false,0)));
select admin_delete_message((select id from admin_messages(true,0) where name='Ann')) \g /dev/null
select pg_temp.t('deleting is for good, and only once', (select count(*)=1 from admin_messages(true,0)) and pg_temp.says('select admin_delete_message(gen_random_uuid())','already been deleted') and pg_temp.says('select admin_message_done(gen_random_uuid(),true)','already been deleted'));
select pg_temp.t('the choices are tidied and kept in order', admin_set_topics(array['  Sales ','','Help  me','sales','A bug'])=array['Sales','Help me','A bug']);
select pg_temp.t('and show on the page', contact_topics()=array['Sales','Help me','A bug']);
select pg_temp.t('there must be 1 to 20 short ones', pg_temp.says($q$select admin_set_topics(array[' ',''])$q$,'at least one') and pg_temp.says('select admin_set_topics(null)','at least one') and pg_temp.says($q$select admin_set_topics((select array_agg('t'||n) from generate_series(1,21) n))$q$,'up to 20') and pg_temp.says($q$select admin_set_topics(array[repeat('a',61)])$q$,'60 characters'));
select admin_set_topics(array['Sales','Help me','A bug']) \g /dev/null
select pg_temp.t('what admins do is recorded, without saying who wrote', (select string_agg(action,',' order by created_at)='Marked a message as dealt with,Reopened a message,Deleted a message,Changed the contact page''s choices' and not bool_or(about ~ 'Ann|@') from admin_activity()));
