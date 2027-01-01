\set ON_ERROR_STOP off
-- A owns a team, B is invited, C is an outsider with their own team, D hasn't confirmed their email.
insert into auth.users (id,email,email_confirmed_at) values
 ('11111111-1111-1111-1111-111111111111','A@x.com',now()),('22222222-2222-2222-2222-222222222222','b@x.com',now()),
 ('33333333-3333-3333-3333-333333333333','c@x.com',now()),('44444444-4444-4444-4444-444444444444','d@x.com',null);
update app_settings set emails_a_day = 1000;  -- the limits for each person and team are tested first, then this one
create temp table r(n serial, name text, ok boolean, detail text);
grant all on r, r_n_seq to authenticated, anon;
create function pg_temp.t(name text, ok boolean, detail text default '') returns void language sql as $$ insert into r(name,ok,detail) values (name, coalesce(ok,false), detail) $$;
create function pg_temp.fails(sql text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return true; end $$;
create function pg_temp.says(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm like '%'||want||'%'; end $$;
grant execute on all functions in schema pg_temp to authenticated, anon;

set role authenticated; set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('no team: cannot add a board', pg_temp.fails($q$insert into boards(name) values ('x')$q$));
select pg_temp.t('no team: my_access has no team', (select my_access()->>'team_id') is null);
select pg_temp.t('team needs a name', pg_temp.says($q$select create_team('  ','Ann')$q$,'Enter a team name'));
select create_team('Acme','Ann') \g /dev/null
select pg_temp.t('A owns the new team', is_owner() and (select name from teams)='Acme' and (select count(*) from team_members)=1);
select pg_temp.t('two teams can''t have the same name', pg_temp.says($q$select create_team(' acme ','Ann')$q$,'already have a team with that name'));
select pg_temp.t('email stored in lower case', (select email from team_members)='a@x.com');

insert into boards (name) values ('Work'), ('Home');
select pg_temp.t('A has two boards', (select count(*) from boards)=2);
select pg_temp.t('client cannot set ticket_counter', pg_temp.fails($q$insert into boards(name,ticket_counter) values ('x',99)$q$) and pg_temp.fails($q$update boards set ticket_counter=0$q$));
select pg_temp.t('client cannot set team or creator on a board', pg_temp.fails($q$insert into boards(name,team_id) values ('x',gen_random_uuid())$q$) and pg_temp.fails($q$update boards set created_by=null$q$));
select pg_temp.t('empty board name rejected', pg_temp.fails($q$insert into boards(name) values ('')$q$));
update boards set name='Work stuff' where name='Work';
select pg_temp.t('rename works', exists(select 1 from boards where name='Work stuff'));
select set_config('w.id',(select id::text from boards where name='Work stuff'),false), set_config('h.id',(select id::text from boards where name='Home'),false) \g /dev/null
insert into tickets (board_id,title) select current_setting('w.id')::uuid, x from unnest(array['w1','w2']) x;
insert into tickets (board_id,title) values (current_setting('h.id')::uuid,'h1');
select pg_temp.t('numbers are per board', (select array_agg(num order by title) from tickets where board_id=current_setting('w.id')::uuid)=array[1,2] and (select num from tickets where title='h1')=1);
select pg_temp.t('client cannot set num, team or creator on a ticket', pg_temp.fails($q$insert into tickets(board_id,title,num) values (current_setting('w.id')::uuid,'z',50)$q$) and pg_temp.fails($q$insert into tickets(board_id,title,team_id) values (current_setting('w.id')::uuid,'z',gen_random_uuid())$q$) and pg_temp.fails($q$update tickets set created_by=null$q$));
select pg_temp.t('cannot move ticket to another board or change num', pg_temp.fails($q$update tickets set board_id=current_setting('h.id')::uuid where title='w1'$q$) and pg_temp.fails($q$update tickets set num=9 where title='w1'$q$));
update tickets set status='doing' where title='w1';
select pg_temp.t('update status works, bad status rejected', (select status from tickets where title='w1')='doing' and pg_temp.fails($q$update tickets set status='nope' where title='w1'$q$));
select pg_temp.t('my_boards counts', (select total=2 and doing=1 and todo=1 and done=0 and can_edit and can_delete from my_boards() where name='Work stuff'));

select pg_temp.t('boards start grey', (select bool_and(colour='grey') from my_boards()));
update boards set colour='blue' where name='Work stuff';
select pg_temp.t('board colour saved, odd colours refused', (select colour from my_boards() where name='Work stuff')='blue' and (select colour from my_boards() where name='Home')='grey' and pg_temp.fails($q$update boards set colour='mauve'$q$) and pg_temp.fails($q$update boards set colour=null$q$));

-- direct writes to team tables are closed
select pg_temp.t('team tables are read-only to the website', pg_temp.fails($q$update teams set name='x'$q$) and pg_temp.fails($q$insert into team_members(user_id,team_id,name,email) select '22222222-2222-2222-2222-222222222222',id,'B','b@x.com' from teams$q$) and pg_temp.fails($q$insert into team_invites(team_id,email) select id,'z@x.com' from teams$q$) and pg_temp.fails($q$insert into subscriptions(team_id,plan,status) select id,'team20','active' from teams$q$) and pg_temp.fails($q$update plans set seats=99$q$));
select pg_temp.t('private helper and settings are closed', pg_temp.fails($q$select team_plan(my_team())$q$) and pg_temp.fails($q$select * from app_settings$q$) and pg_temp.fails($q$select stripe_price_id from plans$q$));

-- invitations
select add_invite(' B@X.com '), add_invite('d@x.com') \g /dev/null
select pg_temp.t('invites saved in lower case', (select count(*) from team_invites where email in ('b@x.com','d@x.com'))=2);
select pg_temp.t('bad email and existing member refused', pg_temp.says($q$select add_invite('nope')$q$,'valid email') and pg_temp.says($q$select add_invite('a@x.com')$q$,'already in your team'));
select add_invite('b@x.com') \g /dev/null
select pg_temp.t('inviting twice keeps one invite', (select count(*) from team_invites where email='b@x.com')=1);
select set_config('i.id',(select id::text from team_invites where email='b@x.com'),false), set_config('d.id',(select id::text from team_invites where email='d@x.com'),false) \g /dev/null

-- outsider C
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('C sees nothing of A''s team', (select count(*) from boards)=0 and (select count(*) from tickets)=0 and (select count(*) from my_boards())=0 and (select count(*) from teams)=0 and (select count(*) from team_members)=0 and (select count(*) from team_invites)=0);
select pg_temp.t('C cannot use B''s invite', (select count(*) from my_invites())=0 and pg_temp.says($q$select accept_invite(current_setting('i.id')::uuid,'C')$q$,'invitation has ended'));
select create_team('Rivals','Cat') \g /dev/null
select pg_temp.t('C with a team cannot add to A''s board', pg_temp.fails($q$insert into tickets(board_id,title) values (current_setting('w.id')::uuid,'intruder')$q$));
update boards set name='hacked', colour='red'; delete from tickets;
select pg_temp.t('nobody can delete a board directly or from another team', pg_temp.fails('delete from boards') and pg_temp.fails($q$select delete_board(current_setting('w.id')::uuid)$q$));
select remove_member('11111111-1111-1111-1111-111111111111'), cancel_invite(current_setting('i.id')::uuid) \g /dev/null
set request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.t('unconfirmed email cannot see or accept an invite', (select count(*) from my_invites())=0 and pg_temp.fails($q$select accept_invite(current_setting('d.id')::uuid,'D')$q$));

-- B joins
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.t('B sees the invite before joining, and no boards', (select team_name='Acme' and invited_by='Ann' from my_invites()) and (select count(*) from boards)=0);
select accept_invite(current_setting('i.id')::uuid,'Bob') \g /dev/null
select pg_temp.t('C could not touch A''s data', (select count(*) from boards where name='Work stuff' and colour='blue')=1 and (select count(*) from tickets)=3 and (select count(*) from team_members)=2);
select pg_temp.t('B is a member, not an owner', not is_owner() and (select my_access()->>'team_name')='Acme');
insert into tickets(board_id,title) values (current_setting('w.id')::uuid,'from B');
update tickets set title='w2 by B' where title='w2';
select pg_temp.t('B can add and edit the team''s tickets', (select num from tickets where title='from B')=3 and exists(select 1 from tickets where title='w2 by B'));
insert into boards(name) values ('B board');
select pg_temp.t('B cannot delete A''s board', pg_temp.says($q$select delete_board(current_setting('h.id')::uuid)$q$,'isn''t yours') and exists(select 1 from boards where name='Home') and (select not can_delete from my_boards() where name='Home') and (select can_delete from my_boards() where name='B board'));
select pg_temp.t('B cannot run the team', pg_temp.fails($q$select add_invite('e@x.com')$q$) and pg_temp.fails($q$select rename_team('x')$q$) and pg_temp.fails($q$select remove_member('11111111-1111-1111-1111-111111111111')$q$) and pg_temp.fails($q$select cancel_invite(gen_random_uuid())$q$));
select pg_temp.t('B cannot see invites', (select count(*) from team_invites)=0);

-- colours and pictures
select pg_temp.t('everyone starts with a colour and no picture', (select bool_and(colour is not null and picture is null) from team_members));
select save_profile('Bob','pink','data:image/jpeg;base64,AAAA',true) \g /dev/null
select pg_temp.t('B changes only their own profile', (select array_agg(name) from team_members where picture is not null)=array['Bob'] and (select colour from team_members where name='Bob')='pink');
select pg_temp.t('odd colours and files refused', pg_temp.fails($q$select save_profile('Bob','mauve',null,true)$q$) and pg_temp.fails($q$select save_profile('Bob',null,null,true)$q$) and pg_temp.fails($q$select save_profile('Bob','red','https://example.com/a.png',true)$q$) and pg_temp.fails($q$select save_profile('Bob','red','data:image/svg+xml;base64,AAAA',true)$q$) and pg_temp.fails($q$select save_profile('Bob','red','data:image/png;base64,'||repeat('A',40000),true)$q$));
select pg_temp.t('profile columns cannot be written directly', pg_temp.fails($q$update team_members set picture=null$q$));
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('another team cannot see the picture', (select count(*) from team_members where picture is not null)=0);
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select save_profile('Bob','teal',null,true) \g /dev/null
select pg_temp.t('picture can be removed', (select picture is null and colour='teal' from team_members where name='Bob'));

-- people, due dates, comments and emails (acting as B)
select pg_temp.t('name needed, then changed', pg_temp.says($q$select save_profile('  ','teal',null,true)$q$,'Enter your name'));
insert into tickets(board_id,title,assignee_id,due_date) values (current_setting('w.id')::uuid,'for A','11111111-1111-1111-1111-111111111111','2026-12-24'),(current_setting('w.id')::uuid,'for me','22222222-2222-2222-2222-222222222222',null);
select pg_temp.t('assignee and due date saved, name filled in', (select assignee='Ann' and due_date='2026-12-24' from tickets where title='for A') and (select assignee='Bob' from tickets where title='for me'));
select pg_temp.t('cannot assign to someone outside the team', pg_temp.says($q$update tickets set assignee_id='33333333-3333-3333-3333-333333333333' where title='for A'$q$,'in your team'));
select save_profile('Bobby','teal',null,true) \g /dev/null
select set_config('a.id',(select id::text from tickets where title='for A'),false) \g /dev/null
insert into ticket_comments(ticket_id,body) values (current_setting('a.id')::uuid,'Hello Ann');
select pg_temp.t('comment saved with its author', (select author_name='Bobby' and author_id='22222222-2222-2222-2222-222222222222' from ticket_comments));
select pg_temp.t('comment author, team and edits are closed', pg_temp.fails($q$insert into ticket_comments(ticket_id,body,author_name) values (current_setting('a.id')::uuid,'x','Ann')$q$) and pg_temp.fails($q$update ticket_comments set author_name='x'$q$) and pg_temp.fails($q$insert into ticket_comments(ticket_id,body) values (current_setting('a.id')::uuid,'  ')$q$));
select pg_temp.t('email queue is closed to the website', pg_temp.fails('select * from notifications') and pg_temp.fails($q$insert into notifications(team_id,user_id,kind,actor_name) select my_team(),'11111111-1111-1111-1111-111111111111','owner','x'$q$) and pg_temp.fails($q$select queue_email(array['11111111-1111-1111-1111-111111111111']::uuid[],null,'owner','')$q$));
reset role;
select pg_temp.t('emails queued for A only, not for B''s own actions', (select string_agg(kind||':'||actor_name||':'||body,',' order by kind)='assigned:Bob:,comment:Bobby:Hello Ann,joined:Bob:' and bool_and(user_id='11111111-1111-1111-1111-111111111111') from notifications));
update teams set changed_at='2020-01-01', people_at='2020-01-01'; delete from notifications; set role authenticated;
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('another team cannot read or add comments', (select count(*) from ticket_comments)=0 and pg_temp.fails($q$insert into ticket_comments(ticket_id,body) values (current_setting('a.id')::uuid,'spam')$q$)); delete from ticket_comments;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select save_profile('Ann','green',null,false) \g /dev/null
insert into ticket_comments(ticket_id,body) values (current_setting('a.id')::uuid,'Hi back');
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
insert into ticket_comments(ticket_id,body) values (current_setting('a.id')::uuid,'Again'); delete from ticket_comments where body='Hi back';
select pg_temp.t('members delete only their own comments', (select count(*) from ticket_comments)=3); delete from ticket_comments where body='Again';
select pg_temp.t('own comment deleted', (select count(*) from ticket_comments)=2);
select pg_temp.t('only the owner can hand over', pg_temp.says($q$select make_owner('22222222-2222-2222-2222-222222222222')$q$,'Only the team owner'));
reset role;
select pg_temp.t('ticket creator emailed, people with emails off are not', (select count(*)=1 and bool_and(user_id='22222222-2222-2222-2222-222222222222' and body='Hi back') from notifications));
select pg_temp.t('live updates: only the changed team is marked', (select changed_at>'2026-01-01' from teams where name='Acme') and (select changed_at='2020-01-01' from teams where name='Rivals'));
update teams set people_at='2020-01-01'; delete from notifications; set role authenticated; set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
insert into ticket_comments(ticket_id,body) values (current_setting('a.id')::uuid,'One more');
select pg_temp.t('a comment does not count as a change of people', (select people_at='2020-01-01' from teams)); delete from ticket_comments where body='One more';
select pg_temp.t('cannot hand over to an outsider or yourself', pg_temp.says($q$select make_owner('33333333-3333-3333-3333-333333333333')$q$,'in your team') and pg_temp.fails($q$select make_owner('11111111-1111-1111-1111-111111111111')$q$));
select make_owner('22222222-2222-2222-2222-222222222222') \g /dev/null
select pg_temp.t('old owner is now a member', not is_owner() and my_team() is not null and (my_access()->>'owner_id')='22222222-2222-2222-2222-222222222222' and pg_temp.fails($q$select rename_team('x')$q$));
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.t('new owner runs the team', is_owner() and (select count(*) from team_invites)>0);
reset role; select pg_temp.t('new owner emailed', (select count(*)=1 and bool_and(actor_name='Ann') from notifications where kind='owner')); set role authenticated;
select make_owner('11111111-1111-1111-1111-111111111111') \g /dev/null
delete from tickets where title='for me';

-- archiving finished tickets (as B, a member)
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select set_config('b4.open',(select (total-done)::text from my_boards() where name='Work stuff'),false) \g /dev/null
insert into tickets(board_id,title,status) select current_setting('w.id')::uuid, x, 'done' from unnest(array['old1','old2']) x;
update tickets set archived=true where board_id=current_setting('w.id')::uuid and status='done';
select pg_temp.t('archive: done tickets leave the counts, open ones stay', (select archived>=2 and done=0 and total=current_setting('b4.open')::int from my_boards() where name='Work stuff'));
update tickets set archived=true where title='w1';
select pg_temp.t('archive: only done tickets can be archived', (select not archived from tickets where title='w1'));
update tickets set archived=false where title='old1'; update tickets set status='todo' where title='old2';
select pg_temp.t('archive: tickets can be put back or reopened', (select bool_and(not archived) from tickets where title in ('old1','old2')));
update tickets set archived=true where title='old1';
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333'; update tickets set archived=false;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('archive: another team cannot change it', (select archived from tickets where title='old1'));
delete from tickets where title in ('old1','old2'); update tickets set archived=false;
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

-- attachments. put() stores a file as the Storage service does: the policies are
-- checked as the caller, then the real size is recorded by the server.
reset role;
create function pg_temp.put(path text, bytes bigint) returns boolean language plpgsql as $$
begin
  set local role authenticated;
  insert into storage.objects (bucket_id, name) values ('attachments', path);
  reset role;
  update storage.objects set metadata = jsonb_build_object('size', bytes), owner = auth.uid(), owner_id = auth.uid() where name = path;
  set role authenticated;
  return true;
exception when others then set role authenticated; return false;
end $$;
create function pg_temp.path(file text) returns text language sql security definer as $$ select team_id||'/'||id from public.ticket_attachments where name = file $$;
set role authenticated;
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'plan.pdf',1000);
select pg_temp.t('files: a row records who added it and waits for the file', (select uploader_name='Bobby' and not ready and team_id=my_team() from ticket_attachments));
select pg_temp.t('files: cannot finish before the file arrives', pg_temp.says($q$select finish_attachment((select id from ticket_attachments))$q$,'didn''t arrive'));
select pg_temp.t('files: cannot set team, sender, ready or id', pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size,ready) values (current_setting('a.id')::uuid,'x',1,true)$q$) and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size,team_id) values (current_setting('a.id')::uuid,'x',1,my_team())$q$) and pg_temp.fails($q$update ticket_attachments set ready=true$q$));
select pg_temp.t('files: too big, empty or badly named refused', pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'x',10485761)$q$) and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'x',0)$q$) and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,' ',5)$q$) and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'a/b',5)$q$) and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'a\b',5)$q$) and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,U&'cod\202Egpj.exe',5)$q$));
select pg_temp.t('files: a preview must be a small picture', pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size,preview) values (current_setting('a.id')::uuid,'x',5,'https://example.com/a.jpg')$q$) and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size,preview) values (current_setting('a.id')::uuid,'x',5,'data:image/svg+xml;base64,AAAA')$q$) and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size,preview) values (current_setting('a.id')::uuid,'x',5,'data:image/jpeg;base64,'||repeat('A',8000))$q$));
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('files: nobody else can send that file', not pg_temp.put(pg_temp.path('plan.pdf'),1000));
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('files: another team sees and sends nothing', (select count(*) from ticket_attachments)=0 and not pg_temp.put(pg_temp.path('plan.pdf'),1000) and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'x',5)$q$));
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.t('files: no file without a row', not pg_temp.put(my_team()||'/anything',5) and not pg_temp.put('plan.pdf',5));
select pg_temp.t('files: the sender can send it once', pg_temp.put(pg_temp.path('plan.pdf'),3000) and not pg_temp.put(pg_temp.path('plan.pdf'),5));
set role authenticated;
reset role; alter table tickets disable trigger all; update tickets set updated_at='2026-01-01'; alter table tickets enable trigger all; set role authenticated;
select finish_attachment((select id from ticket_attachments)) \g /dev/null
select pg_temp.t('files: adding one marks only its ticket as changed', (select count(*) from tickets where updated_at > '2026-01-02')=1 and (select updated_at from tickets where id=current_setting('a.id')::uuid) > '2026-01-02');
select pg_temp.t('files: the real size is recorded, not the claimed one', (select ready and size=3000 from ticket_attachments) and (my_storage()->>'used')::int=3000);
with x as (update storage.objects set name='x' returning 1) select pg_temp.t('files: a stored file cannot be swapped', (select count(*) from x)=0);
with x as (delete from storage.objects returning 1) select pg_temp.t('files: a file in use cannot be deleted from storage', (select count(*) from x)=0);
select pg_temp.t('files: nothing to clear away yet', (select count(*) from stray_files())=0);
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('files: another team cannot read or finish it', (select count(*) from storage.objects)=0 and (select count(*) from stray_files())=0 and pg_temp.fails($q$select finish_attachment(split_part(pg_temp.path('plan.pdf'),'/',2)::uuid)$q$) and pg_temp.fails($q$select storage_used(gen_random_uuid())$q$) and (my_storage()->>'used')::int=0);
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
-- the limits: fill the team to 1 MB below its 100 MB
reset role; insert into storage.objects(bucket_id,name,metadata) select 'attachments', team_id||'/filler', jsonb_build_object('size', 100::bigint*1048576-1048576-3000) from ticket_attachments; set role authenticated;
reset role; update app_settings set billing_enabled=true; update teams set free_plan='team8'; set role authenticated;
select pg_temp.t('files: with payments on, the plan sets the room', (my_storage()->>'max')::bigint=2048::bigint*1048576);
reset role; update app_settings set billing_enabled=false; update teams set free_plan=null; set role authenticated;
select pg_temp.t('files: 100 MB each while payments are off', (my_storage()->>'max')::bigint=100*1048576);
select pg_temp.t('files: refused when the team is full', pg_temp.says($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'big',1048577)$q$,'enough room'));
insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'lie1',1),(current_setting('a.id')::uuid,'lie2',1);
select pg_temp.t('files: a false size gains nothing', pg_temp.put(pg_temp.path('lie1'),9000000) and not pg_temp.put(pg_temp.path('lie2'),9000000));
set role authenticated;
delete from ticket_attachments where name in ('lie1','lie2');
select pg_temp.t('files: deleted ones still count until cleared away', (my_storage()->>'used')::bigint > (my_storage()->>'max')::bigint and (select count(*) from stray_files())=2);
delete from storage.objects where name in (select stray_files());
select pg_temp.t('files: clearing away frees the room', (my_storage()->>'used')::int=3000 and (select count(*) from storage.objects)=1);
do $$ begin for i in 1..10 loop insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'w'||i,1); end loop; end $$;
select pg_temp.t('files: only 10 on their way at once', pg_temp.says($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'x',1)$q$,'at once'));
reset role; update ticket_attachments set ready=true where name ~ '^w'; set role authenticated;
do $$ begin for i in 11..19 loop insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'w'||i,1); end loop; end $$;
select pg_temp.t('files: 20 on a ticket at most', pg_temp.says($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'x',1)$q$,'up to 20'));
reset role; update ticket_attachments set created_at=now()-interval '2 hours' where not ready; set role authenticated;
select count(*) from stray_files() \g /dev/null
select pg_temp.t('files: abandoned ones are forgotten after an hour', (select count(*) from ticket_attachments)=11);
reset role; alter table tickets disable trigger all; update tickets set updated_at='2026-01-01'; alter table tickets enable trigger all; set role authenticated;
delete from ticket_attachments where name ~ '^w';
select pg_temp.t('files: so does deleting one', (select updated_at from tickets where id=current_setting('a.id')::uuid) > '2026-01-02');
select pg_temp.t('access says when people last changed', (select (my_access()->>'people_at')::timestamptz = people_at from teams));
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'ann.txt',5);
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
delete from ticket_attachments where name='ann.txt';
select pg_temp.t('files: a member cannot delete someone else''s', (select count(*) from ticket_attachments where name='ann.txt')=1);
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
delete from ticket_attachments where name='ann.txt';
select pg_temp.t('files: their sender can', (select count(*) from ticket_attachments where name='ann.txt')=0);
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

