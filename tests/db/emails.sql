-- Emails about finished tickets and people joining: who gets one, and who doesn't. Run it like
-- security.sql, on a fresh database. Every line should say PASS.
\set ON_ERROR_STOP off
insert into auth.users (id,email,email_confirmed_at) values
 ('11111111-1111-1111-1111-111111111111','a@x.com',now()),('22222222-2222-2222-2222-222222222222','b@x.com',now()),('33333333-3333-3333-3333-333333333333','c@x.com',now());
create temp table r(n serial, name text, ok boolean);
create function pg_temp.t(name text, ok boolean) returns void language sql security definer as $$ insert into r(name,ok) values (name, coalesce(ok,false)) $$;
grant all on r, r_n_seq to public;
create function pg_temp.says(sql text, want text) returns boolean language plpgsql as $$ begin execute sql; return false; exception when others then return sqlerrm like '%'||want||'%'; end $$;
-- What's waiting, as "to kind from [ticket] body".
create function pg_temp.waiting() returns text language sql security definer as $$
  select coalesce(string_agg(concat_ws(' ', m.name, n.kind, n.actor_name, k.title, nullif(n.body,'')), ', ' order by m.name, n.kind, k.title), '')
    from notifications n join team_members m on m.user_id=n.user_id and m.team_id=n.team_id left join tickets k on k.id=n.ticket_id where n.kind in ('finished','joined') $$;
create function pg_temp.sys(sql text) returns void language plpgsql security definer as $$ begin execute sql; end $$;
create function pg_temp.clear() returns void language sql security definer as $$ delete from notifications; delete from email_log $$;
create function pg_temp.as_(n int) returns void language sql as $$ select set_config('request.jwt.claim.sub', repeat(n::text,8)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,4)||'-'||repeat(n::text,12), false) $$;
grant execute on all functions in schema pg_temp to public;

-- joining
set role authenticated; select pg_temp.as_(1) \g /dev/null
select create_team('Acme','Ann') \g /dev/null
insert into boards(name) values ('Work'); select add_invite('b@x.com') \g /dev/null
select pg_temp.as_(3) \g /dev/null
select create_team('Rivals','Cat') \g /dev/null
select add_invite('b@x.com') \g /dev/null
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites() where team_name='Acme'),'Bo') \g /dev/null
select pg_temp.t('joining: only the owner is emailed', pg_temp.waiting()='Ann joined Bo'); select pg_temp.clear() \g /dev/null
select accept_invite((select id from my_invites() where team_name='Rivals'),'Bobby') \g /dev/null
select pg_temp.t('joining another team: its owner is emailed, not the open team''s', pg_temp.waiting()='Cat joined Bobby'); select pg_temp.clear() \g /dev/null
select leave_team() \g /dev/null
select pg_temp.as_(1) \g /dev/null
select pg_temp.sys('update team_members set email_me=false where name=''Ann'''), add_invite('b@x.com') \g /dev/null
select pg_temp.as_(2) \g /dev/null
select accept_invite((select id from my_invites()),'Bo') \g /dev/null
select pg_temp.t('joining: not if the owner has emails off', pg_temp.waiting()=''); select pg_temp.sys('update team_members set email_me=true') \g /dev/null
select set_config('request.headers', json_build_object('x-team',(select t.id from teams t where name='Acme'))::text, false) \g /dev/null

-- finishing
select pg_temp.as_(1) \g /dev/null
insert into tickets(board_id,title) select b.id, x from boards b, unnest(array['one','two','three','four']) x;
insert into tickets(board_id,title,status) select id,'later','backlog' from boards;
select pg_temp.as_(2) \g /dev/null
insert into tickets(board_id,title) select id,'mine' from boards; select pg_temp.clear() \g /dev/null
update tickets set status='doing' where title='one'; update tickets set title='one!' where title='one';
select pg_temp.t('other changes email nobody', pg_temp.waiting()='');
update tickets set status='done' where title='one!';
select pg_temp.t('finished: whoever made it is emailed', pg_temp.waiting()='Ann finished Bo one!');
update tickets set status='doing' where title='one!'; update tickets set status='done' where title='one!';
select pg_temp.t('finished twice in ten minutes: one email', pg_temp.waiting()='Ann finished Bo one!');
update tickets set archived=true where title='one!'; update tickets set archived=false where title='one!';
select pg_temp.t('archiving sends nothing', pg_temp.waiting()='Ann finished Bo one!'); select pg_temp.clear() \g /dev/null
update tickets set status='done' where title in ('two','three','later','mine');
select pg_temp.t('several together: one email, saying how many more, without your own', pg_temp.waiting()='Ann finished Bo two 2'); select pg_temp.clear() \g /dev/null
update board_columns set status='done' where id=(select column_id from tickets where title='four');
select pg_temp.t('making a column a finished one emails nobody', (select status='done' from tickets where title='four') and pg_temp.waiting()='');
insert into tickets(board_id,title,status) select id,'own','doing' from boards; update tickets set status='done' where title='own';
select pg_temp.t('nobody is told about their own', pg_temp.waiting()='');
select pg_temp.as_(1) \g /dev/null
update tickets set status='doing' where title='own'; update tickets set status='done' where title='own';
select pg_temp.t('the owner finishing a member''s ticket works too', pg_temp.waiting()='Bo finished Ann own'); select pg_temp.clear() \g /dev/null
select pg_temp.sys('update team_members set email_me=false') \g /dev/null
update tickets set status='doing' where title='own'; update tickets set status='done' where title='own';
select pg_temp.t('finished: not to someone with emails off', pg_temp.waiting()='' and (select status='done' from tickets where title='own'));
select pg_temp.sys('update team_members set email_me=true'), pg_temp.sys('update app_settings set emails_a_day=1'), pg_temp.sys($$insert into email_log(team_id,sender,email,kind) select gen_random_uuid(),gen_random_uuid(),'z@x.com','comment'$$) \g /dev/null
update tickets set status='doing' where title='own'; update tickets set status='done' where title='own';
select pg_temp.t('finished: none past the day''s limit, but the ticket still moves', pg_temp.waiting()='' and (select status='done' from tickets where title='own'));
select pg_temp.t('the website can''t queue emails itself', pg_temp.says($$select queue_email(array[auth.uid()],null,'joined','')$$,'permission denied') and pg_temp.says('select tickets_finished_email()','permission denied'));
reset role; select case when ok then 'PASS ' else 'FAIL ' end || name from r order by n;
