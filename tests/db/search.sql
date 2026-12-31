\set ON_ERROR_STOP off
-- Searching every board. Ann owns Acme, Bo is in it with a private board, and Cy has another team.
insert into auth.users (id,email) values ('11111111-1111-1111-1111-111111111111','ann@x.com'),('22222222-2222-2222-2222-222222222222','bo@x.com'),('33333333-3333-3333-3333-333333333333','cy@x.com');
create temp table r(n serial, name text, ok boolean);
grant all on r, r_n_seq to authenticated, anon;
create function pg_temp.t(name text, ok boolean) returns void language sql as $$ insert into r(name,ok) values (name, coalesce(ok,false)) $$;
create function pg_temp.says(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm like '%'||want||'%'; end $$;
create function pg_temp.as_(who int) returns void language sql as $$ select set_config('request.jwt.claim.sub', repeat(who::text,8)||'-'||repeat(who::text,4)||'-'||repeat(who::text,4)||'-'||repeat(who::text,4)||'-'||repeat(who::text,12), false) $$;
create function pg_temp.b(k text) returns uuid language sql as $$ select id from boards where name=k $$;
-- The titles found, in order
create function pg_temp.f(words text) returns text language sql as $$ select coalesce(string_agg(title, ',' order by n),'') from (select title, row_number() over () n from search_tickets(words)) x $$;
grant execute on all functions in schema pg_temp to authenticated, anon;

set role authenticated; select pg_temp.as_(3) \g /dev/null
select create_team('Other','Cy') \g /dev/null
insert into boards(name) values ('Cy board');
insert into tickets(board_id,title) values (pg_temp.b('Cy board'),'Paint the moon');
select pg_temp.as_(1) \g /dev/null
select create_team('Acme','Ann') \g /dev/null
select add_invite('bo@x.com') \g /dev/null
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites()),'Bo') \g /dev/null
insert into boards(name,private_to) values ('Secret',auth.uid());
insert into tickets(board_id,title) values (pg_temp.b('Secret'),'Paint my room');
select pg_temp.as_(1) \g /dev/null
insert into boards(name) values ('Shop'),('Site'),('Old');
insert into tickets(board_id,title,description,status) values (pg_temp.b('Shop'),'Paint the hall','Two coats, 100% cover','todo');
insert into tickets(board_id,title,description,status) values (pg_temp.b('Shop'),'Order signs','Ask about **PAINT** prices','backlog');
insert into tickets(board_id,title,status,assignee_id) values (pg_temp.b('Site'),'New page','doing','22222222-2222-2222-2222-222222222222');
insert into tickets(board_id,title,description) values (pg_temp.b('Site'),'Follow up','See 1 and part_two');
insert into tickets(board_id,title) values (pg_temp.b('Old'),'Paint the shed');
insert into labels(board_id,name) values (pg_temp.b('Site'),'Client A');
update tickets set label_ids=array[(select id from labels)] where title='Follow up';

select pg_temp.t('finds words in titles and descriptions on every board, any case', (select count(*)=3 and min(total)=3 from search_tickets('pAiNt')));
select pg_temp.t('titles come before descriptions', pg_temp.f('paint') like '%,Order signs');
select pg_temp.t('every word is needed, in any order and part of the ticket', pg_temp.f('hall coats')='Paint the hall' and pg_temp.f('coats  hall ')='Paint the hall' and pg_temp.f('hall signs')='');
select pg_temp.t('finds a person and a label', pg_temp.f('bo page')='New page' and pg_temp.f('client')='Follow up');
select pg_temp.t('a number finds that ticket on each board, before any that only mention it', (select array_agg(num order by n)='{1,1,1,2}' from (select num, row_number() over () n from search_tickets('1')) x));
select pg_temp.t('every way of writing a number works', (select bool_and((select count(*)=2 and bool_and(num=2) from search_tickets(w))) from unnest(array['TKT-002','tkt-2','TKT 2','tkt002','#2','002','2']) w));
select pg_temp.t('a number and a word narrow each other down', pg_temp.f('TKT 2 signs')='Order signs' and pg_temp.f('1 hall')='Paint the hall');
select pg_temp.t('signs with a meaning in a pattern are only signs', pg_temp.f('%')='Paint the hall' and pg_temp.f('_')='Follow up' and pg_temp.f('\')='' and pg_temp.f('.*')='' and pg_temp.f('''')='');
select pg_temp.t('nothing asked finds nothing', pg_temp.f('')='' and pg_temp.f('   ')='' and pg_temp.f(null)='');
select pg_temp.t('huge numbers and long searches are fine', pg_temp.f('99999999999999999999')='' and pg_temp.f(repeat('zq ',5000))='');
select pg_temp.t('says where each one is', (select column_name='In progress' and status='doing' and board_id=pg_temp.b('Site') from search_tickets('page')) and (select column_name is null and status='backlog' from search_tickets('signs')));
update tickets set status='done' where title='Paint the hall';
update tickets set archived=true where title='Paint the hall';
select pg_temp.t('archived tickets are found, and say so', (select archived from search_tickets('hall')));

-- What must stay hidden
select pg_temp.t('not on someone else''s private board, even for the owner', pg_temp.f('room')='');
select pg_temp.t('not in another team', pg_temp.f('moon')='');
select delete_board(pg_temp.b('Old')) \g /dev/null
select pg_temp.t('not in the bin', pg_temp.f('shed')='' and (select min(total)=2 from search_tickets('paint')));
select restore_board((select id from my_bin())) \g /dev/null
select pg_temp.t('found again once it''s put back', pg_temp.f('shed')='Paint the shed');
select pg_temp.as_(2) \g /dev/null
select pg_temp.t('someone finds what''s on their own private board', pg_temp.f('room')='Paint my room');
select delete_board(pg_temp.b('Secret')) \g /dev/null
select pg_temp.t('but not once it''s in the bin', pg_temp.f('room')='');
select pg_temp.as_(1) \g /dev/null
select import_tickets(pg_temp.b('Old'), (select jsonb_agg(jsonb_build_object('title','Many '||g,'status','todo','priority','Low')) from generate_series(1,100) g)) \g /dev/null
insert into tickets(board_id,title) values (pg_temp.b('Old'),'Many more');
select pg_temp.t('gives 100 at most, and says how many there are', (select count(*)=100 and min(total)=101 from search_tickets('many')));
reset role; insert into banned_people(user_id) values ('11111111-1111-1111-1111-111111111111'); set role authenticated;
select pg_temp.t('a banned person finds nothing', pg_temp.f('paint')='');
set role anon;
select pg_temp.t('nobody logged out can search', pg_temp.says($q$select * from search_tickets('paint')$q$,'permission denied'));
reset role;
select case when ok then 'PASS ' else 'FAIL ' end || name from r order by n;