-- site admins, suspension and error reports. C runs the site, A owns the team, B is in it
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('admin: the owner of a team is not an admin', pg_temp.says($q$select * from admin_teams('',0)$q$,'Only site admins') and pg_temp.says($q$select admin_team(my_team())$q$,'Only site admins') and pg_temp.says($q$select admin_suspend(my_team(),true,'x')$q$,'Only site admins') and pg_temp.says($q$select * from admin_errors()$q$,'Only site admins') and pg_temp.says($q$select admin_fix_error(gen_random_uuid(),true)$q$,'Only site admins') and pg_temp.says($q$select * from admin_activity()$q$,'Only site admins') and pg_temp.says('select admin_numbers()','Only site admins') and not (my_admin()->>'admin')::boolean);
select pg_temp.t('admin: nobody can add themselves or touch the tables', pg_temp.fails($q$insert into site_admins(user_id) values (auth.uid())$q$) and pg_temp.fails('select * from site_admins') and pg_temp.fails('select * from admin_log') and pg_temp.fails('delete from admin_log') and pg_temp.fails('select * from error_reports') and pg_temp.fails('select * from error_people') and pg_temp.fails($q$update teams set suspended_at=null$q$) and pg_temp.fails($q$select log_admin('x','x','x')$q$) and pg_temp.fails('select is_admin()'));
reset role; insert into site_admins(user_id) values ('33333333-3333-3333-3333-333333333333'); set role authenticated;
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('admin: a password alone is not enough', pg_temp.says($q$select * from admin_teams('',0)$q$,'Only site admins') and pg_temp.says($q$select admin_team(my_team())$q$,'Only site admins') and pg_temp.says($q$select admin_suspend(my_team(),true,'x')$q$,'Only site admins') and pg_temp.says($q$select * from admin_errors()$q$,'Only site admins') and pg_temp.says($q$select admin_fix_error(gen_random_uuid(),true)$q$,'Only site admins') and pg_temp.says($q$select * from admin_activity()$q$,'Only site admins') and pg_temp.says('select admin_numbers()','Only site admins') and (my_admin()->>'admin')::boolean and not (my_admin()->>'verified')::boolean);
set request.jwt.claims = '{"aal":"aal1"}';
select pg_temp.t('admin: nor is the first sign-in step', pg_temp.fails('select * from admin_activity()'));
set request.jwt.claims = '{"aal":"aal2"}'; set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('admin: nor is a code without being on the list', pg_temp.says($q$select * from admin_teams('',0)$q$,'Only site admins') and pg_temp.says($q$select admin_team(my_team())$q$,'Only site admins') and pg_temp.says($q$select admin_suspend(my_team(),true,'x')$q$,'Only site admins') and pg_temp.says($q$select * from admin_errors()$q$,'Only site admins') and pg_temp.says($q$select admin_fix_error(gen_random_uuid(),true)$q$,'Only site admins') and pg_temp.says($q$select * from admin_activity()$q$,'Only site admins') and pg_temp.says('select admin_numbers()','Only site admins'));
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select set_config('t.id',(select id::text from admin_teams('acme',0)),false) \g /dev/null
select pg_temp.t('admin: sees every team, with its owner and size', (select count(*)>=2 and bool_and(total=(select count(*) from admin_teams('',0))) from admin_teams('',0)) and (select owner_email='a@x.com' and people=2 and boards>0 and plan='free' and not free_for_life and suspended_at is null from admin_teams('acme',0)));
select pg_temp.t('admin: search finds people, and treats % as a character', (select name='Acme' from admin_teams('B@X',0)) and not exists(select 1 from admin_teams('%',0)) and not exists(select 1 from admin_teams('',1)));
select pg_temp.t('admin: sees people but no board names, tickets or comments', (select jsonb_array_length(admin_team(current_setting('t.id')::uuid)->'people')=2) and admin_team(current_setting('t.id')::uuid)::text !~* 'work stuff|b board|for a|hi back' and not exists(select 1 from tickets where board_id=current_setting('w.id')::uuid) and not exists(select 1 from boards where name='Work stuff'));
-- numbers: Acme, and four made-up teams in weeks of their own. It's all undone afterwards,
-- which would undo the results too, so they're carried over in kept.
\set kept '[]'
begin; reset role;
select set_config('t.mon', (date_trunc('week', now() at time zone 'Europe/London') at time zone 'Europe/London')::text, true) \g /dev/null
create function pg_temp.old_team(called text, started timestamptz, last_change timestamptz, tickets int) returns void language plpgsql as $f$
declare u uuid; g uuid; b uuid;
begin
  insert into auth.users(email, created_at) values (called || '@n.com', started) returning id into u;
  insert into teams(owner_id, name, created_at) values (u, called, started) returning id into g;
  insert into boards(name) values ('Secret plans') returning id into b;  -- the trigger gives it to whoever is logged in
  update boards set team_id = g, ticket_counter = tickets where id = b;
  update teams set changed_at = last_change where id = g;
end $f$;
update auth.users set created_at = now(); update teams set created_at = now(), changed_at = now();
select set_config('t.was', (select count(*) from auth.users where email_confirmed_at is not null) || ',' || (select count(*) from teams) || ',' || (select count(distinct team_id) from boards where ticket_counter > 0), true) \g /dev/null
select pg_temp.old_team('Stayed', x + interval '1 day', x + interval '40 days', 3), pg_temp.old_team('Tried', x + interval '1 day', x + interval '9 days', 1), pg_temp.old_team('Left', x + interval '1 day', x + interval '2 days', 0)
  from (select current_setting('t.mon')::timestamptz - interval '56 days' as x) y \g /dev/null
