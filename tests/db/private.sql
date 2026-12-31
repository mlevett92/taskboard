\set ON_ERROR_STOP off
-- Private boards. Ann owns the team, Bo has a private board, Cy is another member, and Di joins later.
insert into auth.users (id,email) values ('11111111-1111-1111-1111-111111111111','ann@x.com'),('22222222-2222-2222-2222-222222222222','bo@x.com'),
 ('33333333-3333-3333-3333-333333333333','cy@x.com'),('44444444-4444-4444-4444-444444444444','di@x.com');
create temp table r(n serial, name text, ok boolean);
grant all on r, r_n_seq to authenticated, anon;
create function pg_temp.t(name text, ok boolean) returns void language sql as $$ insert into r(name,ok) values (name, coalesce(ok,false)) $$;
create function pg_temp.says(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm like '%'||want||'%'; end $$;
create function pg_temp.changed(sql text) returns int language plpgsql as $$ declare n int; begin execute sql; get diagnostics n = row_count; return n; end $$;
create function pg_temp.as_(who int) returns void language sql as $$ select set_config('request.jwt.claim.sub', repeat(who::text,8)||'-'||repeat(who::text,4)||'-'||repeat(who::text,4)||'-'||repeat(who::text,4)||'-'||repeat(who::text,12), false) $$;
create function pg_temp.v(k text) returns uuid language sql as $$ select current_setting('p.'||k)::uuid $$;
-- Everything someone could read about the private board, as a count.
create function pg_temp.seen() returns bigint language sql as $$
  select (select count(*) from boards where id=pg_temp.v('b')) + (select count(*) from my_boards() where id=pg_temp.v('b')) + (select count(*) from tickets where board_id=pg_temp.v('b'))
    + (select count(*) from ticket_comments where ticket_id=pg_temp.v('t')) + (select count(*) from ticket_steps where ticket_id=pg_temp.v('t')) + (select count(*) from ticket_history where ticket_id=pg_temp.v('t'))
    + (select count(*) from ticket_attachments where ticket_id=pg_temp.v('t')) + (select count(*) from labels where board_id=pg_temp.v('b')) + (select count(*) from board_columns where board_id=pg_temp.v('b'))
    + (select count(*) from storage.objects where name=current_setting('p.f')) + (select count(*) from my_bin() where id=pg_temp.v('b')) + (select count(*) from stray_files() x where x=current_setting('p.f')) + (board_team(pg_temp.v('b')) is not null)::int $$;
grant execute on all functions in schema pg_temp to authenticated, anon;

set role authenticated; select pg_temp.as_(1) \g /dev/null
select create_team('Acme','Ann') \g /dev/null
select add_invite('bo@x.com'), add_invite('cy@x.com') \g /dev/null
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites()),'Bo') \g /dev/null
select pg_temp.as_(3) \g /dev/null
select accept_invite((select id from my_invites()),'Cy') \g /dev/null
reset role; delete from notifications; delete from email_log;
insert into slack_connections(team_id,url,channel,workspace,tell_new) select id,'https://hooks.slack.com/services/T/B/x','#x','W',true from teams;

-- Bo makes one, with something of everything on it
set role authenticated; select pg_temp.as_(2) \g /dev/null
insert into boards(name) values ('Shared');
insert into boards(name,private_to) values ('Secret',auth.uid());
select set_config('p.b',(select id::text from boards where name='Secret'),false), set_config('p.s',(select id::text from boards where name='Shared'),false) \g /dev/null
select pg_temp.t('can''t make a board private to someone else', pg_temp.says($q$insert into boards(name,private_to) values ('x','33333333-3333-3333-3333-333333333333')$q$,'row-level security'));
select pg_temp.t('can''t make a shared board private, or hand one over', pg_temp.says($q$update boards set private_to=auth.uid()$q$,'permission denied') and pg_temp.says($q$update boards set private_to=null$q$,'permission denied'));
insert into tickets(board_id,title,assignee_id,due_date) values (pg_temp.v('b'),'Hidden',auth.uid(),'2026-07-02');
insert into tickets(board_id,title,assignee) values (pg_temp.v('b'),'Named','Di');
select set_config('p.t',(select id::text from tickets where title='Hidden'),false) \g /dev/null
insert into labels(board_id,name) values (pg_temp.v('b'),'Quiet');
insert into ticket_steps(ticket_id,body) values (pg_temp.v('t'),'One');
insert into ticket_comments(ticket_id,body,mentions) values (pg_temp.v('t'),'@Cy look','{33333333-3333-3333-3333-333333333333}');
update tickets set status='done' where id=pg_temp.v('t');
insert into ticket_attachments(ticket_id,name,size) values (pg_temp.v('t'),'a.txt',5);
select set_config('p.f',(select team_id||'/'||id from ticket_attachments),false) \g /dev/null
insert into storage.objects(bucket_id,name,owner_id,metadata) values ('attachments',current_setting('p.f'),auth.uid()::text,'{"size":5}');
select finish_attachment((select id from ticket_attachments)) \g /dev/null
select pg_temp.t('its maker sees all of it, marked private', (select private and can_edit and can_delete and total=2 from my_boards() where name='Secret') and (select not private from my_boards() where name='Shared')
  and (select count(*) from ticket_comments)=1 and (select count(*) from ticket_steps)=1 and (select count(*) from ticket_attachments)=1 and (select count(*) from storage.objects)=1 and (select count(*) from ticket_history)>0 and board_team(pg_temp.v('b')) is not null);
