-- Start dates, the order of tickets, covers, reactions, following, saved filters and when a ticket last moved. Run it
-- like security.sql, on a fresh database. Every line should say PASS.
\set ON_ERROR_STOP off
insert into auth.users (id,email,email_confirmed_at) select (repeat(n::text,8)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,12))::uuid, e, now() from (values (1,'a@x.com'),(2,'b@x.com'),(3,'c@x.com')) v(n,e);
create temp table r(n serial, name text, ok boolean);
create function pg_temp.t(name text, ok boolean) returns void language sql security definer as $$ insert into r(name,ok) values (name, coalesce(ok,false)) $$;
grant all on r, r_n_seq to public;
create function pg_temp.says(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm like '%'||want||'%'; end $$;
create function pg_temp.sys(sql text) returns void language plpgsql security definer as $$ begin execute sql; end $$;
create function pg_temp.num(sql text) returns bigint language plpgsql security definer as $$ declare n bigint; begin execute sql into n; return n; end $$;
create function pg_temp.waiting() returns text language sql security definer as $$
  select coalesce(string_agg(concat_ws(' ', m.name, n.kind, n.actor_name, k.title, nullif(n.body,'')), ', ' order by m.name, n.kind, k.title), '')
    from notifications n join team_members m on m.user_id=n.user_id and m.team_id=n.team_id left join tickets k on k.id=n.ticket_id where n.kind not in ('joined','assigned') $$;
create function pg_temp.clear() returns void language sql security definer as $$ delete from notifications; delete from email_log $$;
create function pg_temp.tk(what text) returns uuid language sql security definer as $$ select id from tickets where title=what $$;
create function pg_temp.as_(n int) returns void language sql as $$ select set_config('request.jwt.claim.sub', repeat(n::text,8)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,12), false) $$;
grant execute on all functions in schema pg_temp to public;

set role authenticated; select pg_temp.as_(3) \g /dev/null
select create_team('Rivals','Cat') \g /dev/null
insert into boards(name) values ('Theirs'); insert into tickets(board_id,title) select id,'theirs' from boards; insert into labels(board_id,name) select id,'theirs' from boards;
insert into ticket_comments(ticket_id,body) select id,'secret' from tickets;
select pg_temp.as_(1) \g /dev/null
select create_team('Acme','Ann') \g /dev/null
insert into boards(name) values ('Work'); select add_invite('b@x.com') \g /dev/null
insert into boards(name,private_to) values ('Mine',auth.uid());
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites()),'Bo') \g /dev/null
select pg_temp.as_(1) \g /dev/null
insert into tickets(board_id,title) select b.id, x from boards b, unnest(array['one','two','three']) x where b.name='Work';
insert into tickets(board_id,title,epic) select id,'big',true from boards where name='Work';
insert into tickets(board_id,title) select id,'hidden' from boards where name='Mine';
insert into labels(board_id,name) select id,'L '||name from boards;

-- start dates
update tickets set start_date='2027-05-03', due_date='2027-05-07' where title='one';
select pg_temp.t('start: a ticket can start before it is due, or the same day', (select start_date='2027-05-03' from tickets where title='one') and not pg_temp.says($$update tickets set start_date=due_date where title='one'$$,''));
select pg_temp.t('start: never after it is due', pg_temp.says($$update tickets set start_date='2027-05-08' where title='one'$$,'start after it''s due') and pg_temp.says($$update tickets set due_date='2027-05-01' where title='one'$$,'start after it''s due') and pg_temp.says($$insert into tickets(board_id,title,start_date,due_date) select board_id,'x','2027-05-08','2027-05-07' from tickets where title='one'$$,'start after it''s due'));
update tickets set due_date=null where title='one'; update tickets set start_date='2027-06-01' where title='one';
select pg_temp.t('start: fine on its own', (select start_date='2027-06-01' and due_date is null from tickets where title='one'));
select pg_temp.t('start: changes are in the history', (select string_agg(was||'>'||became, ',' order by created_at) from ticket_history where kind='start')='>2027-05-03,2027-05-03>2027-05-07,2027-05-07>2027-06-01');