select pg_temp.old_team('Ancient', now() - interval '200 days', now() - interval '20 days', 5) \g /dev/null
insert into auth.users(email, email_confirmed_at, created_at) values ('never@n.com', null, current_setting('t.mon')::timestamptz - interval '55 days');
set local role authenticated;
select set_config('t.n', admin_numbers()::text, true) \g /dev/null
select set_config('t.w', (select w::text from jsonb_array_elements(current_setting('t.n')::jsonb->'weeks') w where (w->>'week')::date = (current_setting('t.mon')::timestamptz at time zone 'Europe/London')::date - 56), true) \g /dev/null
select pg_temp.t('numbers: a week counts its sign-ups, teams, and who came back', (current_setting('t.w')::jsonb - 'week') = '{"signups":3,"teams":3,"used":2,"week_on":2,"month_on":1}');
select pg_temp.t('numbers: too early to tell is empty, not nought', (select w->'week_on' = 'null' and w->'month_on' = 'null' and (w->>'signups')::int = split_part(current_setting('t.was'), ',', 1)::int from jsonb_array_elements(current_setting('t.n')::jsonb->'weeks') with ordinality x(w, i) where i = 1));
select pg_temp.t('numbers: the latest 12 weeks, newest first', (select count(*) = 12 and array_agg(w->>'week') = array_agg(w->>'week' order by w->>'week' desc) from jsonb_array_elements(current_setting('t.n')::jsonb->'weeks') w));
select pg_temp.t('numbers: totals cover everyone, and who is active now', (n->>'signups')::int = split_part(current_setting('t.was'), ',', 1)::int + 4 and (n->>'teams')::int = split_part(current_setting('t.was'), ',', 2)::int + 4 and (n->>'used')::int = split_part(current_setting('t.was'), ',', 3)::int + 3 and (n->>'active_week')::int = split_part(current_setting('t.was'), ',', 2)::int and (n->>'active_month')::int = (n->>'active_week')::int + 2) from (select current_setting('t.n')::jsonb as n) x;
select pg_temp.t('numbers: no names, addresses or IDs', current_setting('t.n') !~* 'acme|stayed|secret|@|[0-9a-f]{8}-[0-9a-f]{4}-');
reset role; update teams set suspended_at = now(); set local role authenticated;
select pg_temp.t('numbers: suspended teams are not active', (admin_numbers()->>'active_month')::int = 0);
reset role; select jsonb_agg(jsonb_build_object('name', name, 'ok', ok) order by n) as kept from r where name like 'numbers: %' \gset
rollback;
select count(pg_temp.t(k->>'name', (k->>'ok')::boolean)) from (select k from jsonb_array_elements(:'kept') k) x \g /dev/null
select pg_temp.t('numbers: every check above was kept', jsonb_array_length(:'kept') = 6);
select pg_temp.t('admin: suspending needs a reason', pg_temp.says($q$select admin_suspend(current_setting('t.id')::uuid,true,' ')$q$,'Give a reason'));
select admin_suspend(current_setting('t.id')::uuid,true,'Spam') \g /dev/null
select pg_temp.t('admin: cannot suspend twice', pg_temp.says($q$select admin_suspend(current_setting('t.id')::uuid,true,'again')$q$,'already been changed') and (select suspended_at is not null from admin_teams('acme',0)));
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('suspended: can still read everything', (select count(*) from boards)>1 and (select count(*) from tickets)>1 and (select bool_and(not can_edit) from my_boards()) and (my_access()->>'suspended')::boolean and not can_add_board());
select pg_temp.t('suspended: boards and tickets cannot change', pg_temp.says($q$insert into boards(name) values('n')$q$,'suspended') and pg_temp.fails($q$insert into tickets(board_id,title) values (current_setting('w.id')::uuid,'n')$q$) and pg_temp.says('delete from tickets','suspended') and pg_temp.says($q$select delete_board(current_setting('h.id')::uuid)$q$,'suspended') and (select count(*) from tickets)>1);
update tickets set title='hacked'; update boards set name='hacked';
select pg_temp.t('suspended: nor can comments and files', not exists(select 1 from tickets where title='hacked') and not exists(select 1 from boards where name='hacked') and pg_temp.fails($q$insert into ticket_comments(ticket_id,body) select id,'n' from tickets limit 1$q$) and pg_temp.says('delete from ticket_comments','suspended') and pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size) select id,'n',1 from tickets limit 1$q$));
select pg_temp.t('suspended: no invitations, renaming or handing over', pg_temp.says($q$select add_invite('new@x.com')$q$,'suspended') and pg_temp.says($q$select rename_team('n')$q$,'suspended') and pg_temp.says($q$select make_owner('22222222-2222-2222-2222-222222222222')$q$,'suspended'));
select pg_temp.t('suspended: opening the site still works', not pg_temp.fails('select * from stray_files()') and not pg_temp.fails($q$select save_profile('Ann','green',null,false)$q$));
reset role; set request.jwt.claim.sub = ''; insert into team_invites(team_id,email) values (current_setting('t.id')::uuid,'c@x.com'); delete from team_members where user_id='33333333-3333-3333-3333-333333333333'; set role authenticated;
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('suspended: nobody can join', pg_temp.says($q$select accept_invite((select id from my_invites()),'C')$q$,'suspended'));
reset role; delete from team_invites where email='c@x.com'; insert into team_members(user_id,team_id,name,email) select owner_id,id,'Cy','c@x.com' from teams where owner_id='33333333-3333-3333-3333-333333333333'; begin; set role authenticated;
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select leave_team() \g /dev/null
reset role; select pg_temp.t('suspended: people can still leave', not exists(select 1 from team_members where user_id='22222222-2222-2222-2222-222222222222')); rollback; set role authenticated;
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select admin_suspend(current_setting('t.id')::uuid,false,'') \g /dev/null
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('suspension lifted: changes work again', can_edit_board(current_setting('w.id')::uuid) and not (my_access()->>'suspended')::boolean);
set role anon; set request.jwt.claim.sub = ''; set request.jwt.claims = '';
select pg_temp.t('signed-out visitors reach no admin function', pg_temp.fails('select admin_numbers()') and pg_temp.fails($q$select * from admin_teams('',0)$q$) and pg_temp.fails('select my_admin()') and pg_temp.fails('select * from admin_errors()') and pg_temp.fails($q$select clean_report('x',5)$q$));
select report_error('Oops','app.js:1:2','sign in','Chrome 1 on Mac') \g /dev/null
set role authenticated; set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select report_error('Oops','app.js:1:2','board','Safari 2 on iPhone') \g /dev/null
select report_error('Oops','app.js:1:2','board','Safari 2 on iPhone') \g /dev/null
select report_error(E'bad value "My secret plan" for ann@x.com at 11111111-1111-1111-1111-111111111111, \'two words\' but not (reading \'title\') isn\'t 1234567','p','<b>x</b>','<script>') \g /dev/null
select report_error('cut "never closed secret','p','board','x') \g /dev/null
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
set request.jwt.claims = '{"aal":"aal2"}';
select pg_temp.t('errors: the same one is counted, not repeated', (select times=3 and people=1 and page='board' from admin_errors() where message='Oops'));
select pg_temp.t('errors: nothing typed is kept', (select message='bad value "…" for [email] at [id], ''…'' but not (reading ''title'') isn''t [number]' and page='unknown' and browser='unknown' from admin_errors() where message like 'bad value%') and exists(select 1 from admin_errors() where message='cut "…"'));
select admin_fix_error((select id from admin_errors() where message='Oops'),true) \g /dev/null
select pg_temp.t('errors: marked as fixed', (select fixed_at is not null from admin_errors() where message='Oops'));
select report_error('Oops','app.js:1:2','board','x') \g /dev/null
select pg_temp.t('errors: opens again if it comes back', (select fixed_at is null and times=4 from admin_errors() where message='Oops'));
select pg_temp.t('activity records who did what and why', (select string_agg(action||':'||about||':'||reason,',' order by created_at)='Suspended a team:Acme:Spam,Lifted a suspension:Acme:,Marked an error as fixed:Oops:' and bool_and(admin_email='c@x.com') from admin_activity()));
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('manage: a team owner cannot ban, or give free plans', pg_temp.says($q$select admin_ban('22222222-2222-2222-2222-222222222222',true,'x')$q$,'Only site admins') and pg_temp.says($q$select admin_set_plan(my_team(),'team8','x')$q$,'Only site admins') and pg_temp.fails($q$select set_free_plan('11111111-1111-1111-1111-111111111111',my_team(),'team8','x')$q$) and pg_temp.fails($q$select note_admin('11111111-1111-1111-1111-111111111111','x','x','x')$q$) and pg_temp.fails($q$update teams set free_plan='team20'$q$) and pg_temp.fails('select * from banned_people') and pg_temp.fails('delete from banned_people'));
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('ban: needs a reason, and never an admin', pg_temp.says($q$select admin_ban('22222222-2222-2222-2222-222222222222',true,'')$q$,'Give a reason') and pg_temp.says($q$select admin_ban(auth.uid(),true,'x')$q$,'Site admins can'));
reset role; insert into auth.sessions(user_id) values ('22222222-2222-2222-2222-222222222222'),('11111111-1111-1111-1111-111111111111'); set role authenticated;
select admin_ban('22222222-2222-2222-2222-222222222222',true,'Abuse') \g /dev/null
select pg_temp.t('ban: cannot be done twice, and shows in the list', pg_temp.says($q$select admin_ban('22222222-2222-2222-2222-222222222222',true,'x')$q$,'already been done') and (select p->>'banned'='true' from jsonb_array_elements(admin_team(current_setting('t.id')::uuid)->'people') p where p->>'id'='22222222-2222-2222-2222-222222222222'));
reset role; select pg_temp.t('ban: sign-ins end and new ones are refused', (select banned_until between now()+interval '90 years' and now()+interval '110 years' from auth.users where id='22222222-2222-2222-2222-222222222222') and (select count(*)=1 and bool_and(user_id='11111111-1111-1111-1111-111111111111') from auth.sessions));
insert into team_invites(team_id,email) select id,'b@x.com' from teams where owner_id='33333333-3333-3333-3333-333333333333'; set role authenticated;
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.t('ban: works at once, even with a sign-in still open', (my_access()->>'banned')::boolean and my_team() is null and (select count(*) from boards)=0 and (select count(*) from tickets)=0 and (select count(*) from team_members)=0 and pg_temp.fails($q$insert into ticket_comments(ticket_id,body) values (current_setting('a.id')::uuid,'x')$q$));
select pg_temp.t('ban: cannot start or join another team', pg_temp.fails($q$select create_team('New','B')$q$) and pg_temp.fails($q$select accept_invite((select id from my_invites()),'B')$q$));
reset role; delete from team_invites where email='b@x.com'; set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('ban: the rest of the team carries on', can_edit_board(current_setting('w.id')::uuid) and not (my_access()->>'banned')::boolean);
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select admin_ban('22222222-2222-2222-2222-222222222222',false,'') \g /dev/null
select admin_ban('11111111-1111-1111-1111-111111111111',true,'Abuse') \g /dev/null
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.t('ban lifted: everything is back', my_team() is not null and (select count(*) from boards)>1);
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('ban: an owner loses their powers too', not is_owner() and pg_temp.fails($q$select rename_team('x')$q$) and pg_temp.fails($q$select add_invite('q@x.com')$q$));
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select admin_ban('11111111-1111-1111-1111-111111111111',false,'') \g /dev/null
reset role; select pg_temp.t('ban lifted: can sign in again', (select bool_and(banned_until is null) from auth.users)); update app_settings set billing_enabled=true; set role authenticated;
select pg_temp.t('free for life: needs a real size and a reason', pg_temp.says($q$select admin_set_plan(current_setting('t.id')::uuid,'free','x')$q$,'Choose a size') and pg_temp.says($q$select admin_set_plan(current_setting('t.id')::uuid,'team8',' ')$q$,'Give a reason'));
select admin_set_plan(current_setting('t.id')::uuid,'team8','Friend') \g /dev/null
select pg_temp.t('free for life: shown as such', (select plan='team8' and free_for_life and status is null from admin_teams('acme',0)) and pg_temp.says($q$select admin_set_plan(current_setting('t.id')::uuid,'team8','x')$q$,'already been done'));
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('free for life: the team has that plan without paying', (my_access()->>'plan')='team8' and (my_access()->>'free_for_life')::boolean and can_edit_board(current_setting('w.id')::uuid));
reset role; insert into team_invites(team_id,email) select current_setting('t.id')::uuid,'z'||i||'@x.com' from generate_series(1,3) i; set role authenticated;
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('free for life: not smaller than the team', pg_temp.says($q$select admin_set_plan(current_setting('t.id')::uuid,'team2','x')$q$,'too small'));
select admin_set_plan(current_setting('t.id')::uuid,null,'Over') \g /dev/null
select pg_temp.t('downgraded: back on the free plan', (select plan='free' and not free_for_life from admin_teams('acme',0)));
reset role; delete from team_invites where email ~ '^z[0-9]@'; insert into subscriptions(team_id,plan,status,stripe_subscription_id) values (current_setting('t.id')::uuid,'team8','active','sub_x'); set role authenticated;
select pg_temp.t('a paying team goes through Stripe instead', pg_temp.says($q$select admin_set_plan(current_setting('t.id')::uuid,'team20','x')$q$,'paying through Stripe') and (select plan='team8' and status='active' from admin_teams('acme',0)));
reset role; delete from subscriptions; update app_settings set billing_enabled=false; set role service_role; select set_free_plan('33333333-3333-3333-3333-333333333333',current_setting('t.id')::uuid,'team8','Server') \g /dev/null
reset role; update teams set free_plan=null; set role authenticated;
select pg_temp.t('manage: every change is in the activity list', (select count(*) from admin_activity() where action in ('Banned an account','Lifted a ban','Made a team free for life','Ended free for life') and admin_email='c@x.com')=7);
set role anon; set request.jwt.claim.sub = ''; select count(report_error('flood '||chr(97+i/26)||chr(97+i%26),'p','board','x')) from generate_series(0,80) i \g /dev/null
set role authenticated; set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select report_error('Real problem','p','board','x') \g /dev/null
reset role; select pg_temp.t('errors: a flood from signed-out visitors is cut off, real ones still arrive', (select count(*) from error_reports where message like 'flood%')=49 and exists(select 1 from error_reports where message='Real problem'));
update error_reports set last_seen=now()-interval '31 days' where message<>'Real problem'; set role authenticated; select report_error('Real problem','p','board','x') \g /dev/null
reset role; select pg_temp.t('errors: forgotten after 30 days', (select count(*) from error_reports)=1); delete from site_admins; set role authenticated;
set request.jwt.claims = '{"aal":"aal2"}'; set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('admin: taken off the list, shut out at once', pg_temp.fails('select * from admin_activity()') and pg_temp.fails('select admin_numbers()'));
set request.jwt.claims = ''; set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

-- limits on invitations and emails
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
reset role; delete from email_log; delete from notifications; set role authenticated;
select pg_temp.t('email log is closed to the website', pg_temp.fails('select * from email_log') and pg_temp.fails('delete from email_log') and pg_temp.fails($q$select log_email(my_team(),'x@x.com','invite',null)$q$));
select add_invite('r@x.com') \g /dev/null
select add_invite('r@x.com') \g /dev/null
select cancel_invite(add_invite('r@x.com')) \g /dev/null
select pg_temp.t('three invitations a day to one address, even if cancelled', pg_temp.says($q$select add_invite(' R@x.com')$q$,'enough invitations') and not exists(select 1 from team_invites where email='r@x.com'));
reset role; insert into email_log(team_id,sender,email,kind) select gen_random_uuid(),gen_random_uuid(),'v@x.com','invite' from generate_series(1,5); set role authenticated;
select pg_temp.t('five a day to one address from all teams', pg_temp.says($q$select add_invite('v@x.com')$q$,'enough invitations'));
reset role; insert into email_log(team_id,sender,email,kind) select gen_random_uuid(),'11111111-1111-1111-1111-111111111111','o'||i||'@x.com','invite' from generate_series(1,26) i; set role authenticated;
select add_invite('s@x.com') \g /dev/null
select pg_temp.t('thirty a day from one person, even from a team since deleted', pg_temp.says($q$select add_invite('t@x.com')$q$,'30 invitations'));
reset role; update email_log set created_at=now()-interval '25 hours'; set role authenticated;
select add_invite('r@x.com') \g /dev/null
select pg_temp.t('allowed again the next day', exists(select 1 from team_invites where email='r@x.com'));
reset role; update email_log set created_at=now()-interval '3 days' where email<>'r@x.com'; set role authenticated;
select add_invite('r@x.com') \g /dev/null
reset role; select pg_temp.t('old entries are forgotten', not exists(select 1 from email_log where email<>'r@x.com') and (select count(*) from email_log)=5);
delete from team_invites where email in ('r@x.com','s@x.com'); delete from email_log; update team_members set email_me=true; set role authenticated;
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
insert into tickets(board_id,title,assignee_id) select id,'limits','11111111-1111-1111-1111-111111111111' from boards where name='B board';
update tickets set assignee_id=null where title='limits'; update tickets set assignee_id='11111111-1111-1111-1111-111111111111' where title='limits';
reset role; select pg_temp.t('same ticket given twice in a row sends one email', (select count(*) from notifications)=1); set role authenticated;
delete from tickets where title='limits';
reset role; select pg_temp.t('deleting the ticket does not reset the count', (select count(*) from notifications)=0 and (select count(*) from email_log where kind='assigned')=1);
insert into email_log(team_id,sender,email,kind) select gen_random_uuid(),gen_random_uuid(),(select email from team_members where user_id='11111111-1111-1111-1111-111111111111'),'comment' from generate_series(1,38); set role authenticated;
insert into tickets(board_id,title,assignee_id) select id,'limits','11111111-1111-1111-1111-111111111111' from boards where name='B board';
insert into ticket_comments(ticket_id,body) select id,'over the limit' from tickets where title='limits';
reset role; select pg_temp.t('forty a day to one person, and the comment is still saved', (select string_agg(kind,',') from notifications)='assigned' and exists(select 1 from ticket_comments where body='over the limit'));
delete from notifications; delete from email_log; insert into email_log(team_id,sender,email,kind) select (select id from teams where name='Acme'),gen_random_uuid(),'z'||i||'@x.com','comment' from generate_series(1,199) i; set role authenticated;
insert into ticket_comments(ticket_id,body) select id,'two hundredth' from tickets where title='limits'; insert into ticket_comments(ticket_id,body) select id,'one too many' from tickets where title='limits';
reset role; select pg_temp.t('two hundred a day from one team', (select string_agg(body,',') from notifications)='two hundredth'); delete from notifications; set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select make_owner('22222222-2222-2222-2222-222222222222') \g /dev/null
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select make_owner('11111111-1111-1111-1111-111111111111') \g /dev/null
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select make_owner('22222222-2222-2222-2222-222222222222') \g /dev/null
reset role; select pg_temp.t('a new owner is still told, once an hour', (select count(*)=2 and count(distinct user_id)=2 and bool_and(kind='owner') from notifications)); delete from notifications; delete from email_log; update team_members set email_me=false where user_id='11111111-1111-1111-1111-111111111111'; set role authenticated;
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select make_owner('11111111-1111-1111-1111-111111111111') \g /dev/null
delete from tickets where title='limits';