select pg_temp.t('its tickets can''t be given to anyone else', pg_temp.says($q$update tickets set assignee_id='33333333-3333-3333-3333-333333333333' where id=pg_temp.v('t')$q$,'Nobody else can see') and pg_temp.says($q$insert into tickets(board_id,title,assignee_id) values (pg_temp.v('b'),'x','11111111-1111-1111-1111-111111111111')$q$,'Nobody else can see'));
update ticket_comments set body='@Cy again', mentions='{33333333-3333-3333-3333-333333333333}';
select pg_temp.t('nobody can be mentioned on it', (select mentions='{}' from ticket_comments));
select pg_temp.t('a member isn''t told how many others have', (my_access()->>'others_private')::int=0);
reset role;
select pg_temp.t('nobody is emailed, and Slack isn''t told', not exists(select 1 from notifications) and not exists(select 1 from slack_messages));
select pg_temp.t('files on it are listed as private', (select count(*) from private_files)=1);
set role authenticated;
select pg_temp.t('that list is closed to the website', pg_temp.says('select * from private_files','permission denied') and pg_temp.says('delete from private_files','permission denied') and pg_temp.says('select can_see_ticket(null,null)','permission denied'));

-- The owner, then a team-mate, try every way in
do $$ declare w int; k text; begin
  foreach w in array array[1,3] loop
    perform pg_temp.as_(w); k := case w when 1 then 'owner' else 'team-mate' end;
    perform pg_temp.t(k||': sees nothing of it', pg_temp.seen()=0 and exists(select 1 from my_boards() where name='Shared'));
    perform pg_temp.t(k||': can''t change or delete anything on it',
      pg_temp.changed($q$update boards set name='x' where id=pg_temp.v('b')$q$) + pg_temp.changed($q$update tickets set title='x' where board_id=pg_temp.v('b')$q$) + pg_temp.changed($q$delete from tickets where board_id=pg_temp.v('b')$q$)
      + pg_temp.changed($q$delete from ticket_comments where ticket_id=pg_temp.v('t')$q$) + pg_temp.changed($q$delete from ticket_attachments where ticket_id=pg_temp.v('t')$q$) + pg_temp.changed($q$update ticket_steps set done=true where ticket_id=pg_temp.v('t')$q$)
      + pg_temp.changed($q$delete from labels where board_id=pg_temp.v('b')$q$) + pg_temp.changed($q$update board_columns set name='x' where board_id=pg_temp.v('b')$q$) + pg_temp.changed($q$delete from storage.objects where name=current_setting('p.f')$q$) = 0);
    perform pg_temp.t(k||': can''t add anything to it', pg_temp.says($q$insert into tickets(board_id,title) values (pg_temp.v('b'),'x')$q$,'row-level security') and pg_temp.says($q$insert into ticket_comments(ticket_id,body) values (pg_temp.v('t'),'x')$q$,'row-level security')
      and pg_temp.says($q$insert into ticket_steps(ticket_id,body) values (pg_temp.v('t'),'x')$q$,'row-level security') and pg_temp.says($q$insert into ticket_attachments(ticket_id,name,size) values (pg_temp.v('t'),'x',1)$q$,'row-level security')
      and pg_temp.says($q$insert into labels(board_id,name) values (pg_temp.v('b'),'x')$q$,'row-level security') and pg_temp.says($q$insert into board_columns(board_id,name,status) values (pg_temp.v('b'),'x','todo')$q$,'row-level security')
      and pg_temp.says($q$select duplicate_ticket(pg_temp.v('t'))$q$,'has been deleted') and pg_temp.says($q$select import_tickets(pg_temp.v('b'),'[{"title":"x","status":"todo","priority":"Low"}]')$q$,'row-level security')
      and pg_temp.says($q$select import_comments(pg_temp.v('b'),'Trello','[]')$q$,'can''t add'));
    perform pg_temp.t(k||': can''t share, delete or edit it', pg_temp.says($q$select share_board(pg_temp.v('b'))$q$,'can''t be shared') and pg_temp.says($q$select delete_board(pg_temp.v('b'))$q$,'already been deleted') and not can_edit_board(pg_temp.v('b')));
  end loop; end $$;
