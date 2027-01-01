-- Tickets by email: who can send them, the limits, files and the board's settings. Run it like
-- security.sql, on a fresh database. Every line should say PASS.
\set ON_ERROR_STOP off
insert into auth.users (id,email,email_confirmed_at) select (repeat(n::text,8)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,12))::uuid, e, now() from (values (1,'a@x.com'),(2,'B@x.com'),(3,'c@x.com')) v(n,e);
create temp table r(n serial, name text, ok boolean);
create function pg_temp.t(name text, ok boolean) returns void language sql security definer as $$ insert into r(name,ok) values (name, coalesce(ok,false)) $$;
grant all on r, r_n_seq to public;
create function pg_temp.says(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm like '%'||want||'%'; end $$;
create function pg_temp.sys(sql text) returns void language plpgsql security definer as $$ begin execute sql; end $$;
create function pg_temp.num(sql text) returns bigint language plpgsql security definer as $$ declare n bigint; begin execute sql into n; return n; end $$;
create function pg_temp.id(n int) returns uuid language sql as $$ select (repeat(n::text,8)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,12))::uuid $$;
create function pg_temp.as_(n int) returns void language sql as $$ select set_config('request.jwt.claim.sub', pg_temp.id(n)::text, false) $$;
create function pg_temp.board(what text) returns uuid language sql security definer as $$ select id from boards where name=what $$;
create function pg_temp.key(what text) returns text language sql security definer as $$ select key from board_emails where board_id=pg_temp.board(what) $$;
create function pg_temp.why(what text) returns text language sql security definer as $$ select refused_why from board_emails where board_id=pg_temp.board(what) $$;
create function pg_temp.tk(what text) returns tickets language sql security definer as $$ select * from tickets where title=what order by created_at desc limit 1 $$;
-- An email, as the server sends it: nobody logged in.
create function pg_temp.mail(k text, sender text, ok boolean, subject text, words text default 'Hello', message text default null, files jsonb default '[]', called text default 'Sam Jones') returns jsonb language sql as $$
  select email_ticket(k, sender, called, ok, subject, words, coalesce(message, gen_random_uuid()::text), files) $$;
grant execute on all functions in schema pg_temp to public;

set role authenticated; select pg_temp.as_(3) \g /dev/null
select create_team('Rivals','Cat') \g /dev/null
insert into boards(name) values ('Theirs');
select pg_temp.as_(1) \g /dev/null
select create_team('Acme','Ann') \g /dev/null
insert into boards(name) values ('Work'); insert into boards(name) values ('Quiet'); select add_invite('b@x.com') \g /dev/null
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites()),'Bo') \g /dev/null
insert into boards(name,private_to) values ('Mine',auth.uid());

-- the settings
select pg_temp.t('settings: off until someone turns it on, and looking changes nothing', board_email(pg_temp.board('Work')) @> '{"on":false,"anyone":false,"key":null}' and pg_temp.num('select count(*) from board_emails')=0);
select pg_temp.t('settings: a member can turn it on, for the team only', set_board_email(pg_temp.board('Work'),true,false) @> '{"on":true,"anyone":false}' and pg_temp.key('Work') ~ '^[0-9a-f]{12}$');
select set_config('x.key', pg_temp.key('Work'), false) \g /dev/null
select set_board_email(pg_temp.board('Work'),false,false), set_board_email(pg_temp.board('Work'),true,false) \g /dev/null
select pg_temp.t('settings: turning it off and on keeps the address', pg_temp.key('Work')=current_setting('x.key'));
select set_board_email(pg_temp.board('Work'),true,false,true) \g /dev/null
select pg_temp.t('settings: a new address replaces the old one', pg_temp.key('Work')<>current_setting('x.key'));
select set_board_email(pg_temp.board('Mine'),true,false) \g /dev/null
select pg_temp.t('settings: the tables are closed to the website', pg_temp.says('select * from board_emails','permission denied') and pg_temp.says('select * from emailed_tickets','permission denied') and pg_temp.says('update board_emails set anyone=true','permission denied'));
select pg_temp.t('settings: so are the server''s functions', pg_temp.says($$select email_ticket('x','a@x.com','',true,'x','x','x','[]')$$,'permission denied') and pg_temp.says($$select finish_email_files(gen_random_uuid(),'{}')$$,'permission denied') and pg_temp.says($$select act_as(gen_random_uuid(),gen_random_uuid())$$,'permission denied'));
select pg_temp.as_(1) \g /dev/null
select pg_temp.t('settings: not for someone else''s private board, even for the owner', pg_temp.says($$select board_email(pg_temp.board('Mine'))$$,'can''t change') and pg_temp.says($$select set_board_email(pg_temp.board('Mine'),true,true)$$,'can''t change'));
select pg_temp.as_(3) \g /dev/null
select pg_temp.t('settings: not for another team''s board', pg_temp.says($$select board_email(pg_temp.board('Work'))$$,'can''t change') and pg_temp.says($$select set_board_email(pg_temp.board('Work'),true,true)$$,'can''t change'));
select set_config('request.jwt.claim.sub','',false) \g /dev/null
set role anon; select pg_temp.t('settings: not for anyone logged out', pg_temp.says($$select board_email(pg_temp.board('Work'))$$,'permission denied')); reset role;