-- the bin. B deletes their own board, then A (the owner) sees it too
insert into tickets(board_id,title) select id,'in the bin' from boards where name='B board';
insert into ticket_comments(ticket_id,body) select id,'binned words' from tickets where title='in the bin';
insert into ticket_attachments(ticket_id,name,size) select id,'binned.txt',5 from tickets where title='in the bin';
select set_config('b.id',(select id::text from boards where name='B board'),false), set_config('b.n',(select count(*)::text from tickets where board_id=(select id from boards where name='B board')),false), set_config('all.n',(select count(*)::text from tickets),false) \g /dev/null
select delete_board(current_setting('b.id')::uuid) \g /dev/null
select pg_temp.t('bin: the board and its tickets disappear', not exists(select 1 from boards where name='B board') and not exists(select 1 from my_boards() where name='B board') and current_setting('b.n')::int>0 and (select count(*) from tickets)=current_setting('all.n')::int-current_setting('b.n')::int);
select pg_temp.t('bin: its comments and files are hidden', not exists(select 1 from ticket_comments where body='binned words') and not exists(select 1 from ticket_attachments where name='binned.txt'));
select pg_temp.t('bin: nothing can be added to it', not can_edit_board(current_setting('b.id')::uuid) and pg_temp.fails($q$insert into tickets(board_id,title) values (current_setting('b.id')::uuid,'x')$q$));
select pg_temp.t('bin: says what, who and until when', (select name='B board' and tickets=current_setting('b.n')::int and deleted_by='Bobby' and ends_at=deleted_at+interval '30 days' from my_bin()));
select pg_temp.t('bin: a member cannot delete for good', pg_temp.says($q$select purge_board(current_setting('b.id')::uuid)$q$,'owner') and pg_temp.fails('delete from boards'));
select pg_temp.t('bin: dates cannot be set directly', pg_temp.fails($q$update boards set deleted_at=null$q$));
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.t('bin: another team sees and changes nothing', (select count(*) from my_bin())=0 and pg_temp.fails($q$select restore_board(current_setting('b.id')::uuid)$q$));
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('bin: the owner sees everyone''s', (select count(*) from my_bin())=1);
begin; delete from tickets; delete from ticket_comments; delete from ticket_attachments; reset role;
select pg_temp.t('bin: the owner cannot delete parts of it', exists(select 1 from tickets where title='in the bin') and exists(select 1 from ticket_comments where body='binned words') and exists(select 1 from ticket_attachments where name='binned.txt'));
rollback;
select delete_board(current_setting('h.id')::uuid) \g /dev/null
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.t('bin: a member sees and puts back only their own', (select count(*) from my_bin())=1 and pg_temp.says($q$select restore_board(current_setting('h.id')::uuid)$q$,'isn''t in the bin'));
select restore_board(current_setting('b.id')::uuid) \g /dev/null
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('bin: a live board cannot be deleted for good', pg_temp.says($q$select purge_board(current_setting('b.id')::uuid)$q$,'isn''t in the bin'));
select restore_board(current_setting('h.id')::uuid) \g /dev/null
select pg_temp.t('bin: put back with every ticket', (select count(*) from my_bin())=0 and exists(select 1 from boards where name='B board') and (select count(*) from tickets)=current_setting('all.n')::int and exists(select 1 from ticket_comments where body='binned words') and exists(select 1 from ticket_attachments where name='binned.txt'));
delete from tickets where title='in the bin';
insert into boards(name) values ('Old one'),('Newer one');
insert into tickets(board_id,title) select id,'gone' from boards where name='Old one';
select delete_board(id) from (select id from boards where name in ('Old one','Newer one')) x \g /dev/null
reset role; update boards set deleted_at=now()-interval '31 days' where name='Old one'; set role authenticated;
select pg_temp.t('bin: not offered after 30 days', (select string_agg(name,',') from my_bin())='Newer one');
select count(*) from stray_files() \g /dev/null
reset role; select pg_temp.t('bin: removed for good after 30 days, not before', not exists(select 1 from boards where name='Old one') and not exists(select 1 from tickets where title='gone') and exists(select 1 from boards where name='Newer one')); set role authenticated;
select purge_board((select id from my_bin())) \g /dev/null
reset role; select pg_temp.t('bin: the owner can delete for good', not exists(select 1 from boards where name='Newer one')); set role authenticated;
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

-- plans: payments on
reset role; update app_settings set billing_enabled = true; set role authenticated;
select pg_temp.t('free: a member cannot comment', pg_temp.fails($q$insert into ticket_comments(ticket_id,body) values (current_setting('a.id')::uuid,'late')$q$));
select pg_temp.t('free: a member cannot add a file, and the team has less room', pg_temp.fails($q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('a.id')::uuid,'late',5)$q$) and (my_storage()->>'max')::bigint=50*1048576);
select pg_temp.t('free: a member can read but not change', (select count(*) from tickets)=5 and not (select bool_or(can_edit) from my_boards()) and pg_temp.fails($q$insert into tickets(board_id,title) values (current_setting('w.id')::uuid,'late')$q$) and pg_temp.fails($q$insert into boards(name) values ('late')$q$));
update tickets set title='late' where title='w1'; update boards set colour='pink';
select pg_temp.t('free: member edit has no effect', not exists(select 1 from tickets where title='late') and not exists(select 1 from boards where colour='pink'));
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.t('free: owner edits only the oldest board', (select count(*) from my_boards() where can_edit)=1 and (select my_access()->>'plan')='free');
select pg_temp.t('free: no second board', pg_temp.says($q$insert into boards(name) values ('late')$q$,'Board limit'));
select pg_temp.t('free: no invites', pg_temp.says($q$select add_invite('e@x.com')$q$,'team is full'));
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
insert into boards(name) values ('C only'); insert into tickets(board_id,title) select id,'c1' from boards;
select pg_temp.t('free: one board and its tickets work', (select count(*) from tickets)=1 and pg_temp.says($q$insert into boards(name) values ('two')$q$,'Board limit'));

-- each plan's size
reset role; insert into subscriptions(team_id,plan,status) select id,'team2','active' from teams where name='Acme'; set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select cancel_invite(current_setting('d.id')::uuid) \g /dev/null
select pg_temp.t('2-account plan: full with two people', pg_temp.says($q$select add_invite('e@x.com')$q$,'team is full'));
insert into tickets(board_id,title) values (current_setting('w.id')::uuid,'paid');
select pg_temp.t('paid: editing works, numbers continue', (select num from tickets where title='paid')=8 and (select bool_and(can_edit) from my_boards()));
create function pg_temp.fill(want int) returns int language plpgsql as $$ declare i int := 0; begin
  loop begin perform add_invite('p'||i||'@x.com'); i := i+1; exception when others then return i; end; exit when i > 40; end loop; return i; end $$;
reset role; delete from email_log; update subscriptions set plan='team8'; set role authenticated;
select pg_temp.t('8-account plan: room for 6 more', pg_temp.fill(8)=6);
reset role; delete from team_invites; delete from email_log; update subscriptions set plan='team15'; set role authenticated;
select pg_temp.t('15-account plan: room for 13 more', pg_temp.fill(15)=13);
reset role; delete from team_invites; delete from email_log; update subscriptions set plan='team20'; set role authenticated;
select pg_temp.t('20-account plan: room for 18 more', pg_temp.fill(20)=18);
reset role; delete from team_invites; insert into team_invites(team_id,email) select id,'d@x.com' from teams where name='Acme'; update auth.users set email_confirmed_at=now(); update subscriptions set plan='team2'; set role authenticated;
set request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.t('full team cannot be joined', pg_temp.says($q$select accept_invite((select id from my_invites()),'D')$q$,'team is full'));
reset role; update team_invites set expires_at=now()-interval '1 minute'; update subscriptions set plan='team8'; set role authenticated;
select pg_temp.t('expired invite is gone', (select count(*) from my_invites())=0);
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ begin for i in 1..47 loop insert into boards(name) values ('n'||i); end loop; end $$;
select pg_temp.t('51st board refused', (select count(*) from boards)=50 and pg_temp.says($q$insert into boards(name) values ('too many')$q$,'Board limit'));
select delete_board(id) from (select id from boards where name ~ '^n[0-9]+$' order by created_at limit 1) x \g /dev/null
insert into boards(name) values ('n99');
select pg_temp.t('bin: no putting back when the plan is full', pg_temp.says($q$select restore_board((select id from my_bin() where name ~ '^n'))$q$,'room for another'));
reset role; delete from boards where name ~ '^n[0-9]+$'; set role authenticated;

-- plan ends, removal, leaving, deleting accounts
reset role; update subscriptions set status='canceled'; set role authenticated;
select delete_board(current_setting('h.id')::uuid) \g /dev/null
select pg_temp.t('plan ended: owner can still delete', not exists(select 1 from boards where name='Home'));
select pg_temp.t('owner cannot leave or remove themselves', pg_temp.fails('select leave_team()') and pg_temp.fails($q$select remove_member('11111111-1111-1111-1111-111111111111')$q$));
reset role; update tickets set assignee_id='22222222-2222-2222-2222-222222222222' where title='w1'; set role authenticated;
select pg_temp.t('files: only the server can release them', pg_temp.fails($q$select release_files('22222222-2222-2222-2222-222222222222')$q$));
set role service_role; select release_files('22222222-2222-2222-2222-222222222222') \g /dev/null
reset role; select pg_temp.t('files: released but kept', (select count(*) from storage.objects where owner is null and owner_id is null)=1); set role authenticated;
select remove_member('22222222-2222-2222-2222-222222222222') \g /dev/null
select pg_temp.t('files: keep the name of someone who left', (select uploader_name='Bobby' from ticket_attachments where name='plan.pdf'));
select pg_temp.t('ticket and comment keep the name of someone who left', (select assignee='Bobby' and assignee_id is null from tickets where title='w1') and exists(select 1 from ticket_comments where author_name='Bobby'));
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.t('removed member loses access', (select count(*) from boards)=0 and (select count(*) from tickets)=0);
reset role; delete from auth.users where id='22222222-2222-2222-2222-222222222222';
select pg_temp.t('deleted person''s work stays with the team', (select count(*) from boards where name='B board')=1 and (select count(*) from tickets where title='from B' and created_by is null)=1);
set role anon;
select pg_temp.t('signed-out visitors blocked', pg_temp.fails('select * from boards') and pg_temp.fails('select * from tickets') and pg_temp.fails('select * from teams') and pg_temp.fails('select * from team_members') and pg_temp.fails('select * from ticket_comments') and pg_temp.fails('select * from notifications') and pg_temp.fails('select * from ticket_attachments') and pg_temp.fails('select stray_files()') and pg_temp.fails('select my_storage()') and (select count(*) from storage.objects)=0 and pg_temp.fails('select * from my_boards()') and pg_temp.fails($q$select create_team('a','b')$q$) and pg_temp.fails('select my_access()'));
reset role; delete from auth.users where id='11111111-1111-1111-1111-111111111111';
select pg_temp.t('deleting the owner removes the team', not exists(select 1 from teams where name='Acme') and not exists(select 1 from boards where name='B board'));

-- server functions: their role can use every table, and deleting a login takes an owned team with it
reset role; set request.jwt.claim.sub = '';
select pg_temp.t('server: its role can use every table', bool_and(has_table_privilege('service_role', c.oid, 'select') and has_table_privilege('service_role', c.oid, 'insert') and has_table_privilege('service_role', c.oid, 'update') and has_table_privilege('service_role', c.oid, 'delete'))) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r';
select pg_temp.t('server: visitors still cannot use the private ones', not bool_or(has_table_privilege(r, 'public.' || t, 'select'))) from unnest(array['anon','authenticated']) r, unnest(array['banned_people','site_admins','admin_log','error_reports','notifications','email_log','contact_messages']) t;
do $$ begin create role supabase_auth_admin; exception when duplicate_object then null; end $$;
grant usage on schema auth to supabase_auth_admin; grant all on all tables in schema auth to supabase_auth_admin;
insert into auth.users(id,email) values ('99999999-9999-9999-9999-999999999999','gone@x.com');
set role authenticated; set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
select create_team('Leaving','Gail') \g /dev/null
insert into boards(name) values ('Last'); insert into tickets(board_id,title,assignee_id) select id,'x',auth.uid() from boards;
reset role; set request.jwt.claim.sub = '';
set role supabase_auth_admin; set search_path = auth;
delete from auth.users where id = '99999999-9999-9999-9999-999999999999';
reset role; reset search_path;
select pg_temp.t('server: the sign-in server can delete an owner, and the team goes too', not exists (select 1 from teams where name='Leaving') and not exists (select 1 from boards where name='Last') and not exists (select 1 from team_members where email='gone@x.com'));

-- labels: each board has its own, tickets keep only that board's, and they follow the board
reset role; set request.jwt.claim.sub = ''; update app_settings set billing_enabled = false;
insert into auth.users(id,email) values ('88888888-8888-8888-8888-888888888888','lab@x.com'),('77777777-7777-7777-7777-777777777777','other@x.com');
set role authenticated; set request.jwt.claim.sub = '77777777-7777-7777-7777-777777777777';
select create_team('Others','Olu') \g /dev/null
insert into boards(name) values ('Theirs');
insert into labels(board_id,name,colour) select id,'Theirs','red' from boards;
set request.jwt.claim.sub = '88888888-8888-8888-8888-888888888888';
select create_team('Labelled','Lee') \g /dev/null
insert into boards(name) values ('L1'),('L2');
insert into labels(board_id,name,colour) select id,'  Bug   fix ','red' from boards where name='L1';
select pg_temp.t('labels: added to your own board, with the name tidied', (select name from labels)='Bug fix' and (select count(*) from labels)=1);
select pg_temp.t('labels: another team''s are hidden, and can''t be added to', (select count(*) from labels where name='Theirs')=0
  and pg_temp.fails($q$insert into labels(board_id,name) select id,'Sneaky' from boards where false union all select '00000000-0000-0000-0000-000000000001'::uuid,'Sneaky'$q$));
reset role; select set_config('l.theirs',(select id::text from labels where name='Theirs'),false), set_config('l.theirboard',(select id::text from boards where name='Theirs'),false); set role authenticated;
select pg_temp.t('labels: not on another team''s board', pg_temp.fails($q$insert into labels(board_id,name) values (current_setting('l.theirboard')::uuid,'Mine now')$q$));
select pg_temp.t('labels: names are unique on a board, ignoring case', pg_temp.says($q$insert into labels(board_id,name) select id,'BUG FIX' from boards where name='L1'$q$,'already has a label'));
insert into labels(board_id,name) select id,'Bug fix' from boards where name='L2';
select pg_temp.t('labels: the same name is fine on another board', (select count(*) from labels where name='Bug fix')=2);
insert into labels(board_id,name) select b.id,'L'||i from boards b, generate_series(2,20) i where b.name='L1';
select pg_temp.t('labels: 20 on a board at most', (select count(*) from labels l join boards b on b.id=l.board_id where b.name='L1')=20
  and pg_temp.says($q$insert into labels(board_id,name) select id,'One more' from boards where name='L1'$q$,'up to 20'));
insert into tickets(board_id,title,label_ids) select b.id,'labelled', array(select l.id from labels l where l.board_id=b.id and l.name in ('Bug fix','L2'))
  || array(select l.id from labels l where l.name='Bug fix' and l.board_id=b.id) || array(select l.id from labels l join boards o on o.id=l.board_id where o.name='L2') || current_setting('l.theirs')::uuid from boards b where b.name='L1';
