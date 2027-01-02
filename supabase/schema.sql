-- Kanbarn database. Paste this whole file into Supabase > SQL Editor > Run.
-- For a NEW project only. If you already ran an earlier version of this file,
-- run the files in migrations/ that you haven't run yet, in order, instead.
-- Every table is locked down with row level security, so each person can only
-- ever reach their own team's rows.

-- ---------------------------------------------------------------- settings
-- One row. Payments stay OFF until you set billing_enabled = true (see README).
create table public.app_settings (
  id              boolean primary key default true check (id),
  billing_enabled boolean not null default false,
  emails_a_day    int not null default 80 check (emails_a_day > 0),  -- invitations and ticket emails, from everyone together
  contact_topics  text[] not null default array['A question', 'Something isn''t working', 'An idea', 'My account', 'Something else']  -- the list on the contact page
);
insert into public.app_settings default values;
alter table public.app_settings enable row level security;  -- no policies: only server code reads it

-- ------------------------------------------------------------------- plans
-- What each plan allows. Prices are per team, per year, in pence. Put each
-- plan's Stripe price ID in stripe_price_id before switching payments on.
create table public.plans (
  id              text primary key,
  seats           int  not null check (seats > 0),
  boards          int  not null check (boards > 0),
  price_pence     int  not null check (price_pence >= 0),
  storage_mb      int  not null check (storage_mb > 0),  -- room for attachments
  stripe_price_id text unique
);
insert into public.plans (id, seats, boards, price_pence, storage_mb) values
  ('free', 1, 1, 0, 50), ('team2', 2, 50, 199, 500), ('team8', 8, 50, 499, 2048), ('team15', 15, 50, 999, 5120), ('team20', 20, 50, 1499, 10240);
alter table public.plans enable row level security;
create policy "read plans" on public.plans for select to authenticated using (true);

-- ------------------------------------------------------------------- teams
-- People can be in several teams, each with its own boards, people, files and plan. The
-- owner pays, adds and removes people.
create table public.teams (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null references auth.users on delete cascade,
  name       text not null check (char_length(name) between 1 and 80),
  created_at timestamptz not null default now(),
  changed_at timestamptz not null default now(),  -- moves on every change, for live updates
  people_at  timestamptz not null default now(),  -- the same, but only when people change
  suspended_at timestamptz,                       -- set by a site admin
  free_plan  text references public.plans check (free_plan <> 'free')  -- free for life, at this size: also set by a site admin
);
create index teams_owner_idx on public.teams (owner_id);
create table public.team_members (
  user_id   uuid not null references auth.users on delete cascade,
  team_id   uuid not null references public.teams on delete cascade,
  name      text not null check (char_length(name) between 1 and 60),
  email     text not null,
  colour    text not null default (array['green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey'])[1 + floor(random() * 8)::int]
            check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey')),
  picture   text check (char_length(picture) <= 40000 and picture ~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/]+=*$'),  -- a small image
  email_me  boolean not null default true,    -- emails about tickets and comments
  joined_at timestamptz not null default now(),
  primary key (team_id, user_id)
);
create index team_members_user_idx on public.team_members (user_id, joined_at);
create index team_members_team_idx on public.team_members (team_id, joined_at);
create table public.team_invites (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  email      text not null check (email = lower(email) and char_length(email) <= 254),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '14 days',
  unique (team_id, email)
);
create index team_invites_email_idx on public.team_invites (email);
alter table public.teams enable row level security;
alter table public.team_members enable row level security;
alter table public.team_invites enable row level security;

-- ----------------------------------------------------------- subscriptions
-- One per team. Written only by the server (Stripe webhook and checkout).
create table public.subscriptions (
  team_id                uuid primary key references public.teams on delete cascade,
  plan                   text references public.plans,
  stripe_customer_id     text unique,
  stripe_subscription_id text,
  status                 text not null,
  current_period_end     timestamptz,
  cancel_at_period_end   boolean not null default false,
  updated_at             timestamptz not null default now()
);
alter table public.subscriptions enable row level security;

-- ------------------------------------------------------- boards and tickets
-- They belong to the team. created_by is kept for information and goes blank if
-- that person deletes their account, so the team keeps its work. A board with private_to
-- set is private: only that person can see it, or anything on it. Not even the owner can.
-- members_before_delete passes it to the owner if that person leaves, and share_board()
-- shows it to the team.
create table public.boards (
  id             uuid primary key default gen_random_uuid(),
  team_id        uuid not null references public.teams on delete cascade,
  created_by     uuid default auth.uid() references auth.users on delete set null,
  name           text not null check (char_length(name) between 1 and 80),
  colour         text not null default 'grey'
                 check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey')),
  code           text not null check (code ~ '^[A-Z][A-Z0-9]{0,5}$'),  -- goes before its ticket numbers, as in BP-12: see boards_before_write
  ticket_counter int  not null default 0,        -- last ticket number handed out on this board
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,                    -- in the bin since then
  deleted_by     uuid references auth.users on delete set null,
  private_to     uuid,                           -- the only person who can see it, or null for the whole team
  constraint boards_private_to_fkey foreign key (team_id, private_to) references public.team_members (team_id, user_id)
);
create index boards_team_idx on public.boards (team_id, created_at);
create unique index boards_code_idx on public.boards (team_id, code);
alter table public.boards enable row level security;

create table public.tickets (
  id          uuid primary key default gen_random_uuid(),
  board_id    uuid not null references public.boards on delete cascade,
  team_id     uuid not null references public.teams on delete cascade,  -- copied from the board
  created_by  uuid default auth.uid() references auth.users on delete set null,
  num         int  not null,
  title       text not null check (char_length(title) between 1 and 140),
  description text not null default '' check (char_length(description) <= 4000),
  status      text not null default 'todo'
              check (status in ('backlog', 'todo', 'doing', 'review', 'done')),
  priority    text not null default 'Medium'
              check (priority in ('Urgent', 'High', 'Medium', 'Low')),
  assignee_id uuid,  -- someone in this team. members_before_delete clears it when they leave.
  assignee    text not null default '' check (char_length(assignee) <= 60),  -- their name, kept if they leave
  start_date  date,  -- when work on it is planned to begin, never after due_date
  due_date    date,
  archived    boolean not null default false,  -- off the board, only for finished tickets
  label_ids   uuid[] not null default '{}',     -- this board's labels, kept tidy by tickets_before_write
  steps       smallint not null default 0,      -- how long its checklist is, and
  steps_done  smallint not null default 0,      -- how much is ticked: see steps_after_write
  epic        boolean not null default false,   -- an epic: a group of tickets, in no column and either open or done
  parent_id   uuid references public.tickets on delete set null,  -- the epic it's in, or the ticket it's a sub-task of
  colour      text not null default 'purple'    -- only epics show it
              check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey')),
  parts       int not null default 0,           -- how many tickets or sub-tasks belong to it, and
  parts_done  int not null default 0,           -- how many are finished: see tickets_count_parts
  cover       uuid,                             -- the file its cover is a copy of: see ticket_covers
  moved_at    timestamptz not null default now(),  -- when it last changed column. Cards that stay put fade
  rank        double precision check (rank > '-Infinity' and rank < 'Infinity'),  -- where people have put it in its column, lowest first. Null goes by priority
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  emailed_by  text check (char_length(emailed_by) <= 400),  -- who sent it, if it came by email. Only email_ticket() sets it
  unique (board_id, num),
  constraint tickets_assignee_id_fkey foreign key (team_id, assignee_id) references public.team_members (team_id, user_id)
);
create index tickets_board_idx on public.tickets (board_id, num);
create index tickets_changed_idx on public.tickets (board_id, updated_at);
create index tickets_team_idx on public.tickets (team_id, status);
create index tickets_assignee_idx on public.tickets (assignee_id);
create index tickets_due_idx on public.tickets (due_date) where due_date is not null;
create index tickets_parent_idx on public.tickets (parent_id) where parent_id is not null;
alter table public.tickets enable row level security;

-- What people say on a ticket. author_name is used once the person has left.
create table public.ticket_comments (
  id          uuid primary key default gen_random_uuid(),
  ticket_id   uuid not null references public.tickets on delete cascade,
  team_id     uuid not null references public.teams on delete cascade,  -- copied from the ticket
  author_id   uuid default auth.uid() references auth.users on delete set null,
  author_name text not null default '',
  body        text not null check (char_length(trim(body)) between 1 and 2000),
  created_at  timestamptz not null default now(),
  mentions    uuid[] not null default '{}',  -- the people named with @ in it
  edited_at   timestamptz, -- when its words were last changed, if ever
  source      text check (source in ('Trello', 'Jira')),  -- where an imported comment is from. Only import_comments() can set these
  source_id   text check (char_length(source_id) between 1 and 200)
);
create unique index ticket_comments_source_idx on public.ticket_comments (ticket_id, source, source_id) where source is not null;
create index ticket_comments_ticket_idx on public.ticket_comments (ticket_id, created_at);
create index ticket_comments_team_idx on public.ticket_comments (team_id);
alter table public.ticket_comments enable row level security;

-- A ticket's checklist, in the order the steps were added.
create table public.ticket_steps (
  id         uuid primary key default gen_random_uuid(),
  ticket_id  uuid not null references public.tickets on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the ticket
  body       text not null check (char_length(body) between 1 and 200),
  done       boolean not null default false,
  created_at timestamptz not null default now()
);
create index ticket_steps_ticket_idx on public.ticket_steps (ticket_id, created_at);
create index ticket_steps_team_idx on public.ticket_steps (team_id);
alter table public.ticket_steps enable row level security;

-- Files on a ticket. The file itself is in Supabase Storage, in the private
-- "attachments" bucket, at <team id>/<attachment id>. A row is added first, which
-- checks the limits, and is marked ready once the file has arrived.
create table public.ticket_attachments (
  id            uuid primary key default gen_random_uuid(),
  ticket_id     uuid not null references public.tickets on delete cascade,
  team_id       uuid not null references public.teams on delete cascade,  -- copied from the ticket
  uploaded_by   uuid default auth.uid() references auth.users on delete set null,
  uploader_name text not null default '',
  name          text not null check (char_length(trim(name)) between 1 and 200 and name !~ '[[:cntrl:]/\\\u202a-\u202e\u2066-\u2069]'),
  size          bigint not null check (size between 1 and 10485760),
  ready         boolean not null default false,
  preview       text check (char_length(preview) <= 8000 and preview ~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$'),  -- a tiny copy of a picture
  created_at    timestamptz not null default now()
);
create index ticket_attachments_ticket_idx on public.ticket_attachments (ticket_id, created_at);
create index ticket_attachments_team_idx on public.ticket_attachments (team_id);
alter table public.ticket_attachments enable row level security;

-- Files on private boards, stored or on their way, and who can see them. Storage has only a
-- file's path to go on, and a file outlives its ticket until it's cleared away, so this is
-- what keeps it from the rest of the team. No policies: the website can't see this table.
create table public.private_files (
  path    text primary key,
  team_id uuid not null references public.teams on delete cascade,
  user_id uuid not null
);
create index private_files_team_idx on public.private_files (team_id);
alter table public.private_files enable row level security;

-- Labels, such as "Bug" or "Client A". Each board has its own, up to 20. A ticket lists
-- the ones it has in tickets.label_ids, which the database keeps tidy.
create table public.labels (
  id         uuid primary key default gen_random_uuid(),
  board_id   uuid not null references public.boards on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the board
  name       text not null check (char_length(name) between 1 and 30),
  colour     text not null default 'grey'
             check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey')),
  created_at timestamptz not null default now()
);
create unique index labels_name_idx on public.labels (board_id, lower(name));
create index labels_team_idx on public.labels (team_id);
alter table public.labels enable row level security;

-- A board's columns, up to 14. A new board starts with To do, In progress, Review and Done
-- (boards_after_insert), and people can change any of them. All they choose is whether tickets
-- in it are finished: status 'done'. The others only say what it was made as, for the homepage.
create table public.board_columns (
  id         uuid primary key default gen_random_uuid(),
  board_id   uuid not null references public.boards on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the board
  name       text not null check (char_length(name) between 1 and 30),
  status     text not null check (status in ('todo', 'doing', 'review', 'done')),
  colour     text not null default 'blue'
             check (colour in ('green', 'teal', 'blue', 'purple', 'pink', 'red', 'orange', 'grey')),
  created_at timestamptz not null default now()
);
create unique index board_columns_name_idx on public.board_columns (board_id, lower(name));
create index board_columns_team_idx on public.board_columns (team_id);
alter table public.board_columns enable row level security;
-- The column a ticket is in, or null for the backlog. tickets_before_write keeps it and status in step.
alter table public.tickets add column column_id uuid references public.board_columns on delete set null;
create index tickets_column_idx on public.tickets (column_id);
-- The IDs of a board's columns, in order. The website ignores any it doesn't know and puts any
-- that are missing last.
alter table public.boards add column column_order text[] not null default '{}'
  check (cardinality(column_order) <= 20 and char_length(array_to_string(column_order, ',')) <= 800);

-- What has happened to a ticket: moved, given to someone, or its dates changed. Written
-- only by tickets_history(). The words are kept as they were, so renaming or deleting a
-- column later doesn't change them. The oldest go first: 50 a ticket and 20,000 a team.
create table public.ticket_history (
  id         uuid primary key default gen_random_uuid(),
  ticket_id  uuid not null references public.tickets on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,
  actor_id   uuid references auth.users on delete set null,
  actor_name text not null default '',
  kind       text not null check (kind in ('moved', 'assigned', 'due', 'start')),
  was        text not null default '',   -- a column, a person or a date, or empty for none
  became     text not null default '',
  created_at timestamptz not null default clock_timestamp()
);
create index ticket_history_ticket_idx on public.ticket_history (ticket_id, created_at);
create index ticket_history_team_idx on public.ticket_history (team_id, created_at);
alter table public.ticket_history enable row level security;

-- What people think of a comment, each person once for each emoji. The emojis are also in
-- REACTIONS in public/app.js: change both together.
create table public.comment_reactions (
  comment_id uuid not null references public.ticket_comments on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the comment
  user_id    uuid not null default auth.uid(),
  emoji      text not null check (emoji in ('👍', '❤️', '🎉', '😂', '👀', '✅')),
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id, emoji),
  constraint comment_reactions_user_id_fkey foreign key (team_id, user_id) references public.team_members (team_id, user_id) on delete cascade
);
create index comment_reactions_person_idx on public.comment_reactions (team_id, user_id);
alter table public.comment_reactions enable row level security;

-- People who asked to hear about a ticket that isn't theirs. Each person sees only their own.
create table public.ticket_followers (
  ticket_id  uuid not null references public.tickets on delete cascade,
  team_id    uuid not null references public.teams on delete cascade,  -- copied from the ticket
  user_id    uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  primary key (ticket_id, user_id),
  constraint ticket_followers_user_id_fkey foreign key (team_id, user_id) references public.team_members (team_id, user_id) on delete cascade
);
create index ticket_followers_person_idx on public.ticket_followers (team_id, user_id);
alter table public.ticket_followers enable row level security;

