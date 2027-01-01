\set ON_ERROR_STOP off
-- Epics, tickets and sub-tasks. Ann owns Acme, Bo is in it, and Cy has another team.
insert into auth.users (id,email) values ('11111111-1111-1111-1111-111111111111','ann@x.com'),('22222222-2222-2222-2222-222222222222','bo@x.com'),('33333333-3333-3333-3333-333333333333','cy@x.com');
create temp table r(n serial, name text, ok boolean);
grant all on r, r_n_seq to authenticated, anon;
create function pg_temp.t(name text, ok boolean) returns void language sql as $$ insert into r(name,ok) values (name, coalesce(ok,false)) $$;
create function pg_temp.says(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm like '%'||want||'%'; end $$;
create function pg_temp.as_(who int) returns void language sql as $$ select set_config('request.jwt.claim.sub', repeat(who::text,8)||'-'||repeat(who::text,4)||'-'||repeat(who::text,4)||'-'||repeat(who::text,4)||'-'||repeat(who::text,12), false) $$;
create function pg_temp.b(k text) returns uuid language sql as $$ select id from boards where name=k $$;
create function pg_temp.k(k text) returns uuid language sql as $$ select id from tickets where title=k $$;
-- How many belong to one, and how many of those are finished, such as 2/1
create function pg_temp.p(k text) returns text language sql as $$ select parts||'/'||parts_done from tickets where title=k $$;
grant execute on all functions in schema pg_temp to authenticated, anon;

set role authenticated; select pg_temp.as_(3) \g /dev/null
select create_team('Other','Cy') \g /dev/null
insert into boards(name) values ('Cy board');
insert into tickets(board_id,title,epic) values (pg_temp.b('Cy board'),'Cy epic',true);
select set_config('test.cy', pg_temp.k('Cy epic')::text, false) \g /dev/null
select pg_temp.as_(1) \g /dev/null
select create_team('Acme','Ann') \g /dev/null
select add_invite('bo@x.com') \g /dev/null
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites()),'Bo') \g /dev/null
select pg_temp.as_(1) \g /dev/null
insert into boards(name) values ('Shop'),('Site');

-- Epics
insert into tickets(board_id,title,epic,colour,status) values (pg_temp.b('Shop'),'Launch',true,'teal','doing');
insert into tickets(board_id,title,epic,status) values (pg_temp.b('Shop'),'Later',true,'backlog');
select pg_temp.t('an epic is in no column, and is open', (select bool_and(column_id is null and status='todo') from tickets where epic and board_id=pg_temp.b('Shop')));
select pg_temp.t('an epic keeps its colour', (select colour from tickets where title='Launch')='teal');
select pg_temp.t('a colour must be one of ours', pg_temp.says($$update tickets set colour='beige' where title='Launch'$$,'check constraint'));
insert into tickets(board_id,title,parent_id) values (pg_temp.b('Shop'),'Till',pg_temp.k('Launch')),(pg_temp.b('Shop'),'Signs',pg_temp.k('Launch'));
select pg_temp.t('tickets go in an epic, which counts them', pg_temp.p('Launch')='2/0');
update tickets set column_id=(select id from board_columns where board_id=pg_temp.b('Shop') and name='Done') where title='Signs';
select pg_temp.t('finishing one is counted', pg_temp.p('Launch')='2/1');
update tickets set column_id=(select id from board_columns where board_id=pg_temp.b('Shop') and name='To do') where title='Launch';
select pg_temp.t('an epic can''t be put in a column', (select column_id is null and status='todo' from tickets where title='Launch'));