select pg_temp.t('labels: a ticket keeps only its own board''s, each once', (select cardinality(label_ids) from tickets where title='labelled')=2);
select pg_temp.t('labels: 5 on a ticket at most', pg_temp.says($q$update tickets set label_ids = array(select l.id from labels l join boards b on b.id=l.board_id where b.name='L1' limit 6) where title='labelled'$q$,'up to 5'));
reset role; alter table tickets disable trigger tickets_before_write; update tickets set updated_at='2026-01-01' where title='labelled'; alter table tickets enable trigger tickets_before_write; set role authenticated;
delete from labels where name='L2' and board_id=(select id from boards where name='L1');
select pg_temp.t('labels: deleting one takes it off tickets, and marks them as changed', (select cardinality(label_ids)=1 and updated_at > '2026-01-02' from tickets where title='labelled'));
update labels set name='Defect', colour='purple' where name='Bug fix' and board_id=(select id from boards where name='L1');
select pg_temp.t('labels: can be renamed and recoloured', exists(select 1 from labels where name='Defect' and colour='purple'));
select pg_temp.t('labels: a board and team can''t be swapped', pg_temp.fails($q$update labels set board_id=(select id from boards where name='L2') where name='Defect'$q$) and pg_temp.fails($q$update labels set team_id=gen_random_uuid() where name='Defect'$q$));
select delete_board((select id from boards where name='L1')) \g /dev/null
select pg_temp.t('labels: hidden while their board is in the bin', not exists(select 1 from labels where name='Defect') and (select count(*) from labels)=1);
select restore_board((select id from my_bin() limit 1)) \g /dev/null
select pg_temp.t('labels: back with the board', exists(select 1 from labels where name='Defect'));
set role anon; set request.jwt.claim.sub = '';
select pg_temp.t('labels: visitors can''t see or add any', pg_temp.fails('select 1 from labels') and pg_temp.fails($q$insert into labels(board_id,name) values (gen_random_uuid(),'x')$q$));
reset role; update teams set suspended_at=now() where name='Labelled'; set role authenticated; set request.jwt.claim.sub = '88888888-8888-8888-8888-888888888888';
delete from labels where name='Defect'; update labels set name='Changed' where name='Defect';
select pg_temp.t('labels: a suspended team can''t change them', pg_temp.says($q$insert into labels(board_id,name) select id,'New' from boards where name='L2'$q$,'suspended') and exists(select 1 from labels where name='Defect'));
reset role; update teams set suspended_at=null where name='Labelled'; set role authenticated;
select delete_board((select id from boards where name='L1')) \g /dev/null
select purge_board((select id from my_bin() limit 1)) \g /dev/null
select pg_temp.t('labels: clearing a board from the bin takes its labels', (select count(*) from labels)=1);
reset role; set role supabase_auth_admin; set search_path = auth;
delete from auth.users where id in ('88888888-8888-8888-8888-888888888888','77777777-7777-7777-7777-777777777777');
reset role; reset search_path;
select pg_temp.t('labels: deleting the owner takes the team''s labels too', not exists(select 1 from labels));
select pg_temp.t('labels: the server functions can use them', has_table_privilege('service_role','public.labels','select') and has_table_privilege('service_role','public.labels','delete'));
-- checklists: steps on a ticket, changed by anyone who can edit its board
insert into auth.users(id,email) values ('88888888-8888-8888-8888-888888888888','chk@x.com'),('77777777-7777-7777-7777-777777777777','other@x.com');
set role authenticated; set request.jwt.claim.sub = '77777777-7777-7777-7777-777777777777';
select create_team('Others','Olu') \g /dev/null
insert into boards(name) values ('Theirs'); insert into tickets(board_id,title) select id,'theirs' from boards;
insert into ticket_steps(ticket_id,body) select id,'Their step' from tickets;
select set_config('k.theirs',(select id::text from tickets),false) \g /dev/null
set request.jwt.claim.sub = '88888888-8888-8888-8888-888888888888';
select create_team('Checkers','Cho') \g /dev/null
insert into boards(name) values ('K1'); insert into tickets(board_id,title) select id,'listed' from boards;
select set_config('k.id',(select id::text from tickets),false) \g /dev/null
insert into ticket_steps(ticket_id,body) select current_setting('k.id')::uuid, x from unnest(array['  First   step ','Second','Third']) x;
select pg_temp.t('checklists: steps are added in order, tidied', (select string_agg(body,',' order by created_at,id) from ticket_steps)='First step,Second,Third');
select pg_temp.t('checklists: the ticket counts them', (select steps=3 and steps_done=0 from tickets));
reset role; alter table tickets disable trigger tickets_before_write; update tickets set updated_at='2026-01-01' where title='listed'; alter table tickets enable trigger tickets_before_write; set role authenticated;
update ticket_steps set done=true where body='Second';
select pg_temp.t('checklists: a tick is counted, and marks the ticket as changed', (select steps=3 and steps_done=1 and updated_at > '2026-01-02' from tickets));
update ticket_steps set body='2nd' where body='Second'; delete from ticket_steps where body='Third';
select pg_temp.t('checklists: steps can be reworded and deleted', (select string_agg(body,',' order by created_at,id) from ticket_steps)='First step,2nd' and (select steps=2 and steps_done=1 from tickets));
select pg_temp.t('checklists: empty and very long steps are refused', pg_temp.fails($q$insert into ticket_steps(ticket_id,body) values (current_setting('k.id')::uuid,'   ')$q$) and pg_temp.fails($q$insert into ticket_steps(ticket_id,body) values (current_setting('k.id')::uuid,repeat('x',201))$q$));
select pg_temp.t('checklists: the totals, team and ticket can''t be set by hand', pg_temp.fails('update tickets set steps=9') and pg_temp.fails('update tickets set steps_done=9') and pg_temp.fails($q$insert into tickets(board_id,title,steps) select id,'x',9 from boards$q$)
  and pg_temp.fails('update ticket_steps set team_id=gen_random_uuid()') and pg_temp.fails($q$update ticket_steps set ticket_id=current_setting('k.theirs')::uuid$q$));
update ticket_steps set done=true where ticket_id=current_setting('k.theirs')::uuid; delete from ticket_steps where ticket_id=current_setting('k.theirs')::uuid;
select pg_temp.t('checklists: another team''s are hidden, and can''t be added to', not exists(select 1 from ticket_steps where body='Their step') and pg_temp.fails($q$insert into ticket_steps(ticket_id,body) values (current_setting('k.theirs')::uuid,'Sneaky')$q$));
reset role; select pg_temp.t('checklists: nor changed', exists(select 1 from ticket_steps where body='Their step' and not done)); set role authenticated;
insert into ticket_steps(ticket_id,body) select current_setting('k.id')::uuid,'S'||i from generate_series(3,50) i;
select pg_temp.t('checklists: 50 steps at most', (select steps from tickets)=50 and pg_temp.says($q$insert into ticket_steps(ticket_id,body) values (current_setting('k.id')::uuid,'One more')$q$,'up to 50'));
select delete_board((select id from boards where name='K1')) \g /dev/null
update ticket_steps set done=true;
select pg_temp.t('checklists: hidden while their board is in the bin', not exists(select 1 from ticket_steps));
select restore_board((select id from my_bin() limit 1)) \g /dev/null
select pg_temp.t('checklists: back with the board, unchanged', (select count(*) from ticket_steps)=50 and (select steps_done from tickets)=1);
set role anon; set request.jwt.claim.sub = '';
select pg_temp.t('checklists: visitors can''t see or add any', pg_temp.fails('select 1 from ticket_steps') and pg_temp.fails($q$insert into ticket_steps(ticket_id,body) values (gen_random_uuid(),'x')$q$));
reset role; update teams set suspended_at=now() where name='Checkers'; set role authenticated; set request.jwt.claim.sub = '88888888-8888-8888-8888-888888888888';
update ticket_steps set done=true; delete from ticket_steps;
select pg_temp.t('checklists: a suspended team can''t change them', pg_temp.fails($q$insert into ticket_steps(ticket_id,body) values (current_setting('k.id')::uuid,'New')$q$) and (select count(*)=50 and count(*) filter (where done)=1 from ticket_steps));
reset role; update teams set suspended_at=null where name='Checkers';
set role authenticated;
delete from tickets where title='listed';
select pg_temp.t('checklists: deleting a ticket takes its steps', not exists(select 1 from ticket_steps));
reset role; set role supabase_auth_admin; set search_path = auth;
delete from auth.users where id in ('88888888-8888-8888-8888-888888888888','77777777-7777-7777-7777-777777777777');
reset role; reset search_path;
select pg_temp.t('checklists: deleting the owner takes the team''s steps too', not exists(select 1 from ticket_steps));
select pg_temp.t('checklists: the server functions can use them', has_table_privilege('service_role','public.ticket_steps','select') and has_table_privilege('service_role','public.ticket_steps','delete'));
-- Importing: a team of two and a board, and another team's board
reset role; insert into auth.users(id,email) values ('99999999-9999-9999-9999-999999999991','imp@x.com'),('99999999-9999-9999-9999-999999999992','mate@x.com'),('99999999-9999-9999-9999-999999999993','other@x.com');
set role authenticated; set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999993';
select create_team('Others','Olu') \g /dev/null
insert into boards(name) values ('Theirs'); select set_config('i.theirs',(select id::text from boards),false) \g /dev/null
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999991';
select create_team('Importers','Ida') \g /dev/null
insert into boards(name) values ('J1'); select set_config('i.b',(select id::text from boards),false) \g /dev/null
insert into labels(board_id,name) values (current_setting('i.b')::uuid,'bug');
reset role; insert into team_members(user_id,team_id,name,email) select '99999999-9999-9999-9999-999999999992',id,'Mo','mate@x.com' from teams where name='Importers'; set role authenticated;
select set_config('i.n', import_tickets(current_setting('i.b')::uuid, jsonb_build_array(
  jsonb_build_object('title','One','description','d','status','done','priority','Low','assignee','Sam Old','assignee_id',null,'due_date','2027-01-30','label_ids',(select jsonb_agg(id) from labels)),
  jsonb_build_object('title','Two','status','backlog','priority','High','assignee_id','99999999-9999-9999-9999-999999999992')))::text, false) \g /dev/null