-- when it last moved
select pg_temp.sys($$alter table tickets disable trigger user; update tickets set moved_at='2027-01-01'; alter table tickets enable trigger user$$) \g /dev/null
update tickets set title='one!', priority='High' where title='one'; select pg_temp.t('moved: other changes leave it', (select moved_at='2027-01-01' from tickets where title='one!')); update tickets set title='one' where title='one!';
update tickets set status='doing' where title='one'; select pg_temp.t('moved: another column sets it', (select moved_at>'2027-01-01' from tickets where title='one'));
update board_columns set status='done' where name='Review' and board_id=(select board_id from tickets where title='two'); select pg_temp.t('moved: changing what its column means does not', (select moved_at='2027-01-01' from tickets where title='two'));
select pg_temp.t('moved and cover: the website can''t set them', pg_temp.says('update tickets set moved_at=now()','permission denied') and pg_temp.says('update tickets set cover=null','permission denied'));

-- the order within a column
select set_config('x.col', (select column_id::text from tickets where title='two'), false) \g /dev/null
update tickets set column_id=current_setting('x.col')::uuid where title in ('one','three');
create function pg_temp.put(titles text[], ranks float8[]) returns void language sql as $$ select arrange_tickets(current_setting('x.col')::uuid, array(select id from unnest(titles) with ordinality x(t,n) join tickets on title=t order by n), ranks) $$;
select pg_temp.t('order: nobody has put them anywhere yet', (select count(*)=0 from tickets where rank is not null));
select count(*) as n from ticket_history \gset was_
select pg_temp.put(array['three','one','two'], array[1,2,3.5]) \g /dev/null
select pg_temp.t('order: a column can be put in order', (select string_agg(title, ',' order by rank)='three,one,two' from tickets where rank is not null));
select pg_temp.t('order: it marks them as changed, for open boards', (select count(*)=3 from tickets where rank is not null and updated_at=(select max(updated_at) from tickets)));
select pg_temp.t('order: it is not in the history', (select count(*)=:was_n from ticket_history));
update tickets set title='one!', priority='Low' where title='one'; select pg_temp.t('order: other changes leave it', (select rank=2 from tickets where title='one!')); update tickets set title='one', priority='High' where title='one!';
update tickets set status='backlog' where title='one'; select pg_temp.put(array['one'], array[9]) \g /dev/null
select pg_temp.t('order: a ticket loses its place when it leaves, and one that has left is not put back', (select rank is null from tickets where title='one'));
update tickets set status='doing' where title='one';
select pg_temp.t('order: a place is an ordinary number', pg_temp.says($$update tickets set rank='NaN' where title='two'$$,'check constraint') and pg_temp.says($$update tickets set rank='Infinity' where title='two'$$,'check constraint'));
select pg_temp.as_(3) \g /dev/null
select arrange_tickets(current_setting('x.col')::uuid, array[pg_temp.tk('two'),pg_temp.tk('three')], array[1,2]) \g /dev/null
select pg_temp.as_(1) \g /dev/null
select pg_temp.t('order: another team can''t change it', (select string_agg(title, ',' order by rank)='three,two' from tickets where rank is not null));
reset role; select pg_temp.t('order: nor can anyone logged out', not has_function_privilege('anon','arrange_tickets(uuid,uuid[],float8[])','execute')); set role authenticated;

-- reactions
insert into ticket_comments(ticket_id,body) select id,'hello' from tickets where title='one'; insert into ticket_comments(ticket_id,body) select id,'quiet' from tickets where title='hidden';
select pg_temp.clear() \g /dev/null
insert into comment_reactions(comment_id,emoji) select id,x from ticket_comments, unnest(array['👍','❤️']) x where body='hello';
select pg_temp.as_(2) \g /dev/null
insert into comment_reactions(comment_id,emoji) select id,'👍' from ticket_comments where body='hello';
select pg_temp.t('reactions: the team sees whose they are', (select count(*)=3 and count(distinct user_id)=2 from comment_reactions));
select pg_temp.t('reactions: one of each, and only these emojis', pg_temp.says($$insert into comment_reactions(comment_id,emoji) select id,'👍' from ticket_comments where body='hello'$$,'duplicate key') and pg_temp.says($$insert into comment_reactions(comment_id,emoji) select id,'<b>' from ticket_comments where body='hello'$$,'check constraint'));
select pg_temp.t('reactions: never as someone else', pg_temp.says($$insert into comment_reactions(comment_id,emoji,user_id) select id,'🎉','11111111-1111-1111-1111-111111111111' from ticket_comments where body='hello'$$,'permission denied'));
select set_config('x.quiet', pg_temp.num($$select 1$$)::text, false) \g /dev/null
delete from comment_reactions; select pg_temp.t('reactions: people take away only their own', (select count(*)=2 from comment_reactions));
select pg_temp.t('reactions: nobody is emailed', pg_temp.waiting()='');
reset role; select set_config('x.q',(select id::text from ticket_comments where body='quiet'),false), set_config('x.s',(select id::text from ticket_comments where body='secret'),false), set_config('x.h',(select id::text from tickets where title='hidden'),false), set_config('x.t',(select id::text from tickets where title='theirs'),false) \g /dev/null
set role authenticated;
select pg_temp.t('reactions: not on a private board or in another team', pg_temp.says($$insert into comment_reactions(comment_id,emoji) values (current_setting('x.q')::uuid,'👍')$$,'row-level security') and pg_temp.says($$insert into comment_reactions(comment_id,emoji) values (current_setting('x.s')::uuid,'👍')$$,'Comment not found'));