-- the team only
set role service_role;
select pg_temp.mail(pg_temp.key('Work'),' A@X.com ',true,E'  Paint\n the  hall ',E'In white\r\n\r\nplease\n') \g /dev/null
select pg_temp.t('team: an email becomes a ticket, added by its sender', (select t.title='Paint the hall' and t.description=E'In white\n\nplease' and t.status='todo' and t.column_id is not null and t.num=1 and t.created_by=pg_temp.id(1) and t.assignee_id is null and t.emailed_by='Ann' from pg_temp.tk('Paint the hall') t));
select pg_temp.mail(pg_temp.key('Work'),'b@x.com',true,'From Bo') \g /dev/null
select pg_temp.t('team: a member can too, whatever capitals their login has', (select t.created_by=pg_temp.id(2) from pg_temp.tk('From Bo') t));
select pg_temp.t('team: refused if the address isn''t proved', pg_temp.mail(pg_temp.key('Work'),'a@x.com',false,'Forged')->>'refused' like '%people in its team%' and pg_temp.tk('Forged') is null and pg_temp.why('Work') like '%sure who sent it%');
select pg_temp.t('team: refused from anyone else, without naming the board or team', (select x->>'refused' like '%people in its team%' and x::text !~ 'Work|Acme' from pg_temp.mail(pg_temp.key('Work'),'c@x.com',true,'Cat here') x) and pg_temp.why('Work') like '%login address%');
select pg_temp.t('team: an unknown or old address is refused', pg_temp.mail('000000000000','a@x.com',true,'x')->>'refused' like '%no board%' and pg_temp.mail(current_setting('x.key'),'a@x.com',true,'x')->>'refused' like '%no board%');
select pg_temp.t('private: only its one person, not even the owner', pg_temp.mail(pg_temp.key('Mine'),'a@x.com',true,'Peek') ? 'refused' and pg_temp.mail(pg_temp.key('Mine'),'b@x.com',true,'My own') ? 'ticket' and (select t.created_by=pg_temp.id(2) from pg_temp.tk('My own') t));
select pg_temp.mail(pg_temp.key('Work'),'a@x.com',true,'Once','x','<m1>') \g /dev/null
select pg_temp.t('the same email twice makes one ticket', pg_temp.mail(pg_temp.key('Work'),'a@x.com',true,'Once','x','<m1>')='{"again":true}' and pg_temp.num($$select count(*) from tickets where title='Once'$$)=1);