select pg_temp.t('import: tickets are added in order, with everything they had', current_setting('i.n')='2' and (select string_agg(num||title||status||assignee||cardinality(label_ids),',' order by num) from tickets)='1OnedoneSam Old1,2TwobacklogMo0' and (select due_date from tickets where num=1)='2027-01-30');
reset role; select pg_temp.t('import: nobody is emailed', not exists(select 1 from notifications where user_id='99999999-9999-9999-9999-999999999992')); set role authenticated;
insert into tickets(board_id,title,assignee_id) values (current_setting('i.b')::uuid,'By hand','99999999-9999-9999-9999-999999999992');
reset role; select pg_temp.t('import: but they are for tickets made afterwards', (select count(*) from notifications where user_id='99999999-9999-9999-9999-999999999992')=1); set role authenticated;
select pg_temp.t('import: one bad ticket means none are added', pg_temp.fails($q$select import_tickets(current_setting('i.b')::uuid,'[{"title":"Fine","status":"todo","priority":"Low"},{"title":"Bad","status":"nope","priority":"Low"}]')$q$) and not exists(select 1 from tickets where title='Fine'));
select pg_temp.t('import: 100 at a time, as a list', pg_temp.says($q$select import_tickets(current_setting('i.b')::uuid,(select jsonb_agg('{"title":"x","status":"todo","priority":"Low"}'::jsonb) from generate_series(1,101)))$q$,'Up to 100') and pg_temp.fails($q$select import_tickets(current_setting('i.b')::uuid,'{}')$q$));
-- Checklists, which only Trello's file has
select import_tickets(current_setting('i.b')::uuid,'[{"title":"No list","status":"todo","priority":"Low"},{"title":"Has list","status":"todo","priority":"Low","steps":[{"body":"b first","done":true},{"body":" a  second "},{"body":"b first","done":false}]},{"title":"Has one","status":"todo","priority":"Low","steps":[{"body":"only","done":true}]}]') \g /dev/null
select pg_temp.t('import: checklists go on the right tickets, in order and ticked', (select string_agg(t.title||':'||s.body||':'||s.done, ',' order by t.num, s.created_at) from tickets t join ticket_steps s on s.ticket_id=t.id)='Has list:b first:true,Has list:a second:false,Has list:b first:false,Has one:only:true' and (select string_agg(steps||'/'||steps_done, ',' order by num) from tickets where title in ('No list','Has list','Has one'))='0/0,3/1,1/1');
select pg_temp.t('import: a checklist over 50 steps means none are added', pg_temp.says($q$select import_tickets(current_setting('i.b')::uuid,(select jsonb_build_array(jsonb_build_object('title','Long','status','todo','priority','Low','steps',jsonb_agg('{"body":"x"}'::jsonb))) from generate_series(1,51)))$q$,'up to 50') and not exists(select 1 from tickets where title='Long'));
delete from tickets where title in ('No list','Has list','Has one');
-- Comments, which keep their writer's name and date but belong to nobody here
select set_config('i.t',(select id::text from tickets where title='By hand'),false) \g /dev/null
create function pg_temp.said(items text, board text default 'i.b') returns int language sql as $$ select import_comments(current_setting(board)::uuid,'Trello',replace(items,'HERE',current_setting('i.t'))::jsonb) $$;
select set_config('i.n',pg_temp.said('[{"ticket":"HERE","id":"a2","by":"Tom Reed","at":"2025-03-02T10:00:00Z","body":"Second"},{"ticket":"HERE","id":"a1","by":"","at":"2025-03-01T10:00:00Z","body":"First"},{"ticket":"HERE","id":"a1","by":"Twice","at":"2025-03-01T10:00:00Z","body":"Twice"},{"ticket":"HERE","id":"a3","by":"Tom Reed","at":"2999-01-01","body":"@Mo later"},{"ticket":"99999999-9999-9999-9999-999999999999","id":"a4","by":"x","at":"2025-01-01","body":"No such ticket"}]')::text,false) \g /dev/null
select pg_temp.t('imported comments: names and dates are kept, in the past, once each', current_setting('i.n')='3' and (select string_agg(source_id||source||(author_id is null)||cardinality(mentions), ',' order by created_at) from ticket_comments)='a1Trellotrue0,a2Trellotrue0,a3Trellotrue0' and (select author_name||created_at::date from ticket_comments where source_id='a2')='Tom Reed2025-03-02' and not exists(select 1 from ticket_comments where created_at>now()));
select set_config('i.n',pg_temp.said('[{"ticket":"HERE","id":"a2","by":"Tom Reed","at":"2025-03-02T10:00:00Z","body":"Second"},{"ticket":"HERE","id":"a5","by":"Tom Reed","at":"2025-03-05T10:00:00Z","body":"Fifth"}]')::text,false) \g /dev/null
select pg_temp.t('imported comments: again adds only what is missing', current_setting('i.n')='1' and (select count(*) from ticket_comments)=4);
reset role; select pg_temp.t('imported comments: nobody is emailed', not exists(select 1 from notifications where kind in ('comment','mention') and ticket_id=current_setting('i.t')::uuid)); set role authenticated;
select pg_temp.t('imported comments: the website can''t write one itself', pg_temp.says($q$insert into ticket_comments(ticket_id,body,source,source_id) values (current_setting('i.t')::uuid,'x','Trello','z')$q$,'permission denied') and pg_temp.says($q$update ticket_comments set source=null$q$,'permission denied') and pg_temp.says($q$insert into ticket_comments(ticket_id,body,author_name) values (current_setting('i.t')::uuid,'x','Boss')$q$,'permission denied'));
insert into ticket_comments(ticket_id,body) values (current_setting('i.t')::uuid,'mine');
select pg_temp.t('imported comments: an ordinary one is still from whoever wrote it', (select author_id='99999999-9999-9999-9999-999999999991' and source is null and author_name='Ida' from ticket_comments where body='mine'));
select pg_temp.t('imported comments: 200 at a time, as a list, from places we know', pg_temp.says($q$select import_comments(current_setting('i.b')::uuid,'Trello',(select jsonb_agg('{}'::jsonb) from generate_series(1,201)))$q$,'Up to 200') and pg_temp.says($q$select import_comments(current_setting('i.b')::uuid,'Trello',null)$q$,'Up to 200') and pg_temp.says($q$select import_comments(current_setting('i.b')::uuid,'Me','[]')$q$,'only come from') and pg_temp.says($q$select import_comments(current_setting('i.b')::uuid,null,'[]')$q$,'only come from'));
select pg_temp.t('imported comments: an empty or huge one means none are added', pg_temp.fails($q$select pg_temp.said('[{"ticket":"HERE","id":"b1","by":"x","at":"2025-01-01","body":"ok"},{"ticket":"HERE","id":"b2","by":"x","at":"2025-01-01","body":" "}]')$q$) and not exists(select 1 from ticket_comments where source_id='b1'));
select pg_temp.t('imported comments: not onto another team''s board, or a ticket on another board', pg_temp.says($q$select pg_temp.said('[]','i.theirs')$q$,'can''t add') and pg_temp.says($q$select import_comments(null,'Trello','[]')$q$,'can''t add'));
delete from ticket_comments;
select pg_temp.t('import: not onto another team''s board', pg_temp.fails($q$select import_tickets(current_setting('i.theirs')::uuid,'[{"title":"Sneaky","status":"todo","priority":"Low"}]')$q$));
select pg_temp.t('import: nor given to someone in another team', pg_temp.fails($q$select import_tickets(current_setting('i.b')::uuid,'[{"title":"x","status":"todo","priority":"Low","assignee_id":"99999999-9999-9999-9999-999999999993"}]')$q$));
reset role; update teams set suspended_at=now() where name='Importers'; set role authenticated;
select pg_temp.t('imported comments: not by a suspended team', pg_temp.says($q$select import_comments(current_setting('i.b')::uuid,'Trello','[]')$q$,'can''t add'));
select pg_temp.t('import: not by a suspended team', pg_temp.fails($q$select import_tickets(current_setting('i.b')::uuid,'[{"title":"x","status":"todo","priority":"Low"}]')$q$));
set role anon; set request.jwt.claim.sub = '';
select pg_temp.t('imported comments: not by visitors', pg_temp.says($q$select import_comments(current_setting('i.b')::uuid,'Trello','[]')$q$,'permission denied'));
select pg_temp.t('import: not by visitors', pg_temp.fails($q$select import_tickets(current_setting('i.b')::uuid,'[]')$q$));
reset role; update teams set suspended_at=null where name='Importers';
-- Columns and people from an import. Ida's team (Importers) and Olu's (Others) are from above
set role authenticated; set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999993';
insert into board_columns(board_id,name,status) values (current_setting('i.theirs')::uuid,'Theirs','doing'); select set_config('i.tc',(select id::text from board_columns where name='Theirs'),false) \g /dev/null
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999991';
insert into boards(name) values ('C1'); select set_config('i.c',(select id::text from boards where name='C1'),false) \g /dev/null
insert into board_columns(board_id,name,status) values (current_setting('i.c')::uuid,'  Next   Up ','todo'),(current_setting('i.c')::uuid,'Deployed','done');
select set_config('i.next',(select id::text from board_columns where name='Next Up'),false), set_config('i.dep',(select id::text from board_columns where name='Deployed'),false) \g /dev/null
insert into tickets(board_id,title,status,column_id) values (current_setting('i.c')::uuid,'c1','review',current_setting('i.next')::uuid);
select pg_temp.t('columns: a ticket in one takes its status', (select status='todo' and column_id::text=current_setting('i.next') from tickets where title='c1'));
update tickets set column_id=current_setting('i.dep')::uuid, archived=true where title='c1';
select pg_temp.t('columns: moving to one that counts as done allows archiving', (select status='done' and archived from tickets where title='c1'));
update tickets set status='doing' where title='c1';
select pg_temp.t('columns: changing only the status puts it in the column for that', (select status='doing' and not archived and column_id=(select id from board_columns where board_id=current_setting('i.c')::uuid and name='In progress') from tickets where title='c1'));
update tickets set column_id=current_setting('i.next')::uuid where title='c1'; update board_columns set status='done', colour='pink' where name='Next Up';
select pg_temp.t('columns: its tickets are finished when it is', (select status='done' and column_id::text=current_setting('i.next') from tickets where title='c1'));
update board_columns set status='doing' where name='Next Up';
select pg_temp.t('columns: and not when it isn''t', (select status='doing' and column_id::text=current_setting('i.next') from tickets where title='c1'));
select pg_temp.t('columns: names are tidied, and can''t repeat', exists(select 1 from board_columns where name='Next Up') and pg_temp.says($q$insert into board_columns(board_id,name,status) values (current_setting('i.c')::uuid,'next up','todo')$q$,'already has') and pg_temp.says($q$insert into board_columns(board_id,name,status) values (current_setting('i.c')::uuid,'In Progress','doing')$q$,'already has'));
select pg_temp.t('columns: the backlog can''t have any', pg_temp.fails($q$insert into board_columns(board_id,name,status) values (current_setting('i.c')::uuid,'Later','backlog')$q$));
select pg_temp.t('columns: a ticket can''t use another board''s', pg_temp.fails($q$insert into tickets(board_id,title,column_id) values (current_setting('i.b')::uuid,'x',current_setting('i.next')::uuid)$q$) and pg_temp.fails($q$update tickets set column_id=current_setting('i.tc')::uuid where title='c1'$q$));
update board_columns set name='Hacked' where id=current_setting('i.tc')::uuid; delete from board_columns where id=current_setting('i.tc')::uuid;
select pg_temp.t('columns: another team''s are hidden, and can''t be added to', not exists(select 1 from board_columns where id=current_setting('i.tc')::uuid) and pg_temp.fails($q$insert into board_columns(board_id,name,status) values (current_setting('i.theirs')::uuid,'Sneaky','todo')$q$));
reset role; select pg_temp.t('columns: nor changed', exists(select 1 from board_columns where name='Theirs')); set role authenticated;
select import_tickets(current_setting('i.c')::uuid, jsonb_build_array(jsonb_build_object('title','c2','status','todo','priority','Low','assignee','Sam Lee','column_id',current_setting('i.dep')), jsonb_build_object('title','c3','status','todo','priority','Low','assignee','SAM LEE'), jsonb_build_object('title','c4','status','todo','priority','Low','assignee','Someone Else'))) \g /dev/null
select pg_temp.t('columns: the import can use them', (select status='done' and column_id::text=current_setting('i.dep') from tickets where title='c2'));
delete from board_columns where name='Deployed';
select pg_temp.t('columns: deleting one moves its tickets to another like it', (select status='done' and column_id=(select id from board_columns where board_id=current_setting('i.c')::uuid and name='Done') from tickets where title='c2'));
select pg_temp.t('columns: a new board has four, each with a colour, in order', (select array_agg(c.name||' '||c.colour order by array_position(b.column_order,c.id::text))='{To do orange,In progress blue,Review teal,Done purple}' from boards b join board_columns c on c.board_id=b.id where b.id=current_setting('i.b')::uuid and c.status in ('todo','doing','review','done') and c.name in ('To do','In progress','Review','Done')));
select pg_temp.t('columns: a new one goes beside those like it', (select b.column_order[2]=current_setting('i.next') from boards b where b.id=current_setting('i.c')::uuid));
update tickets set status='done' where board_id=current_setting('i.c')::uuid; update tickets set archived=true where board_id=current_setting('i.c')::uuid and status='done' and not archived;
select pg_temp.t('undo: tickets archived together share a time, to the microsecond, which finds them again', (select count(*)>1 and count(distinct updated_at)=1 and bool_and(archived) from tickets where board_id=current_setting('i.c')::uuid));
select set_config('i.at',(select to_json(max(updated_at))#>>'{}' from tickets where board_id=current_setting('i.c')::uuid),false) \g /dev/null
update tickets set archived=false where board_id=current_setting('i.c')::uuid and archived and updated_at=current_setting('i.at')::timestamptz;
select pg_temp.t('undo: and puts them all back', (select bool_and(not archived and status='done') from tickets where board_id=current_setting('i.c')::uuid));
update tickets set status='todo' where board_id=current_setting('i.c')::uuid and title in ('c3','c4'); update tickets set status='doing' where board_id=current_setting('i.c')::uuid and title='c1';
select pg_temp.t('columns: only the shared colours', pg_temp.fails($q$update board_columns set colour='red;x' where name='Next Up'$q$));
select pg_temp.t('columns: the last finished one stays, and stays finished', pg_temp.says($q$delete from board_columns where board_id=current_setting('i.c')::uuid and name='Done'$q$,'at least one finished') and pg_temp.says($q$update board_columns set status='doing' where board_id=current_setting('i.c')::uuid and name='Done'$q$,'at least one finished'));
update board_columns set name='Doing now' where board_id=current_setting('i.c')::uuid and name='In progress'; delete from board_columns where board_id=current_setting('i.c')::uuid and name in ('To do','Doing now');
select pg_temp.t('columns: the usual ones can be renamed and deleted, keeping their tickets', not exists(select 1 from board_columns where board_id=current_setting('i.c')::uuid and name in ('To do','Doing now','In progress')) and (select count(*)=2 and bool_and(status<>'done' and column_id is not null) from tickets where board_id=current_setting('i.c')::uuid and title in ('c3','c4')));
select pg_temp.t('columns: the last one that isn''t finished stays', pg_temp.says($q$delete from board_columns where board_id=current_setting('i.c')::uuid and status<>'done'$q$,'isn''t finished'));
select pg_temp.t('columns: the homepage gets their names, colours and counts', (select bool_and((select sum((x->>'tickets')::int) from jsonb_array_elements(m.columns) x)=m.total-m.backlog) and count(*)=1 and bool_and(m.columns->0 ? 'colour') from my_boards() m where m.id=current_setting('i.c')::uuid));
insert into board_columns(board_id,name,status) select current_setting('i.c')::uuid,'N'||i,'todo' from generate_series(1,14-(select count(*)::int from board_columns where board_id=current_setting('i.c')::uuid)) i;
select pg_temp.t('columns: 14 at most', pg_temp.says($q$insert into board_columns(board_id,name,status) values (current_setting('i.c')::uuid,'More','todo')$q$,'up to 14'));
update boards set column_order=array['done',current_setting('i.next'),'todo'] where name='C1';
select pg_temp.t('columns: a board keeps their order', (select column_order[1]='done' and cardinality(column_order)=3 from boards where name='C1'));
select pg_temp.t('columns: the order can''t be used to store other things', pg_temp.fails($q$update boards set column_order=array[repeat('x',900)] where name='C1'$q$) and pg_temp.fails($q$update boards set column_order=(select array_agg('x') from generate_series(1,21)) where name='C1'$q$));
update boards set column_order=array['done'] where id=current_setting('i.theirs')::uuid;
reset role; select pg_temp.t('columns: another team''s order can''t be changed', (select cardinality(column_order)>1 from boards where id=current_setting('i.theirs')::uuid)); set role authenticated;
select pg_temp.t('columns: the board and team can''t be changed', pg_temp.fails('update board_columns set team_id=gen_random_uuid()') and pg_temp.fails('update board_columns set board_id=gen_random_uuid()'));
select delete_board(current_setting('i.c')::uuid) \g /dev/null
select pg_temp.t('columns: hidden while their board is in the bin', not exists(select 1 from board_columns where board_id=current_setting('i.c')::uuid));
select restore_board(current_setting('i.c')::uuid) \g /dev/null

select expect_people(array['Sam Lee',' sam  lee ','','Ida','Kay']) \g /dev/null
select expect_people(array['Kay']) \g /dev/null
select pg_temp.t('expected people: listed once each, without the team or blanks', (select string_agg(lower(name),',' order by lower(name)) from expected_people)='kay,sam lee');
select pg_temp.t('expected people: only through the functions', pg_temp.fails($q$insert into expected_people(team_id,name) select id,'x' from teams$q$) and pg_temp.fails($q$update expected_people set email='x@x.com'$q$) and pg_temp.fails('delete from expected_people'));
select pg_temp.t('expected people: 100 at most', pg_temp.says($q$select expect_people((select array_agg('P'||i) from generate_series(1,99) i))$q$,'Up to 100'));
select set_config('i.sam',(select id::text from expected_people where lower(name)='sam lee'),false), set_config('i.kay',(select id::text from expected_people where name='Kay'),false) \g /dev/null
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999992';
select pg_temp.t('expected people: only the owner sees or changes them', not exists(select 1 from expected_people) and pg_temp.fails($q$select expect_at(current_setting('i.sam')::uuid,'x@x.com')$q$) and pg_temp.fails($q$select forget_person(current_setting('i.sam')::uuid)$q$));
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999993';
select forget_person(current_setting('i.sam')::uuid) \g /dev/null
select pg_temp.t('expected people: another team''s owner can''t either', not exists(select 1 from expected_people) and pg_temp.fails($q$select expect_at(current_setting('i.sam')::uuid,'x@x.com')$q$));
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999991';
select forget_person(current_setting('i.kay')::uuid) \g /dev/null
select expect_at(current_setting('i.sam')::uuid,' Sam@X.com ') \g /dev/null
select add_invite('sam@x.com') \g /dev/null
select pg_temp.t('expected people: can be taken off the list, or given an address', (select string_agg(email,',') from expected_people)='sam@x.com');
reset role; insert into auth.users(id,email,email_confirmed_at) values ('99999999-9999-9999-9999-999999999994','sam@x.com',now()); set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999994';
select accept_invite((select id from my_invites() limit 1),'Samuel') \g /dev/null
select pg_temp.t('expected people: once they join, their imported tickets are theirs', (select string_agg(title,',' order by title) from tickets where assignee_id='99999999-9999-9999-9999-999999999994' and assignee='Samuel')='c2,c3' and (select assignee='Someone Else' and assignee_id is null from tickets where title='c4'));
reset role; select pg_temp.t('expected people: and they come off the list', not exists(select 1 from expected_people));
set role anon; set request.jwt.claim.sub = '';
select pg_temp.t('columns and expected people: closed to visitors', pg_temp.fails('select 1 from board_columns') and pg_temp.fails('select 1 from expected_people') and pg_temp.fails($q$select expect_people(array['x'])$q$));
reset role; update teams set suspended_at=now() where name='Importers'; set role authenticated; set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999991';
select pg_temp.t('columns and expected people: closed to a suspended team', pg_temp.fails($q$insert into board_columns(board_id,name,status) values (current_setting('i.b')::uuid,'New','todo')$q$) and pg_temp.fails($q$select expect_people(array['x'])$q$));
reset role; update teams set suspended_at=null where name='Importers';
select pg_temp.t('columns and expected people: the server functions can use them', has_table_privilege('service_role','public.board_columns','delete') and has_table_privilege('service_role','public.expected_people','delete'));
update tickets set column_id=(select id from board_columns where name='N1') where board_id=current_setting('i.c')::uuid;
delete from boards where name='C1';
select pg_temp.t('columns: deleting a board for good takes them, with tickets in them', not exists(select 1 from board_columns where name='N1') and not exists(select 1 from tickets where board_id=current_setting('i.c')::uuid));
-- Several teams. Pat owns East and is in West, which Quin owns. Rae is only in East.
reset role; set request.jwt.claim.sub = '';
insert into auth.users (id,email,email_confirmed_at) values ('88888888-8888-8888-8888-888888888881','pat@x.com',now()),('88888888-8888-8888-8888-888888888882','quin@x.com',now()),('88888888-8888-8888-8888-888888888883','rae@x.com',now());
create function pg_temp.as_who(who int, team text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '88888888-8888-8888-8888-88888888888'||who, false), set_config('request.headers', case when team is null then '' else json_build_object('x-team', case when team = '' then '' else coalesce(nullif(current_setting('m.'||team, true), ''), team) end)::text end, false) $$;
grant execute on all functions in schema pg_temp to authenticated, anon; set role authenticated;
select pg_temp.as_who(1,null) \g /dev/null
select set_config('m.east', create_team('East','Pat')::text, false) \g /dev/null
select save_profile('Pat','pink',null,true) \g /dev/null
select pg_temp.as_who(2,null) \g /dev/null
select set_config('m.west', create_team('West','Quin')::text, false) \g /dev/null
insert into boards(name) values ('West board'); insert into tickets(board_id,title) select id,'west ticket' from boards;
select set_config('m.wb',(select id::text from boards),false), set_config('m.wt',(select id::text from tickets),false) \g /dev/null
select add_invite('pat@x.com') \g /dev/null
select pg_temp.as_who(1,'east') \g /dev/null
insert into boards(name) values ('East board'); insert into tickets(board_id,title,assignee_id) select id,'east ticket','88888888-8888-8888-8888-888888888881' from boards;
select set_config('m.eb',(select id::text from boards),false), set_config('m.et',(select id::text from tickets),false) \g /dev/null
select add_invite('rae@x.com') \g /dev/null
select pg_temp.t('teams: naming one you''re only invited to gives nothing', (select pg_temp.as_who(1,'west')) is null and my_team() is null and (select count(*) from boards)=0 and not is_owner());
select pg_temp.as_who(1,'east') \g /dev/null
select accept_invite((select id from my_invites()),'Pat') \g /dev/null
select pg_temp.t('teams: joining a second one leaves the first open', (select name from boards)='East board' and is_owner());
select pg_temp.t('teams: the list has both, and says which you own', (select jsonb_agg(x-'id') from jsonb_array_elements(my_access()->'teams') x)='[{"name":"East","is_owner":true},{"name":"West","is_owner":false}]');
select pg_temp.t('teams: without a choice, the first one joined is open', (select pg_temp.as_who(1,null)) is null and my_team()=current_setting('m.east')::uuid);
select pg_temp.t('teams: an empty choice is the same as none', (select pg_temp.as_who(1,'')) is null and my_team()=current_setting('m.east')::uuid);
select pg_temp.t('teams: a wrong choice gives nothing, not another team', (select pg_temp.as_who(1,'nonsense')) is null and my_team() is null and (select count(*) from boards)+(select count(*) from tickets)+(select count(*) from team_members)=0 and pg_temp.fails($q$insert into boards(name) values ('x')$q$));
select pg_temp.as_who(1,'west') \g /dev/null
select pg_temp.t('teams: switching shows only that team', (select string_agg(name,',') from boards)='West board' and (select string_agg(title,',') from tickets)='west ticket' and (select string_agg(name,',' order by name) from team_members)='Pat,Quin' and (select string_agg(name,',') from my_boards())='West board' and my_access()->>'team_name'='West');
select pg_temp.t('teams: owning one gives nothing extra in another', not is_owner() and pg_temp.fails($q$select rename_team('Mine')$q$) and pg_temp.fails($q$select add_invite('z@x.com')$q$) and pg_temp.fails($q$select remove_member('88888888-8888-8888-8888-888888888882')$q$) and pg_temp.fails($q$select make_owner('88888888-8888-8888-8888-888888888881')$q$) and pg_temp.fails($q$select delete_board(current_setting('m.wb')::uuid)$q$) and not exists(select 1 from team_invites));
select pg_temp.t('teams: the same look in both', (select colour='pink' from team_members where name='Pat'));
select save_profile('Patricia','teal',null,false) \g /dev/null
reset role; select pg_temp.t('teams: a new name shows in both, but emails are set for each', (select count(*)=2 and bool_and(name='Patricia' and colour='teal') from team_members where email='pat@x.com') and (select email_me from team_members where email='pat@x.com' and team_id=current_setting('m.east')::uuid) and not (select email_me from team_members where email='pat@x.com' and team_id=current_setting('m.west')::uuid)); update team_members set email_me=true; set role authenticated;
insert into tickets(board_id,title,assignee_id) values (current_setting('m.wb')::uuid,'west two','88888888-8888-8888-8888-888888888881');
select pg_temp.t('teams: with one open, another''s can''t be added to or changed', pg_temp.fails($q$insert into tickets(board_id,title) values (current_setting('m.eb')::uuid,'x')$q$) and pg_temp.fails($q$insert into ticket_comments(ticket_id,body) values (current_setting('m.et')::uuid,'x')$q$) and pg_temp.fails($q$insert into labels(board_id,name) values (current_setting('m.eb')::uuid,'x')$q$) and pg_temp.fails($q$insert into board_columns(board_id,name,status) values (current_setting('m.eb')::uuid,'x','todo')$q$));
with x as (update tickets set title='x' where id=current_setting('m.et')::uuid returning 1), y as (delete from tickets where id=current_setting('m.et')::uuid returning 1), z as (update boards set name='x' where id=current_setting('m.eb')::uuid returning 1) select pg_temp.t('teams: nor its tickets and boards edited', (select count(*) from x)+(select count(*) from y)+(select count(*) from z)=0);
insert into ticket_comments(ticket_id,body) values (current_setting('m.wt')::uuid,'hello');
-- Someone who is only in East can't reach West, however they ask.
select pg_temp.as_who(3,null) \g /dev/null
select set_config('m.inv',(select id::text from my_invites()),false) \g /dev/null
select pg_temp.as_who(2,null) \g /dev/null
select decline_invite(current_setting('m.inv')::uuid) \g /dev/null
select pg_temp.as_who(3,null) \g /dev/null
select pg_temp.t('teams: nobody can turn down someone else''s invitation', (select count(*) from my_invites())=1);
select accept_invite((select id from my_invites()),'Rae') \g /dev/null
select pg_temp.as_who(3,'west') \g /dev/null
select pg_temp.t('teams: sharing a team-mate opens nothing', my_team() is null and (select string_agg(name,',') from teams)='East' and (select count(*) from boards)+(select count(*) from tickets)+(select count(*) from ticket_comments)+(select count(*) from team_members)=0 and pg_temp.fails($q$insert into tickets(board_id,title) values (current_setting('m.wb')::uuid,'x')$q$) and not can_edit_board(current_setting('m.wb')::uuid));
select pg_temp.as_who(3,'east') \g /dev/null
select pg_temp.t('teams: a link finds its team, but only one of your own', board_team(current_setting('m.eb')::uuid)=current_setting('m.east')::uuid and board_team(current_setting('m.wb')::uuid) is null);
select pg_temp.t('teams: a team-mate''s other team isn''t shown', (select count(*) from team_members)=2 and (select count(*) from teams)=1 and jsonb_array_length(my_access()->'teams')=1 and pg_temp.fails($q$insert into tickets(board_id,title,assignee_id) values (current_setting('m.eb')::uuid,'x','88888888-8888-8888-8888-888888888882')$q$));
-- Files. Storage doesn't say which team is open.
select pg_temp.as_who(1,'west') \g /dev/null
insert into ticket_attachments(ticket_id,name,size) values (current_setting('m.wt')::uuid,'w.pdf',10);
select set_config('m.file',(select team_id||'/'||id from ticket_attachments),false) \g /dev/null
select pg_temp.as_who(1,null) \g /dev/null
insert into storage.objects(bucket_id,name) values ('attachments',current_setting('m.file'));
reset role; update storage.objects set metadata='{"size":10}' where name=current_setting('m.file'); set role authenticated;
select pg_temp.as_who(1,'west') \g /dev/null
select finish_attachment(split_part(current_setting('m.file'),'/',2)::uuid) \g /dev/null
select pg_temp.as_who(1,null) \g /dev/null
select pg_temp.t('teams: files work in any of your teams', (select count(*) from storage.objects where name=current_setting('m.file'))=1);
with x as (delete from storage.objects where name=current_setting('m.file') returning 1) select pg_temp.t('teams: a file in use in another of your teams can''t be cleared away', (select count(*) from x)=0);
select pg_temp.as_who(3,null) \g /dev/null
select pg_temp.t('teams: someone outside the team can''t read its files', not exists(select 1 from storage.objects where name=current_setting('m.file')) and not is_stray(current_setting('m.file')) and pg_temp.fails($q$insert into storage.objects(bucket_id,name) values ('attachments',current_setting('m.west')||'/x')$q$));
select pg_temp.as_who(2,'west') \g /dev/null
select delete_board(current_setting('m.wb')::uuid) \g /dev/null
with x as (delete from storage.objects where name=current_setting('m.file') returning 1) select pg_temp.t('teams: nor can one on a board in the bin', (select count(*) from x)=0);
select restore_board(current_setting('m.wb')::uuid) \g /dev/null
-- Emails go to the right team's people.
reset role; delete from notifications; delete from email_log; set role authenticated; select pg_temp.as_who(2,null) \g /dev/null
update tickets set assignee_id=null where title='west two'; update tickets set assignee_id='88888888-8888-8888-8888-888888888881' where title='west two';
reset role; select pg_temp.t('teams: an email is for the team it happened in, once', (select count(*)=1 and bool_and(team_id=current_setting('m.west')::uuid and actor_name='Quin') from notifications)); set role authenticated;
-- Suspending or leaving one leaves the other alone.
reset role; update teams set suspended_at=now() where name='West'; set role authenticated; select pg_temp.as_who(1,'east') \g /dev/null
insert into tickets(board_id,title) values (current_setting('m.eb')::uuid,'still fine');
select pg_temp.t('teams: suspending one doesn''t stop another', exists(select 1 from tickets where title='still fine') and can_add_board() and not can_edit_board(current_setting('m.wb')::uuid));
select pg_temp.as_who(1,'west') \g /dev/null
select pg_temp.t('teams: the suspended one is closed', pg_temp.fails($q$insert into tickets(board_id,title) values (current_setting('m.wb')::uuid,'x')$q$) and not can_add_board());
select pg_temp.as_who(2,'west') \g /dev/null
select pg_temp.t('teams: the owner of a suspended team can''t start again', pg_temp.says($q$select create_team('Fresh start','Quin')$q$,'suspended'));
reset role; update teams set suspended_at=null; set role authenticated; select pg_temp.as_who(1,'west') \g /dev/null
select leave_team() \g /dev/null
select pg_temp.t('teams: leaving one closes it', my_team() is null and not exists(select 1 from tickets));
select pg_temp.as_who(1,'east') \g /dev/null
select pg_temp.t('teams: and keeps the other, with its tickets still yours', my_team()=current_setting('m.east')::uuid and (select assignee_id='88888888-8888-8888-8888-888888888881' from tickets where title='east ticket') and pg_temp.says('select leave_team()','can''t leave'));
reset role; select pg_temp.t('teams: work left behind keeps the name', (select assignee_id is null and assignee='Patricia' from tickets where title='west two') and (select author_name='Patricia' from ticket_comments where body='hello')); set role authenticated;
-- Limits on owning.
select create_team('Second','Pat') \g /dev/null
select create_team('Third','Pat') \g /dev/null
select pg_temp.t('teams: three owned at most', pg_temp.says($q$select create_team('Fourth','Pat')$q$,'already own 3 teams'));
select pg_temp.as_who(3,null) \g /dev/null
select set_config('m.rae', create_team('Rae team','Rae')::text, false) \g /dev/null
select pg_temp.as_who(3,'rae') \g /dev/null
select add_invite('pat@x.com') \g /dev/null
select pg_temp.as_who(1,null) \g /dev/null
select accept_invite((select id from my_invites()),'Pat') \g /dev/null
select pg_temp.t('teams: joining isn''t limited', (select count(*) from teams)=4);
select pg_temp.as_who(3,'rae') \g /dev/null
select add_invite('quin@x.com') \g /dev/null
select pg_temp.as_who(2,null) \g /dev/null
select decline_invite((select id from my_invites())) \g /dev/null
select pg_temp.t('teams: an invitation can be turned down', not exists(select 1 from my_invites()));
select pg_temp.as_who(3,'rae') \g /dev/null
select pg_temp.t('teams: nor can one be handed to someone with three', pg_temp.says($q$select make_owner('88888888-8888-8888-8888-888888888881')$q$,'already owns 3'));
reset role; insert into banned_people values ('88888888-8888-8888-8888-888888888881'); set role authenticated; select pg_temp.as_who(1,'east') \g /dev/null
select pg_temp.t('teams: a ban closes all of them', my_team() is null and not exists(select 1 from my_teams()) and not exists(select 1 from teams) and not is_owner() and not can_edit_board(current_setting('m.eb')::uuid) and pg_temp.fails($q$select create_team('Q','Pat')$q$));
reset role; delete from banned_people where user_id='88888888-8888-8888-8888-888888888881';
delete from teams where name='West';
select pg_temp.t('teams: one can be deleted, leaving the others', not exists(select 1 from boards where name='West board') and exists(select 1 from boards where name='East board') and exists(select 1 from auth.users where email='quin@x.com'));
update boards set created_by=null where name='East board'; update tickets set assignee_id='88888888-8888-8888-8888-888888888883' where title='still fine';
delete from auth.users where email='rae@x.com';
select pg_temp.t('teams: deleting an account takes the teams they own and leaves the rest', not exists(select 1 from teams where name='Rae team') and (select count(*) from teams where name in ('East','Second','Third'))=3 and (select assignee_id is null and assignee='Rae' from tickets where title='still fine'));
-- limits on what a team can store. The rows are added with triggers off, to be quick.
create function pg_temp.full_at(what text, most int, adds text) returns boolean language plpgsql as $$
begin
  begin execute adds; exception when others then return false; end;   -- one below the limit, there's room
  begin execute adds; return false; exception when others then return sqlerrm like '%'||to_char(most,'FM999,999')||' '||what||'%most allowed%'; end;
end $$;
grant execute on function pg_temp.full_at(text,int,text) to authenticated;
select set_config('q.t',(select id::text from teams where name='East'),false), set_config('q.b',(select id::text from boards where name='East board'),false), set_config('q.k',(select k.id::text from tickets k join boards b on b.id=k.board_id where b.name='East board' limit 1),false) \g /dev/null
set session_replication_role = replica;
insert into tickets(board_id,team_id,num,title) select current_setting('q.b')::uuid,current_setting('q.t')::uuid,100000+i,'fill' from generate_series(1,4999-(select count(*) from tickets where team_id=current_setting('q.t')::uuid)) i;
insert into ticket_comments(ticket_id,team_id,body) select current_setting('q.k')::uuid,current_setting('q.t')::uuid,'fill' from generate_series(1,9999-(select count(*) from ticket_comments where team_id=current_setting('q.t')::uuid)) i;
insert into ticket_steps(ticket_id,team_id,body) select gen_random_uuid(),current_setting('q.t')::uuid,'fill' from generate_series(1,19999-(select count(*) from ticket_steps where team_id=current_setting('q.t')::uuid)) i;
insert into ticket_attachments(ticket_id,team_id,name,size,ready) select gen_random_uuid(),current_setting('q.t')::uuid,'fill',1,true from generate_series(1,1999-(select count(*) from ticket_attachments where team_id=current_setting('q.t')::uuid)) i;
insert into boards(team_id,name,code,deleted_at) select current_setting('q.t')::uuid,'fill','F'||i,now() from generate_series(1,99-(select count(*) from boards where team_id=current_setting('q.t')::uuid)) i;
set session_replication_role = origin; set role authenticated; select pg_temp.as_who(1,'east') \g /dev/null
select pg_temp.t('limits: comments', pg_temp.full_at('comments',10000,$q$insert into ticket_comments(ticket_id,body) values (current_setting('q.k')::uuid,'n')$q$));
select pg_temp.t('limits: checklist steps', pg_temp.full_at('checklist steps',20000,$q$insert into ticket_steps(ticket_id,body) values (current_setting('q.k')::uuid,'n')$q$));
select pg_temp.t('limits: files', pg_temp.full_at('files',2000,$q$insert into ticket_attachments(ticket_id,name,size) values (current_setting('q.k')::uuid,'n',1)$q$));
select pg_temp.t('limits: boards, counting the bin', pg_temp.full_at('boards, counting the bin',100,$q$insert into boards(name) values ('n')$q$));
select pg_temp.t('limits: an import that would go over adds nothing', pg_temp.says($q$select import_tickets(current_setting('q.b')::uuid,'[{"title":"i1","status":"todo","priority":"Low"},{"title":"i2","status":"todo","priority":"Low"}]')$q$,'5,000 tickets') and not exists(select 1 from tickets where title in ('i1','i2')));
select pg_temp.t('limits: tickets', pg_temp.full_at('tickets',5000,$q$insert into tickets(board_id,title) values (current_setting('q.b')::uuid,'n')$q$));
update tickets set title='still editable' where title='n'; delete from tickets where id=(select id from tickets where title='fill' limit 1);
select pg_temp.t('limits: a full team can still change and delete, which makes room', exists(select 1 from tickets where title='still editable') and not pg_temp.fails($q$insert into tickets(board_id,title) values (current_setting('q.b')::uuid,'room')$q$));
select pg_temp.t('limits: the checks can''t be called by the website', pg_temp.fails('select emails_used_up()') and pg_temp.fails($q$select keep_room(1,2,'x')$q$) and pg_temp.fails('update app_settings set emails_a_day=9999') and pg_temp.fails('select * from app_settings'));
-- the limit on everyone's emails together
reset role; delete from tickets where title in ('fill','n','room','still editable'); delete from ticket_comments where body in ('fill','n'); delete from boards where name in ('fill','n');
delete from notifications; delete from email_log; delete from team_invites; update team_members set email_me=true; update app_settings set emails_a_day=10;
insert into auth.users(id,email) values ('88888888-8888-8888-8888-888888888889','uma@x.com'); insert into team_members(user_id,team_id,name,email) values ('88888888-8888-8888-8888-888888888889',current_setting('q.t')::uuid,'Uma','uma@x.com');
insert into email_log(team_id,sender,email,kind) select gen_random_uuid(),'88888888-8888-8888-8888-888888888881','y'||i||'@x.com','comment' from generate_series(1,4) i;
set role authenticated; select pg_temp.as_who(1,'east') \g /dev/null
insert into tickets(board_id,title,assignee_id) select current_setting('q.b')::uuid,'mail'||i,'88888888-8888-8888-8888-888888888889' from generate_series(1,3) i;
reset role; select pg_temp.t('emails: one person can use half of the day''s, and the tickets are still saved', (select count(*) from notifications)=1 and (select count(*) from tickets where title like 'mail%')=3);
insert into email_log(team_id,sender,email,kind) select gen_random_uuid(),gen_random_uuid(),'w'||i||'@x.com','comment' from generate_series(1,4) i;
set role authenticated; select pg_temp.as_who(1,'east') \g /dev/null
select pg_temp.t('emails: an invitation can use the last one', not pg_temp.fails($q$select add_invite('last@x.com')$q$));
select pg_temp.t('emails: then nobody can invite until tomorrow', pg_temp.says($q$select add_invite('late@x.com')$q$,'all the emails it can') and not exists(select 1 from team_invites where email='late@x.com'));
reset role; update email_log set sender=gen_random_uuid(); delete from notifications; set role authenticated; select pg_temp.as_who(1,'east') \g /dev/null
insert into tickets(board_id,title,assignee_id) values (current_setting('q.b')::uuid,'quiet','88888888-8888-8888-8888-888888888889');
reset role; select pg_temp.t('emails: nor are ticket emails sent, but the ticket is saved', not exists(select 1 from notifications) and exists(select 1 from tickets where title='quiet'));
update email_log set created_at=now()-interval '25 hours'; set role authenticated; select pg_temp.as_who(1,'east') \g /dev/null
select pg_temp.t('emails: it starts again a day later', not pg_temp.fails($q$select add_invite('late@x.com')$q$));
-- mentions
reset role; delete from email_log; delete from notifications; update app_settings set emails_a_day=80; update team_members set email_me=true; set role authenticated;
select set_config('n.k',(select id::text from tickets order by created_at desc, id limit 1),false), set_config('n.o',(select user_id::text from team_members where user_id<>auth.uid() order by user_id limit 1),false) \g /dev/null
select pg_temp.t('mentions: there is a team-mate to mention', current_setting('n.o')<>'' and current_setting('n.k')<>'');
reset role; select set_config('n.x',(select id::text from auth.users u where not exists(select 1 from team_members m where m.user_id=u.id and m.team_id=(select team_id from tickets where id=current_setting('n.k')::uuid)) order by id limit 1),false) \g /dev/null
set role authenticated;
insert into ticket_comments(ticket_id,body,mentions) values (current_setting('n.k')::uuid,'look here',array[current_setting('n.o'),current_setting('n.o'),current_setting('n.x'),auth.uid()::text]::uuid[]);
select pg_temp.t('mentions: only people in the team, each once', (select cardinality(mentions)=2 and mentions @> array[current_setting('n.o')::uuid,auth.uid()] from ticket_comments where body='look here'));
reset role; select pg_temp.t('mentions: one email, to them and nobody else, not two', (select count(*)=1 and bool_and(kind='mention') from notifications where user_id=current_setting('n.o')::uuid) and not exists(select 1 from notifications where user_id in (current_setting('n.x')::uuid,'11111111-1111-1111-1111-111111111111')));
delete from notifications; update team_members set email_me=false where user_id=current_setting('n.o')::uuid; set role authenticated;
insert into ticket_comments(ticket_id,body,mentions) values (current_setting('n.k')::uuid,'look again',array[current_setting('n.o')]::uuid[]);
reset role; select pg_temp.t('mentions: not to someone with emails off', not exists(select 1 from notifications where user_id=current_setting('n.o')::uuid)); set role authenticated;
update ticket_comments set mentions='{}' where author_id is distinct from auth.uid();
select pg_temp.t('mentions: nobody else can change them', not exists(select 1 from ticket_comments where mentions='{}' and body='look again'));
reset role;

-- editing comments, history, duplicating and reminders. A owns Extras, B is in it, C isn't.
reset role; set request.headers = '';
create function pg_temp.sys(sql text) returns void language plpgsql security definer as $$ begin execute sql; end $$;
create function pg_temp.as_(n int) returns void language sql as $$ select set_config('request.jwt.claim.sub', case n when 1 then '11111111-1111-1111-1111-111111111111' when 2 then current_setting('e.b') else current_setting('e.c') end, false) $$;
create function pg_temp.due(at text) returns setof record language sql security definer as $$ select email, name, total, items from claim_reminders(at::timestamptz) $$;
grant execute on all functions in schema pg_temp to public;
select set_config('e.b',gen_random_uuid()::text,false), set_config('e.c',gen_random_uuid()::text,false) \g /dev/null
delete from banned_people where user_id='11111111-1111-1111-1111-111111111111';
insert into auth.users(id,email) values (current_setting('e.b')::uuid,'eb@x.com'),(current_setting('e.c')::uuid,'ec@x.com');
delete from teams where owner_id='11111111-1111-1111-1111-111111111111' or id in (select team_id from team_members where user_id='11111111-1111-1111-1111-111111111111');
delete from notifications; delete from email_log; delete from tickets where due_date is not null; update app_settings set billing_enabled=false, emails_a_day=80;
insert into auth.users(id,email) values ('11111111-1111-1111-1111-111111111111','a@x.com') on conflict do nothing;
set role authenticated; select pg_temp.as_(1) \g /dev/null
select create_team('Extras','Ann') \g /dev/null
insert into boards(name) values ('Work'); select add_invite('eb@x.com') \g /dev/null
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites()),'Bo') \g /dev/null
select pg_temp.as_(3) \g /dev/null
select create_team('Others','Cy') \g /dev/null
select pg_temp.as_(1) \g /dev/null
insert into tickets(board_id,title,description) select id,'Job','**Do** it' from boards;
select set_config('e.k',(select id::text from tickets),false) \g /dev/null
insert into ticket_comments(ticket_id,body) values (current_setting('e.k')::uuid,'First');

