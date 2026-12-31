-- Slack: who can see and change the connection, what's sent and what isn't. Run it like
-- security.sql, on a fresh database. Every line should say PASS.
\set ON_ERROR_STOP off
insert into auth.users (id,email,email_confirmed_at) values
 ('11111111-1111-1111-1111-111111111111','a@x.com',now()),('22222222-2222-2222-2222-222222222222','b@x.com',now()),('33333333-3333-3333-3333-333333333333','c@x.com',now());
create temp table r(n serial, name text, ok boolean);
create function pg_temp.t(name text, ok boolean) returns void language sql security definer as $$ insert into r(name,ok) values (name, coalesce(ok,false)) $$;
grant all on r, r_n_seq to public;
create function pg_temp.says(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm like '%'||want||'%'; end $$;
-- What's waiting, as "kind whom number-of-tickets", oldest first.
create function pg_temp.waiting(team_name text) returns text language sql security definer as $$
  select coalesce(string_agg(trim(m.kind||' '||m.whom)||' '||cardinality(m.tickets), ', ' order by m.created_at, m.kind, m.whom), '') from slack_messages m join teams t on t.id=m.team_id where t.name=team_name and m.sent_at is null $$;
create function pg_temp.clear() returns void language sql security definer as $$ delete from slack_messages $$;
create function pg_temp.team(n text) returns uuid language sql security definer as $$ select id from teams where name=n $$;
-- Changes a table directly, as the database's owner.
create function pg_temp.sys(sql text) returns void language plpgsql security definer as $$ begin execute sql; end $$;
create function pg_temp.save(n text, code text) returns void language sql security definer as $$ select save_slack(pg_temp.team(n), 'https://hooks.slack.com/services/T1/B1/'||code, '#'||lower(n), n||' Slack', 'https://x.slack.com/services/B1') $$;
grant execute on all functions in schema pg_temp to public;

set role authenticated; set request.jwt.claim.sub='33333333-3333-3333-3333-333333333333';
select create_team('Rivals','Cat') \g /dev/null
insert into boards(name) values ('Theirs');
set request.jwt.claim.sub='11111111-1111-1111-1111-111111111111';
select create_team('Acme','Ann') \g /dev/null
insert into boards(name) values ('Work'); select add_invite('b@x.com') \g /dev/null
set request.jwt.claim.sub='22222222-2222-2222-2222-222222222222';
select accept_invite((select id from my_invites()),'Bo') \g /dev/null

-- before it's connected
insert into tickets(board_id,title,status) select id,'early','done' from boards;
select pg_temp.t('not connected: nothing is queued', (select pg_temp.waiting('Acme'))='' and my_slack()='{"connected": false}' and not (my_access()->>'slack')::boolean);
select pg_temp.t('the tables are closed to the website', pg_temp.says('select * from slack_connections','permission denied') and pg_temp.says('select * from slack_codes','permission denied') and pg_temp.says('select * from slack_messages','permission denied')
  and pg_temp.says('delete from slack_connections','permission denied') and pg_temp.says($q$update slack_messages set sent_at=null$q$,'permission denied'));
select pg_temp.t('so are the server''s functions', bool_and(pg_temp.says('select '||f,'permission denied'))) from unnest(array[$q$new_slack_code(auth.uid(),pg_temp.team('Acme'))$q$,$q$use_slack_code(auth.uid(),'x')$q$,$q$save_slack(pg_temp.team('Acme'),'','','','')$q$,
  $q$test_slack(pg_temp.team('Acme'))$q$,$q$claim_slack(array[pg_temp.team('Acme')])$q$,$q$retry_slack(pg_temp.team('Acme'),'','{}',1)$q$,$q$stop_slack(pg_temp.team('Acme'),'','removed')$q$,$q$drop_slack_messages(pg_temp.team('Acme'))$q$,$q$queue_slack(pg_temp.team('Acme'),'done','','{}')$q$]) f;

-- one-time codes
set role service_role;
create temp table c as select new_slack_code('11111111-1111-1111-1111-111111111111',pg_temp.team('Acme')) as code;
select pg_temp.t('codes: long, and not for anyone else', (select length(code)=70 and code like 'slack-%' from c) and use_slack_code('33333333-3333-3333-3333-333333333333',(select code from c)) is null and use_slack_code('11111111-1111-1111-1111-111111111111','slack-wrong') is null);
select pg_temp.t('codes: the owner''s gives their team', use_slack_code('11111111-1111-1111-1111-111111111111',(select code from c))=pg_temp.team('Acme'));
select pg_temp.t('codes: work once', use_slack_code('11111111-1111-1111-1111-111111111111',(select code from c)) is null);
update c set code=new_slack_code('11111111-1111-1111-1111-111111111111',pg_temp.team('Acme'));
select pg_temp.sys($q$update slack_codes set created_at=now()-interval '11 minutes'$q$) \g /dev/null
select pg_temp.t('codes: end after 10 minutes', use_slack_code('11111111-1111-1111-1111-111111111111',(select code from c)) is null);
update c set code=new_slack_code('22222222-2222-2222-2222-222222222222',pg_temp.team('Acme'));
select pg_temp.t('codes: no good to someone who isn''t the owner', use_slack_code('22222222-2222-2222-2222-222222222222',(select code from c)) is null);

-- only real Slack addresses can be stored
reset role;
select pg_temp.t('address: only Slack''s own', bool_and(pg_temp.says(format('insert into slack_connections(team_id,url,channel,workspace) values (%L,%L,%L,%L)',pg_temp.team('Acme'),u,'#c','w'),'slack_connections_url_check')))
  from unnest(array['http://hooks.slack.com/services/T/B/x','https://hooks.slack.com.bad.test/services/T/B/x','https://bad.test/services/T/B/x','https://hooks.slack.com@bad.test/services/T/B/x','https://hooks.slack.com/services/T/B/x?y','https://hooks.slack.com/services/../x/y',E'https://hooks.slack.com/services/T/B/x\nhttps://bad.test','']) u;
select pg_temp.t('address: nor an odd settings link', pg_temp.says(format('insert into slack_connections(team_id,url,channel,workspace,settings_url) values (%L,%L,%L,%L,%L)',pg_temp.team('Acme'),'https://hooks.slack.com/services/T/B/x','#c','w','javascript:alert(1)'),'settings_url_check'));
set role service_role; select pg_temp.save('Acme','one') \g /dev/null
set role authenticated; set request.jwt.claim.sub='11111111-1111-1111-1111-111111111111';
select pg_temp.t('owner sees the channel and choices, never the address', my_slack()->>'channel'='#acme' and (my_slack()->>'connected')::boolean and (my_slack()->>'done')::boolean and not (my_slack()->>'new')::boolean and my_slack()::text not like '%hooks.slack%' and (my_access()->>'slack')::boolean and my_access()::text not like '%hooks%');
set request.jwt.claim.sub='22222222-2222-2222-2222-222222222222';
select pg_temp.t('members see where updates go and nothing else', (select array_agg(k order by k) from jsonb_object_keys(my_slack()) k)=array['channel','connected','workspace']);
select pg_temp.t('members can''t change or disconnect it', pg_temp.says('select set_slack(true,true,true,true)','Only the team owner') and pg_temp.says('select disconnect_slack()','Only the team owner'));
set request.jwt.claim.sub='33333333-3333-3333-3333-333333333333';
select pg_temp.t('other teams see nothing', my_slack()='{"connected": false}' and not (my_access()->>'slack')::boolean);

-- what's sent
set request.jwt.claim.sub='11111111-1111-1111-1111-111111111111';
insert into tickets(board_id,title) select id,'t'||i from boards, generate_series(1,6) i;
select pg_temp.t('new tickets aren''t sent unless asked', (select pg_temp.waiting('Acme'))='');
update tickets set assignee_id='22222222-2222-2222-2222-222222222222' where title='t1'; update tickets set assignee_id=auth.uid() where title='t2';
select pg_temp.t('giving and taking a ticket', (select pg_temp.waiting('Acme')) in ('assigned 1, assigned Bo 1','assigned Bo 1, assigned 1')); select pg_temp.clear() \g /dev/null
insert into tickets(board_id,title,assignee_id) select id,'given','22222222-2222-2222-2222-222222222222' from boards;
select pg_temp.t('adding a ticket for someone counts as giving it', (select pg_temp.waiting('Acme'))='assigned Bo 1'); select pg_temp.clear() \g /dev/null
update tickets set status='done' where title in ('t1','t2','t3','t4');
select pg_temp.t('moving four at once to Done is one update', (select pg_temp.waiting('Acme'))='done 4');
update tickets set title=title||'!' where status='done'; update tickets set archived=true where title='t4!'; update tickets set status='doing' where title='t5'; update tickets set priority='High';
select pg_temp.t('other changes send nothing', (select pg_temp.waiting('Acme'))='done 4');
update tickets set status='todo' where title='t1!'; update tickets set status='done' where title='t1!';
select pg_temp.t('the same again within 10 minutes is skipped', (select pg_temp.waiting('Acme'))='done 4');
reset role; update slack_messages set created_at=now()-interval '11 minutes'; set role authenticated;
update tickets set status='todo' where title='t1!'; update tickets set status='done' where title='t1!';
select pg_temp.t('and sent after that', (select pg_temp.waiting('Acme'))='done 4, done 1'); select pg_temp.clear() \g /dev/null
insert into ticket_comments(ticket_id,body) select id,'secret words' from tickets where title='t5';
reset role; select pg_temp.t('a comment is sent without its words', pg_temp.waiting('Acme')='comment 1' and not exists(select 1 from slack_messages m where to_jsonb(m)::text like '%secret%')); select pg_temp.clear() \g /dev/null
set role authenticated;
select import_tickets((select id from boards),'[{"title":"imp","status":"done","priority":"Low","assignee_id":"22222222-2222-2222-2222-222222222222"}]') \g /dev/null
select import_comments((select id from boards),'Jira',(select jsonb_build_array(jsonb_build_object('ticket',id,'id','j1','by','Sam','at','2025-01-01','body','Old news')) from tickets where title='imp')) \g /dev/null
select pg_temp.t('an import sends nothing', (select count(*)=1 from ticket_comments where source='Jira') and (select pg_temp.waiting('Acme'))='');
select set_slack(false,false,false,true) \g /dev/null
insert into tickets(board_id,title,assignee_id) select id,'fresh','22222222-2222-2222-2222-222222222222' from boards; update tickets set status='done' where title='fresh'; insert into ticket_comments(ticket_id,body) select id,'x' from tickets where title='fresh';
select pg_temp.t('only the chosen kinds are sent', (select pg_temp.waiting('Acme'))='new 1' and (my_slack()->>'new')::boolean and not (my_slack()->>'done')::boolean);
select set_slack(true,true,true,false) \g /dev/null
set request.jwt.claim.sub='33333333-3333-3333-3333-333333333333'; insert into tickets(board_id,title) select id,'r1' from boards; update tickets set status='done';
select pg_temp.t('a team without Slack queues nothing, and other teams'' aren''t touched', (select pg_temp.waiting('Rivals'))='' and (select pg_temp.waiting('Acme'))='new 1'); select pg_temp.clear() \g /dev/null

-- claiming, trying again and stopping
set request.jwt.claim.sub='11111111-1111-1111-1111-111111111111'; update tickets set status='done' where title in ('t5','t6'); insert into ticket_comments(ticket_id,body) select id,'y' from tickets where title='given';
set role service_role; create temp table got as select * from claim_slack(array[pg_temp.team('Acme'),pg_temp.team('Rivals')]);
select pg_temp.t('claim: gives the address, people, tickets and board', (select count(*)=1 and bool_and(url like '%/one' and jsonb_array_length(items)=2) from got) and (select items @> '[{"kind":"done","actor":"Ann","tickets":[{"title":"t5","board":"Work"},{"title":"t6"}]}]' from got));
select pg_temp.t('claim: only once', not exists(select 1 from claim_slack(array[pg_temp.team('Acme')])));
select retry_slack(pg_temp.team('Acme'),'https://hooks.slack.com/services/T1/B1/other',(select array_agg((i->>'id')::uuid) from got, jsonb_array_elements(items) i),30) \g /dev/null
select pg_temp.t('retry: ignored once connected somewhere else', pg_temp.waiting('Acme')='');
select retry_slack(pg_temp.team('Acme'),(select url from got),(select array_agg((i->>'id')::uuid) from got, jsonb_array_elements(items) i),30) \g /dev/null
select pg_temp.t('retry: put back, but not before Slack said', pg_temp.waiting('Acme')<>'' and not exists(select 1 from claim_slack(array[pg_temp.team('Acme')])));
select pg_temp.sys($q$update slack_connections set wait_until=now()-interval '1 second'; update tickets set status='todo' where title='t5'; delete from tickets where title='given'$q$) \g /dev/null
select pg_temp.t('claim: then sent, without tickets reopened or deleted since', (select items @> '[{"kind":"done","tickets":[{"title":"t6"}]},{"kind":"comment","tickets":[]}]' and items::text not like '%t5%' from claim_slack(array[pg_temp.team('Acme')])));
select pg_temp.sys($q$update slack_messages set sent_at=null, created_at=now()-interval '25 hours'$q$) \g /dev/null
select pg_temp.t('claim: nothing over a day old', not exists(select 1 from claim_slack(array[pg_temp.team('Acme')])));
select pg_temp.sys($q$update slack_messages set created_at=now(); update teams set suspended_at=now() where name='Acme'$q$) \g /dev/null
select pg_temp.t('claim: nothing for a suspended team', not exists(select 1 from claim_slack(array[pg_temp.team('Acme')])));
set role authenticated; select pg_temp.t('a suspended team can''t change or disconnect it', pg_temp.says('select set_slack(true,true,true,true)','suspended') and pg_temp.says('select disconnect_slack()','suspended'));
set role service_role;
select pg_temp.sys($q$update teams set suspended_at=null; update boards set deleted_at=now() where name='Work'$q$) \g /dev/null
select pg_temp.t('claim: nothing about boards in the bin', (select items::text not like '%"title"%' from claim_slack(array[pg_temp.team('Acme')])));
select pg_temp.sys($q$update boards set deleted_at=null; update slack_messages set sent_at=null$q$) \g /dev/null
select stop_slack(pg_temp.team('Acme'),'https://hooks.slack.com/services/T1/B1/one','archived') \g /dev/null
reset role; select pg_temp.t('stop: the address is forgotten, and nothing is left waiting', (select url is null and problem='archived' from slack_connections) and pg_temp.waiting('Acme')='');
set role authenticated; select pg_temp.t('stop: the owner is told why', my_slack()->>'problem'='archived' and not (my_slack()->>'connected')::boolean and not (my_access()->>'slack')::boolean);
update tickets set status='done' where title='t5'; select pg_temp.t('stop: nothing more is queued', (select pg_temp.waiting('Acme'))='');
select set_slack(true,false,true,false) \g /dev/null
set role service_role; select pg_temp.save('Acme','two') \g /dev/null
set role authenticated; select pg_temp.t('reconnecting works, and keeps the choices', (my_slack()->>'connected')::boolean and my_slack()->>'problem' is null and not (my_slack()->>'comment')::boolean);

-- limits, and disconnecting
reset role; delete from slack_messages; insert into slack_messages(team_id,kind,actor_name) select pg_temp.team('Acme'),'done','x' from generate_series(1,199); set role authenticated;
insert into tickets(board_id,title) select id,'lim'||i from boards, generate_series(1,2) i; update tickets set status='done' where title='lim1'; update tickets set status='done' where title='lim2';
reset role; select pg_temp.t('limit: 200 a day, and the tickets are still saved', (select count(*) from slack_messages)=200 and (select count(*) from tickets where title like 'lim%' and status='done')=2);
delete from slack_messages where actor_name='x'; set role service_role;
select test_slack(pg_temp.team('Acme')) from generate_series(1,5) \g /dev/null
select pg_temp.t('limit: five test messages an hour', pg_temp.says($q$select test_slack(pg_temp.team('Acme'))$q$,'enough test messages'));
set role authenticated; select disconnect_slack() \g /dev/null
reset role; select pg_temp.t('disconnect: the address goes, nothing waits, and the count stays', not exists(select 1 from slack_connections) and pg_temp.waiting('Acme')='' and (select count(*) from slack_messages)=6 and not exists(select 1 from slack_messages where actor_name<>''));
set role service_role; select pg_temp.t('disconnect: no test messages either', pg_temp.says($q$select test_slack(pg_temp.team('Acme'))$q$,'isn''t connected'));
select pg_temp.save('Acme','three') \g /dev/null
reset role; delete from teams where name='Acme'; select pg_temp.t('deleting the team removes it all', not exists(select 1 from slack_connections) and not exists(select 1 from slack_messages));
select case when ok then 'PASS ' else 'FAIL ' end || name from r order by n;