select pg_temp.as_(1) \g /dev/null
select pg_temp.t('the owner is told how many there are', (my_access()->>'others_private')::int=1);

-- Reminders go to the person it's private to
reset role; update tickets set status='todo' where id=pg_temp.v('t');
select pg_temp.t('its maker is still reminded about it', (select count(*)=1 and min(email)='bo@x.com' from claim_reminders('2026-07-01 07:05+00')));
delete from email_log;

-- Someone named on imported tickets joins
set role authenticated; select pg_temp.as_(1) \g /dev/null
insert into tickets(board_id,title,assignee) values (pg_temp.v('s'),'Di shared','Di');
select expect_people('{Di}') \g /dev/null
select expect_at((select id from expected_people),'di@x.com'), add_invite('di@x.com') \g /dev/null
select pg_temp.as_(4) \g /dev/null
select accept_invite((select id from my_invites()),'Di') \g /dev/null
select pg_temp.t('someone joining gets their shared tickets', (select assignee_id=auth.uid() from tickets where title='Di shared') and pg_temp.seen()=0);
select pg_temp.as_(2) \g /dev/null
select pg_temp.t('but not those on private boards', (select assignee_id is null and assignee='Di' from tickets where title='Named'));

-- The bin
select delete_board(pg_temp.v('b')) \g /dev/null
select pg_temp.t('in the bin: its maker sees it there', (select count(*) from my_bin())=1 and not exists(select 1 from tickets where board_id=pg_temp.v('b')));
select pg_temp.as_(1) \g /dev/null
select pg_temp.t('in the bin: the owner doesn''t, and can''t touch it', pg_temp.seen()=0 and pg_temp.says($q$select restore_board(pg_temp.v('b'))$q$,'isn''t in the bin') and pg_temp.says($q$select purge_board(pg_temp.v('b'))$q$,'isn''t in the bin') and (my_access()->>'others_private')::int=0);
select pg_temp.as_(2) \g /dev/null
select restore_board(pg_temp.v('b')) \g /dev/null
select pg_temp.t('in the bin: put back, it''s still private', (select private from my_boards() where name='Secret'));

insert into boards(name) values ('Bo shared'); insert into boards(name,private_to) values ('Gone',auth.uid());
select set_config('p.g',(select id::text from boards where name='Gone'),false), set_config('p.h',(select id::text from boards where name='Bo shared'),false) \g /dev/null
select delete_board(pg_temp.v('g')), delete_board(pg_temp.v('h')) \g /dev/null
select pg_temp.as_(3) \g /dev/null
select pg_temp.t('in the bin: nobody else can delete it for good', pg_temp.says($q$select purge_board(pg_temp.v('g'))$q$,'Only the team owner'));
select pg_temp.as_(2) \g /dev/null
select purge_board(pg_temp.v('g')) \g /dev/null
select pg_temp.t('in the bin: its maker can, but not a shared one', (select count(*)=1 and not bool_or(private) from my_bin()) and pg_temp.says($q$select purge_board(pg_temp.v('h'))$q$,'Only the team owner'));
select restore_board(pg_temp.v('h')) \g /dev/null
-- Files left behind by a deleted ticket. What's undone here takes its results with it, so they're put back.
\set ok no
\set ok2 no
begin;
delete from tickets where id=pg_temp.v('t');
select pg_temp.as_(3) \g /dev/null
select pg_temp.t('left-behind files are still hidden', pg_temp.seen()=0 and pg_temp.changed($q$delete from storage.objects where name=current_setting('p.f')$q$)=0);
select pg_temp.as_(2) \g /dev/null
select pg_temp.t('and its maker clears them away', exists(select 1 from stray_files() x where x=current_setting('p.f')) and pg_temp.changed($q$delete from storage.objects where name=current_setting('p.f')$q$)=1 and not exists(select 1 from stray_files()));
reset role;
select pg_temp.t('then they''re off the list', not exists(select 1 from private_files));
select json_agg(r) as kept from r \gset
rollback;
insert into r(name,ok) select x.name,x.ok from json_populate_recordset(null::r,:'kept'::json) x where x.name not in (select name from r);