-- following. Ann made everything, and Bo follows
insert into ticket_followers(ticket_id) select id from tickets where title in ('two','three','big');
select pg_temp.t('follow: not a ticket they can''t see', pg_temp.says($$insert into ticket_followers(ticket_id) values (current_setting('x.h')::uuid)$$,'row-level security') and pg_temp.says($$insert into ticket_followers(ticket_id) values (current_setting('x.t')::uuid)$$,'Ticket not found'));
select pg_temp.t('follow: never for someone else', pg_temp.says($$insert into ticket_followers(ticket_id,user_id) select id,'11111111-1111-1111-1111-111111111111' from tickets where title='one'$$,'permission denied'));
select pg_temp.as_(1) \g /dev/null
select pg_temp.t('follow: nobody else can tell', (select count(*)=0 from ticket_followers)); select pg_temp.clear() \g /dev/null
insert into ticket_comments(ticket_id,body) select id,'news' from tickets where title='two';
select pg_temp.t('follow: told about a comment', pg_temp.waiting()='Bo comment Ann two news'); select pg_temp.clear() \g /dev/null
insert into ticket_comments(ticket_id,body,mentions) select id,'@Bo look',array['22222222-2222-2222-2222-222222222222'::uuid] from tickets where title='two';
select pg_temp.t('follow: one email when mentioned too', pg_temp.waiting()='Bo mention Ann two @Bo look'); select pg_temp.clear() \g /dev/null
update tickets set status='done' where title in ('one','two','three');
select pg_temp.t('follow: told when they are finished, several as one', pg_temp.waiting()='Bo followed Ann two 1');
update tickets set status='doing' where title='two'; update tickets set status='done' where title='two';
select pg_temp.t('follow: not again within ten minutes', pg_temp.waiting()='Bo followed Ann two 1'); select pg_temp.clear() \g /dev/null
update tickets set status='done' where title='big'; select pg_temp.t('follow: epics too', pg_temp.waiting()='Bo followed Ann big'); select pg_temp.clear() \g /dev/null
select pg_temp.as_(2) \g /dev/null
update tickets set status='doing' where title='three'; update tickets set status='done' where title='three';
select pg_temp.t('follow: not about what they did themselves, and its maker still hears', pg_temp.waiting()='Ann finished Bo three'); select pg_temp.clear() \g /dev/null
delete from ticket_followers where ticket_id=pg_temp.tk('two'); select pg_temp.as_(1) \g /dev/null
insert into ticket_comments(ticket_id,body) select id,'more' from tickets where title='two'; select pg_temp.t('follow: nothing after stopping', pg_temp.waiting()='');
select pg_temp.sys('update team_members set email_me=false') \g /dev/null
insert into ticket_comments(ticket_id,body) select id,'more' from tickets where title='three'; select pg_temp.t('follow: nothing with emails off', pg_temp.waiting()=''); select pg_temp.sys('update team_members set email_me=true') \g /dev/null