-- The picture along the top of a card: a small copy of one of the ticket's files, made by the
-- website. It's here and not in tickets so that loading a board doesn't load them all again.
-- Changed only by set_cover() and clear_cover(), and gone once the file is deleted.
create table public.ticket_covers (
  ticket_id     uuid primary key references public.tickets on delete cascade,
  attachment_id uuid not null unique references public.ticket_attachments on delete cascade,
  team_id       uuid not null references public.teams on delete cascade,
  picture       text not null check (char_length(picture) <= 30000 and picture ~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$')
);
create index ticket_covers_team_idx on public.ticket_covers (team_id);
alter table public.ticket_covers enable row level security;

-- Filters each person has saved for themselves, up to 20 in a team. One that uses a label or
-- an epic only makes sense on its board, so it goes with them. The rest work on every board.
create table public.saved_filters (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  user_id    uuid not null default auth.uid(),
  name       text not null check (char_length(name) between 1 and 40),
  words      text not null default '' check (char_length(words) <= 100),
  priority   text not null default '' check (priority in ('', 'Urgent', 'High', 'Medium', 'Low')),
  person     text not null default '' check (char_length(person) <= 80),   -- as in the person filter: an ID, 'none' or 'left:' and a name
  label_id   uuid references public.labels on delete cascade,
  epic_id    uuid references public.tickets on delete cascade,
  no_epic    boolean not null default false,
  board_id   uuid references public.boards on delete cascade,   -- set by filters_before_insert, or null for every board
  created_at timestamptz not null default now(),
  constraint saved_filters_user_id_fkey foreign key (team_id, user_id) references public.team_members (team_id, user_id) on delete cascade
);
create unique index saved_filters_name_idx on public.saved_filters (team_id, user_id, lower(name));
create index saved_filters_label_idx on public.saved_filters (label_id) where label_id is not null;
create index saved_filters_epic_idx on public.saved_filters (epic_id) where epic_id is not null;
create index saved_filters_board_idx on public.saved_filters (board_id) where board_id is not null;
alter table public.saved_filters enable row level security;

-- People named on tickets imported from Trello or Jira who aren't in the team yet, for the owner to
-- invite. email is filled in when they're invited, so accept_invite() knows who has joined.
create table public.expected_people (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  name       text not null check (char_length(name) between 1 and 60),
  email      text check (email = lower(email) and char_length(email) <= 254),
  created_at timestamptz not null default now()
);
create unique index expected_people_name_idx on public.expected_people (team_id, lower(name));
alter table public.expected_people enable row level security;

-- Emails waiting to go out. The database adds a row when something happens and
-- the notify function sends it, so nobody can send an email for something that
-- didn't happen. No policies: the website can't see or change this table.
create table public.notifications (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  user_id    uuid not null,  -- who to email
  ticket_id  uuid references public.tickets on delete cascade,
  kind       text not null check (kind in ('assigned', 'comment', 'mention', 'owner', 'finished', 'joined', 'followed')),
  actor_name text not null,
  body       text not null default '',
  created_at timestamptz not null default now(),
  sent_at    timestamptz,
  constraint notifications_user_id_fkey foreign key (team_id, user_id) references public.team_members (team_id, user_id) on delete cascade
);
create index notifications_waiting_idx on public.notifications (team_id, created_at) where sent_at is null;
alter table public.notifications enable row level security;

-- Every invitation and notification email from the last day or two, so there can be
-- a limit on them. It isn't linked to teams, people or tickets on purpose: deleting
-- one of those must not reset the count. No policies: the website can't see it.
create table public.email_log (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null,
  sender     uuid not null,
  email      text not null,   -- who it was to
  kind       text not null,   -- 'invite', 'contact', or the kind of notification
  ticket_id  uuid,
  created_at timestamptz not null default now()
);
create index email_log_created_idx on public.email_log (created_at);
create index email_log_email_idx on public.email_log (email, created_at);
create index email_log_team_idx on public.email_log (team_id, created_at);
alter table public.email_log enable row level security;

-- The Slack channel a team's updates go to. `url` is the secret address Slack gives for
-- posting to it: anyone who has it can post, so only server code reads this table, and
-- the website asks my_slack(). When Slack stops taking messages the address is
-- forgotten and `problem` says why, until the owner connects again.
create table public.slack_connections (
  team_id      uuid primary key references public.teams on delete cascade,
  url          text check (url ~ '^https://hooks\.slack\.com/services/[A-Za-z0-9]+/[A-Za-z0-9]+/[A-Za-z0-9]+$'),
  channel      text not null check (char_length(channel) <= 100),
  workspace    text not null check (char_length(workspace) <= 100),
  settings_url text check (settings_url ~ '^https://[a-z0-9.-]+\.slack\.com/'),
  problem      text check (problem in ('removed', 'archived', 'blocked')),
  tell_assigned boolean not null default true,
  tell_comment  boolean not null default true,
  tell_done     boolean not null default true,
  tell_new      boolean not null default false,
  wait_until   timestamptz,  -- Slack asked us to slow down
  connected_at timestamptz not null default now(),
  check ((url is null) = (problem is not null))
);
alter table public.slack_connections enable row level security;

-- One-time codes that tie someone coming back from Slack to the owner and team that
-- started connecting. They work once, for 10 minutes.
create table public.slack_codes (
  code       text primary key,
  team_id    uuid not null references public.teams on delete cascade,
  user_id    uuid not null references auth.users on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.slack_codes enable row level security;

-- Updates for Slack, kept for two days so they can be counted. The tickets aren't linked,
-- as deleting one must not reset the count. One row can be about many tickets.
create table public.slack_messages (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  kind       text not null check (kind in ('assigned', 'comment', 'done', 'new', 'test')),
  actor_id   uuid,
  actor_name text not null,
  whom       text not null default '',  -- who a ticket was given to, or empty if they took it
  tickets    uuid[] not null default '{}',
  created_at timestamptz not null default now(),
  sent_at    timestamptz
);
create index slack_messages_team_idx on public.slack_messages (team_id, created_at);
alter table public.slack_messages enable row level security;

-- Boards that take tickets by email. The address is the one in public/config.js with the
-- board's code and `key` after a plus: board+bp-3f9c…@example.com. Only `key` counts, so an
-- address still works after the code changes. `anyone` is whether people outside the team can
-- use it. refused_why says why the latest email was turned away, never who sent it. No
-- policies: the website uses board_email() and set_board_email(), which check who's asking,
-- so this needs no trigger for suspended teams.
create table public.board_emails (
  board_id    uuid primary key references public.boards on delete cascade,
  team_id     uuid not null references public.teams on delete cascade,
  key         text not null unique default left(replace(gen_random_uuid()::text, '-', ''), 12),
  is_on       boolean not null default true,
  anyone      boolean not null default false,
  refused_at  timestamptz,
  refused_why text
);
create index board_emails_team_idx on public.board_emails (team_id);
alter table public.board_emails enable row level security;

-- Emails that became tickets, kept for two days for the limits, and so that one delivered
-- twice only makes one. Not linked to boards, as deleting one must not reset the count.
create table public.emailed_tickets (
  id         uuid primary key default gen_random_uuid(),
  team_id    uuid not null references public.teams on delete cascade,
  board_id   uuid not null,
  sender     text not null,
  message_id text not null,
  created_at timestamptz not null default now()
);
create index emailed_tickets_team_idx on public.emailed_tickets (team_id, created_at);
alter table public.emailed_tickets enable row level security;

-- ------------------------------------------------------------- site admins
-- The people who run the website, not a team. Nobody can be added from the website:
-- it takes a line of SQL (see README). No policies on any of these tables. The admin
-- page only uses the admin_ functions below.
create table public.site_admins (
  user_id  uuid primary key references auth.users on delete cascade,
  added_at timestamptz not null default now()
);
-- People who may not use the website. Their login is kept, so the same email address
-- can't be used to sign up again.
create table public.banned_people (
  user_id   uuid primary key references auth.users on delete cascade,
  banned_at timestamptz not null default now()
);
alter table public.banned_people enable row level security;

-- What admins have changed. Kept even if the admin's login is deleted.
create table public.admin_log (
  id          uuid primary key default gen_random_uuid(),
  admin_id    uuid references auth.users on delete set null,
  admin_email text not null,
  action      text not null,
  about       text not null,
  reason      text not null default '',
  created_at  timestamptz not null default now()
);
create index admin_log_created_idx on public.admin_log (created_at);
-- Things that went wrong on people's screens. The same problem is one row, counted.
create table public.error_reports (
  id          uuid primary key default gen_random_uuid(),
  fingerprint text not null unique,
  message     text not null,
  place       text not null,
  page        text not null,
  browser     text not null,
  signed_in   boolean not null,
  times       int not null default 1,
  first_seen  timestamptz not null default now(),
  last_seen   timestamptz not null default now(),
  fixed_at    timestamptz
);
create index error_reports_seen_idx on public.error_reports (last_seen);
create table public.error_people (
  error_id uuid not null references public.error_reports on delete cascade,
  user_id  uuid not null references auth.users on delete cascade,
  primary key (error_id, user_id)
);
alter table public.site_admins enable row level security;
alter table public.admin_log enable row level security;
alter table public.error_reports enable row level security;
alter table public.error_people enable row level security;

-- Messages from the contact page. They're also emailed to the support address, and `emailed`
-- says whether that worked. Deleted after two years, as the privacy policy says. No policies:
-- only the contact function adds them, and the admin page uses the admin_ functions.
create table public.contact_messages (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name) between 1 and 100),
  email      text not null check (char_length(email) <= 254),
  topic      text not null default '',   -- the choice's words, as it may be changed or removed later
  body       text not null check (char_length(body) between 1 and 5000),
  emailed    boolean not null default false,
  done_at    timestamptz,
  created_at timestamptz not null default now()
);
create index contact_messages_created_idx on public.contact_messages (created_at);
alter table public.contact_messages enable row level security;

-- ------------------------------------------------------------ who can do what
create function public.banned() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from banned_people where user_id = auth.uid());
$$;
-- Every team the person asking is in.
create function public.my_teams() returns setof uuid
language sql stable security definer set search_path = public as $$
  select team_id from team_members where user_id = auth.uid() and not banned();
$$;
-- The one they have open. The website names it in the x-team header of each request, so
-- two tabs can have different teams open. Naming a team they aren't in gives nothing,
-- never another of their teams. Without the header it's the first team they joined.
-- Storage and live updates don't send the header, so rules for those use my_teams().
create function public.my_team() returns uuid
language sql stable security definer set search_path = public as $$
  select case when h.asked is null
    then (select m.team_id from team_members m where m.user_id = auth.uid() order by m.joined_at, m.team_id limit 1)
    else (select m.team_id from team_members m where m.user_id = auth.uid() and m.team_id::text = h.asked) end
  from (select nullif(nullif(current_setting('request.headers', true), '')::json ->> 'x-team', '') as asked) h
  where not banned();
$$;
create function public.is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from teams where id = my_team() and owner_id = auth.uid());
$$;

-- A site admin can suspend a team. It can still read and download everything.
create function public.suspended() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from teams where id = my_team() and suspended_at is not null);
$$;

-- The board an email from someone outside its team is for, while email_ticket() adds it.
-- Nobody is logged in then, so my_team() is empty. Never set for anyone who is.
create function public.emailed_to() returns uuid
language sql stable set search_path = public as $$
  select case when auth.uid() is null then nullif(current_setting('kanbarn.emailed_to', true), '')::uuid end;
$$;

-- The plan a team is on right now. While payments are switched off everyone has
-- the largest one. Without a live subscription a team is on the free plan.
create function public.team_plan(team uuid) returns public.plans
language sql stable security definer set search_path = public as $$
  select p.* from plans p where p.id = case
    when not coalesce((select billing_enabled from app_settings), false) then 'team20'
    else coalesce((select t.free_plan from teams t where t.id = team),
                  (select s.plan from subscriptions s
                   where s.team_id = team and s.status in ('active', 'trialing', 'past_due')), 'free')
  end;
$$;

-- On the free plan only the owner can make changes, and only on the oldest
-- board, not counting other people's private ones. That matters when a paid plan ends:
-- nothing is deleted, the rest becomes read-only. Nobody can edit a private board but
-- the person it's private to.
create function public.can_edit_board(board uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from boards b join teams t on t.id = b.team_id
    where b.id = board and b.team_id in (select my_teams()) and b.deleted_at is null and t.suspended_at is null
      and (b.private_to is null or b.private_to = auth.uid())
      and ((team_plan(b.team_id)).id <> 'free'
           or (t.owner_id = auth.uid() and b.id = (select o.id from boards o where o.team_id = b.team_id and o.deleted_at is null
                                        and (o.private_to is null or o.private_to = t.owner_id)
                                      order by o.created_at, o.id limit 1))));
$$;
create function public.can_add_board() returns boolean
language sql stable security definer set search_path = public as $$
  select my_team() is not null and not suspended()
    and ((team_plan(my_team())).id <> 'free' or is_owner())
    and (select count(*) from boards where team_id = my_team() and deleted_at is null) < (team_plan(my_team())).boards;
$$;

create policy "read own team" on public.teams
  for select to authenticated using (id in (select public.my_teams()));
create policy "read own team members" on public.team_members
  for select to authenticated using (team_id = (select public.my_team()));
create policy "owner reads invites" on public.team_invites
  for select to authenticated using (team_id = (select public.my_team()) and (select public.is_owner()));
create policy "owner reads expected people" on public.expected_people
  for select to authenticated using (team_id = (select public.my_team()) and (select public.is_owner()));
create policy "owner reads subscription" on public.subscriptions
  for select to authenticated using (team_id = (select public.my_team()) and (select public.is_owner()));

-- Boards whose tickets are hidden everywhere: those in the bin, until they're put back, and
-- other people's private ones.
create function public.hidden_boards() returns uuid[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from boards
   where team_id = my_team() and (deleted_at is not null or private_to <> auth.uid());
$$;

-- Reading always works, so people can download their data after a plan ends.
create policy "read team boards" on public.boards
  for select to authenticated using (team_id = (select public.my_team()) and deleted_at is null
    and (private_to is null or private_to = (select auth.uid())));
create policy "add team boards" on public.boards
  for insert to authenticated with check (team_id = (select public.my_team()) and created_by = (select auth.uid())
    and (private_to is null or private_to = (select auth.uid())));
create policy "rename team boards" on public.boards
  for update to authenticated using (public.can_edit_board(id)) with check (team_id = (select public.my_team()));
-- There's no delete policy: boards are deleted through delete_board(), below.

create policy "read team tickets" on public.tickets
  for select to authenticated
  using (team_id = (select public.my_team()) and board_id <> all ((select public.hidden_boards())::uuid[]));
create policy "add team tickets" on public.tickets
  for insert to authenticated with check (public.can_edit_board(board_id));
create policy "edit team tickets" on public.tickets
  for update to authenticated using (public.can_edit_board(board_id)) with check (public.can_edit_board(board_id));
create policy "delete team tickets" on public.tickets
  for delete to authenticated
  using (team_id = (select public.my_team()) and (public.can_edit_board(board_id) or (select public.is_owner()))
         and board_id <> all ((select public.hidden_boards())::uuid[]));

-- Looking for the ticket hides these too while its board is in the bin or private.
create policy "read team comments" on public.ticket_comments
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));
create policy "add team comments" on public.ticket_comments
  for insert to authenticated
  with check (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));
create policy "owner or author deletes comments" on public.ticket_comments
  for delete to authenticated
  using (team_id = (select public.my_team()) and ((select public.is_owner()) or author_id = (select auth.uid()))
         and exists (select 1 from public.tickets t where t.id = ticket_id));

-- Only the person who wrote a comment can change it, and only while they can edit the board.
create policy "author edits comments" on public.ticket_comments
  for update to authenticated
  using (author_id = (select auth.uid()) and public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)))
  with check (author_id = (select auth.uid()));
create policy "read team history" on public.ticket_history
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));

-- Anyone who can edit a board can change the checklists on its tickets. Looking for the
-- ticket hides them while the board is in the bin.
create policy "read team steps" on public.ticket_steps
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));
create policy "add team steps" on public.ticket_steps
  for insert to authenticated
  with check (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));
create policy "edit team steps" on public.ticket_steps
  for update to authenticated
  using (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)))
  with check (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));
create policy "delete team steps" on public.ticket_steps
  for delete to authenticated
  using (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));

-- Reactions follow their comment, and covers their ticket: looking for it hides them while the
-- board is in the bin or private. People can only add and take away their own reactions.
create policy "read team reactions" on public.comment_reactions
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.ticket_comments c where c.id = comment_id));
create policy "add own reactions" on public.comment_reactions
  for insert to authenticated
  with check (user_id = (select auth.uid())
    and public.can_edit_board((select t.board_id from public.ticket_comments c join public.tickets t on t.id = c.ticket_id where c.id = comment_id)));
create policy "delete own reactions" on public.comment_reactions
  for delete to authenticated using (team_id = (select public.my_team()) and user_id = (select auth.uid()));
create policy "read team covers" on public.ticket_covers
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));

-- What someone follows, and the filters they've saved, are only theirs to see. Following needs
-- no more than being able to open the ticket.
create policy "read own follows" on public.ticket_followers
  for select to authenticated
  using (team_id = (select public.my_team()) and user_id = (select auth.uid()) and exists (select 1 from public.tickets t where t.id = ticket_id));
create policy "follow tickets" on public.ticket_followers
  for insert to authenticated
  with check (user_id = (select auth.uid()) and exists (select 1 from public.tickets t where t.id = ticket_id));
create policy "stop following" on public.ticket_followers
  for delete to authenticated using (team_id = (select public.my_team()) and user_id = (select auth.uid()));
create policy "read own filters" on public.saved_filters
  for select to authenticated using (team_id = (select public.my_team()) and user_id = (select auth.uid()));
create policy "save own filters" on public.saved_filters
  for insert to authenticated with check (team_id = (select public.my_team()) and user_id = (select auth.uid()));
create policy "delete own filters" on public.saved_filters
  for delete to authenticated using (team_id = (select public.my_team()) and user_id = (select auth.uid()));

-- Labels follow their board: hidden while it's in the bin, changed by anyone who can edit it.
create policy "read team labels" on public.labels
  for select to authenticated
  using (team_id = (select public.my_team()) and board_id <> all ((select public.hidden_boards())::uuid[]));
create policy "add team labels" on public.labels
  for insert to authenticated with check (public.can_edit_board(board_id));
create policy "edit team labels" on public.labels
  for update to authenticated using (public.can_edit_board(board_id)) with check (public.can_edit_board(board_id));
create policy "delete team labels" on public.labels
  for delete to authenticated using (public.can_edit_board(board_id));

create policy "read team columns" on public.board_columns
  for select to authenticated
  using (team_id = (select public.my_team()) and board_id <> all ((select public.hidden_boards())::uuid[]));
create policy "add team columns" on public.board_columns
  for insert to authenticated with check (public.can_edit_board(board_id));
create policy "edit team columns" on public.board_columns
  for update to authenticated using (public.can_edit_board(board_id)) with check (public.can_edit_board(board_id));
create policy "delete team columns" on public.board_columns
  for delete to authenticated using (public.can_edit_board(board_id));
create policy "read team attachments" on public.ticket_attachments
  for select to authenticated
  using (team_id = (select public.my_team()) and exists (select 1 from public.tickets t where t.id = ticket_id));
create policy "add team attachments" on public.ticket_attachments
  for insert to authenticated
  with check (public.can_edit_board((select t.board_id from public.tickets t where t.id = ticket_id)));
create policy "owner or uploader deletes attachments" on public.ticket_attachments
  for delete to authenticated
  using (team_id = (select public.my_team()) and ((select public.is_owner()) or uploaded_by = (select auth.uid()))
         and exists (select 1 from public.tickets t where t.id = ticket_id));

-- ------------------------------------------------------------ the boards bin
-- Deleting a board moves it here for 30 days. After that stray_files() removes it
-- for good, the next time anyone in the team opens the site.
create function public.delete_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update boards set deleted_at = now(), deleted_by = auth.uid()
   where id = board and team_id = my_team() and deleted_at is null
     and case when private_to is null then is_owner() or created_by = auth.uid() else private_to = auth.uid() end;
  if not found then raise exception 'That board has already been deleted, or it isn''t yours to delete.'; end if;
end $$;
-- The owner sees every shared board in the bin, and other people the ones they made. A
-- private one is only seen by the person it's private to.
create function public.my_bin() returns table (id uuid, name text, colour text, tickets int, deleted_at timestamptz, deleted_by text, ends_at timestamptz, private boolean)
language sql stable security definer set search_path = public as $$
  select b.id, b.name, b.colour, (select count(*) from tickets t where t.board_id = b.id)::int,
         b.deleted_at, coalesce(m.name, ''), b.deleted_at + interval '30 days', b.private_to is not null
  from boards b left join team_members m on m.user_id = b.deleted_by and m.team_id = b.team_id
  where b.team_id = my_team() and b.deleted_at > now() - interval '30 days'
    and case when b.private_to is null then is_owner() or b.created_by = auth.uid() else b.private_to = auth.uid() end
  order by b.deleted_at desc, b.id;
$$;
create function public.restore_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform 1 from teams where id = my_team() for update;  -- one at a time, so the limit holds
  perform 1 from boards where id = board and team_id = my_team() and deleted_at > now() - interval '30 days'
    and case when private_to is null then is_owner() or created_by = auth.uid() else private_to = auth.uid() end;
  if not found then raise exception 'That board isn''t in the bin any more.'; end if;
  if not can_add_board() then raise exception 'Your team''s plan doesn''t have room for another board.'; end if;
  update boards set deleted_at = null, deleted_by = null where id = board;