-- anyone
reset role; insert into slack_connections(team_id,url,channel,workspace,tell_new) select team_id,'https://hooks.slack.com/services/A/B/C','#x','X',true from boards where name='Work';
set role authenticated; select pg_temp.as_(2), set_board_email(pg_temp.board('Work'),true,true) \g /dev/null
select set_board_email(pg_temp.board('Mine'),true,true), set_config('request.jwt.claim.sub','',false) \g /dev/null
set role service_role;
select pg_temp.mail(pg_temp.key('Work'),'sam@shop.com',true,'Broken sink','It drips') \g /dev/null
select pg_temp.t('anyone: a stranger''s email becomes a ticket that says who sent it', (select t.created_by is null and t.description='It drips' and t.emailed_by='Sam Jones (sam@shop.com)' and t.status='todo' from pg_temp.tk('Broken sink') t));
select pg_temp.t('anyone: Slack hears about it, with their name', pg_temp.num($$select count(*) from slack_messages where kind='new' and actor_name='Sam Jones' and actor_id is null$$)=1);
select pg_temp.mail(pg_temp.key('Work'),'a@x.com',false,'Not really Ann') \g /dev/null
select pg_temp.t('anyone: someone pretending to be in the team is never shown as them', (select t.created_by is null and t.emailed_by='Sam Jones (a@x.com, not verified)' from pg_temp.tk('Not really Ann') t));
select pg_temp.mail(pg_temp.key('Work'),'a@x.com',true,'Really Ann') \g /dev/null
select pg_temp.t('anyone: the team still add tickets as themselves', (select t.created_by=pg_temp.id(1) and t.emailed_by='Ann' from pg_temp.tk('Really Ann') t));
select pg_temp.mail(pg_temp.key('Mine'),'sam@shop.com',true,'To Bo') \g /dev/null
select pg_temp.t('anyone: works for a private board, and Slack isn''t told', pg_temp.num($$select count(*) from tickets where title='To Bo'$$)=1 and pg_temp.num($$select count(*) from slack_messages m join tickets t on t.id=any(m.tickets) where t.title='To Bo'$$)=0);
select pg_temp.mail(pg_temp.key('Work'),'',false,'','',called=>'') \g /dev/null
select pg_temp.t('an email with nothing in it is still a ticket', (select t.description='' and t.emailed_by='Someone (no address)' from pg_temp.tk('Email with no subject') t));
select pg_temp.mail(pg_temp.key('Work'),'long@shop.com',true,repeat('s',300),repeat('w',9000),files=>'[{"name":"a.txt","size":5}]') \g /dev/null
select pg_temp.t('long emails are cut short', (select char_length(t.title)=140 and char_length(t.description)<=3500 and t.description like '%w…' from pg_temp.tk(repeat('s',139)||'…') t));
set role authenticated; select pg_temp.as_(1) \g /dev/null
select pg_temp.t('refusals: the team sees why, and when', (select (x->>'refused_at') is not null from board_email(pg_temp.board('Work')) x));
select pg_temp.t('who sent it: nobody can change it, or make it up', pg_temp.says($$update tickets set emailed_by='x'$$,'permission denied') and pg_temp.says($$insert into tickets(board_id,title,emailed_by) select id,'x','y' from boards limit 1$$,'permission denied'));
select pg_temp.t('who sent it: search finds them by name or address', (select count(*)=1 from search_tickets('jones sink')) and (select count(*)=1 from search_tickets('sam@shop.com drips')));
select pg_temp.t('nobody logged in can use the way in for strangers', pg_temp.says($q$do $x$ begin perform set_config('kanbarn.emailed_to',(select id from boards where name='Work')::text,true); perform set_config('request.jwt.claim.sub','33333333-3333-3333-3333-333333333333',true); insert into tickets(board_id,title) values (current_setting('kanbarn.emailed_to')::uuid,'x'); end $x$ $q$,'Board not found'));
select set_config('request.jwt.claim.sub','',false) \g /dev/null
set role service_role;