-- covers
insert into ticket_attachments(ticket_id,name,size) select id,title||'.jpg',10 from tickets where title in ('one','hidden');
select pg_temp.says($$select 1$$,''), set_config('x.f',(select id::text from ticket_attachments where name='one.jpg'),false), set_config('x.g',(select id::text from ticket_attachments where name='hidden.jpg'),false) \g /dev/null
select pg_temp.t('cover: not until the file has arrived', pg_temp.says($$select set_cover(current_setting('x.f')::uuid,'data:image/jpeg;base64,AAAA')$$,'has been deleted'));
select pg_temp.sys('update ticket_attachments set ready=true') \g /dev/null
select pg_temp.sys($$update tickets set updated_at='2027-01-01' where title='none'$$) \g /dev/null
select set_cover(current_setting('x.f')::uuid,'data:image/jpeg;base64,AAAA'), set_cover(current_setting('x.g')::uuid,'data:image/jpeg;base64,BBBB') \g /dev/null
select pg_temp.t('cover: the ticket says which file', (select cover::text=current_setting('x.f') from tickets where title='one'));
select pg_temp.t('cover: only a small JPEG', pg_temp.says($$select set_cover(current_setting('x.f')::uuid,'data:image/svg+xml;base64,AAAA')$$,'check constraint') and pg_temp.says($$select set_cover(current_setting('x.f')::uuid,'https://x.com/a.jpg')$$,'check constraint') and pg_temp.says($$select set_cover(current_setting('x.f')::uuid,'data:image/jpeg;base64,'||repeat('A',30000))$$,'check constraint'));
select pg_temp.t('cover: the website can''t write to the table', pg_temp.says($$update ticket_covers set picture=''$$,'permission denied') and pg_temp.says('delete from ticket_covers','permission denied'));
select pg_temp.as_(2) \g /dev/null
select pg_temp.t('cover: the team sees it, but not one on a private board', (select string_agg(picture,',')='data:image/jpeg;base64,AAAA' from ticket_covers));
select pg_temp.t('cover: nor change that one', pg_temp.says($$select set_cover(current_setting('x.g')::uuid,'data:image/jpeg;base64,AAAA')$$,'has been deleted') and pg_temp.says($$select clear_cover(current_setting('x.h')::uuid)$$,'has been deleted'));
select pg_temp.as_(3) \g /dev/null
select pg_temp.t('cover: another team sees and changes nothing', (select count(*)=0 from ticket_covers) and pg_temp.says($$select set_cover(current_setting('x.f')::uuid,'data:image/jpeg;base64,AAAA')$$,'has been deleted') and pg_temp.says($$select clear_cover((select ticket_id from ticket_attachments limit 1))$$,'has been deleted'));
select pg_temp.as_(2) \g /dev/null
select clear_cover(pg_temp.tk('one')) \g /dev/null
select pg_temp.t('cover: taken off again', (select cover is null from tickets where title='one') and (select count(*)=0 from ticket_covers));
select pg_temp.as_(1) \g /dev/null
select set_cover(current_setting('x.f')::uuid,'data:image/jpeg;base64,AAAA') \g /dev/null
delete from ticket_attachments where name='one.jpg'; select pg_temp.t('cover: goes with its file', (select cover is null from tickets where title='one') and (select count(*)=1 from ticket_covers));
delete from tickets where title='hidden'; select pg_temp.t('cover: goes with its ticket', (select count(*)=0 from ticket_covers));