end $$;
-- Only the owner can skip the 30 days, or for a private board the person it's private to.
create function public.purge_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() and not exists (select 1 from boards where id = board and private_to = auth.uid()) then
    raise exception 'Only the team owner can do that.';
  end if;
  delete from boards where id = board and team_id = my_team() and deleted_at is not null
    and (private_to is null or private_to = auth.uid());
  if not found then raise exception 'That board isn''t in the bin any more.'; end if;
end $$;

-- Shows a private board to the whole team. There's no way back: people may be using it.
create function public.share_board(board uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform 1 from teams where id = my_team() for update;  -- so a file being added now isn't left hidden
  if not can_edit_board(board) then raise exception 'That board can''t be shared.'; end if;
  update boards set private_to = null where id = board and team_id = my_team() and private_to = auth.uid();
  if not found then raise exception 'That board is already shared with your team.'; end if;
  delete from private_files f using ticket_attachments a join tickets t on t.id = a.ticket_id
   where t.board_id = board and f.path = a.team_id || '/' || a.id;
end $$;

-- Most of each thing a team can have, so nobody can fill the database, which every team
-- shares. Far more than a real team needs. Boards in the bin count, and so do their tickets.
create function public.keep_room(have bigint, most int, things text) returns void
language plpgsql immutable set search_path = public as $$
begin
  if have >= most then
    raise exception 'Your team has % %, which is the most allowed. Delete some you don''t need first.', to_char(most, 'FM999,999'), things;
  end if;
end $$;

-- The code a board gets from its name: the first letters of up to four words (Board Portal is
-- BP), or the start of a single word (Marketing is MAR). codeFrom() in public/app.js shows
-- people the same one as they type: change both together.
create function public.code_from(name text) returns text
language sql immutable set search_path = public as $$
  with words as (
    select upper(m[1]) as word, n
      from regexp_matches(regexp_replace(normalize($1, NFKD), '[\u0300-\u036f''’]', '', 'g'), '[A-Za-z0-9]+', 'g') with ordinality x (m, n)
  ), firsts as (select left(regexp_replace(string_agg(left(word, 1), '' order by n), '^[0-9]+', ''), 4) as code from words)
  select case when length(code) > 1 then code
              else coalesce((select left(word, 3) from words where word ~ '^[A-Z]' order by n limit 1), 'TKT') end
    from firsts;
$$;
-- The code itself if no other board in the team has it, or the next one: BP, BP2, BP3. It
-- counts the bin and other people's private boards, so the website must never say which board
-- had it. freeCode() in public/app.js does the same with the boards this person can see.
create function public.free_code(team uuid, wanted text, this_board uuid) returns text
language plpgsql stable security definer set search_path = public as $$
declare stem text := regexp_replace(wanted, '[0-9]+$', ''); n int := coalesce(substring(wanted from '[0-9]+$')::int, 1); try text := wanted;
begin
  if n > 900 then n := 1; end if;
  while exists (select 1 from boards b where b.team_id = team and b.code = try and b.id <> this_board) loop
    n := n + 1;
    try := left(stem, 6 - length(n::text)) || n;
  end loop;
  return try;
end $$;
create function public.boards_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.team_id := my_team();
    if new.team_id is null then raise exception 'Join or create a team first.'; end if;
    perform 1 from teams where id = new.team_id for update;  -- one at a time, so the limit holds
    if not can_add_board() then raise exception 'Board limit reached'; end if;
    perform keep_room((select count(*) from boards where team_id = new.team_id), 100, 'boards, counting the bin');
  end if;
  -- Its code comes from its name unless someone chooses one. Renaming it changes nothing, so
  -- codes in old emails still match.
  if tg_op = 'INSERT' or new.code is distinct from old.code then
    new.code := coalesce(nullif(upper(trim(new.code)), ''), code_from(new.name));
    if new.code !~ '^[A-Z][A-Z0-9]{0,5}$' then raise exception 'A ticket code is up to 6 letters and numbers, starting with a letter.'; end if;
    perform 1 from teams where id = new.team_id for update;  -- one at a time, so no two boards get the same
    new.code := free_code(new.team_id, new.code, new.id);
  end if;
  new.updated_at := now();
  return new;
end $$;
create trigger boards_before_write before insert or update on public.boards
  for each row execute function public.boards_before_write();

-- Ticket numbers (the 12 in BP-12) are handed out by the database, one
-- counter per board, so two people can never create the same number. A ticket
-- can only be added to a board that belongs to the team of the person adding it.
create function public.tickets_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
declare above tickets;
begin
  if tg_op = 'INSERT' then
    update boards set ticket_counter = ticket_counter + 1
     where id = new.board_id and (team_id = my_team() or id = emailed_to())
    returning ticket_counter, team_id into new.num, new.team_id;
    if not found then
      raise exception 'Board not found';
    end if;
    perform keep_room((select count(*) from tickets where team_id = new.team_id), 5000, 'tickets');
    new.created_by := auth.uid();
  else
    new.num := old.num;
    new.team_id := old.team_id;
    new.board_id := old.board_id;
  end if;
  -- A ticket can only be given to someone in the team.
  if new.assignee_id is not null and (tg_op = 'INSERT' or new.assignee_id is distinct from old.assignee_id) then
    select name into new.assignee from team_members where user_id = new.assignee_id and team_id = new.team_id;
    if not found then raise exception 'That person isn''t in your team.'; end if;
    if exists (select 1 from boards where id = new.board_id and private_to <> new.assignee_id) then
      raise exception 'Nobody else can see this board, so its tickets can only be given to you.';
    end if;
  end if;
  -- Labels must be this board's, each once, five at most.
  if tg_op = 'INSERT' or new.label_ids is distinct from old.label_ids then
    new.label_ids := array(select l.id from labels l where l.board_id = new.board_id and l.id = any(new.label_ids) order by l.created_at, l.id);
    if cardinality(new.label_ids) > 5 then raise exception 'A ticket can have up to 5 labels.'; end if;
  end if;
  -- There are three levels: an epic, its tickets, and their sub-tasks. An epic stays one and
  -- belongs to nothing. Locking the one above makes two people linking tickets take turns.
  if tg_op = 'UPDATE' then new.epic := new.epic or old.epic; end if;
  if new.epic and new.parent_id is not null then raise exception 'An epic can''t be part of another ticket.'; end if;
  if new.parent_id is not null and (tg_op = 'INSERT' or new.parent_id is distinct from old.parent_id) then
    select * into above from tickets where id = new.parent_id and board_id = new.board_id and id <> new.id for no key update;
    if not found then raise exception 'That ticket isn''t on this board any more.'; end if;
    if not above.epic and (exists (select 1 from tickets where id = above.parent_id and not epic) or exists (select 1 from tickets where parent_id = new.id)) then
      raise exception 'A sub-task can''t have sub-tasks of its own.';
    end if;
  end if;
  -- A ticket is in the backlog or in a column, which decides its status. One that's given only
  -- a status, or whose column has been deleted, goes in the column that suits it best.
  if new.epic then
    new.column_id := null;
    new.status := case when new.status = 'done' then 'done' else 'todo' end;
  elsif new.column_id is not null and (tg_op = 'INSERT' or new.column_id is distinct from old.column_id) then
    select status into new.status from board_columns where id = new.column_id and board_id = new.board_id;
    if not found then raise exception 'That column isn''t on this board.'; end if;
  elsif new.status = 'backlog' then
    new.column_id := null;
  elsif new.status in ('todo', 'doing', 'review', 'done') and not exists (select 1 from board_columns where id = new.column_id and status = new.status) then
    new.column_id := column_for(new.board_id, new.status);
    new.status := coalesce((select status from board_columns where id = new.column_id), new.status);
  end if;
  if new.start_date > new.due_date and (tg_op = 'INSERT' or (new.start_date, new.due_date) is distinct from (old.start_date, old.due_date)) then
    raise exception 'A ticket can''t start after it''s due.';
  end if;
  -- Its place in the old column means nothing in the new one.
  if tg_op = 'UPDATE' and new.column_id is distinct from old.column_id then new.moved_at := now(); new.rank := null; end if;
  -- Only finished tickets stay archived, so reopening one brings it back.
  new.archived := new.archived and new.status = 'done';
  new.updated_at := now();
  return new;
end $$;
create trigger tickets_before_write before insert or update on public.tickets
  for each row execute function public.tickets_before_write();

-- Keeps how many tickets or sub-tasks belong to each, and how many are finished, which also
-- marks the one above as changed for open boards. It runs once for each statement, and the
-- lock comes first, so the count includes a team-mate's change from a moment ago.
create function public.tickets_count_parts() returns trigger
language plpgsql security definer set search_path = public as $$
declare ids uuid[];
begin
  if tg_op = 'INSERT' then
    select array_agg(distinct n.parent_id) into ids from now_rows n where n.parent_id is not null;
  elsif tg_op = 'DELETE' then
    select array_agg(distinct w.parent_id) into ids from was_rows w where w.parent_id is not null;
  else
    select array_agg(distinct x.id) into ids from now_rows n join was_rows w on w.id = n.id
      cross join lateral (values (n.parent_id), (w.parent_id)) x(id)
     where x.id is not null and (n.parent_id is distinct from w.parent_id or (n.status = 'done') <> (w.status = 'done'));
  end if;
  if ids is null then return null; end if;
  perform 1 from tickets where id = any (ids) order by id for no key update;
  update tickets p set parts = c.n, parts_done = c.d
    from (select x.id, count(t.id) as n, count(t.id) filter (where t.status = 'done') as d
            from unnest(ids) x(id) left join tickets t on t.parent_id = x.id group by x.id) c
   where p.id = c.id and (p.parts, p.parts_done) is distinct from (c.n, c.d);
  return null;
end $$;
create trigger tickets_count_parts_new after insert on public.tickets
  referencing new table as now_rows for each statement execute function public.tickets_count_parts();
create trigger tickets_count_parts_change after update on public.tickets
  referencing old table as was_rows new table as now_rows for each statement execute function public.tickets_count_parts();
create trigger tickets_count_parts_gone after delete on public.tickets
  referencing old table as was_rows for each statement execute function public.tickets_count_parts();

-- ------------------------------------------------- comments, emails, updates
-- Whether a ticket's board is shared with the team, or private to this person.
create function public.can_see_ticket(person uuid, ticket uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from tickets t join boards b on b.id = t.board_id
                  where t.id = ticket and (b.private_to is null or b.private_to = person));
$$;
create function public.comments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for no key update;  -- one at a time, so the limit holds
  perform keep_room((select count(*) from ticket_comments where team_id = new.team_id), 10000, 'comments');
  -- An imported comment keeps the name and date it came with, and is never anyone's here.
  if new.source is not null then new.author_id := null; new.mentions := '{}'; return new; end if;
  select user_id, name into new.author_id, new.author_name from team_members where user_id = auth.uid() and team_id = new.team_id;
  -- Only people in the team who can see the ticket can be mentioned, each once.
  new.mentions := array(select m.user_id from team_members m where m.team_id = new.team_id and m.user_id = any(new.mentions)
      and can_see_ticket(m.user_id, new.ticket_id) order by m.user_id);
  new.created_at := now();
  return new;
end $$;
create trigger comments_before_insert before insert on public.ticket_comments
  for each row execute function public.comments_before_insert();

-- Tidies a checklist step, copies the team from the ticket and keeps to the limit.
-- Locking the ticket makes two people adding steps at once take turns.
create function public.steps_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.body := trim(regexp_replace(new.body, '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team() for update;
    if not found then raise exception 'Ticket not found'; end if;
    if (select count(*) from ticket_steps where ticket_id = new.ticket_id) >= 50 then
      raise exception 'A checklist can have up to 50 steps.';
    end if;
    perform 1 from teams where id = new.team_id for no key update;
    perform keep_room((select count(*) from ticket_steps where team_id = new.team_id), 20000, 'checklist steps');
    new.created_at := clock_timestamp();
  else
    new.id := old.id; new.ticket_id := old.ticket_id; new.team_id := old.team_id; new.created_at := old.created_at;
  end if;
  return new;
end $$;
create trigger steps_before_write before insert or update on public.ticket_steps
  for each row execute function public.steps_before_write();

-- Keeps the ticket's totals right, which also marks it as changed for open boards. The
-- lock comes first, so the count includes a team-mate's tick from a moment ago.
create function public.steps_after_write() returns trigger
language plpgsql security definer set search_path = public as $$
declare about uuid := case when tg_op = 'DELETE' then old.ticket_id else new.ticket_id end;
begin
  perform 1 from tickets where id = about for update;
  if found then
    update tickets set steps = c.n, steps_done = c.d
      from (select count(*) n, count(*) filter (where done) d from ticket_steps where ticket_id = about) c
     where id = about;
  end if;
  return null;
end $$;
create trigger steps_after_write after insert or update or delete on public.ticket_steps
  for each row execute function public.steps_after_write();

-- Reactions, follows and saved filters take their team, and whose they are, from the database.
create function public.reactions_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from ticket_comments where id = new.comment_id and team_id = my_team();
  if not found then raise exception 'Comment not found'; end if;
  perform 1 from teams where id = new.team_id for no key update;  -- one at a time, so the limit holds
  perform keep_room((select count(*) from comment_reactions where team_id = new.team_id), 20000, 'reactions');
  new.user_id := auth.uid(); new.created_at := now();
  return new;
end $$;
create trigger reactions_before_insert before insert on public.comment_reactions
  for each row execute function public.reactions_before_insert();
create function public.followers_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and team_id = my_team();
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for no key update;
  perform keep_room((select count(*) from ticket_followers where team_id = new.team_id), 20000, 'followed tickets');
  new.user_id := auth.uid(); new.created_at := now();
  return new;
end $$;
create trigger followers_before_insert before insert on public.ticket_followers
  for each row execute function public.followers_before_insert();
-- A filter with a label or an epic belongs to their board, which has to be one the person can see.
create function public.filters_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare places uuid[];
begin
  new.team_id := my_team(); new.user_id := auth.uid(); new.created_at := now(); new.board_id := null;
  new.name := trim(regexp_replace(new.name, '\s+', ' ', 'g')); new.words := trim(new.words);
  if new.team_id is null then raise exception 'Join or create a team first.'; end if;
  if new.label_id is not null or new.epic_id is not null then
    places := array(select board_id from labels where id = new.label_id union select board_id from tickets where id = new.epic_id and epic);
    if cardinality(places) <> 1 or not exists (select 1 from boards where id = places[1] and team_id = new.team_id and id <> all (hidden_boards()))
       or (new.label_id is not null and not exists (select 1 from labels where id = new.label_id))
       or (new.epic_id is not null and not exists (select 1 from tickets where id = new.epic_id and epic)) then
      raise exception 'That label or epic has been deleted.';
    end if;
    new.board_id := places[1];
  end if;
  if new.words = '' and new.priority = '' and new.person = '' and new.label_id is null and new.epic_id is null and not new.no_epic then
    raise exception 'Choose a filter to save first.';
  end if;
  perform 1 from teams where id = new.team_id for no key update;
  if (select count(*) from saved_filters where team_id = new.team_id and user_id = new.user_id) >= 20 then
    raise exception 'You can save up to 20 filters. Delete one first.';
  end if;
  if exists (select 1 from saved_filters where team_id = new.team_id and user_id = new.user_id and lower(name) = lower(new.name)) then
    raise exception 'You already have a filter with that name.';
  end if;
  return new;
end $$;
create trigger filters_before_insert before insert on public.saved_filters
  for each row execute function public.filters_before_insert();

-- Puts a small copy of one of a ticket's pictures along the top of its card, in place of any
-- there already, and takes it off again.
create function public.set_cover(attachment uuid, new_picture text) returns void
language plpgsql security definer set search_path = public as $$
declare f ticket_attachments;
begin
  select a.* into f from ticket_attachments a join tickets t on t.id = a.ticket_id
   where a.id = attachment and a.ready and a.team_id = my_team() and can_edit_board(t.board_id);
  if not found then raise exception 'That picture has been deleted, or you can''t change this ticket.'; end if;
  perform 1 from teams where id = f.team_id for no key update;
  if not exists (select 1 from ticket_covers where ticket_id = f.ticket_id) then
    perform keep_room((select count(*) from ticket_covers where team_id = f.team_id), 200, 'cover pictures');
  end if;
  insert into ticket_covers (ticket_id, attachment_id, team_id, picture) values (f.ticket_id, f.id, f.team_id, new_picture)
    on conflict (ticket_id) do update set attachment_id = excluded.attachment_id, picture = excluded.picture;
end $$;
create function public.clear_cover(ticket uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from tickets t where t.id = ticket and t.team_id = my_team() and can_edit_board(t.board_id)) then
    raise exception 'That ticket has been deleted, or you can''t change it.';
  end if;
  delete from ticket_covers where ticket_id = ticket;
end $$;
-- Keeps tickets.cover right, which also marks the ticket as changed for open boards. Deleting
-- the file deletes its cover, and that comes here too.
create function public.covers_after_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then update tickets set cover = null where id = old.ticket_id and cover = old.attachment_id;
  else update tickets set cover = new.attachment_id where id = new.ticket_id; end if;
  return null;
end $$;
create trigger covers_after_write after insert or update or delete on public.ticket_covers
  for each row execute function public.covers_after_write();

-- Counts an email towards the limits, and forgets those too old to matter.
create function public.log_email(team uuid, addr text, what text, about uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from email_log where id in
    (select id from email_log where created_at < now() - interval '2 days' for update skip locked);
  insert into email_log (team_id, sender, email, kind, ticket_id) values (team, auth.uid(), addr, what, about);
end $$;

-- Whether everyone together has sent all the emails allowed in 24 hours. It's kept below what
-- the email company allows, so there are always some left for logging in and new passwords.
create function public.emails_used_up() returns boolean
language sql stable security definer set search_path = public as $$
  select (select count(*) from email_log where created_at > now() - interval '24 hours') >= (select emails_a_day from app_settings);
$$;

-- Adds an email for each person, unless they caused it or have emails off. The team is the
-- ticket's, or `in_team`, or the one that's open.
create function public.queue_email(people uuid[], about uuid, what text, words text, in_team uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members; m team_members; day timestamptz := now() - interval '24 hours';
begin
  select * into actor from team_members where user_id = auth.uid()
    and team_id = coalesce((select t.team_id from tickets t where t.id = about), in_team, my_team());
  if not found then return; end if;
  perform 1 from teams where id = actor.team_id for no key update;  -- one at a time, so the limits hold
  delete from notifications where team_id = actor.team_id and created_at < now() - interval '7 days';
  for m in select * from team_members x
    where x.user_id = any (people) and x.team_id = actor.team_id and x.user_id <> actor.user_id and x.email_me
      and (about is null or can_see_ticket(x.user_id, about))
  loop
    -- Over a limit, only the email is skipped. The ticket or comment is still saved.
    continue when emails_used_up();
    if what = 'owner' then
      continue when exists (select 1 from email_log where email = m.email and kind = what and created_at > now() - interval '1 hour');
    else
      -- Giving someone the same ticket again within 10 minutes isn't news.
      continue when what = 'assigned' and exists (select 1 from email_log
        where email = m.email and kind = what and ticket_id = about and created_at > now() - interval '10 minutes');
      continue when (select count(*) from email_log where email = m.email and kind <> 'invite' and created_at > day) >= 40;
      continue when (select count(*) from email_log where team_id = actor.team_id and kind <> 'invite' and created_at > day) >= 200;
      -- No one person can use up more than half of what everyone shares.
      continue when (select count(*) from email_log where sender = actor.user_id and created_at > day) >= (select emails_a_day / 2 from app_settings);
    end if;
    insert into notifications (team_id, user_id, ticket_id, kind, actor_name, body)
      values (m.team_id, m.user_id, about, what, actor.name, words);
    perform log_email(m.team_id, m.email, what, about);
  end loop;
end $$;
create function public.tickets_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('kanbarn.importing', true), '') = 'yes' then return null; end if;  -- see import_tickets
  if new.assignee_id is not null and (tg_op = 'INSERT' or new.assignee_id is distinct from old.assignee_id) then
    perform queue_email(array[new.assignee_id], new.id, 'assigned', '');
  end if;
  return null;
end $$;
create trigger tickets_email after insert or update of assignee_id on public.tickets
  for each row execute function public.tickets_email();
-- Whoever made a ticket is told when someone else finishes it. It runs once for each change, so
-- finishing 50 together is one email about the first, with how many others in its body. Ticking
-- Finished on a whole column doesn't move its tickets, so that emails nobody. Anyone who
-- follows one they didn't make is told in the same way.
create function public.tickets_finished_email() returns trigger
language plpgsql security definer set search_path = public as $$
declare g record;
begin
  for g in select n.created_by, (array_agg(n.id order by n.num))[1] as first, count(*) - 1 as others
      from now_rows n join was_rows w on w.id = n.id
     where n.status = 'done' and w.status <> 'done' and (n.column_id is distinct from w.column_id or n.epic)
       and n.created_by is not null and n.created_by is distinct from auth.uid()
       -- Finishing the same ticket again within 10 minutes isn't news.
       and not exists (select 1 from email_log l where l.kind = 'finished' and l.ticket_id = n.id and l.created_at > now() - interval '10 minutes')
     group by n.team_id, n.board_id, n.created_by
  loop perform queue_email(array[g.created_by], g.first, 'finished', case when g.others > 0 then g.others::text else '' end); end loop;
  for g in select f.user_id, (array_agg(n.id order by n.num))[1] as first, count(*) - 1 as others
      from now_rows n join was_rows w on w.id = n.id join ticket_followers f on f.ticket_id = n.id
      join team_members m on m.team_id = f.team_id and m.user_id = f.user_id
     where n.status = 'done' and w.status <> 'done' and (n.column_id is distinct from w.column_id or n.epic)
       and f.user_id is distinct from n.created_by and f.user_id is distinct from auth.uid()
       and not exists (select 1 from email_log l where l.kind = 'followed' and l.ticket_id = n.id and l.email = m.email and l.created_at > now() - interval '10 minutes')
     group by n.team_id, n.board_id, f.user_id
  loop perform queue_email(array[g.user_id], g.first, 'followed', case when g.others > 0 then g.others::text else '' end); end loop;
  return null;
end $$;
create trigger tickets_finished_email after update on public.tickets
  referencing old table as was_rows new table as now_rows for each statement execute function public.tickets_finished_email();
-- Adds up to 100 tickets at once, for the imports from Trello and Jira, with their
-- checklists. It runs as the person using it, so the usual rules decide what they can add.
-- Nobody is emailed about these: tickets_email() looks for the setting, which only lasts
-- for this call.
create function public.import_tickets(to_board uuid, items jsonb) returns int
language plpgsql set search_path = public as $$
declare ids uuid[]; s record; made_step uuid;
begin
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) > 100 then
    raise exception 'Up to 100 tickets can be added at a time.';
  end if;
  perform set_config('kanbarn.importing', 'yes', true);
  with made as (
    insert into tickets (board_id, title, description, status, priority, assignee, assignee_id, due_date, column_id, label_ids, epic, colour)
      select to_board, i->>'title', coalesce(i->>'description', ''), i->>'status', i->>'priority', coalesce(i->>'assignee', ''),
             (i->>'assignee_id')::uuid, (i->>'due_date')::date, (i->>'column_id')::uuid,
             array(select x::uuid from jsonb_array_elements_text(coalesce(i->'label_ids', '[]')) x),
             coalesce((i->>'epic')::boolean, false), coalesce(i->>'colour', 'purple')
        from jsonb_array_elements(items) with ordinality as list(i, at) order by at
      returning id, num)
  select array_agg(id order by num) into ids from made;
  -- Tickets are numbered in the order they came, which is how each finds its checklist.
  for s in select ids[at] as ticket, step->>'body' as body, coalesce((step->>'done')::boolean, false) as done
             from jsonb_array_elements(items) with ordinality as list(i, at),
                  jsonb_array_elements(coalesce(i->'steps', '[]')) with ordinality as steps(step, n) order by at, n
  loop
    insert into ticket_steps (ticket_id, body) values (s.ticket, s.body) returning id into made_step;
    if s.done then update ticket_steps set done = true where id = made_step; end if;
  end loop;
  perform set_config('kanbarn.importing', '', true);
  return coalesce(cardinality(ids), 0);
end $$;
-- Links up to 200 imported tickets to the epic or ticket they belong to, once they're all in,
-- and makes epics of any that should be. Each item is { ticket, epic } or { ticket, parent }.
-- It runs as the person using it. One that's already part of something is left alone, and so
-- is one that wouldn't fit, as people may have moved things since. Returns how many changed.
create function public.link_tickets(to_board uuid, items jsonb) returns int
language plpgsql set search_path = public as $$
declare i jsonb; changed int := 0;
begin
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) > 200 then
    raise exception 'Up to 200 tickets can be linked at a time.';
  end if;
  perform set_config('kanbarn.importing', 'yes', true);
  for i in select x from jsonb_array_elements(items) with ordinality as list(x, at) order by coalesce((x->>'epic')::boolean, false) desc, at loop
    begin
      if coalesce((i->>'epic')::boolean, false) then
        update tickets set epic = true, colour = coalesce(i->>'colour', colour)
         where id = (i->>'ticket')::uuid and board_id = to_board and not epic and parent_id is null;
      else
        update tickets set parent_id = (i->>'parent')::uuid
         where id = (i->>'ticket')::uuid and board_id = to_board and not epic and parent_id is null and i->>'parent' is not null;
      end if;
      if found then changed := changed + 1; end if;
    exception when raise_exception then null;
    end;
  end loop;
  perform set_config('kanbarn.importing', '', true);
  return changed;
end $$;
-- Adds up to 200 comments from Trello or Jira to tickets on a board, with the names and
-- dates they came with, and returns how many were new. The website can't choose who wrote a
-- comment, so this can, but they're always marked with where they came from and never belong
-- to anyone here. Ones already on the ticket are skipped, so importing again fills the gaps.
create function public.import_comments(to_board uuid, come_from text, items jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare added int;
begin
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) > 200 then
    raise exception 'Up to 200 comments can be added at a time.';
  end if;
  if come_from is null or come_from not in ('Trello', 'Jira') then raise exception 'Comments can only come from Trello or Jira.'; end if;
  if not can_edit_board(to_board) or not exists (select 1 from boards where id = to_board and team_id = my_team()) then
    raise exception 'You can''t add to that board.';
  end if;
  perform 1 from teams where id = my_team() for no key update;  -- two imports at once take turns
  insert into ticket_comments (ticket_id, author_name, body, created_at, source, source_id)
    select t.id, left(coalesce(nullif(trim(i->>'by'), ''), 'Someone in ' || come_from), 60), i->>'body',
           greatest(least((i->>'at')::timestamptz, now()), '2000-01-01'), come_from, i->>'id'
      from (select distinct on (x->>'ticket', x->>'id') x as i from jsonb_array_elements(items) x) list
      join tickets t on t.id = (i->>'ticket')::uuid and t.board_id = to_board
     where i->>'id' <> '' and i->>'at' <> ''
       and not exists (select 1 from ticket_comments c where c.ticket_id = t.id and c.source = come_from and c.source_id = i->>'id');
  get diagnostics added = row_count;
  return added;
end $$;
-- Anyone mentioned is told so. Otherwise a comment goes to whoever the ticket is for,
-- whoever made it, everyone who follows it and everyone who has already commented on it.
-- Nobody gets both.
create function public.comments_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.source is not null then return null; end if;  -- imported, so it isn't news
  perform queue_email(new.mentions, new.ticket_id, 'mention', new.body);
  perform queue_email(array(
    select p from unnest((select array[t.assignee_id, t.created_by] from tickets t where t.id = new.ticket_id)
      || array(select c.author_id from ticket_comments c where c.ticket_id = new.ticket_id)
      || array(select f.user_id from ticket_followers f where f.ticket_id = new.ticket_id)) p
     where p <> all (new.mentions)), new.ticket_id, 'comment', new.body);
  return null;
end $$;
create trigger comments_email after insert on public.ticket_comments
  for each row execute function public.comments_email();

-- Changing a comment says when it was edited. Someone newly mentioned is told, and nobody else.
create function public.comments_before_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.body is distinct from old.body then new.edited_at := now(); end if;
  if new.mentions is distinct from old.mentions then
    new.mentions := array(select m.user_id from team_members m where m.team_id = new.team_id and m.user_id = any(new.mentions)
      and can_see_ticket(m.user_id, new.ticket_id) order by m.user_id);
  end if;
  return new;
end $$;
create trigger comments_before_update before update on public.ticket_comments
  for each row execute function public.comments_before_update();
create function public.comments_edited_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform queue_email(array(select p from unnest(new.mentions) p where p <> all (old.mentions)), new.ticket_id, 'mention', new.body);
  return null;
end $$;
create trigger comments_edited_email after update of mentions on public.ticket_comments
  for each row execute function public.comments_edited_email();

-- Adds an update for the team's Slack channel, if it has one and wants this kind. Over a
-- limit only the update is skipped: the ticket or comment is still saved.
create function public.queue_slack(team uuid, what text, whom_name text, about uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare actor team_members; fresh uuid[];
begin
  if not exists (select 1 from slack_connections c where c.team_id = team and c.url is not null and case what
      when 'assigned' then c.tell_assigned when 'comment' then c.tell_comment when 'done' then c.tell_done else c.tell_new end) then return; end if;
  select * into actor from team_members where user_id = auth.uid() and team_id = team;
  if not found then
    if emailed_to() is null then return; end if;
    actor.name := current_setting('kanbarn.emailed_by');   -- someone outside the team
  end if;
  perform 1 from teams where id = team for no key update;  -- one at a time, so the limit holds
  delete from slack_messages where team_id = team and created_at < now() - interval '2 days';
  if (select count(*) from slack_messages where team_id = team and created_at > now() - interval '24 hours') >= 200 then return; end if;
  -- The same thing again within 10 minutes isn't news. Private boards are never mentioned.
  fresh := array(select x from unnest(about) x where can_see_ticket(null, x) and not exists (select 1 from slack_messages m
    where m.team_id = team and m.kind = what and m.actor_id = actor.user_id and m.whom = whom_name
      and x = any (m.tickets) and m.created_at > now() - interval '10 minutes'));
  if cardinality(fresh) = 0 then return; end if;
  insert into slack_messages (team_id, kind, actor_id, actor_name, whom, tickets) values (team, what, actor.user_id, actor.name, whom_name, fresh);
end $$;
-- Runs once for each change, however many tickets it's about, so moving 50 is one update.
create function public.tickets_slack() returns trigger
language plpgsql security definer set search_path = public as $$
declare g record; me uuid := auth.uid();
begin
  if coalesce(current_setting('kanbarn.importing', true), '') = 'yes' then return null; end if;  -- see import_tickets
  if tg_op = 'INSERT' then
    -- One update for each new ticket. If new ones aren't wanted, who it's for still might be.
    for g in select f.*, exists (select 1 from slack_connections c where c.team_id = f.team_id and c.tell_new) as tell from now_rows f loop
      if g.tell then perform queue_slack(g.team_id, 'new', '', array[g.id]);
      elsif g.assignee_id is not null then
        perform queue_slack(g.team_id, 'assigned', case when g.assignee_id = me then '' else g.assignee end, array[g.id]);
      end if;
    end loop;
  else
    for g in select n.team_id, array_agg(n.id order by n.num) as ids from now_rows n join was_rows w on w.id = n.id
      where n.status = 'done' and w.status <> 'done' group by n.team_id
    loop perform queue_slack(g.team_id, 'done', '', g.ids); end loop;
    for g in select n.team_id, n.assignee_id, min(n.assignee) as name, array_agg(n.id order by n.num) as ids from now_rows n join was_rows w on w.id = n.id
      where n.assignee_id is not null and n.assignee_id is distinct from w.assignee_id group by n.team_id, n.assignee_id
    loop perform queue_slack(g.team_id, 'assigned', case when g.assignee_id = me then '' else g.name end, g.ids); end loop;
  end if;
  return null;
end $$;
create trigger tickets_slack_new after insert on public.tickets
  referencing new table as now_rows for each statement execute function public.tickets_slack();
create trigger tickets_slack_change after update on public.tickets
  referencing old table as was_rows new table as now_rows for each statement execute function public.tickets_slack();
create function public.comments_slack() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.source is not null then return null; end if;  -- imported, so it isn't news
  perform queue_slack(new.team_id, 'comment', '', array[new.ticket_id]);  -- never the words
  return null;
end $$;
create trigger comments_slack after insert on public.ticket_comments
  for each row execute function public.comments_slack();

-- Notes what changed on tickets, once for each statement, so moving 50 is quick.
create function public.place_name(place text, own uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when own is not null then coalesce((select c.name from board_columns c where c.id = own), 'a deleted column')
    else case place when 'backlog' then 'Backlog' when 'todo' then 'To do' when 'doing' then 'In progress' when 'review' then 'Review' else 'Done' end end;
$$;
create function public.tickets_history() returns trigger
language plpgsql security definer set search_path = public as $$
declare g record;
begin
  insert into ticket_history (ticket_id, team_id, actor_id, actor_name, kind, was, became)
    select n.id, n.team_id, auth.uid(), coalesce((select m.name from team_members m where m.user_id = auth.uid() and m.team_id = n.team_id), ''), x.kind, x.was, x.became
      from now_rows n join was_rows w on w.id = n.id
      cross join lateral (
        select 1 as at, 'moved' as kind, place_name(w.status, w.column_id) as was, place_name(n.status, n.column_id) as became
          where (n.status, n.column_id) is distinct from (w.status, w.column_id) and not n.epic
        union all select 1, 'moved', case w.status when 'done' then 'Finished' else 'Open' end, case n.status when 'done' then 'Finished' else 'Open' end
          where n.epic and w.epic
        -- Someone leaving the team keeps their name on the ticket, so that isn't a change.
        union all select 2, 'assigned', w.assignee, n.assignee
          where n.assignee_id is distinct from w.assignee_id and not (n.assignee_id is null and n.assignee <> '')
        union all select 3, 'due', coalesce(w.due_date::text, ''), coalesce(n.due_date::text, '')
          where n.due_date is distinct from w.due_date
        union all select 4, 'start', coalesce(w.start_date::text, ''), coalesce(n.start_date::text, '')
          where n.start_date is distinct from w.start_date) x
     where x.was <> x.became or x.kind = 'assigned'
     order by n.num, x.at;
  if not found then return null; end if;
  delete from ticket_history h using (
    select o.id from now_rows n cross join lateral (select y.id from ticket_history y where y.ticket_id = n.id order by y.created_at desc, y.id offset 50) o) spare
   where h.id = spare.id;
  for g in select distinct team_id from now_rows loop
    delete from ticket_history h where h.id in (select y.id from ticket_history y where y.team_id = g.team_id order by y.created_at desc, y.id offset 20000);
  end loop;
  return null;
end $$;
create trigger tickets_history after update on public.tickets
  referencing old table as was_rows new table as now_rows for each statement execute function public.tickets_history();

-- Puts tickets in order within a column. It runs as the person using it, so the usual rules
-- apply, and leaves out any that a team-mate has just moved to another column.
create function public.arrange_tickets(col uuid, ids uuid[], ranks double precision[]) returns void
language plpgsql set search_path = public as $$
begin
  perform 1 from tickets where id = any (ids) order by id for no key update;   -- so two people arranging at once take turns
  update tickets t set rank = x.r from unnest(ids, ranks) x(id, r)
   where t.id = x.id and t.column_id = col and t.rank is distinct from x.r;
end $$;

-- Copies a ticket: its title, description, priority, labels and checklist, with nothing
-- ticked. It stays part of the same epic or ticket. Who it's for, its dates, cover, files,
-- comments and sub-tasks aren't copied. It runs as the
-- person using it, so the usual rules decide whether they can.
create function public.duplicate_ticket(ticket uuid) returns uuid
language plpgsql set search_path = public as $$
declare t tickets; made uuid;
begin
  select * into t from tickets where id = ticket;
  if not found then raise exception 'That ticket has been deleted.'; end if;
  insert into tickets (board_id, title, description, status, priority, label_ids, column_id, epic, colour, parent_id)
    values (t.board_id, left(t.title, 133) || ' (copy)', t.description, case when t.status = 'done' then 'todo' else t.status end,
            t.priority, t.label_ids, case when t.status <> 'done' then t.column_id end, t.epic, t.colour, t.parent_id)
    returning id into made;
  insert into ticket_steps (ticket_id, body)
    select made, s.body from ticket_steps s where s.ticket_id = t.id order by s.created_at, s.id;
  return made;
end $$;

-- Due date reminders. The remind function calls this in the morning and sends one email to
-- each person listed: their tickets due tomorrow, and those that were due yesterday and
-- aren't done. Anyone may call that function, so everything is decided here: it lists
-- nobody outside 7am to noon in the UK, and nobody twice in a day. Reminders can use up to
-- half the emails everyone shares, chosen at random if there isn't room for them all.
create function public.claim_reminders(at timestamptz default now())
returns table (id uuid, email text, name text, total int, items jsonb)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare today date := (at at time zone 'Europe/London')::date; room bigint; p record; mark uuid;
begin
  if extract(hour from at at time zone 'Europe/London') not between 7 and 11 then return; end if;
  perform pg_advisory_xact_lock(hashtext('reminders'));   -- two calls at once take turns
  delete from email_log l where l.created_at < at - interval '2 days';
  select least(s.emails_a_day / 2 - (select count(*) from email_log l where l.kind = 'due' and l.created_at > at - interval '24 hours'),
               s.emails_a_day - (select count(*) from email_log l where l.created_at > at - interval '24 hours')) into room from app_settings s;
  for p in
    with due as (
      select m.user_id, m.email, m.name, m.joined_at, t.team_id, t.due_date, t.num, t.title, t.board_id, b.name as board, b.code,
             row_number() over (partition by m.user_id order by t.due_date, b.name, t.num) as place
        from tickets t join boards b on b.id = t.board_id join teams g on g.id = t.team_id
        join team_members m on m.team_id = t.team_id and m.user_id = t.assignee_id
       where t.due_date in (today - 1, today + 1) and t.status <> 'done' and b.deleted_at is null
         and (b.private_to is null or b.private_to = m.user_id)
         and g.suspended_at is null and m.email_me and not exists (select 1 from banned_people x where x.user_id = m.user_id))
    select d.user_id, (array_agg(d.email order by d.joined_at))[1] as email, (array_agg(d.name order by d.joined_at))[1] as name,
           (array_agg(d.team_id order by d.joined_at))[1] as team_id, count(*)::int as total,
           jsonb_agg(jsonb_build_object('late', d.due_date < today, 'num', d.num, 'title', d.title, 'board_id', d.board_id, 'board', d.board, 'code', d.code) order by d.place)
             filter (where d.place <= 20) as items
      from due d
     where not exists (select 1 from email_log l where l.sender = d.user_id and l.kind = 'due' and (l.created_at at time zone 'Europe/London')::date = today)
     group by d.user_id order by random() limit greatest(room, 0)
  loop
    insert into email_log (team_id, sender, email, kind, created_at) values (p.team_id, p.user_id, p.email, 'due', at) returning email_log.id into mark;
    id := mark; email := p.email; name := p.name; total := p.total; items := p.items;
    return next;
  end loop;
end $$;
-- Puts back reminders that couldn't be sent, so the next call tries them again.
create function public.release_reminders(ids uuid[]) returns void
language sql security definer set search_path = public as $$
  delete from email_log where id = any (ids) and kind = 'due';
$$;

-- ---------------------------------------------------------- tickets by email
-- A board's email settings, for anyone who can change the board.
create function public.board_email(board uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare e board_emails;
begin
  if not exists (select 1 from boards where id = board and team_id = my_team()) or not can_edit_board(board) then raise exception 'You can''t change this board.'; end if;
  select * into e from board_emails where board_id = board;
  return jsonb_build_object('on', coalesce(e.is_on, false), 'anyone', coalesce(e.anyone, false), 'key', e.key, 'refused_at', e.refused_at, 'refused_why', e.refused_why);
end $$;
-- Changes them. `fresh` gives the board a new address, and the old one stops working. Turning
-- it off keeps the address, so forwarding set up elsewhere works again if it's turned back on.
create function public.set_board_email(board uuid, turn_on boolean, let_anyone boolean, fresh boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform board_email(board);   -- checks who's asking
  insert into board_emails as e (board_id, team_id, is_on, anyone) values (board, my_team(), turn_on, let_anyone)
    on conflict (board_id) do update set is_on = turn_on, anyone = let_anyone,
      key = case when fresh then excluded.key else e.key end,
      refused_at = case when fresh then null else e.refused_at end, refused_why = case when fresh then null else e.refused_why end;
  return board_email(board);
end $$;

-- Makes the rest of this request run as this person, in this team, so that every usual rule
-- applies to them. With no person, as nobody. Only for the server code below.
create function public.act_as(person uuid, team uuid) returns void
language plpgsql set search_path = public as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(person::text, ''), true),
          set_config('request.headers', case when person is null then '' else jsonb_build_object('x-team', team)::text end, true);
end $$;

-- Turns an email into a ticket, for the email-in function. `verified` is whether the address
-- it says it's from was proved (DMARC): without that it never counts as someone in the team.
-- Someone who can edit the board adds the ticket as themselves. Anyone else needs the board's
-- `anyone` switch. Either way `emailed_by` says who sent it, apart from the description, which
-- people can edit. `files` is a list of { name, size }.
-- Returns { refused }, { again } for an email that's been here before, or the ticket and where
-- to put its files: each has a place, `n`, in the list it was given.
create function public.email_ticket(to_key text, sender text, sender_name text, verified boolean, subject text, words text, message text, files jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  box board_emails; home boards; person uuid; made tickets; why text; said text; f record; place uuid; puts jsonb := '[]'; missed text[] := '{}';
  addr text := left(lower(trim(coalesce(sender, ''))), 254); day timestamptz := now() - interval '24 hours'; most int;
  who text := trim(regexp_replace(coalesce(sender_name, ''), '[[:space:][:cntrl:]\u202a-\u202e\u2066-\u2069]+', ' ', 'g'));
  title text := trim(regexp_replace(coalesce(subject, ''), '[[:space:][:cntrl:]]+', ' ', 'g'));
  body text := trim(regexp_replace(coalesce(words, ''), E'\r\n?', E'\n', 'g'), E' \t\n'); sent_by text;
begin
  select * into box from board_emails where key = to_key and is_on;
  if not found then return jsonb_build_object('refused', 'There''s no board at this address.'); end if;
  perform 1 from teams where id = box.team_id for update;   -- one at a time, so the limits hold
  select * into home from boards where id = box.board_id;
  delete from emailed_tickets where created_at < now() - interval '2 days';
  if exists (select 1 from emailed_tickets e where e.board_id = home.id and e.message_id = left(message, 300)) then return jsonb_build_object('again', true); end if;

  if verified then
    select m.user_id into person from team_members m join auth.users u on u.id = m.user_id
     where m.team_id = home.team_id and lower(u.email) = addr and u.email_confirmed_at is not null;
    perform act_as(person, home.team_id);
    if person is not null and not can_edit_board(home.id) then person := null; end if;
  end if;
  if person is null then
    if not box.anyone then
      said := 'This board only takes emails from people in its team, sent from the address they log in to Kanbarn with.';
      why := case when verified then 'It wasn''t from the login address of someone who can change this board.' else 'We couldn''t be sure who sent it.' end;
    else
      -- It has to be a board that can be changed at all: not in the bin, suspended or read-only.
      perform act_as(coalesce(home.private_to, (select owner_id from teams where id = home.team_id)), home.team_id);
      if not can_edit_board(home.id) then said := 'This board can''t take any tickets at the moment.'; why := 'Nothing could be added to this board.'; end if;
    end if;
    perform act_as(null, null);
    who := left(coalesce(nullif(who, ''), nullif(addr, ''), 'Someone'), 60);
    perform set_config('kanbarn.emailed_to', home.id::text, true), set_config('kanbarn.emailed_by', who, true);
    sent_by := who || case when addr = '' then ' (no address)' when verified then ' (' || addr || ')' else ' (' || addr || ', not verified)' end;
  else
    select m.name into sent_by from team_members m where m.user_id = person and m.team_id = home.team_id;
  end if;
  if exists (select 1 from banned_people b join auth.users u on u.id = b.user_id where lower(u.email) = addr) then
    said := 'This board can''t take emails from you.'; why := 'Its sender is banned from Kanbarn.';
  end if;
  if said is null and (select count(*) from emailed_tickets e where e.team_id = home.team_id and e.sender = addr and e.created_at > day) >= 50 then
    said := 'You''ve sent this team 50 emails in a day, which is the most allowed. Please try again tomorrow.'; why := 'Its sender had already sent 50 in a day.';
  elsif said is null and (select count(*) from emailed_tickets e where e.team_id = home.team_id and e.created_at > day) >= 200 then
    said := 'This board can''t take any more emails today. Please try again tomorrow.'; why := 'Your team had already had 200 in a day, which is the most allowed.';
  end if;

  if said is null then
    -- Files that can't be added are listed at the end, so leave room for that.
    most := 4000 - case when jsonb_array_length(files) > 0 then 500 else 0 end;
    if char_length(body) > most then body := left(body, most - 1) || '…'; end if;
    begin
      insert into tickets (board_id, emailed_by, title, description)
        values (home.id, sent_by, case when title = '' then 'Email with no subject' when char_length(title) > 140 then left(title, 139) || '…' else title end, body) returning * into made;
    exception when raise_exception then
      why := sqlerrm; said := case when person is null then 'This board can''t take any more tickets at the moment.' else sqlerrm end;
    end;
  end if;
  if said is not null then
    update board_emails set refused_at = now(), refused_why = why where board_id = home.id;
    return jsonb_build_object('refused', said);
  end if;
  insert into emailed_tickets (team_id, board_id, sender, message_id) values (home.team_id, home.id, addr, left(message, 300));
  for f in select x.v ->> 'name' as name, (x.v ->> 'size')::bigint as size, x.n::int - 1 as n from jsonb_array_elements(files) with ordinality x(v, n) loop
    begin
      if f.n >= 10 then raise exception 'Too many'; end if;
      insert into ticket_attachments (ticket_id, name, size) values (made.id, f.name, f.size) returning id into place;
      puts := puts || jsonb_build_object('n', f.n, 'id', place, 'path', made.team_id || '/' || place);
    exception when raise_exception or check_violation then missed := missed || f.name;
    end;
  end loop;
  return jsonb_build_object('ticket', made.id, 'team', made.team_id, 'files', puts, 'missed', to_jsonb(missed));
end $$;
-- Called once its files have been stored. Shows those that arrived, and lists the rest in the
-- description, so nobody thinks an email came without any.
create function public.finish_email_files(ticket uuid, missed text[]) returns void
language plpgsql security definer set search_path = public as $$
declare line text;
begin
  update ticket_attachments a set ready = true, size = (o.metadata->>'size')::bigint
    from storage.objects o
   where a.ticket_id = ticket and not a.ready and o.bucket_id = 'attachments' and o.name = a.team_id || '/' || a.id;
  if cardinality(missed) = 0 then return; end if;
  line := 'Files that couldn''t be added: ' || array_to_string(missed, ', ');
  if char_length(line) > 490 then line := left(line, 489) || '…'; end if;
  update tickets t set description = trim(left(t.description, 4000 - 2 - char_length(line)) || E'\n\n' || line, E'\n') where t.id = ticket;
end $$;

-- --------------------------------------------------------------- attachments
-- The space a team uses: every file really stored for it, including ones waiting
-- to be cleared away, plus files on their way. Counting the stored files means
-- nobody can get more room by giving a false size.
create function public.storage_used(team uuid) returns bigint
language sql stable security definer set search_path = public as $$
  select coalesce((select sum((o.metadata->>'size')::bigint) from storage.objects o
                    where o.bucket_id = 'attachments' and o.name like team || '/%'), 0)::bigint
       + coalesce((select sum(a.size) from ticket_attachments a
                    where a.team_id = team and not a.ready
                      and not exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = team || '/' || a.id)), 0)::bigint;
$$;
-- While payments are off, every team gets 100 MB, as all teams share one free allowance.
create function public.storage_max(team uuid) returns bigint
language sql stable security definer set search_path = public as $$
  select case when (select billing_enabled from app_settings) then (team_plan(team)).storage_mb else 100 end * 1048576::bigint;
$$;
create function public.my_storage() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('used', storage_used(my_team()), 'max', storage_max(my_team()));
$$;

create function public.attachments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  select team_id into new.team_id from tickets where id = new.ticket_id and (team_id = my_team() or board_id = emailed_to());
  if not found then raise exception 'Ticket not found'; end if;
  perform 1 from teams where id = new.team_id for update;  -- one at a time, so the limits hold
  delete from ticket_attachments where team_id = new.team_id and not ready and created_at < now() - interval '1 hour';
  if (select count(*) from ticket_attachments where ticket_id = new.ticket_id) >= 20 then
    raise exception 'A ticket can have up to 20 files.';
  end if;
  perform keep_room((select count(*) from ticket_attachments where team_id = new.team_id), 2000, 'files');
  if (select count(*) from ticket_attachments where team_id = new.team_id and uploaded_by = auth.uid() and not ready) >= 10 then
    raise exception 'Too many files are being added at once. Please try again later.';
  end if;
  if storage_used(new.team_id) + new.size > storage_max(new.team_id) then
    raise exception 'There isn''t enough room left in your team''s file storage.';
  end if;
  select user_id, name into new.uploaded_by, new.uploader_name from team_members where user_id = auth.uid() and team_id = new.team_id;
  if emailed_to() is not null then new.uploader_name := current_setting('kanbarn.emailed_by'); end if;
  new.id := gen_random_uuid(); new.ready := false; new.created_at := now();
  insert into private_files (path, team_id, user_id)
    select new.team_id || '/' || new.id, new.team_id, b.private_to from tickets t join boards b on b.id = t.board_id
     where t.id = new.ticket_id and b.private_to is not null;
  return new;
end $$;
create trigger attachments_before_insert before insert on public.ticket_attachments
  for each row execute function public.attachments_before_insert();

-- Adding or deleting a file counts as a change to its ticket, so open boards can ask
-- for only the tickets that changed and still show the right number of files.
create function public.attachments_touch_ticket() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    if old.ready then update tickets set updated_at = now() where id = old.ticket_id; end if;
  elsif new.ready and not old.ready then
    update tickets set updated_at = now() where id = new.ticket_id;
  end if;
  return null;
end $$;
create trigger attachments_touch_ticket after update or delete on public.ticket_attachments
  for each row execute function public.attachments_touch_ticket();

-- Tidies the name, copies the team from the board and keeps names and the limit unique.
-- Locking the board row makes two people adding labels at once take turns.
create function public.labels_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.name := trim(regexp_replace(new.name, '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    select team_id into new.team_id from boards where id = new.board_id and team_id = my_team() for update;
    if not found then raise exception 'Board not found'; end if;
    if (select count(*) from labels where board_id = new.board_id) >= 20 then
      raise exception 'A board can have up to 20 labels.';
    end if;
    new.created_at := now();
  else
    new.board_id := old.board_id; new.team_id := old.team_id; new.created_at := old.created_at;
    perform 1 from boards where id = new.board_id for update;
  end if;
  if exists (select 1 from labels where board_id = new.board_id and lower(name) = lower(new.name) and id <> new.id) then
    raise exception 'This board already has a label with that name.';
  end if;
  return new;
end $$;
create trigger labels_before_write before insert or update on public.labels
  for each row execute function public.labels_before_write();

-- A deleted label comes off its tickets, which also tells open boards they changed.
-- When the whole board is going, its tickets are going too, so there's nothing to do.
create function public.labels_after_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from boards where id = old.board_id) then
    update tickets set label_ids = array_remove(label_ids, old.id) where board_id = old.board_id and old.id = any(label_ids);
  end if;
  return null;
end $$;
create trigger labels_after_delete after delete on public.labels
  for each row execute function public.labels_after_delete();

-- The same tidying as labels_before_write, for columns.
create function public.columns_before_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.name := trim(regexp_replace(new.name, '\s+', ' ', 'g'));
  if tg_op = 'INSERT' then
    -- A new board's own columns are added by boards_after_insert, inside another trigger.
    select team_id into new.team_id from boards where id = new.board_id and (team_id = my_team() or pg_trigger_depth() > 1) for update;
    if not found then raise exception 'Board not found'; end if;
    if (select count(*) from board_columns where board_id = new.board_id) >= 14 then
      raise exception 'A board can have up to 14 columns.';
    end if;
    new.created_at := clock_timestamp();
  else
    new.board_id := old.board_id; new.team_id := old.team_id; new.created_at := old.created_at;
    perform 1 from boards where id = new.board_id for update;
    if (new.status = 'done') <> (old.status = 'done') then perform keep_column(old); end if;
  end if;
  if lower(new.name) = 'backlog'
     or exists (select 1 from board_columns where board_id = new.board_id and lower(name) = lower(new.name) and id <> new.id) then
    raise exception 'This board already has a column with that name.';
  end if;
  return new;
end $$;
create trigger columns_before_write before insert or update on public.board_columns
  for each row execute function public.columns_before_write();

-- The column a ticket belongs in when only its status is known, or its own has been deleted:
-- one with that status, or else the first that's finished or unfinished to match.
create function public.column_for(board uuid, wanted text) returns uuid
language sql stable security definer set search_path = public as $$
  select c.id from board_columns c join boards b on b.id = c.board_id
   where c.board_id = board and (c.status = 'done') = (wanted = 'done')
   order by c.status = wanted desc, coalesce(array_position(b.column_order, c.id::text), 99), c.created_at, c.id
   limit 1;
$$;

-- Every board needs somewhere for finished tickets and somewhere for the rest, so the last
-- column of either kind can't be deleted or changed to the other.
create function public.keep_column(c public.board_columns) returns void
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from board_columns o where o.board_id = c.board_id and o.id <> c.id and (o.status = 'done') = (c.status = 'done')) then return; end if;
  if c.status = 'done' then raise exception 'A board needs at least one finished column.'; end if;
  raise exception 'A board needs at least one column that isn''t finished.';
end $$;

create function public.columns_before_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- When the whole board or team is going, its columns go too.
  perform 1 from boards b join teams t on t.id = b.team_id where b.id = old.board_id for update of b;
  if found then perform keep_column(old); end if;
  return old;
end $$;
create trigger columns_before_delete before delete on public.board_columns
  for each row execute function public.columns_before_delete();

-- A new column goes beside those like it: after the last with its status, or before the last
-- finished one. People can move it from there.
create function public.columns_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare ids text[]; kinds text[]; at int;
begin
  select array_agg(c.id::text order by c.rank, c.created_at, c.id), array_agg(c.status order by c.rank, c.created_at, c.id) into ids, kinds
    from (select o.*, coalesce(array_position(b.column_order, o.id::text), 99) as rank
            from board_columns o join boards b on b.id = o.board_id where o.board_id = new.board_id and o.id <> new.id) c;
  ids := coalesce(ids, '{}'); kinds := coalesce(kinds, '{}');
  at := case when new.status = 'done' then (array_positions(kinds, 'done'))[cardinality(array_positions(kinds, 'done'))] - 1
             else coalesce((array_positions(kinds, new.status))[cardinality(array_positions(kinds, new.status))], array_position(kinds, 'done') - 1) end;
  at := coalesce(at, cardinality(ids));
  update boards set column_order = ids[1:at] || new.id::text || ids[at + 1:] where id = new.board_id;
  return null;
end $$;
create trigger columns_after_insert after insert on public.board_columns
  for each row execute function public.columns_after_insert();

-- What a new board starts with.
create function public.boards_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into board_columns (board_id, name, status, colour)
    values (new.id, 'To do', 'todo', 'orange'), (new.id, 'In progress', 'doing', 'blue'), (new.id, 'Review', 'review', 'teal'), (new.id, 'Done', 'done', 'purple');
  return null;
end $$;
create trigger boards_after_insert after insert on public.boards
  for each row execute function public.boards_after_insert();

-- When a column becomes finished, or stops being, so do its tickets.
create function public.columns_after_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status <> old.status then update tickets set status = new.status where column_id = new.id; end if;
  return null;
end $$;
create trigger columns_after_update after update on public.board_columns
  for each row execute function public.columns_after_update();

-- Called once the file has been sent. Records its real size and shows it to the team.
create function public.finish_attachment(attachment uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update ticket_attachments a set ready = true, size = (o.metadata->>'size')::bigint
    from storage.objects o
   where a.id = attachment and a.uploaded_by = auth.uid() and a.team_id = my_team()
     and o.bucket_id = 'attachments' and o.name = a.team_id || '/' || a.id;
  if not found then raise exception 'That file didn''t arrive. Please add it again.'; end if;
end $$;

-- Whether a file is from someone else's private board.
create function public.hidden_file(path text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from private_files f where f.path = $1 and f.user_id is distinct from auth.uid());
$$;

-- Deleting a ticket, board or attachment leaves its files behind, because the
-- database can't delete stored files itself. This lists the ones that no longer
-- belong to anything in the caller's team, and the website then deletes them. Those from a
-- private board wait for the person it was private to.
create function public.stray_files() returns setof text
language plpgsql security definer set search_path = public as $$
begin
  if suspended() then return; end if;
  delete from boards where team_id = my_team() and deleted_at <= now() - interval '30 days';  -- their time in the bin is up
  delete from ticket_attachments where team_id = my_team() and not ready and created_at < now() - interval '1 hour';
  delete from private_files f where f.team_id = my_team()
    and not exists (select 1 from ticket_attachments a where f.path = a.team_id || '/' || a.id)
    and not exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = f.path);
  return query select o.name from storage.objects o
    where o.bucket_id = 'attachments' and o.name like my_team() || '/%' and not hidden_file(o.name)
      and not exists (select 1 from ticket_attachments a where o.name = a.team_id || '/' || a.id)
    limit 500;
end $$;

-- Supabase won't delete a login that owns stored files, so the delete-account
-- function calls this first. The files stay with the team.
create function public.release_files(person uuid) returns void
language sql security definer set search_path = public as $$
  update storage.objects set owner = null, owner_id = null where bucket_id = 'attachments' and owner_id = person::text;
$$;

-- A file can only be stored for a row its sender has just added, while there's
-- room. There is no update policy, so a stored file can never be swapped.
create function public.can_store_file(path text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from ticket_attachments a join tickets t on t.id = a.ticket_id
    where path = a.team_id || '/' || a.id and a.team_id in (select my_teams()) and a.uploaded_by = auth.uid() and not a.ready
      and can_edit_board(t.board_id) and storage_used(a.team_id) <= storage_max(a.team_id));
$$;

-- Whether a stored file is in one of the caller's teams and belongs to nothing there. It
-- looks past row level security, which hides files on boards in the bin and in other teams.
create function public.is_stray(path text) returns boolean
language sql stable security definer set search_path = public as $$
  select split_part(path, '/', 1) in (select my_teams()::text) and not hidden_file(path)
    and not exists (select 1 from ticket_attachments a where path = a.team_id || '/' || a.id);
$$;

-- When someone leaves, their tickets, comments, files and history keep their last name.
-- Their private boards, including any in the bin, become private to the team's owner. If the
-- owner's going, so is the team.
create function public.members_before_delete() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update tickets set assignee = old.name, assignee_id = null where assignee_id = old.user_id and team_id = old.team_id;
  update ticket_comments set author_name = old.name where author_id = old.user_id and team_id = old.team_id;
  update ticket_attachments set uploader_name = old.name where uploaded_by = old.user_id and team_id = old.team_id;
  update ticket_history set actor_name = old.name where actor_id = old.user_id and team_id = old.team_id;
  update boards b set private_to = t.owner_id from teams t
   where t.id = old.team_id and b.team_id = t.id and b.private_to = old.user_id and t.owner_id <> old.user_id;
  update private_files f set user_id = t.owner_id from teams t
   where t.id = old.team_id and f.team_id = t.id and f.user_id = old.user_id;
  return old;
end $$;
create trigger members_before_delete before delete on public.team_members
  for each row execute function public.members_before_delete();

-- Live updates. Any change marks the team as changed, and Supabase Realtime
-- tells that team's open pages, which then fetch what's new under the usual rules.
create function public.mark_changed() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update teams set changed_at = now(), people_at = case when tg_table_name = 'team_members' then now() else people_at end
   where id = case when tg_op = 'DELETE' then old.team_id else new.team_id end
     and (changed_at is distinct from now() or (tg_table_name = 'team_members' and people_at is distinct from now()));
  return null;
end $$;
create trigger mark_changed after insert or update or delete on public.boards
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.tickets
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.ticket_comments
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.ticket_steps
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.ticket_attachments
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.comment_reactions
  for each row execute function public.mark_changed();
-- Covers don't need one, as they change their ticket. Follows and saved filters are left out on
-- purpose: nobody else sees them, so there's nothing for the team's pages to fetch.
create trigger mark_changed after insert or update or delete on public.labels
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.board_columns
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.expected_people
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or delete or update of url, channel, workspace, problem, tell_assigned, tell_comment, tell_done, tell_new on public.slack_connections
  for each row execute function public.mark_changed();
create trigger mark_changed after insert or update or delete on public.team_members
  for each row execute function public.mark_changed();
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.teams;
  end if;
end $$;

-- Hands the team to someone else in it. The plan and the card stay with the
-- team, and the old owner becomes a member.
create function public.make_owner(member uuid) returns void
language plpgsql security definer set search_path = public as $$
declare team uuid;
begin
  select id into team from teams where id = my_team() and owner_id = auth.uid() for update;
  if not found then raise exception 'Only the team owner can do that.'; end if;
  if member = auth.uid() then raise exception 'You already own this team.'; end if;
  if not exists (select 1 from team_members where user_id = member and team_id = team) then
    raise exception 'That person isn''t in your team.';
  end if;
  perform pg_advisory_xact_lock(hashtext('owner:' || member));
  if (select count(*) from teams where owner_id = member) >= 3 then
    raise exception 'That person already owns 3 teams, which is the most allowed.';
  end if;
  update teams set owner_id = member where id = team;
  perform queue_email(array[member], null, 'owner', '');
end $$;

-- Adds the person asking to a team, looking the same as in their other teams.
create function public.add_member(team uuid, person_name text, addr text) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into team_members (user_id, team_id, name, email) values (auth.uid(), team, left(trim(person_name), 60), addr);
  update team_members m set colour = x.colour, picture = x.picture
    from (select o.colour, o.picture from team_members o where o.user_id = auth.uid() and o.team_id <> team order by o.joined_at limit 1) x
   where m.user_id = auth.uid() and m.team_id = team;
end $$;

-- ------------------------------------------------------------ team actions
-- People can't write to the team tables directly. These functions are the only
-- way in, and each checks who is asking.
create function public.create_team(team_name text, person_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare new_team uuid; my_email text;
begin
  select lower(email) into my_email from auth.users where id = auth.uid();
  if my_email is null then raise exception 'Please sign in again.'; end if;
  if banned() then raise exception 'This account has been banned.'; end if;
  if trim(coalesce(team_name, '')) = '' or trim(coalesce(person_name, '')) = '' then
    raise exception 'Enter a team name and your name.';
  end if;
  perform pg_advisory_xact_lock(hashtext('owner:' || auth.uid()));  -- one at a time, so the limit holds
  if (select count(*) from teams where owner_id = auth.uid()) >= 3 then
    raise exception 'You already own 3 teams, which is the most allowed.';
  end if;
  if exists (select 1 from teams where owner_id = auth.uid() and suspended_at is not null) then
    raise exception 'One of your teams is suspended, so you can''t create another.';
  end if;
  if exists (select 1 from teams where owner_id = auth.uid() and lower(name) = lower(left(trim(team_name), 80))) then
    raise exception 'You already have a team with that name.';
  end if;
  insert into teams (owner_id, name) values (auth.uid(), left(trim(team_name), 80)) returning id into new_team;
  perform add_member(new_team, person_name, my_email);
  return new_team;
end $$;

create function public.rename_team(new_name text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  if trim(coalesce(new_name, '')) = '' then raise exception 'Enter a team name.'; end if;
  update teams set name = left(trim(new_name), 80) where id = my_team();
end $$;

-- Called by the invite-member function, which then sends the email.
create function public.add_invite(invite_email text) returns uuid
language plpgsql security definer set search_path = public as $$
declare team uuid := my_team(); addr text := lower(trim(coalesce(invite_email, ''))); used int; new_id uuid; day timestamptz := now() - interval '24 hours';
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  if addr !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' or char_length(addr) > 254 then raise exception 'Enter a valid email address.'; end if;
  perform 1 from teams where id = team for update;
  if exists (select 1 from team_members where team_id = team and email = addr) then
    raise exception 'That person is already in your team.';
  end if;
  select (select count(*) from team_members where team_id = team)
       + (select count(*) from team_invites where team_id = team and email <> addr and expires_at > now()) into used;
  if used >= (team_plan(team)).seats then
    raise exception 'Your team is full. Choose a bigger plan to add more people.';
  end if;
  -- Limits, so this can't be used to send spam. Two teams may be inviting the same person.
  perform pg_advisory_xact_lock(hashtext('invite:' || addr));
  if (select count(*) from email_log where email = addr and kind = 'invite' and team_id = team and created_at > day) >= 3
     or (select count(*) from email_log where email = addr and kind = 'invite' and created_at > day) >= 5 then
    raise exception 'That address has been sent enough invitations for today. Try again tomorrow.';
  end if;
  if (select count(*) from email_log where (sender = auth.uid() or team_id = team) and kind = 'invite' and created_at > day) >= 30 then
    raise exception 'You''ve sent 30 invitations in the last day, which is the most allowed. Try again tomorrow.';
  end if;
  if emails_used_up() then raise exception 'Kanbarn has sent all the emails it can for today. Try again tomorrow.'; end if;
  perform log_email(team, addr, 'invite', null);
  insert into team_invites (team_id, email) values (team, addr)
    on conflict (team_id, email) do update set created_at = now(), expires_at = now() + interval '14 days'
    returning id into new_id;
  return new_id;
end $$;

create function public.cancel_invite(invite uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  delete from team_invites where id = invite and team_id = my_team();
end $$;

-- Invitations for the person asking. Only a confirmed email address counts, so
-- nobody can join by signing up with someone else's address.
create function public.my_invites() returns table (id uuid, team_name text, invited_by text)
language sql stable security definer set search_path = public as $$
  select i.id, t.name, m.name
  from auth.users u
  join team_invites i on i.email = lower(u.email) and i.expires_at > now()
  join teams t on t.id = i.team_id
  join team_members m on m.user_id = t.owner_id and m.team_id = t.id
  where u.id = auth.uid() and u.email_confirmed_at is not null
  order by i.created_at desc;
$$;

create function public.decline_invite(invite uuid) returns void
language sql security definer set search_path = public as $$
  delete from team_invites i using auth.users u
   where i.id = invite and u.id = auth.uid() and i.email = lower(u.email) and u.email_confirmed_at is not null;
$$;
create function public.accept_invite(invite uuid, person_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare team uuid; my_email text;
begin
  if banned() then raise exception 'This account has been banned.'; end if;
  if trim(coalesce(person_name, '')) = '' then raise exception 'Enter your name.'; end if;
  select i.team_id, i.email into team, my_email
    from team_invites i join auth.users u on lower(u.email) = i.email
   where i.id = invite and u.id = auth.uid() and u.email_confirmed_at is not null and i.expires_at > now();
  if team is null then raise exception 'That invitation has ended. Ask the team owner for a new one.'; end if;
  perform 1 from teams where id = team for update;
  if exists (select 1 from team_members where team_id = team and user_id = auth.uid()) then
    raise exception 'You''re already in that team.';
  end if;
  if (select count(*) from team_members where team_id = team) >= (team_plan(team)).seats then
    raise exception 'That team is full. Ask its owner to choose a bigger plan.';
  end if;
  perform add_member(team, person_name, my_email);
  delete from team_invites where id = invite;
  -- Someone named on imported tickets now gets those tickets, except on private boards.
  update tickets t set assignee_id = auth.uid() from expected_people e
   where e.team_id = team and e.email = my_email and t.team_id = team and t.assignee_id is null and lower(t.assignee) = lower(e.name)
     and not exists (select 1 from boards b where b.id = t.board_id and b.private_to is not null);
  delete from expected_people where team_id = team and email = my_email;
  -- Named, as the team that's open may be another one.
  perform queue_email(array(select owner_id from teams where id = team), null, 'joined', '', team);
  return team;
end $$;

-- Lists people from an import for the owner to invite. Anyone already listed, or in the
-- team under that name, is skipped. Nobody is emailed.
create function public.expect_people(names text[]) returns void
language plpgsql security definer set search_path = public as $$
declare team uuid := my_team();
begin
  if team is null then raise exception 'You''re not in a team.'; end if;
  perform 1 from teams where id = team for update;
  insert into expected_people (team_id, name)
    select team, n from (select distinct on (lower(x)) x as n from (select left(trim(regexp_replace(y, '\s+', ' ', 'g')), 60) as x from unnest(names) y) tidy
                          where x <> '' order by lower(x)) list
     where not exists (select 1 from team_members m where m.team_id = team and lower(m.name) = lower(n))
    on conflict do nothing;
  if (select count(*) from expected_people where team_id = team) > 100 then
    raise exception 'Up to 100 people can be waiting for an invitation.';
  end if;
end $$;
-- Notes the address someone is being invited at. add_invite() does the inviting.
create function public.expect_at(person uuid, addr text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  update expected_people set email = lower(trim(addr)) where id = person and team_id = my_team();
  if not found then raise exception 'That person isn''t on the list any more.'; end if;
end $$;
create function public.forget_person(person uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  delete from expected_people where id = person and team_id = my_team();
end $$;

create function public.remove_member(member uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  if member = auth.uid() then raise exception 'The owner can''t be removed.'; end if;
  delete from team_members where user_id = member and team_id = my_team();
end $$;

create function public.leave_team() returns void
language plpgsql security definer set search_path = public as $$
begin
  if is_owner() then raise exception 'The owner can''t leave the team.'; end if;
  delete from team_members where user_id = auth.uid() and team_id = my_team();
end $$;

-- People change their own name, colour, picture and emails, never anyone else's. The website
-- shrinks the picture first; leave it null for initials. They look the same in every team,
-- but emails are on or off for each one.
create function public.save_profile(new_name text, new_colour text, new_picture text, new_email_me boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if trim(coalesce(new_name, '')) = '' then raise exception 'Enter your name.'; end if;
  if my_team() is null then raise exception 'Join or create a team first.'; end if;
  update team_members set name = left(trim(new_name), 60), colour = new_colour, picture = new_picture,
    email_me = case when team_id = my_team() then new_email_me else email_me end
   where user_id = auth.uid();
end $$;

-- ------------------------------------------------------------------- Slack
-- What the Team tab shows. It never includes the address. Everyone can see where their
-- work is sent, and only the owner gets the settings.
create function public.my_slack() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce((select jsonb_build_object('connected', c.url is not null, 'channel', c.channel, 'workspace', c.workspace)
    || case when is_owner() then jsonb_build_object('problem', c.problem, 'settings_url', c.settings_url, 'assigned', c.tell_assigned,
         'comment', c.tell_comment, 'done', c.tell_done, 'new', c.tell_new) else '{}' end
    from slack_connections c where c.team_id = my_team()), '{"connected": false}');
$$;
create function public.set_slack(assigned boolean, comment boolean, done boolean, new boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  update slack_connections set tell_assigned = $1, tell_comment = $2, tell_done = $3, tell_new = $4 where team_id = my_team();
  if not found then raise exception 'Slack isn''t connected any more.'; end if;
end $$;
-- Forgets the address and drops anything waiting. The rows stay, without the details, so
-- connecting again can't reset the count.
create function public.drop_slack_messages(team uuid) returns void
language sql security definer set search_path = public as $$
  update slack_messages set sent_at = now(), actor_name = '', whom = '' where team_id = team and sent_at is null;
$$;
create function public.disconnect_slack() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_owner() then raise exception 'Only the team owner can do that.'; end if;
  delete from slack_connections where team_id = my_team();
  perform drop_slack_messages(my_team());
end $$;

-- The rest are for the server functions only (slack-connect and notify).
create function public.new_slack_code(person uuid, team uuid) returns text
language plpgsql security definer set search_path = public as $$
declare made text := 'slack-' || replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  delete from slack_codes where created_at < now() - interval '10 minutes' or (user_id = person and team_id = team);
  insert into slack_codes (code, team_id, user_id) values (made, team, person);
  return made;
end $$;
-- Uses up a code. Gives the team, or null if it's wrong, old, used or someone else's, or
-- if they've stopped being the owner.
create function public.use_slack_code(person uuid, given text) returns uuid
language sql security definer set search_path = public as $$
  with used as (delete from slack_codes where code = given and user_id = person returning team_id, created_at)
  select u.team_id from used u join teams t on t.id = u.team_id
   where u.created_at > now() - interval '10 minutes' and t.owner_id = person and t.suspended_at is null;
$$;
create function public.save_slack(team uuid, new_url text, new_channel text, new_workspace text, new_settings text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform drop_slack_messages(team);  -- nothing meant for the old channel goes to the new one
  insert into slack_connections (team_id, url, channel, workspace, settings_url)
    values (team, new_url, left(new_channel, 100), left(new_workspace, 100), new_settings)
    on conflict (team_id) do update set url = excluded.url, channel = excluded.channel, workspace = excluded.workspace,
      settings_url = excluded.settings_url, problem = null, wait_until = null, connected_at = now();
end $$;
-- The address, for a test message. Up to 5 an hour.
create function public.test_slack(team uuid) returns text
language plpgsql security definer set search_path = public as $$
declare found_url text;
begin
  perform 1 from teams where id = team for no key update;
  select url into found_url from slack_connections where team_id = team and url is not null;
  if not found then raise exception 'Slack isn''t connected any more.'; end if;
  if (select count(*) from slack_messages where team_id = team and kind = 'test' and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'You''ve sent enough test messages for now. Try again in an hour.';
  end if;
  insert into slack_messages (team_id, kind, actor_name, sent_at) values (team, 'test', '', now());
  return found_url;
end $$;
-- Claims what's waiting, so two calls at once can't send the same thing. Anything over a
-- day old is too late. Leaves out tickets since deleted, in the bin, or moved out of Done.
create function public.claim_slack(teams uuid[]) returns table (team_id uuid, url text, items jsonb)
language sql security definer set search_path = public as $$
  with due as (
    update slack_messages s set sent_at = now() from slack_connections c, teams t
     where s.team_id = any ($1) and s.sent_at is null and s.created_at > now() - interval '1 day'
       and c.team_id = s.team_id and c.url is not null and coalesce(c.wait_until, now()) <= now()
       and t.id = s.team_id and t.suspended_at is null
    returning s.*, c.url as to_url)
  select d.team_id, d.to_url, jsonb_agg(jsonb_build_object('id', d.id, 'kind', d.kind, 'actor', d.actor_name, 'whom', d.whom,
      'tickets', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'num', k.num, 'title', k.title, 'board_id', b.id, 'board', b.name, 'code', b.code) order by k.num), '[]')
                  from tickets k join boards b on b.id = k.board_id
                  where k.id = any (d.tickets) and b.deleted_at is null and b.private_to is null and (d.kind <> 'done' or k.status = 'done'))) order by d.created_at, d.id)
    from due d group by d.team_id, d.to_url;
$$;
-- Slack was busy or unreachable: try again after this many seconds. Only if the team
-- hasn't connected somewhere else, or disconnected, in the meantime.
create function public.retry_slack(team uuid, old_url text, ids uuid[], secs int) returns void
language plpgsql security definer set search_path = public as $$
begin
  update slack_connections set wait_until = now() + make_interval(secs => least(greatest(secs, 1), 86400)) where team_id = team and url = old_url;
  if found then update slack_messages set sent_at = null where team_id = team and id = any (ids); end if;
end $$;
-- Slack won't take any more: forget the address and tell the owner why.
create function public.stop_slack(team uuid, old_url text, why text) returns void
language plpgsql security definer set search_path = public as $$
begin
  update slack_connections set url = null, problem = why where team_id = team and url = old_url;
  if found then perform drop_slack_messages(team); end if;
end $$;

-- ------------------------------------------------------- what the app shows
create function public.my_access() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'billing_enabled',      a.billing_enabled,
    'teams',                (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'is_owner', x.owner_id = auth.uid()) order by lower(x.name), x.id), '[]')
                             from teams x where x.id in (select my_teams())),
    'team_id',              t.id,
    'team_name',            t.name,
    'owner_id',             t.owner_id,
    'people_at',            t.people_at,
    'banned',               banned(),
    'free_for_life',        t.free_plan is not null,
    'suspended',            t.suspended_at is not null,
    'site_admin',           exists (select 1 from site_admins where user_id = auth.uid()),
    'slack',                exists (select 1 from slack_connections c where c.team_id = t.id and c.url is not null),
    'is_owner',             coalesce(t.owner_id = auth.uid(), false),
    'plan',                 p.id,
    'seats',                p.seats,
    'max_boards',           p.boards,
    'can_add_board',        can_add_board(),
    -- How many private boards the owner can't see, as they count towards the plan's limit.
    'others_private',       case when t.owner_id = auth.uid() then (select count(*) from boards b
                              where b.team_id = t.id and b.deleted_at is null and b.private_to <> auth.uid()) else 0 end,
    'status',               s.status,
    'current_period_end',   s.current_period_end,
    'cancel_at_period_end', coalesce(s.cancel_at_period_end, false)
  )
  from app_settings a
  left join teams t on t.id = my_team()
  left join lateral team_plan(t.id) p on t.id is not null
  left join subscriptions s on s.team_id = t.id;
$$;

-- Which of the caller's teams a board is in, for links to a team that isn't open.
create function public.board_team(board uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select team_id from boards where id = board and deleted_at is null and team_id in (select my_teams())
    and (private_to is null or private_to = auth.uid());
$$;

-- One row per board with ticket counts, newest activity first. Runs as the
-- caller, so the row level security above still applies.
create function public.my_boards() returns table (
  id uuid, name text, created_at timestamptz, last_activity timestamptz,
  total int, backlog int, todo int, doing int, review int, done int,
  can_edit boolean, can_delete boolean, colour text, archived int, columns jsonb, private boolean, epics int, code text
)
language sql stable security invoker set search_path = public as $$
  with filled as (select t.column_id, count(*) as n from tickets t where t.column_id is not null and not t.archived group by 1)
  select b.id, b.name, b.created_at,
         greatest(b.updated_at, max(t.updated_at)),
         (count(t.id) filter (where not t.archived and not t.epic))::int,
         (count(*) filter (where t.status = 'backlog'))::int,
         (count(*) filter (where t.status = 'todo' and not t.epic))::int,
         (count(*) filter (where t.status = 'doing'))::int,
         (count(*) filter (where t.status = 'review'))::int,
         (count(*) filter (where t.status = 'done' and not t.archived and not t.epic))::int,
         can_edit_board(b.id),
         is_owner() or b.private_to is not null or coalesce(b.created_by = auth.uid(), false),
         b.colour,
         (count(*) filter (where t.archived))::int,
         -- those with tickets in, in order: name, colour and how many
         (select coalesce(jsonb_agg(jsonb_build_object('name', c.name, 'colour', c.colour, 'tickets', f.n)
                                    order by coalesce(array_position(b.column_order, c.id::text), 99), c.created_at, c.id), '[]')
            from board_columns c join filled f on f.column_id = c.id where c.board_id = b.id),
         b.private_to is not null,   -- to the person asking: nobody else gets the row
         (count(*) filter (where t.epic and not t.archived))::int,
         b.code
  from boards b
  left join tickets t on t.board_id = b.id
  group by b.id
  order by 4 desc, b.created_at desc;
$$;

-- Finds tickets on every board the person can open, for the search page. It runs as them, so
-- row level security leaves out boards in the bin and other people's private ones. A ticket
-- needs every word somewhere in its title, description, person, labels or who emailed it, or a word that's
-- its number (14, #14, or with its board's code: BP-14, BP14 or BP 14). TKT-014 finds that number
-- on any board, as every ticket was written like that before boards had codes. Gives the best
-- 100, and how many there are.
create function public.search_tickets(words text) returns table (
  id uuid, board_id uuid, num int, title text, status text, column_name text,
  priority text, due_date date, archived boolean, total int, epic boolean
)
language sql stable security invoker set search_path = public as $$
  with asked as materialized (
    select w, n, lead(n) over (order by place) as next_n from (
    select w, place, (regexp_match(w, '^(?:tkt-|#)?0*([0-9]{1,9})$'))[1]::int as n
      from regexp_split_to_table(regexp_replace(lower(left(words, 100)), '\mtkt[\s-]*(?=[0-9])', 'tkt-', 'g'), '\s+') with ordinality x (w, place)
     where w <> '') y
  ), found as (
    select t.*, exists (select 1 from asked a where a.n = t.num or (starts_with(a.w, x.code) and ltrim(substr(a.w, length(x.code) + 1), '-0') = t.num::text)) as by_number,
           not exists (select 1 from asked a where strpos(lower(t.title), a.w) = 0) as by_title
      from tickets t join boards b on b.id = t.board_id
      left join team_members m on m.team_id = t.team_id and m.user_id = t.assignee_id
      cross join lateral (
        select lower(b.code) as code, lower(concat_ws(E'\n', t.title, t.description, t.emailed_by, coalesce(m.name, t.assignee),
          (select string_agg(l.name, E'\n') from labels l where l.id = any (t.label_ids)))) as said
      ) x
     where exists (select 1 from asked)
       and not exists (select 1 from asked a where a.n is distinct from t.num and strpos(x.said, a.w) = 0
         and not (starts_with(a.w, x.code) and (ltrim(substr(a.w, length(x.code) + 1), '-0') = t.num::text or (a.w = x.code and a.next_n is not distinct from t.num))))
  )
  select f.id, f.board_id, f.num, f.title, f.status, c.name, f.priority, f.due_date, f.archived, (count(*) over ())::int, f.epic
    from found f left join board_columns c on c.id = f.column_id
   order by f.by_number desc, f.by_title desc, f.status = 'done', f.archived, f.updated_at desc, f.id
   limit 100;
$$;

-- Stops every change by a suspended team, however it's made. People can still leave,
-- edit their own profile and delete their account: changes that follow from those
-- happen inside other triggers, which is what pg_trigger_depth() checks.
create function public.stop_if_suspended() returns trigger
language plpgsql security definer set search_path = public as $$
declare row jsonb := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end; team uuid;
begin
  -- The team the row is in. Rows being added don't always say yet, so then it's the one that's open.
  team := coalesce((row ->> case when tg_table_name = 'teams' then 'id' else 'team_id' end)::uuid, my_team());
  if auth.uid() is not null and pg_trigger_depth() = 1
     and exists (select 1 from teams where id = team and suspended_at is not null) then
    raise exception 'This team is suspended, so nothing in it can be changed.';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
create trigger a_stop_if_suspended before update of name, owner_id on public.teams
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert on public.team_members
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update on public.team_invites
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.boards
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.tickets
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_comments
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_steps
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_attachments
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.comment_reactions
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_followers
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_covers
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.saved_filters
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.labels
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.board_columns
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.expected_people
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.slack_connections
  for each row execute function public.stop_if_suspended();
create trigger a_stop_if_suspended before insert or update or delete on public.ticket_history
  for each row execute function public.stop_if_suspended();

-- A banned person belongs to no team (see my_team), so stop them starting or joining one.
create function public.stop_if_banned() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if banned() then raise exception 'This account has been banned.'; end if;
  return new;
end $$;
create trigger a_stop_if_banned before insert on public.teams
  for each row execute function public.stop_if_banned();
create trigger a_stop_if_banned before insert on public.team_members
  for each row execute function public.stop_if_banned();

-- ---------------------------------------------------------- the admin page
-- Being on the list isn't enough: the person must also have entered a code from their
-- authenticator app, which Supabase records in the sign-in as level "aal2".
create function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from site_admins where user_id = auth.uid()) and coalesce(auth.jwt() ->> 'aal', '') = 'aal2';
$$;
create function public.my_admin() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('admin', exists (select 1 from site_admins where user_id = auth.uid()), 'verified', is_admin(),
    'billing', (select billing_enabled from app_settings));
$$;
create function public.must_be_admin() returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'Only site admins can do that.' using errcode = '42501'; end if;
end $$;

-- None of these return the names of boards, or anything from tickets, comments or files.
create function public.admin_teams(search text, page int) returns table (id uuid, name text, owner_name text, owner_email text,
  owner_id uuid, owner_banned boolean, owner_admin boolean, people int, boards int, plan text, free_for_life boolean, status text, ending boolean,
  storage bigint, created_at timestamptz, active_at timestamptz, suspended_at timestamptz, total bigint)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare q text := lower(trim(coalesce(search, '')));
begin
  perform must_be_admin();
  return query
    with hits as (
      select t.*, count(*) over () as n from teams t
      where q = '' or position(q in lower(t.name)) > 0
         or exists (select 1 from team_members m where m.team_id = t.id and (position(q in m.email) > 0 or position(q in lower(m.name)) > 0))
      order by t.changed_at desc, t.id
      limit 50 offset 50 * greatest(coalesce(page, 0), 0))
    select h.id, h.name, coalesce(o.name, ''), coalesce(o.email, ''), h.owner_id,
      exists (select 1 from banned_people x where x.user_id = h.owner_id), exists (select 1 from site_admins x where x.user_id = h.owner_id),
      (select count(*) from team_members m where m.team_id = h.id)::int,
      (select count(*) from boards b where b.team_id = h.id and b.deleted_at is null)::int,
      -- the team's own plan, even while payments are off and everyone has the largest
      coalesce(h.free_plan, case when s.status in ('active', 'trialing', 'past_due') then s.plan end, 'free'), h.free_plan is not null,
      s.status, coalesce(s.cancel_at_period_end, false), storage_used(h.id), h.created_at, h.changed_at, h.suspended_at, h.n
    from hits h left join team_members o on o.user_id = h.owner_id and o.team_id = h.id left join subscriptions s on s.team_id = h.id
    order by h.changed_at desc, h.id;
end $$;
create function public.admin_team(team uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform must_be_admin();
  return (select jsonb_build_object(
    'people', (select jsonb_agg(jsonb_build_object('id', m.user_id, 'name', m.name, 'email', m.email, 'joined_at', m.joined_at, 'owner', m.user_id = t.owner_id,
                 'banned', exists (select 1 from banned_people x where x.user_id = m.user_id), 'admin', exists (select 1 from site_admins x where x.user_id = m.user_id)) order by m.joined_at, m.user_id)
               from team_members m where m.team_id = t.id),
    'tickets', (select count(*) from tickets k where k.team_id = t.id),
    'files', (select count(*) from ticket_attachments a where a.team_id = t.id and a.ready),
    'invites', (select count(*) from team_invites i where i.team_id = t.id and i.expires_at > now()),
    'emails_today', (select count(*) from email_log e where e.team_id = t.id and e.created_at > now() - interval '24 hours'),
    'current_period_end', s.current_period_end, 'cancel_at_period_end', coalesce(s.cancel_at_period_end, false))
    from teams t left join subscriptions s on s.team_id = t.id where t.id = team);
end $$;
create function public.note_admin(by_admin uuid, what text, about_what text, why text) returns void
language sql security definer set search_path = public as $$
  insert into admin_log (admin_id, admin_email, action, about, reason)
    select u.id, coalesce(u.email, ''), what, left(about_what, 200), left(trim(coalesce(why, '')), 300) from auth.users u where u.id = by_admin;
$$;
create function public.log_admin(what text, about_what text, why text) returns void
language sql security definer set search_path = public as $$
  select note_admin(auth.uid(), what, about_what, why);
$$;
create function public.admin_suspend(team uuid, suspend boolean, why text) returns void
language plpgsql security definer set search_path = public as $$
declare team_name text;
begin
  perform must_be_admin();
  if suspend and trim(coalesce(why, '')) = '' then raise exception 'Give a reason, so there''s a record of why.'; end if;
  -- changed_at tells the team's open pages to fetch what they may do again.
  update teams t set suspended_at = case when suspend then now() end, changed_at = now()
   where t.id = team and (t.suspended_at is not null) <> suspend returning t.name into team_name;
  if not found then raise exception 'That team has already been changed. Reload the page.'; end if;
  perform log_admin(case when suspend then 'Suspended a team' else 'Lifted a suspension' end, team_name, why);
end $$;

-- Bans someone, or lifts a ban. It works straight away: my_team() and is_owner() stop
-- counting them, and Supabase ends their sign-ins and refuses new ones.
create function public.admin_ban(person uuid, ban boolean, why text) returns void
language plpgsql security definer set search_path = public as $$
declare addr text;
begin
  perform must_be_admin();
  if ban and trim(coalesce(why, '')) = '' then raise exception 'Give a reason, so there''s a record of why.'; end if;
  select coalesce(email, '') into addr from auth.users where id = person;
  if not found then raise exception 'That account has been deleted.'; end if;
  if exists (select 1 from site_admins where user_id = person) then raise exception 'Site admins can''t be banned.'; end if;
  if ban then insert into banned_people (user_id) values (person) on conflict do nothing;
  else delete from banned_people where user_id = person; end if;
  if not found then raise exception 'That has already been done. Reload the page.'; end if;
  -- Not 'infinity': Supabase's sign-in server can't read it.
  update auth.users set banned_until = case when ban then now() + interval '100 years' end where id = person;
  if ban then delete from auth.sessions where user_id = person; end if;
  perform log_admin(case when ban then 'Banned an account' else 'Lifted a ban' end, addr, why);
end $$;

-- Gives a team a plan for nothing, for as long as it exists, or takes it away (null).
-- It's kept apart from subscriptions, which only Stripe's webhook writes.
create function public.set_free_plan(by_admin uuid, team uuid, new_plan text, why text) returns void
language plpgsql security definer set search_path = public as $$
declare t teams; used int; room int;
begin
  if trim(coalesce(why, '')) = '' then raise exception 'Give a reason, so there''s a record of why.'; end if;
  select * into t from teams where id = team for update;
  if not found then raise exception 'That team has been deleted.'; end if;
  if t.free_plan is not distinct from new_plan then raise exception 'That has already been done. Reload the page.'; end if;
  if new_plan is not null then
    select seats into room from plans where id = new_plan and id <> 'free';
    if not found then raise exception 'Choose a size.'; end if;
    select (select count(*) from team_members m where m.team_id = t.id) + (select count(*) from team_invites i where i.team_id = t.id and i.expires_at > now()) into used;
    if used > room then raise exception 'That size is too small. The team has % people, counting invitations.', used; end if;
  end if;
  update teams set free_plan = new_plan, changed_at = now() where id = t.id;
  perform note_admin(by_admin, case when new_plan is null then 'Ended free for life' when t.free_plan is null then 'Made a team free for life' else 'Changed a free-for-life size' end,
    t.name || case when new_plan is null then '' else ', up to ' || room || ' people' end, why);
end $$;
create function public.admin_set_plan(team uuid, new_plan text, why text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform must_be_admin();
  -- The admin-account function deals with these, because Stripe has to be told too.
  if exists (select 1 from subscriptions s where s.team_id = team and s.status in ('active', 'trialing', 'past_due')) then
    raise exception 'This team is paying through Stripe. Reload the page and try again.';
  end if;
  perform set_free_plan(auth.uid(), team, new_plan, why);
end $$;

-- Error reports. Anyone can send one, signed in or not, so the text is cleaned and cut
-- short here, and there's a limit on new ones. Nothing people typed should be kept.
create function public.clean_report(words text, most int) returns text
language sql immutable set search_path = public as $$
  select left(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(left(coalesce(words, ''), 2000),
    '[[:cntrl:]]+', ' ', 'g'),
    '"[^"]*("|$)', '"…"', 'g'),
    '(^|[^[:alnum:]])''(?![A-Za-z0-9_.$-]{1,40}'')[^'']*(''|$)', '\1''…''', 'g'),
    '[^[:space:]@]+@[^[:space:]@]+', '[email]', 'g'),
    '[0-9a-f]{8}-[0-9a-f-]{27}', '[id]', 'gi'),
    '[0-9]{5,}', '[number]', 'g'), most);
$$;
create function public.report_error(what text, place text, page text, browser text) returns void
language plpgsql security definer set search_path = public as $$
declare
  msg text := clean_report(what, 300); spot text := clean_report(place, 120); mark text; report uuid; person uuid := auth.uid();
begin
  if trim(msg) = '' then return; end if;
  mark := md5(msg || '|' || spot);
  delete from error_reports where last_seen < now() - interval '30 days';
  -- Signed-out visitors have their own limit, so they can't crowd out everyone else.
  if not exists (select 1 from error_reports where fingerprint = mark)
     and (select count(*) from error_reports where signed_in = (person is not null) and first_seen > now() - interval '1 hour') >= 50 then return; end if;
  insert into error_reports as e (fingerprint, message, place, page, browser, signed_in)
    values (mark, msg, spot, case when page ~ '^[a-z ]{1,30}$' then page else 'unknown' end,
            case when browser ~ '^[A-Za-z0-9 .]{1,60}$' then browser else 'unknown' end, person is not null)
    on conflict (fingerprint) do update set times = e.times + 1, last_seen = now(), fixed_at = null, browser = excluded.browser, page = excluded.page
    returning e.id into report;
  if person is not null then insert into error_people values (report, person) on conflict do nothing; end if;
end $$;
create function public.admin_errors() returns table (id uuid, message text, place text, page text, browser text, times int, people int,
  first_seen timestamptz, last_seen timestamptz, fixed_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform must_be_admin();
  return query select e.id, e.message, e.place, e.page, e.browser, e.times,
      (select count(*) from error_people p where p.error_id = e.id)::int, e.first_seen, e.last_seen, e.fixed_at
    from error_reports e where e.last_seen > now() - interval '30 days'
    order by (e.fixed_at is not null), e.last_seen desc, e.id limit 200;
end $$;
create function public.admin_fix_error(report uuid, fixed boolean) returns void
language plpgsql security definer set search_path = public as $$
declare msg text;
begin
  perform must_be_admin();
  update error_reports e set fixed_at = case when fixed then now() end where e.id = report returning e.message into msg;
  if not found then raise exception 'That error isn''t in the list any more.'; end if;
  perform log_admin(case when fixed then 'Marked an error as fixed' else 'Reopened an error' end, msg, '');
end $$;
create function public.admin_activity() returns table (admin_email text, action text, about text, reason text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform must_be_admin();
  return query select a.admin_email, a.action, a.about, a.reason, a.created_at from admin_log a order by a.created_at desc, a.id limit 200;
end $$;
-- How Kanbarn is doing, for the Numbers tab: totals only, never whose they are. Weeks start
-- on Monday, UK time: the latest 12, or fewer if nobody had signed up yet. An account counts
-- once its email address is confirmed. A team has used it if it ever added a ticket, even one
-- since deleted. week_on and month_on count the teams started that week which changed
-- something at least 7 or 30 days after they started, and are null until all of them could have.
create function public.admin_numbers() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare this_week date := date_trunc('week', now() at time zone 'Europe/London')::date;
begin
  perform must_be_admin();
  return (
    with people as materialized (
      select date_trunc('week', u.created_at at time zone 'Europe/London')::date as week from auth.users u where u.email_confirmed_at is not null
    ), groups as materialized (
      select date_trunc('week', t.created_at at time zone 'Europe/London')::date as week, t.created_at, t.changed_at, t.suspended_at is null as open,
             exists (select 1 from boards b where b.team_id = t.id and b.ticket_counter > 0) as used
        from teams t
    ), weeks as (
      select this_week - 7 * n as week, ((this_week - 7 * n + 7)::timestamp at time zone 'Europe/London') as ends
        from generate_series(0, 11) n
       where this_week - 7 * n >= (select min(p.week) from people p)
    )
    select jsonb_build_object(
      'signups', (select count(*) from people),
      'teams', (select count(*) from groups),
      'used', (select count(*) from groups g where g.used),
      'active_week', (select count(*) from groups g where g.open and g.changed_at > now() - interval '7 days'),
      'active_month', (select count(*) from groups g where g.open and g.changed_at > now() - interval '30 days'),
      'weeks', coalesce((select jsonb_agg(jsonb_build_object('week', w.week,
          'signups', (select count(*) from people p where p.week = w.week),
          'teams', c.teams, 'used', c.used,
          'week_on', case when w.ends + interval '7 days' <= now() then c.week_on end,
          'month_on', case when w.ends + interval '30 days' <= now() then c.month_on end) order by w.week desc)
        from weeks w cross join lateral (
          select count(*) as teams, count(*) filter (where g.used) as used,
                 count(*) filter (where g.open and g.changed_at >= g.created_at + interval '7 days') as week_on,
                 count(*) filter (where g.open and g.changed_at >= g.created_at + interval '30 days') as month_on
            from groups g where g.week = w.week) c), '[]'::jsonb)));
end $$;

-- The contact page. contact_topics() is the choices in its list, which anyone can read.
create function public.contact_topics() returns text[]
language sql stable security definer set search_path = public as $$
  select contact_topics from app_settings;
$$;
-- Keeps a message, for the contact function, which has checked a person sent it. Says whether
-- to email it too: at most a quarter of the emails everyone shares, so it can't use them up.
-- A choice that's no longer in the list is left out, so nobody can make up their own.
create function public.save_contact(person text, addr text, about text, words text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  who text := trim(regexp_replace(coalesce(person, ''), '[[:space:][:cntrl:]]+', ' ', 'g')); mail text := trim(coalesce(addr, ''));
  said text := trim(coalesce(words, ''), E' \t\r\n'); day timestamptz := now() - interval '24 hours'; made contact_messages; send boolean;
begin
  if who = '' then raise exception 'Enter your name.'; end if;
  if char_length(who) > 100 then raise exception 'That name is too long. Use up to 100 characters.'; end if;
  if mail !~ '^[^@[:space:][:cntrl:]<>",;]+@[^@[:space:][:cntrl:]<>",;]+[.][^@[:space:][:cntrl:]<>",;]+$' or char_length(mail) > 254 then raise exception 'Enter a valid email address.'; end if;
  if said = '' then raise exception 'Write a message.'; end if;
  if char_length(said) > 5000 then raise exception 'That message is too long. Use up to 5,000 characters.'; end if;
  perform pg_advisory_xact_lock(hashtext('contact'));   -- one at a time, so the limits hold
  delete from contact_messages where created_at < now() - interval '2 years';
  if (select count(*) from contact_messages where lower(email) = lower(mail) and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'You''ve sent several messages in the last hour. Please wait a while before sending another.';
  end if;
  if (select count(*) from contact_messages where created_at > day) >= 100 or (select count(*) from contact_messages) >= 5000 then
    raise exception 'This form can''t take any more messages just now. Please email us instead.';
  end if;
  insert into contact_messages (name, email, topic, body)
    values (who, mail, coalesce((select t from unnest(contact_topics()) t where t = about), ''), said) returning * into made;
  send := not emails_used_up() and (select count(*) from email_log where kind = 'contact' and created_at > day) < (select greatest(emails_a_day / 4, 1) from app_settings);
  -- It has no team, and nobody is logged in, so both are blank IDs.
  if send then
    insert into email_log (team_id, sender, email, kind)
      values ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000000', 'support', 'contact');
  end if;
  return jsonb_build_object('id', made.id, 'name', made.name, 'email', made.email, 'topic', made.topic, 'body', made.body, 'send', send);
end $$;
create function public.admin_messages(show_done boolean, page int) returns table (id uuid, name text, email text, topic text, body text,
  emailed boolean, done_at timestamptz, created_at timestamptz, total bigint, waiting bigint)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  perform must_be_admin();
  return query select c.id, c.name, c.email, c.topic, c.body, c.emailed, c.done_at, c.created_at, count(*) over (),
      (select count(*) from contact_messages w where w.done_at is null and w.created_at > now() - interval '2 years')
    from contact_messages c where (show_done or c.done_at is null) and c.created_at > now() - interval '2 years'
    order by c.created_at desc, c.id limit 50 offset 50 * greatest(coalesce(page, 0), 0);
end $$;
-- The record of what admins do is kept for longer than messages, so it never says who one was from.
create function public.admin_message_done(message uuid, done boolean) returns void
language plpgsql security definer set search_path = public as $$
declare sent timestamptz;
begin
  perform must_be_admin();
  update contact_messages c set done_at = case when done then now() end where c.id = message returning c.created_at into sent;
  if not found then raise exception 'That message has already been deleted.'; end if;
  perform log_admin(case when done then 'Marked a message as dealt with' else 'Reopened a message' end, 'Sent ' || to_char(sent at time zone 'Europe/London', 'FMDD Mon YYYY, HH24:MI'), '');
end $$;
create function public.admin_delete_message(message uuid) returns void
language plpgsql security definer set search_path = public as $$
declare sent timestamptz;
begin
  perform must_be_admin();
  delete from contact_messages c where c.id = message returning c.created_at into sent;
  if not found then raise exception 'That message has already been deleted.'; end if;
  perform log_admin('Deleted a message', 'Sent ' || to_char(sent at time zone 'Europe/London', 'FMDD Mon YYYY, HH24:MI'), '');
end $$;
-- Changes the choices, in order. Blank lines and repeats are left out. Returns what was saved.
create function public.admin_set_topics(topics text[]) returns text[]
language plpgsql security definer set search_path = public as $$
declare list text[];
begin
  perform must_be_admin();
  select array_agg(x.t order by x.n) into list from (
    select distinct on (lower(c.t)) c.t, c.n from (
      select trim(regexp_replace(w, '[[:space:][:cntrl:]]+', ' ', 'g')) as t, n from unnest(topics) with ordinality u(w, n)) c
     where c.t <> '' order by lower(c.t), c.n) x;
  if list is null then raise exception 'Keep at least one choice.'; end if;
  if cardinality(list) > 20 then raise exception 'You can have up to 20 choices.'; end if;
  if exists (select 1 from unnest(list) t where char_length(t) > 60) then raise exception 'Each choice can be up to 60 characters.'; end if;
  update app_settings set contact_topics = list where contact_topics is distinct from list;
  if found then perform log_admin('Changed the contact page''s choices', array_to_string(list, ', '), ''); end if;
  return list;
end $$;

-- --------------------------------------------------------------- privileges
-- People may only set the columns listed here. Numbers, owners, teams and
-- timestamps are always set by the database.
revoke all on public.app_settings, public.plans, public.teams, public.team_members, public.team_invites,
  public.subscriptions, public.boards, public.tickets, public.ticket_comments, public.ticket_steps, public.ticket_attachments, public.private_files, public.ticket_history, public.labels, public.board_columns, public.expected_people, public.notifications, public.email_log,
  public.comment_reactions, public.ticket_followers, public.ticket_covers, public.saved_filters,
  public.slack_connections, public.slack_codes, public.slack_messages, public.board_emails, public.emailed_tickets,
  public.site_admins, public.banned_people, public.admin_log, public.error_reports, public.error_people, public.contact_messages from anon, authenticated;
grant select (id, seats, boards, price_pence, storage_mb) on public.plans to authenticated;
grant select on public.teams, public.team_members, public.team_invites, public.subscriptions to authenticated;
grant select on public.boards to authenticated;
grant select, delete on public.tickets to authenticated;
grant insert (name, colour, code, private_to) on public.boards to authenticated;
grant update (name, colour, code, column_order) on public.boards to authenticated;
grant insert (board_id, title, description, status, priority, assignee, assignee_id, start_date, due_date, label_ids, column_id, epic, colour, parent_id) on public.tickets to authenticated;
grant update (title, description, status, priority, assignee, assignee_id, start_date, due_date, archived, label_ids, column_id, epic, colour, parent_id, rank) on public.tickets to authenticated;
grant select, delete on public.ticket_comments to authenticated;
grant insert (ticket_id, body, mentions) on public.ticket_comments to authenticated;
grant update (body, mentions) on public.ticket_comments to authenticated;
grant select on public.ticket_history to authenticated;
grant select, delete on public.ticket_steps to authenticated;
grant insert (ticket_id, body) on public.ticket_steps to authenticated;
grant update (body, done) on public.ticket_steps to authenticated;
grant select, delete on public.ticket_attachments to authenticated;
grant insert (ticket_id, name, size, preview) on public.ticket_attachments to authenticated;
grant select, delete on public.comment_reactions, public.ticket_followers, public.saved_filters to authenticated;
grant insert (comment_id, emoji) on public.comment_reactions to authenticated;
grant insert (ticket_id) on public.ticket_followers to authenticated;
grant insert (name, words, priority, person, label_id, epic_id, no_epic) on public.saved_filters to authenticated;
grant select on public.ticket_covers to authenticated;
grant select, delete on public.labels to authenticated;
grant insert (board_id, name, colour) on public.labels to authenticated;
grant update (name, colour) on public.labels to authenticated;
grant select, insert, update, delete on public.labels to service_role;
grant select, delete on public.board_columns to authenticated;
grant insert (board_id, name, status, colour) on public.board_columns to authenticated;
grant update (name, status, colour) on public.board_columns to authenticated;
grant select, insert, update, delete on public.board_columns to service_role;
grant select on public.expected_people to authenticated;
grant select, insert, update, delete on public.expected_people to service_role;
-- Supabase lets signed-in people run new functions by default, so take that away
-- first. team_plan() stays private: it would answer for any team.
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.my_team(), public.my_teams(), public.is_stray(text), public.board_team(uuid), public.decline_invite(uuid), public.is_owner(), public.can_edit_board(uuid), public.can_add_board(),
  public.my_access(), public.my_boards(), public.my_invites(),
  public.create_team(text, text), public.rename_team(text), public.add_invite(text), public.cancel_invite(uuid),
  public.accept_invite(uuid, text), public.remove_member(uuid), public.leave_team(),
  public.save_profile(text, text, text, boolean), public.make_owner(uuid),
  public.my_storage(), public.finish_attachment(uuid), public.stray_files(), public.can_store_file(text) to authenticated;
grant execute on function public.set_cover(uuid, text), public.clear_cover(uuid) to authenticated;
grant execute on function public.search_tickets(text) to authenticated;
grant execute on function public.import_tickets(uuid, jsonb), public.link_tickets(uuid, jsonb), public.import_comments(uuid, text, jsonb), public.duplicate_ticket(uuid), public.arrange_tickets(uuid, uuid[], double precision[]) to authenticated;
grant execute on function public.expect_people(text[]), public.expect_at(uuid, text), public.forget_person(uuid) to authenticated;
grant execute on function public.hidden_boards(), public.delete_board(uuid), public.my_bin(), public.restore_board(uuid), public.purge_board(uuid), public.share_board(uuid), public.hidden_file(text) to authenticated;
grant execute on function public.my_slack(), public.set_slack(boolean, boolean, boolean, boolean), public.disconnect_slack() to authenticated;
grant execute on function public.board_email(uuid), public.set_board_email(uuid, boolean, boolean, boolean) to authenticated;
-- Each admin_ function checks for itself that the caller is an admin.
grant execute on function public.my_admin(), public.admin_teams(text, int), public.admin_team(uuid), public.admin_suspend(uuid, boolean, text),
  public.admin_ban(uuid, boolean, text), public.admin_set_plan(uuid, text, text),
  public.admin_errors(), public.admin_fix_error(uuid, boolean), public.admin_activity(), public.admin_numbers() to authenticated;
grant execute on function public.admin_messages(boolean, int), public.admin_message_done(uuid, boolean), public.admin_delete_message(uuid), public.admin_set_topics(text[]) to authenticated;
grant execute on function public.report_error(text, text, text, text) to anon, authenticated;
grant execute on function public.contact_topics() to anon, authenticated;
-- The server functions' role. Newer Supabase projects don't give it the tables by themselves.
grant select, insert, update, delete on all tables in schema public to service_role;
grant execute on function public.new_slack_code(uuid, uuid), public.use_slack_code(uuid, text), public.save_slack(uuid, text, text, text, text), public.test_slack(uuid),
  public.claim_slack(uuid[]), public.retry_slack(uuid, text, uuid[], int), public.stop_slack(uuid, text, text) to service_role;  -- server code only
grant execute on function public.claim_reminders(timestamptz), public.release_reminders(uuid[]) to service_role;  -- server code only
grant execute on function public.save_contact(text, text, text, text) to service_role;  -- server code only
grant execute on function public.email_ticket(text, text, text, boolean, text, text, text, jsonb), public.finish_email_files(uuid, text[]) to service_role;  -- server code only
grant execute on function public.release_files(uuid), public.set_free_plan(uuid, uuid, text, text), public.note_admin(uuid, text, text, text) to service_role;  -- server code only

-- ------------------------------------------------------------- file storage
-- The private place the files are kept. 10 MB each. Only pictures keep their type:
-- everything else is stored as plain data, so a browser never opens it as a page.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('attachments', 'attachments', false, 10485760, array['image/png', 'image/jpeg', 'image/gif', 'image/webp', 'application/octet-stream']);
create policy "team reads its files" on storage.objects
  for select to authenticated
  using (bucket_id = 'attachments' and split_part(name, '/', 1) in (select public.my_teams()::text) and not public.hidden_file(name));
create policy "team adds files" on storage.objects
  for insert to authenticated with check (bucket_id = 'attachments' and public.can_store_file(name));
create policy "team clears away stray files" on storage.objects
  for delete to authenticated
  using (bucket_id = 'attachments' and public.is_stray(name));
