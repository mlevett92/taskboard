\set ON_ERROR_STOP off
-- Ticket codes. Ann owns Acme, Bo is in it with a private board, and Cy has another team.
insert into auth.users (id,email) values ('11111111-1111-1111-1111-111111111111','ann@x.com'),('22222222-2222-2222-2222-222222222222','bo@x.com'),('33333333-3333-3333-3333-333333333333','cy@x.com');
create temp table r(n serial, name text, ok boolean);
grant all on r, r_n_seq to authenticated, anon;
create function pg_temp.t(name text, ok boolean) returns void language sql as $$ insert into r(name,ok) values (name, coalesce(ok,false)) $$;
create function pg_temp.says(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm like '%'||want||'%'; end $$;
create function pg_temp.as_(who int) returns void language sql as $$ select set_config('request.jwt.claim.sub', repeat(who::text,8)||'-'||repeat(who::text,4)||'-'||repeat(who::text,4)||'-'||repeat(who::text,4)||'-'||repeat(who::text,12), false) $$;
create function pg_temp.b(k text) returns uuid language sql as $$ select id from boards where name=k $$;
create function pg_temp.c(k text) returns text language sql as $$ select code from boards where name=k $$;
create function pg_temp.f(words text) returns text language sql as $$ select coalesce(string_agg(title, ',' order by n),'') from (select title, row_number() over () n from search_tickets(words)) x $$;
grant execute on all functions in schema pg_temp to authenticated, anon;

select pg_temp.t('a name gives a code: '||name, code_from(name)=code) from (values ('Board Portal','BP'),('Marketing','MAR'),('HR','HR'),('X','X'),('R&D','RD'),('Tom''s big shed and garden','TBSA'),
  ('Ünder Étage','UE'),('Sprint 1','S1'),('2027 plan','PLA'),('  board   portal ','BP'),('🎉','TKT'),('Проект','TKT'),('2027','TKT'),('','TKT'),(repeat('a b ',40),'ABAB')) v(name,code);

set role authenticated; select pg_temp.as_(3) \g /dev/null
select create_team('Other','Cy') \g /dev/null
insert into boards(name) values ('Board Portal');
select pg_temp.as_(1) \g /dev/null
select create_team('Acme','Ann') \g /dev/null
select add_invite('bo@x.com') \g /dev/null
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites()),'Bo') \g /dev/null
insert into boards(name,private_to) values ('Quiet quest',auth.uid());
select pg_temp.as_(1) \g /dev/null
insert into boards(name) values ('Board Portal'),('Blog Posts');
insert into boards(name,code) values ('Chosen',' web ');
select pg_temp.t('another team can have the same code', pg_temp.c('Board Portal')='BP');
select pg_temp.t('a code that''s taken gets a number', pg_temp.c('Blog Posts')='BP2');
select pg_temp.t('someone can choose one, and it''s tidied', pg_temp.c('Chosen')='WEB');
insert into boards(name) values ('Quick quiz');
select pg_temp.t('one used by a hidden private board is passed over without an error', pg_temp.c('Quick quiz')='QQ2');
update boards set name='Client Portal' where name='Board Portal';
select pg_temp.t('renaming a board keeps its code', pg_temp.c('Client Portal')='BP');
update boards set code='cp' where name='Client Portal';
select pg_temp.t('it can be changed', pg_temp.c('Client Portal')='CP');
update boards set code='BP2' where name='Chosen';
select pg_temp.t('changing to one that''s taken gives the next', pg_temp.c('Chosen')='BP3');
update boards set code='BP3' where name='Chosen';
select pg_temp.t('saving its own again changes nothing', pg_temp.c('Chosen')='BP3');
update boards set code='' where name='Chosen';
select pg_temp.t('an empty one goes back to its name', pg_temp.c('Chosen')='CHO');
select pg_temp.t('refused: '||bad, pg_temp.says(format('update boards set code=%L where name=''Chosen''',bad),'up to 6 letters')) from unnest(array['1A','A-B','TOOLONG','É','A B','<B>']) bad;
update boards set code='ABCDEF' where name='Chosen'; insert into boards(name,code) values ('Long','ABCDEF');
select pg_temp.t('a long one makes room for its number', pg_temp.c('Long')='ABCDE2');
update boards set code='A99999' where name='Chosen'; insert into boards(name,code) values ('Nines','A99999');
select pg_temp.t('and so does a big number', pg_temp.c('Nines')='A2');
select pg_temp.t('my_boards gives it', (select code='CP' from my_boards() where name='Client Portal'));
select pg_temp.t('the functions behind it are closed to the website', pg_temp.says('select code_from(''x'')','permission denied') and pg_temp.says('select free_code(my_team(),''QQ'',gen_random_uuid())','permission denied'));

insert into tickets(board_id,title,description) values (pg_temp.b('Client Portal'),'One',''),(pg_temp.b('Client Portal'),'Two',''),(pg_temp.b('Blog Posts'),'Uno',''),(pg_temp.b('Blog Posts'),'Dos','');
select pg_temp.t('search: '||w||' is one ticket', pg_temp.f(w)='Two') from unnest(array['CP-2','cp-2','cp2','CP 2','cp-002','two cp-2','CP 2 two']) w;
select pg_temp.t('search: a code with a number in', pg_temp.f('BP2-1')='Uno' and pg_temp.f('bp2 1')='Uno' and pg_temp.f('bp21')='Uno');
select pg_temp.t('search: TKT-002 still finds that number on any board', (select count(*)=2 from search_tickets('TKT-002')) and (select count(*)=2 from search_tickets('#2')));
select pg_temp.t('search: a code alone isn''t a ticket', pg_temp.f('cp')='');
select delete_board(pg_temp.b('Blog Posts')) \g /dev/null
insert into boards(name,code) values ('New one','BP2');
select pg_temp.t('a board in the bin keeps its code', pg_temp.c('New one')='BP3');
reset role;
select restore_board(id) from boards where name='Blog Posts' \g /dev/null
select pg_temp.t('so it can always be put back', (select code='BP2' and deleted_at is null from boards where name='Blog Posts'));
update tickets set assignee_id='11111111-1111-1111-1111-111111111111', due_date=date '2027-03-03' where title='Two';
select pg_temp.t('reminders carry it', (select items->0->>'code'='CP' from claim_reminders('2027-03-02 08:00+00')));
set request.jwt.claim.sub = '';
select case when ok then 'PASS ' else 'FAIL ' end || name from r order by n;