-- Sub-tasks
insert into tickets(board_id,title,parent_id) values (pg_temp.b('Shop'),'Buy till',pg_temp.k('Till')),(pg_temp.b('Shop'),'Test till',pg_temp.k('Till'));
select pg_temp.t('sub-tasks are counted on their ticket, not the epic', pg_temp.p('Till')='2/0' and pg_temp.p('Launch')='2/1');
select pg_temp.t('a sub-task can''t have its own', pg_temp.says($$insert into tickets(board_id,title,parent_id) values (pg_temp.b('Shop'),'Too deep',pg_temp.k('Buy till'))$$,'can''t have sub-tasks'));
insert into tickets(board_id,title) values (pg_temp.b('Shop'),'Loose');
select pg_temp.t('a ticket with sub-tasks can''t become one', pg_temp.says($$update tickets set parent_id=pg_temp.k('Loose') where title='Till'$$,'can''t have sub-tasks'));
select pg_temp.t('but it can move to another epic', not pg_temp.says($$update tickets set parent_id=pg_temp.k('Later') where title='Till'$$,'') and pg_temp.p('Launch')='1/1' and pg_temp.p('Later')='1/0');
select pg_temp.t('an epic can''t belong to anything', pg_temp.says($$update tickets set parent_id=pg_temp.k('Loose') where title='Later'$$,'can''t be part') and pg_temp.says($$insert into tickets(board_id,title,epic,parent_id) values (pg_temp.b('Shop'),'x',true,pg_temp.k('Later'))$$,'can''t be part'));
select pg_temp.t('a ticket can''t be part of itself', pg_temp.says($$update tickets set parent_id=id where title='Loose'$$,'isn''t on this board'));
insert into tickets(board_id,title) values (pg_temp.b('Site'),'Elsewhere');
select pg_temp.t('both must be on the same board', pg_temp.says($$update tickets set parent_id=pg_temp.k('Launch') where title='Elsewhere'$$,'isn''t on this board'));
select pg_temp.t('and another team''s can''t be used', pg_temp.says(format('update tickets set parent_id=%L where title=''Loose''',current_setting('test.cy')),'isn''t on this board'));
update tickets set epic=false where title='Later';
select pg_temp.t('an epic stays one', (select epic from tickets where title='Later'));
update tickets set status='done' where title in ('Buy till','Test till');
select pg_temp.t('finishing several together is counted once each', pg_temp.p('Till')='2/2');
update tickets set status='done', archived=true where title='Buy till';
select pg_temp.t('archived ones still count', pg_temp.p('Till')='2/2');
select pg_temp.t('the website can''t write the totals', pg_temp.says($$update tickets set parts=9 where title='Till'$$,'permission denied'));

-- What's shown about a board
select pg_temp.t('epics aren''t counted with a board''s tickets', (select total=4 and todo=2 and done=2 and epics=2 and archived=1 from my_boards() where name='Shop'));
select pg_temp.t('a search finds epics and says so', (select epic and column_name is null from search_tickets('Launch')) and not (select epic from search_tickets('Loose')));

-- Opening it again after a change
select set_config('test.at', (select updated_at from tickets where title='Till')::text, false) \g /dev/null
update tickets set status='todo' where title='Test till';
select pg_temp.t('a change to a sub-task marks its ticket as changed', (select updated_at > current_setting('test.at')::timestamptz from tickets where title='Till') and pg_temp.p('Till')='2/1');

-- Finishing an epic
select pg_temp.as_(2) \g /dev/null
update tickets set status='done' where title='Later';
select pg_temp.as_(1) \g /dev/null
select pg_temp.t('an epic can be finished with work still open', (select status from tickets where title='Later')='done');
select pg_temp.t('its history says so', (select was||'>'||became from ticket_history where ticket_id=pg_temp.k('Later'))='Open>Finished');
reset role;
select pg_temp.t('and whoever made it is emailed', (select count(*) from notifications where kind='finished' and ticket_id=pg_temp.k('Later'))=1);
set role authenticated;

-- Copying
select duplicate_ticket(pg_temp.k('Test till')) \g /dev/null
select pg_temp.t('a copy of a sub-task stays with its ticket', (select parent_id from tickets where title='Test till (copy)')=pg_temp.k('Till') and pg_temp.p('Till')='3/1');
select duplicate_ticket(pg_temp.k('Launch')) \g /dev/null
select pg_temp.t('a copy of an epic is an empty one', (select epic and colour='teal' and parts=0 from tickets where title='Launch (copy)'));