-- Sharing
\set ok no
\set ok2 no
begin; set role authenticated; select pg_temp.as_(2) \g /dev/null
select share_board(pg_temp.v('b')) \g /dev/null
select pg_temp.t('sharing twice is refused', pg_temp.says($q$select share_board(pg_temp.v('b'))$q$,'already shared'));
select pg_temp.as_(3) \g /dev/null
select pg_temp.t('shared: the team sees it, files and all', (select not private and can_edit and not can_delete from my_boards() where name='Secret') and (select count(*) from storage.objects where name=current_setting('p.f'))=1 and exists(select 1 from ticket_comments) and board_team(pg_temp.v('b')) is not null);
update tickets set assignee_id=auth.uid() where id=pg_temp.v('t');
select pg_temp.t('shared: its tickets can be given to anyone', (select assignee='Cy' from tickets where id=pg_temp.v('t')));
reset role; select pg_temp.t('shared: Slack hears about it from then on', exists(select 1 from slack_messages) and not exists(select 1 from private_files));
select json_agg(r) as kept from r \gset
rollback;
insert into r(name,ok) select x.name,x.ok from json_populate_recordset(null::r,:'kept'::json) x where x.name not in (select name from r);

-- Handing over the team shows nothing more
\set ok no
\set ok2 no
begin; set role authenticated; select pg_temp.as_(1) \g /dev/null
select make_owner('33333333-3333-3333-3333-333333333333') \g /dev/null
select pg_temp.as_(3) \g /dev/null
select (pg_temp.seen()=0) as ok \gset
rollback; select pg_temp.t('a new owner can''t see it either', :'ok');

-- Free plan: the owner's oldest board isn't someone else's private one
\set ok no
\set ok2 no
begin; reset role; update app_settings set billing_enabled=true; update boards set created_at='2020-01-01' where id=pg_temp.v('b');
set role authenticated; select pg_temp.as_(1) \g /dev/null
select can_edit_board(pg_temp.v('s')) as ok \gset
rollback; select pg_temp.t('free plan: the owner can still edit their oldest board', :'ok');

-- Bo leaves, with one private board in use and one in the bin
set role authenticated; select pg_temp.as_(2) \g /dev/null
insert into boards(name,private_to) values ('Binned',auth.uid());
select delete_board((select id from boards where name='Binned')) \g /dev/null
\set ok no
\set ok2 no
begin; select leave_team() \g /dev/null
select pg_temp.as_(3) \g /dev/null
select (pg_temp.seen()=0) as ok \gset
select pg_temp.as_(1) \g /dev/null
select ((select private and can_edit from my_boards() where name='Secret') and (select count(*) from my_bin())=1 and (select count(*) from storage.objects where name=current_setting('p.f'))=1 and (select assignee='Bo' and assignee_id is null from tickets where id=pg_temp.v('t'))) as ok2 \gset
rollback;
select pg_temp.t('when its maker leaves, the team still can''t see it', :'ok');
select pg_temp.t('and it becomes private to the owner, with its files and bin', :'ok2');
\set ok no
\set ok2 no
begin; reset role; select set_config('request.jwt.claim.sub','',false) \g /dev/null
delete from auth.users where id='22222222-2222-2222-2222-222222222222';
select (select count(*)=2 and bool_and(private_to='11111111-1111-1111-1111-111111111111') from boards where name in ('Secret','Binned')) as ok \gset
rollback; reset role;
select pg_temp.t('the same if they delete their account', :'ok');
\set ok no
\set ok2 no
begin; reset role; select set_config('request.jwt.claim.sub','',false) \g /dev/null
delete from team_members where user_id<>'11111111-1111-1111-1111-111111111111';
delete from auth.users where id='11111111-1111-1111-1111-111111111111';
select (not exists(select 1 from teams) and not exists(select 1 from boards) and not exists(select 1 from private_files)) as ok \gset
rollback; reset role;
select pg_temp.t('the owner can still delete their account once alone', :'ok');
select pg_temp.t('the server functions can use the new table', has_table_privilege('service_role','public.private_files','delete'));
set request.jwt.claim.sub = '';
select case when ok then 'PASS ' else 'FAIL ' end || name from r order by n;
