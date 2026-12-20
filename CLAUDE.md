# Kanbarn

Kanban ticket app. Plain HTML/CSS/JS website in `public/` (no build step), Supabase for logins and data, teams that share boards, and yearly Stripe plans priced by team size (free, £1.99, £4.99, £9.99, £14.99). Read `README.md` for setup and deployment.

## Layout
- `public/` the website: `index.html`, `style.css`, `app.js` (all logic), `config.js` (Supabase URL and public anon key), `_headers` (security headers incl. a strict CSP).
- `public/admin.html`, `admin.js`, `admin.css` the site admin page, separate from the app. `public/report.js` sends error reports and `public/human.js` runs Cloudflare Turnstile, for both pages.
- `public/privacy.html`, `terms.html` the legal pages: plain HTML, not yet checked by a professional. Anything new that's stored, kept for a different time or sent to another company must be added to the privacy policy.
- `public/vendor/supabase.js` the Supabase library, version 2.45.4, copied unchanged from npm (`@supabase/supabase-js`, `dist/umd/supabase.js`). Never edit it. To update it, replace the file, change the version here and the SHA-256 in `tests/browser/library.py`, and run both browser tests.
- `supabase/schema.sql` the full database for a new project. `supabase/migrations/` upgrades existing projects (`001_boards.sql`, `002_teams.sql`, `003_profiles.sql`, `004_board_colours.sql`, `005_teamwork.sql`, `006_archive.sql`, `007_attachments.sql`, `008_previews.sql`, `009_lighter_updates.sql`, `010_bin.sql`, `011_email_limits.sql`, `012_admin.sql`, `013_manage_accounts.sql`, `014_server_access.sql`, in order). Any schema change needs BOTH a new migration file and the same change in `schema.sql`.
- `supabase/functions/` Deno edge functions: `invite-member`, `create-checkout`, `billing-portal`, `list-invoices`, `notify`, `stripe-webhook` (deploy with `--no-verify-jwt`), `delete-account`, `admin-account`. `_shared/accounts.ts` deletes accounts for both of the last two.
- `tests/` database and browser tests (see below).