-- files
select set_config('x.out', pg_temp.mail(pg_temp.key('Work'),'sam@shop.com',true,'With files',files=>'[{"name":"a.png","size":5},{"name":"big.zip","size":99999999},{"name":"b/ad","size":5},{"name":"c.pdf","size":7}]')::text, false) \g /dev/null
select pg_temp.t('files: each gets a place, and those that can''t be added are listed', (select jsonb_array_length(x->'files')=2 and x->'missed'='["big.zip","b/ad"]' and x#>>'{files,1,n}'='3' from (select current_setting('x.out')::jsonb x) q));
select pg_temp.t('files: hidden until they''ve arrived', pg_temp.num($$select count(*) from ticket_attachments a where a.ready$$)=0);
insert into storage.objects(bucket_id,name,metadata) select 'attachments', current_setting('x.out')::jsonb#>>'{files,0,path}', '{"size":6}';
select finish_email_files((current_setting('x.out')::jsonb->>'ticket')::uuid, array['big.zip','b/ad','c.pdf']) \g /dev/null
select pg_temp.t('files: shown once stored, with the real size and who sent it', pg_temp.num($$select count(*) from ticket_attachments a join tickets t on t.id=a.ticket_id where t.title='With files' and a.ready and a.size=6 and a.name='a.png' and a.uploaded_by is null and a.uploader_name='Sam Jones'$$)=1);
select pg_temp.t('files: the description lists the rest', (select t.description=E'Hello\n\nFiles that couldn''t be added: big.zip, b/ad, c.pdf' from pg_temp.tk('With files') t));
select set_config('x.out', pg_temp.mail(pg_temp.key('Mine'),'b@x.com',true,'Private file',files=>'[{"name":"a.png","size":5}]')::text, false) \g /dev/null
reset role; select pg_temp.t('files: those on a private board stay private', (select count(*)=1 from private_files where user_id=pg_temp.id(2) and path=current_setting('x.out')::jsonb#>>'{files,0,path}'));
set role service_role;
select pg_temp.t('files: ten from one email at most', (select jsonb_array_length(x->'files')=10 and jsonb_array_length(x->'missed')=2 from pg_temp.mail(pg_temp.key('Work'),'sam@shop.com',true,'Twelve',files=>(select jsonb_agg(jsonb_build_object('name',n||'.txt','size',1)) from generate_series(1,12) n)) x));
select pg_temp.t('files: a member''s are theirs', pg_temp.mail(pg_temp.key('Work'),'a@x.com',true,'Ann''s file',files=>'[{"name":"a.txt","size":1}]') ? 'ticket' and pg_temp.num($$select count(*) from ticket_attachments a join tickets t on t.id=a.ticket_id where t.title='Ann''s file' and a.uploaded_by=pg_temp.id(1)$$)=1);

-- limits, and boards that can't be changed
reset role; insert into emailed_tickets(team_id,board_id,sender,message_id) select team_id,id,'keen@shop.com',n::text from boards, generate_series(1,50) n where name='Work'; set role service_role;
select pg_temp.t('limits: 50 a day from one address', pg_temp.mail(pg_temp.key('Work'),'keen@shop.com',true,'x')->>'refused' like '%50 emails%' and pg_temp.mail(pg_temp.key('Work'),'other@shop.com',true,'x') ? 'ticket');
reset role; insert into emailed_tickets(team_id,board_id,sender,message_id) select team_id,id,'s'||n,n::text from boards, generate_series(1,200) n where name='Work'; set role service_role;
select pg_temp.t('limits: 200 a day for one team', pg_temp.mail(pg_temp.key('Work'),'new@shop.com',true,'x')->>'refused' like '%any more emails today%');
reset role; delete from emailed_tickets; update teams set suspended_at=now() where name='Acme'; set role service_role;
select pg_temp.t('suspended: nothing is added, from the team or anyone else', pg_temp.mail(pg_temp.key('Work'),'a@x.com',true,'x') ? 'refused' and pg_temp.mail(pg_temp.key('Work'),'sam@shop.com',true,'x') ? 'refused');
reset role; update teams set suspended_at=null; insert into banned_people(user_id) select pg_temp.id(2); set role service_role;
select pg_temp.t('banned: refused, even where anyone can write', pg_temp.mail(pg_temp.key('Work'),'b@x.com',true,'From banned') ? 'refused' and pg_temp.num($$select count(*) from tickets where title='From banned'$$)=0);
reset role; delete from banned_people; update boards set deleted_at=now() where name='Work'; set role service_role;
select pg_temp.t('in the bin: nothing is added', pg_temp.mail(pg_temp.key('Work'),'a@x.com',true,'x') ? 'refused' and pg_temp.mail(pg_temp.key('Work'),'sam@shop.com',true,'x') ? 'refused');
reset role; update boards set deleted_at=null where name='Work'; update app_settings set billing_enabled=true; set role service_role;
select pg_temp.t('free plan: a board that can only be read takes nothing', pg_temp.mail(pg_temp.key('Mine'),'sam@shop.com',true,'x') ? 'refused' and pg_temp.mail(pg_temp.key('Work'),'sam@shop.com',true,'x') ? 'ticket');
reset role; update app_settings set billing_enabled=false; alter table tickets disable trigger user; insert into tickets(board_id,team_id,num,title) select id,team_id,10000+n,'full' from boards, generate_series(1,5000) n where name='Work'; alter table tickets enable trigger user; set role service_role;
select pg_temp.t('full: the sender hears little, and the team hears why', pg_temp.mail(pg_temp.key('Work'),'sam@shop.com',true,'x')->>'refused' not like '%5,000%' and pg_temp.why('Work') like '%5,000 tickets%');
reset role; delete from boards where name='Work'; select pg_temp.t('deleting a board takes its address, not the count', (select count(*)=1 from board_emails) and (select count(*)>0 from emailed_tickets));

select case when ok then 'PASS ' else 'FAIL ' end || name from r order by n;
select count(*) filter (where ok) || ' passed, ' || count(*) filter (where not ok) || ' failed' from r;