update ticket_comments set body='First, fixed';
select pg_temp.t('edit comment: the author can, and it says when', (select body='First, fixed' and edited_at is not null and author_name='Ann' from ticket_comments));
select pg_temp.t('edit comment: not who wrote it, when or which ticket', pg_temp.fails('update ticket_comments set author_id=null') and pg_temp.fails('update ticket_comments set created_at=now()') and pg_temp.fails('update ticket_comments set edited_at=null') and pg_temp.fails('update ticket_comments set ticket_id=ticket_id'));
select pg_temp.t('edit comment: not to nothing, or too long', pg_temp.fails($q$update ticket_comments set body='  '$q$) and pg_temp.fails($q$update ticket_comments set body=repeat('x',2001)$q$));
update ticket_comments set mentions=array[current_setting('e.b')::uuid,current_setting('e.c')::uuid], body='Hi @Bo';
select pg_temp.t('edit comment: only team-mates can be mentioned', (select mentions=array[current_setting('e.b')::uuid] from ticket_comments));
update ticket_comments set mentions=array[current_setting('e.b')::uuid], body='Hi again @Bo';
reset role; select pg_temp.t('edit comment: a new mention is emailed once, and nothing else is', (select count(*)=1 and bool_and(kind='mention' and user_id=current_setting('e.b')::uuid) from notifications where kind<>'joined')); set role authenticated;
select pg_temp.as_(2) \g /dev/null
update ticket_comments set body='Changed by Bo';
select pg_temp.t('edit comment: a team-mate can''t change it', (select body from ticket_comments)='Hi again @Bo');
insert into ticket_comments(ticket_id,body) values (current_setting('e.k')::uuid,'From Bo');
select pg_temp.as_(1) \g /dev/null
update ticket_comments set body='Changed by the owner' where body='From Bo';
select pg_temp.t('edit comment: nor can the owner', exists(select 1 from ticket_comments where body='From Bo' and edited_at is null));
select pg_temp.as_(3) \g /dev/null
update ticket_comments set body='Changed by Cy';
reset role; select pg_temp.t('edit comment: nor another team', not exists(select 1 from ticket_comments where body='Changed by Cy')); set role authenticated;
select pg_temp.as_(1) \g /dev/null