## Rules to keep
- The database enforces everything: row level security per team (`my_team()`), ticket numbers per board (trigger), and plan limits from the `plans` table (`team_plan()`, `can_edit_board()`, `can_add_board()`). Never rely on the website for security.
- One team per person. The website can't write to `teams`, `team_members` or `team_invites`; use the functions in `schema.sql` (`create_team`, `add_invite`, `accept_invite`, `make_owner`...). New functions need their own `grant execute`, because `schema.sql` revokes Supabase's default one. A new table needs a grant to `service_role` too, or every server function that uses it fails: newer Supabase projects don't give one.
- Only the Stripe webhook records a plan or payment status in `subscriptions` (`create-checkout` only adds the customer ID). Never put the Stripe secret key or Supabase service role key in `public/` or commit them.
- A team must never pay twice. `create-checkout` creates the payment page, then closes the others (`closeCheckouts()`), then asks Stripe for live subscriptions (`liveSubscriptions()`): keep that order. The webhook's `undoDuplicate()` refunds and ends a second subscription, and only touches ones with our `team_id` that are under 7 days old. Don't trust `subscriptions` alone before taking money, as it lags behind Stripe.
- Site admins are rows in `site_admins`, added only with SQL. Every `admin_` function must start with `perform must_be_admin()`, which also needs the second sign-in step (`aal2`). Admins never see board names, tickets, comments or files. Anything an admin changes must call `log_admin()`.
- What admins do to people: `admin_ban()` and `admin_set_plan()` in SQL, and the `admin-account` function for anything needing Stripe or the service role key (deleting, and plan changes for a paying team). That function must check `my_admin()` says `verified` first. Admins never write to `subscriptions`: `teams.free_plan` is a free-for-life plan, and `team_plan()` uses it before any subscription.
- Banned people are rows in `banned_people`. `my_team()` and `is_owner()` stop counting them at once, and `getUser()` refuses them in the functions, as a sign-in can outlast a ban. A new security-definer function that doesn't use either needs `banned()`.
- Suspended teams: the `a_stop_if_suspended` triggers refuse changes on every team table. A new team table needs one too. `can_edit_board()` and `can_add_board()` also return false.
- Error reports must never hold what people typed. `report.js` sends only the message, place, page and browser, and `clean_report()` removes quoted text, emails and IDs.
- The CSP in `public/_headers` only allows scripts from the site itself and `challenges.cloudflare.com` (Turnstile, which also needs `frame-src`), and connections to `*.supabase.co` (https, and wss for live updates). Update it if you add a script host or API.
- Turnstile: any call to `signInWithPassword`, `signUp`, `resetPasswordForEmail`, `signInWithOtp` or `resend` needs a `captchaToken` from `Human.token()`, a new one each time, or Supabase refuses it. Calls made with the service role key don't. An empty `TURNSTILE_SITE_KEY` turns it off, so Supabase's setting must go off first. Load Cloudflare's script only from its own address, and only for people who are signed out.
- Build all DOM text with `textContent` (the `el()` helper), never `innerHTML` with user data.
- UI: plain, traditional kanban. White and grey surfaces, dark slate (`--primary`) for buttons and selections, green (`--green`) only as a small accent (logo, Done, drop target). The owner asked for green not to be the main colour. System fonts, light and dark themes, works at 390px wide. Priority always has a written label. On phones (600px and under) `app.js` puts In progress first and swaps the arrows for worded buttons. UK English, plain wording.
- A ticket's person is `assignee_id`. `assignee` is only their name, filled in by the database and kept after they leave: show names with `nameOf(t)`.
- Archived tickets (`tickets.archived`) are always done: `tickets_before_write()` clears the flag if the status changes. Board queries must ask for `archived = false`, and `my_boards()` counts archived ones separately.
- Deleted boards go to a bin for 30 days: `delete_board()` sets `boards.deleted_at`, and `stray_files()` removes them once the time is up. Row level security hides them and their tickets, comments and attachments, but functions that are `security definer` skip it, so they must leave out `deleted_at is not null` themselves.
- Attachments: a `ticket_attachments` row comes first (its trigger checks the limits), then the file goes to the private `attachments` bucket at `<team id>/<attachment id>`, then `finish_attachment()` records the real size and marks it ready. Only show rows where `ready` is true. `storage_used()` counts the files really stored, so a false size gains nothing. SQL can't delete stored files: after deleting anything that may have files, call `clearStrays()`. The bucket only accepts four picture types and `application/octet-stream`; never add HTML or SVG. There is no update policy on `storage.objects`, on purpose.
- Picture previews are small data URLs in `ticket_attachments.preview`, made by `shrink()` before the upload. Never show the stored file itself in a list: it can be 10 MB.
- Never lose typing: the ticket form closes only once the database has the change (`saveTicket()`, using `attempt()`), and `leaveTicket()` asks before discarding. Use `serial()` for changes with no form.
- `render()` rebuilds the board, so `focusSpot()` puts the keyboard back. Buttons on cards need a `data-act`.
- The Supabase library reports one sign-in several times. `inAs` makes sure the app opens once.
- Supabase returns at most 1,000 rows: use `allRows()` for any list that could be longer, in an order that never ties. The test stand-in has the same limit.
- Notification emails: triggers call `queue_email()`, which adds rows to `notifications` (closed to the website), and the `notify` function sends them through Resend. Never let the website choose who is emailed or what it says. Anything new that sends an email must be limited and counted with `log_email()`. `email_log` has no foreign keys on purpose, so deleting things can't reset a count.
- Live updates: `mark_changed()` touches `teams.changed_at` (and `people_at` for people), the only table in Realtime. `refresh()` in `app.js` then refetches, waiting while a dialog is open, a drag is under way, something is saving or the tab is hidden. On a board, `catchUp()` asks only for tickets whose `updated_at` is newer than `seenAt`, and compares totals with `my_boards()` to spot deletions. So anything shown on a card must move its ticket's `updated_at` when it changes (see `attachments_touch_ticket()`). People are refetched only when `people_at` changes. A new team table needs the trigger too.
- The footer (`#site-foot`) is one element on every view of `index.html`, filled from `config.js` by `footerLinks()`. `privacy.html` and `terms.html` have no script, so they hold their own copy: change all three together.
- Kanbarn is free for now, with optional donations (`DONATE_URL`, hidden while empty). Payments stay off (`billing_enabled`), which gives every team the largest plan. Don't remove the Stripe code.
- The owner is `access.owner_id`, not the first member.
- People's name, colour, picture and email setting live in `team_members` and are set only through `save_profile()`. Pictures are small data URLs (the CSP allows `img-src data:`), shrunk by `shrink()` in `app.js`. The eight colour names are shared with `boards.colour` and listed in both database checks, `COLOURS` in `app.js` and the `.p-*` classes: change them all together.
- Routes use the hash: `#/` homepage, `#/b/<board-uuid>` a board, `#/b/<board-uuid>/<ticket number>` opens that ticket on it, `#/mine` My tickets, `#/account/<profile|team|plan|data>` the account settings tabs (team tools and invoices are for the owner only).

## Tests
- Browser (needs `pip install playwright` and `playwright install chromium`): `python3 tests/browser/e2e.py`. It serves `public/` with a stand-in for Supabase (`fake-supabase.js`) and prints PASS/FAIL lines. If you change the data calls in `app.js`, update the stand-in too.
- Real library (same needs): `python3 tests/browser/library.py`. It signs in with the file in `public/vendor`, with the CSP on and other websites blocked. It also tests Turnstile, with a stand-in for Cloudflare's script.
- Admin page, error reports and suspension (same needs): `python3 tests/browser/admin.py`.
- Database (needs a local Postgres 14+): load `tests/db/mock_supabase.sql` (fake `auth` schema and roles), then `supabase/schema.sql`, then run `tests/db/security.sql` with `psql -t -A -f`. Every line should say PASS. The roles `anon`, `authenticated` and `service_role` must exist first.

- Payments (needs Deno): `deno run -A tests/functions/payments.ts`. It runs the real payment functions against stand-ins for Stripe and Supabase. Run it after any change to `create-checkout`, `stripe-webhook`, `delete-account`, `admin-account` or `_shared`, and add any new Stripe call to its stand-in.

## Not yet tested against real services
`notify`, `billing-portal` and `list-invoices` have only been type-checked, and the other Stripe functions only run against stand-ins. (The owner tried live updates, attachments and the bin on the real project on 2026-12-19, and they worked.) Test the Stripe functions in Stripe test mode before charging anyone.

## Next
Phone apps (Capacitor wrapper plus Apple/Google in-app purchase), paid terms, labels.

## Background
See `HANDOFF.md` for what was built so far, what is untested, and decisions made.