-- saved filters
insert into saved_filters(name,priority,person) values ('  My   urgent ','Urgent',auth.uid()::text);
insert into saved_filters(name,label_id) select 'Label',id from labels where name='L Work'; insert into saved_filters(name,epic_id,words) select 'Epic',id,'x' from tickets where epic;
select pg_temp.t('filters: every board, or the one its label or epic is on', (select string_agg(name||':'||coalesce((select b.name from boards b where b.id=board_id),'all'), ',' order by name)='Epic:Work,Label:Work,My urgent:all' from saved_filters));
select pg_temp.t('filters: needs something to filter by, and a new name', pg_temp.says($$insert into saved_filters(name) values ('Empty')$$,'Choose a filter') and pg_temp.says($$insert into saved_filters(name,words) values ('my URGENT','x')$$,'already have a filter'));
select pg_temp.t('filters: a label and an epic from different boards', pg_temp.says($$insert into saved_filters(name,label_id,epic_id) select 'Mix',l.id,t.id from labels l, tickets t where l.name='L Mine' and t.epic$$,'has been deleted'));
select pg_temp.t('filters: a ticket that isn''t an epic', pg_temp.says($$insert into saved_filters(name,epic_id) values ('Not epic',pg_temp.tk('one'))$$,'has been deleted'));
reset role; select set_config('x.l',(select id::text from labels where name='L Mine'),false), set_config('x.m',(select id::text from labels where name='theirs'),false) \g /dev/null
set role authenticated; select pg_temp.as_(2) \g /dev/null
select pg_temp.t('filters: nobody sees or deletes anyone else''s', (select count(*)=0 from saved_filters)); delete from saved_filters;
select pg_temp.t('filters: not with a label from a private board or another team', pg_temp.says($$insert into saved_filters(name,label_id) values ('P',current_setting('x.l')::uuid)$$,'has been deleted') and pg_temp.says($$insert into saved_filters(name,label_id) values ('T',current_setting('x.m')::uuid)$$,'has been deleted'));
select pg_temp.t('filters: never for someone else, or a board of their choosing', pg_temp.says($$insert into saved_filters(name,words,user_id) values ('a','b','11111111-1111-1111-1111-111111111111')$$,'permission denied') and pg_temp.says($$insert into saved_filters(name,words,board_id) select 'a','b',id from boards$$,'permission denied'));
insert into saved_filters(name,words) select 'f'||n,'x' from generate_series(1,20) n; select pg_temp.t('filters: twenty at most', pg_temp.says($$insert into saved_filters(name,words) values ('f21','x')$$,'up to 20') and (select count(*)=20 from saved_filters));
select pg_temp.as_(1) \g /dev/null
delete from labels where name='L Work'; select pg_temp.t('filters: go with their label', (select count(*)=2 from saved_filters));

-- limits, suspension and leaving
select pg_temp.sys($$insert into ticket_followers(ticket_id,team_id,user_id) select pg_temp.tk('one'),team_id,user_id from team_members where name='Bo' on conflict do nothing$$) \g /dev/null
select pg_temp.sys($$insert into comment_reactions(comment_id,team_id,user_id,emoji) select c.id,c.team_id,m.user_id,'👀' from ticket_comments c join team_members m on m.team_id=c.team_id and m.name='Bo' where body='hello'$$) \g /dev/null
select pg_temp.sys($$update teams set suspended_at=now() where name='Acme'$$) \g /dev/null
select pg_temp.t('suspended: none of it can be changed', pg_temp.says($$insert into ticket_followers(ticket_id) values (pg_temp.tk('one'))$$,'suspended') and pg_temp.says($$insert into comment_reactions(comment_id,emoji) select id,'🎉' from ticket_comments where body='hello'$$,'suspended') and pg_temp.says($$insert into saved_filters(name,words) values ('a','b')$$,'suspended') and pg_temp.says('delete from saved_filters','suspended') and pg_temp.says($$select clear_cover(pg_temp.tk('one'))$$,'can''t change it'));
select pg_temp.sys($$update teams set suspended_at=null$$) \g /dev/null
select pg_temp.sys($$insert into banned_people(user_id) values ('22222222-2222-2222-2222-222222222222')$$) \g /dev/null
select pg_temp.as_(2) \g /dev/null
select pg_temp.t('banned: sees and adds nothing', (select count(*)=0 from saved_filters) and (select count(*)=0 from comment_reactions) and (select count(*)=0 from ticket_covers) and pg_temp.says($$insert into saved_filters(name,words) values ('a','b')$$,'create a team first') and pg_temp.says($$insert into ticket_followers(ticket_id) values (pg_temp.tk('one'))$$,'Ticket not found'));
select pg_temp.sys('delete from banned_people') \g /dev/null
select leave_team() \g /dev/null
select pg_temp.t('leaving: their reactions, follows and filters go', pg_temp.num($$select (select count(*) from comment_reactions where user_id::text like '2222%')+(select count(*) from ticket_followers where user_id::text like '2222%')+(select count(*) from saved_filters where user_id::text like '2222%')$$)=0);
reset role; set role anon;
select pg_temp.t('visitors can''t read any of it', bool_and(pg_temp.says('select * from '||x,'permission denied'))) from unnest(array['comment_reactions','ticket_followers','ticket_covers','saved_filters']) x;
reset role; select case when ok then 'PASS ' else 'FAIL ' end || name from r order by n;