select pg_temp.t('history: a new ticket has none', not exists(select 1 from ticket_history));
insert into board_columns(board_id,name,status) select id,'Testing','review' from boards;
update tickets set status='doing', due_date='2030-01-02', assignee_id=current_setting('e.b')::uuid;
select pg_temp.t('history: moving, giving and dating are each noted', (select string_agg(kind||' '||was||'>'||became,', ' order by created_at,kind) from ticket_history)='moved To do>In progress, assigned >Bo, due >2030-01-02' and (select bool_and(actor_name='Ann' and actor_id=auth.uid()) from ticket_history));
update tickets set title='Job two', priority='High', description='x';
select pg_temp.t('history: other changes aren''t', (select count(*) from ticket_history)=3);
update tickets set column_id=(select id from board_columns where name='Testing'); update board_columns set name='QA' where name='Testing'; delete from board_columns where name='QA';
select pg_temp.t('history: a board''s own columns, by the name they had', (select string_agg(was||'>'||became,', ' order by created_at) from ticket_history where kind='moved' and was<>'To do')='In progress>Testing, a deleted column>Review');
update tickets set due_date=null, assignee_id=null, assignee='';
select pg_temp.t('history: taking them off', (select string_agg(kind||' '||was||'>'||became,', ' order by kind) from ticket_history where became='')='assigned Bo>, due 2030-01-02>');
select pg_temp.t('history: nobody can write or delete it', pg_temp.fails('delete from ticket_history') and pg_temp.fails($q$update ticket_history set was='x'$q$) and pg_temp.fails($q$insert into ticket_history(ticket_id,team_id,kind) select id,team_id,'due' from tickets$q$));
select pg_temp.as_(3) \g /dev/null
select pg_temp.t('history: hidden from other teams', not exists(select 1 from ticket_history));
set role anon; select pg_temp.t('history: closed to visitors', pg_temp.fails('select 1 from ticket_history')); set role authenticated;
select pg_temp.as_(1) \g /dev/null
do $$ begin for i in 1..30 loop update tickets set status='done'; update tickets set status='todo'; end loop; end $$;
select pg_temp.t('history: the newest 50 are kept', (select count(*) from ticket_history)=50 and (select became from ticket_history order by created_at desc limit 1)='To do');
select pg_temp.as_(2) \g /dev/null
update tickets set status='doing', assignee_id=current_setting('e.b')::uuid; select save_profile('Bob','blue',null,true) \g /dev/null
select leave_team() \g /dev/null
select pg_temp.as_(1) \g /dev/null
select pg_temp.t('history: someone who leaves keeps their name in it, and leaving adds nothing', (select count(*)=2 from ticket_history where actor_name='Bob') and not exists(select 1 from ticket_history where was='Bob'));
select add_invite('eb@x.com') \g /dev/null
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites()),'Bo') \g /dev/null

insert into labels(board_id,name) select id,'Bug' from boards;
update tickets set label_ids=array(select id from labels), due_date='2030-01-02', status='done', title=repeat('y',140);
insert into ticket_steps(ticket_id,body) values (current_setting('e.k')::uuid,'One'),(current_setting('e.k')::uuid,'Two'); update ticket_steps set done=true;
select set_config('e.d',duplicate_ticket(current_setting('e.k')::uuid)::text,false) \g /dev/null
select pg_temp.t('duplicate: words, labels and priority, but not who, when or Done', (select title=repeat('y',133)||' (copy)' and description='x' and priority='High' and cardinality(label_ids)=1 and status='todo' and assignee_id is null and due_date is null and num=2 and created_by=auth.uid() from tickets where id=current_setting('e.d')::uuid));
select pg_temp.t('duplicate: the checklist in order, unticked', (select string_agg(body,',' order by created_at,id)='One,Two' and not bool_or(done) from ticket_steps where ticket_id=current_setting('e.d')::uuid) and (select steps=2 and steps_done=0 from tickets where id=current_setting('e.d')::uuid) and not exists(select 1 from ticket_comments where ticket_id=current_setting('e.d')::uuid));
select pg_temp.as_(3) \g /dev/null
select pg_temp.t('duplicate: not another team''s', pg_temp.says($q$select duplicate_ticket(current_setting('e.k')::uuid)$q$,'has been deleted'));
select pg_temp.t('reminders: closed to the website', pg_temp.says('select claim_reminders()','permission denied') and pg_temp.says($q$select release_reminders('{}')$q$,'permission denied') and pg_temp.says($q$select place_name('todo',null)$q$,'permission denied'));

reset role; delete from email_log; delete from notifications; delete from tickets; update boards set ticket_counter=0;
set role authenticated; select pg_temp.as_(1) \g /dev/null
insert into tickets(board_id,title,due_date,assignee_id,status) select b.id, x.title, x.due::date, auth.uid(), x.st from boards b, (values ('tomorrow','2026-07-02','todo'),('today','2026-07-01','todo'),('yesterday','2026-06-30','doing'),('long ago','2026-06-01','todo'),('finished','2026-07-02','done')) x(title,due,st);
insert into tickets(board_id,title,due_date) select id,'nobody''s','2026-07-02' from boards;
insert into tickets(board_id,title,due_date,assignee_id) select id,'for Bo','2026-07-02',current_setting('e.b')::uuid from boards;
reset role; delete from email_log;
select pg_temp.t('reminders: not at night', not exists(select 1 from claim_reminders('2026-07-01 05:30+00')) and not exists(select 1 from claim_reminders('2026-07-01 11:30+00')));
update team_members set email_me=false where user_id=current_setting('e.b')::uuid;
create temp table due1 as select * from claim_reminders('2026-07-01 06:05+00');
select pg_temp.t('reminders: one email each, with what''s due tomorrow and newly late', (select count(*)=1 and min(email)='a@x.com' and min(total)=2 from due1) and (select items->0->>'title'='yesterday' and (items->0->>'late')::boolean and items->1->>'title'='tomorrow' and not (items->1->>'late')::boolean and items->0->>'board'='Work' from due1));
update team_members set email_me=true where user_id=current_setting('e.b')::uuid;
create temp table due2 as select * from claim_reminders('2026-07-01 07:05+00');
select pg_temp.t('reminders: nobody twice in a day, and not those with emails off', (select string_agg(email,',')='eb@x.com' from due2));
select release_reminders(array(select id from due1)) \g /dev/null
select pg_temp.t('reminders: one that couldn''t be sent is tried again', (select string_agg(email,',')='a@x.com' from claim_reminders('2026-07-01 08:05+00')));
delete from email_log; update teams set suspended_at=now() where name='Extras';
select pg_temp.t('reminders: not for a suspended team', not exists(select 1 from claim_reminders('2026-07-01 08:05+00')));
update teams set suspended_at=null; update boards set deleted_at=now() where name='Work';
select pg_temp.t('reminders: nor a board in the bin', not exists(select 1 from claim_reminders('2026-07-01 08:05+00')));
update boards set deleted_at=null; insert into banned_people values (current_setting('e.b')::uuid);
select pg_temp.t('reminders: nor someone who is banned', (select string_agg(email,',')='a@x.com' from claim_reminders('2026-07-01 08:05+00')));
delete from banned_people; delete from email_log; update app_settings set emails_a_day=2;
select pg_temp.t('reminders: half of everyone''s emails at most', (select count(*) from claim_reminders('2026-07-01 08:05+00'))=1 and not exists(select 1 from claim_reminders('2026-07-01 08:06+00')));
delete from email_log; insert into email_log(team_id,sender,email,kind,created_at) select gen_random_uuid(),gen_random_uuid(),'z@x.com','invite','2026-07-01 08:00+00' from generate_series(1,2);
select pg_temp.t('reminders: and none once they''re used up', not exists(select 1 from claim_reminders('2026-07-01 08:05+00')));
select pg_temp.t('extras: the server functions can use them', has_table_privilege('service_role','public.ticket_history','delete') and has_function_privilege('service_role','public.claim_reminders(timestamptz)','execute'));
set request.headers = ''; set request.jwt.claim.sub = '';
select case when ok then 'PASS ' else 'FAIL ' end || name from r order by n;