-- Deleting
delete from tickets where title='Test till (copy)';
select pg_temp.t('deleting a sub-task is counted', pg_temp.p('Till')='2/1');
delete from tickets where title='Later';
select pg_temp.t('deleting an epic keeps its tickets', (select parent_id is null and parts=2 from tickets where title='Till'));
delete from tickets where title='Till';
select pg_temp.t('deleting a ticket keeps its sub-tasks', (select count(*) from tickets where title in ('Buy till','Test till') and parent_id is null)=2);

-- Importing
insert into boards(name) values ('New');
select import_tickets(pg_temp.b('New'), '[{"title":"E","status":"backlog","priority":"Low","epic":true,"colour":"red"},{"title":"S","status":"todo","priority":"Low"},{"title":"T","status":"todo","priority":"Low"},{"title":"Old epic","status":"done","priority":"Low"},{"title":"U","status":"done","priority":"Low"}]') \g /dev/null
select pg_temp.t('an import can bring epics', (select epic and colour='red' and column_id is null from tickets where title='E'));
select pg_temp.t('links go in whatever order they come', link_tickets(pg_temp.b('New'), jsonb_build_array(
  jsonb_build_object('ticket',pg_temp.k('T'),'parent',pg_temp.k('S')), jsonb_build_object('ticket',pg_temp.k('S'),'parent',pg_temp.k('E')),
  jsonb_build_object('ticket',pg_temp.k('U'),'parent',pg_temp.k('Old epic')), jsonb_build_object('ticket',pg_temp.k('Old epic'),'epic',true)))=4);
select pg_temp.t('a ticket imported before becomes an epic', (select epic and status='done' and column_id is null from tickets where title='Old epic') and pg_temp.p('Old epic')='1/1');
select pg_temp.t('all three levels are joined up', pg_temp.p('E')='1/0' and pg_temp.p('S')='1/0');
select pg_temp.t('linking again changes nothing', link_tickets(pg_temp.b('New'), jsonb_build_array(jsonb_build_object('ticket',pg_temp.k('T'),'parent',pg_temp.k('S')), jsonb_build_object('ticket',pg_temp.k('S'),'parent',pg_temp.k('Old epic')), jsonb_build_object('ticket',pg_temp.k('E'),'epic',true)))=0
  and (select parent_id from tickets where title='S')=pg_temp.k('E'));
insert into tickets(board_id,title) values (pg_temp.b('New'),'V'),(pg_temp.b('New'),'W');
select pg_temp.t('one that won''t fit is skipped, and the rest go on', link_tickets(pg_temp.b('New'), jsonb_build_array(jsonb_build_object('ticket',pg_temp.k('V'),'parent',pg_temp.k('T')), jsonb_build_object('ticket',pg_temp.k('W'),'parent',pg_temp.k('S'))))=1
  and (select parent_id from tickets where title='V') is null and pg_temp.p('S')='2/0');
select pg_temp.t('at most 200 at a time', pg_temp.says(format('select link_tickets(%L, (select jsonb_agg(1) from generate_series(1,201)))',pg_temp.b('New')),'Up to 200'));
select set_config('test.items', jsonb_build_array(jsonb_build_object('ticket',pg_temp.k('V'),'epic',true))::text, false), set_config('test.new', pg_temp.b('New')::text, false) \g /dev/null
select pg_temp.as_(3) \g /dev/null
select pg_temp.t('another team can''t link anything', link_tickets(current_setting('test.new')::uuid, current_setting('test.items')::jsonb)=0);
select pg_temp.as_(1) \g /dev/null
select pg_temp.t('and nothing changed', not (select epic from tickets where title='V'));
select delete_board(pg_temp.b('New')) \g /dev/null
select pg_temp.t('a board with all three goes for good', not pg_temp.says(format('select purge_board(%L)', current_setting('test.new')),''));
reset role;
select pg_temp.t('with all of its tickets', not exists (select 1 from tickets where board_id=current_setting('test.new')::uuid));
set role anon;
select pg_temp.t('visitors can''t link tickets', pg_temp.says($$select link_tickets(gen_random_uuid(),'[]')$$,'permission denied'));
reset role;
select case when ok then 'PASS  ' else 'FAIL  ' end || name from r order by n;
