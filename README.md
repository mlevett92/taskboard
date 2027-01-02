# Kanbarn

A kanban ticket board for teams. Someone signs up by creating a team, then invites people to it by email. Everyone in a team shares its boards.

| Plan | Accounts | Boards | Attachments | Price for the team |
|---|---|---|---|---|
| Free | 1 | 1 | 50 MB | £0 |
| `team2` | up to 2 | up to 50 | 500 MB | £1.99 a year |
| `team8` | up to 8 | up to 50 | 2 GB | £4.99 a year |
| `team15` | up to 15 | up to 50 | 5 GB | £9.99 a year |
| `team20` | up to 20 | up to 50 | 10 GB | £14.99 a year |

While payments are switched off, every team has the largest plan for free, but with 100 MB for attachments.

- `public/` is the website (plain HTML, CSS and JavaScript, no build step).
- `supabase/schema.sql` creates the database and its security rules (new projects).
- `supabase/migrations/` upgrades an existing project: `001_boards.sql` from the one-board version, `002_teams.sql` from one account per person to teams, `003_profiles.sql` adds people's colours and pictures, `004_board_colours.sql` adds a colour for each board, `005_teamwork.sql` adds due dates, comments, notification emails, name changes, team handover and live updates, `006_archive.sql` adds archiving of finished tickets, `007_attachments.sql` adds files on tickets, `008_previews.sql` adds small picture previews, `009_lighter_updates.sql` lets open pages fetch only what changed, `010_bin.sql` adds the bin for deleted boards, `011_email_limits.sql` limits invitations and emails, `012_admin.sql` adds the admin page, suspending teams and error reports, `013_manage_accounts.sql` adds banning people and free-for-life plans, `014_server_access.sql` lets the server functions use the tables on newer Supabase projects, `015_storage_limit.sql` gives each team 100 MB for files while payments are off, and `016_labels.sql` adds labels. `024_slack.sql` adds updates to Slack, and `025_ticket_extras.sql` adds editing comments, ticket history, duplicating and due date reminders.
- `supabase/functions/` holds the small server programs for invitations, notification emails, Slack, payments and account deletion.

Costs while testing: £0. Payments stay switched off until you turn them on (Part 4).

---

## Part 1. Database and logins (Supabase, free)

1. Create an account at supabase.com and make a **New project**. Pick the London region. Save the database password somewhere safe.
2. Open **SQL Editor**, paste in the whole of `supabase/schema.sql` and press **Run**.
   **Already ran the earlier version?** Run only the files in `supabase/migrations/` you haven't run yet, in number order, instead. Back up first (see Backups).
   - `001_boards.sql` gives each existing person one board called "My board" holding their tickets.
   - `002_teams.sql` makes each person who has boards the owner of a team called "My team" holding them. They can rename it on the Account page. Ticket numbers are kept in both. Run it just before you put the new website online: the old website and the new database don't work together, or the other way round.
   - `003_profiles.sql` gives everyone a colour and room for a picture. Run it before putting the new website online too.
   - `004_board_colours.sql` lets each board have a colour. Existing boards start grey.
   - `005_teamwork.sql` adds due dates, comments, notification emails, changing your name, handing over a team and live updates. It links each ticket to the person whose name is on it. Names nobody in the team has are kept as they are. Run it just before putting the new website online.
   - `006_archive.sql` lets finished tickets be archived. Nothing is archived until someone asks. Run it before putting the new website online too: boards don't load without it.
   - `007_attachments.sql` adds attachments and the private storage they're kept in. Run it before putting the new website online as well, for the same reason. If `delete-account` is already deployed, deploy it again afterwards: it now deletes a team's files too.
   - `008_previews.sql` stores a tiny preview with each picture. Run it before putting the new website online: attachments don't load without it. Pictures added earlier show their file type instead.
   - `009_lighter_updates.sql` makes live updates much smaller. The website works without it, but downloads people's pictures after every change, and file counts on other people's boards can be out of date until they reload.
   - `010_bin.sql` adds the bin. Boards can't be deleted until it has been run.
   - `011_email_limits.sql` limits how many invitations and emails can be sent. Deploy `invite-member` again too if you had already deployed it.
   - `012_admin.sql` is needed for the admin page and error reports. Then follow "The admin page" below. Deploy `create-checkout` again if you had already deployed it.
   - `015_storage_limit.sql` cuts file storage from 10 GB to 100 MB a team while payments are off. The website works without it.
   - `022_limits.sql` limits how much a team can store and how many emails everyone together can send. The website works with or without it.
   - `023_mentions.sql` lets people mention a team-mate with `@` in a comment, which emails them. Deploy `notify` first, then run it, then put the new website online.
   - `035_small_things.sql` adds start dates, cover pictures, reactions, following a ticket, saved filters and when each ticket last moved. Deploy `notify` first, then run it, then put the new website online: the old website works with it, but the new one can't show boards without it.
   - `034_epics.sql` adds epics and sub-tasks. Run it before you put the new website online: the old website works with it, but the new one can't show boards without it. Nothing you already have changes.
   - `039_ticket_order.sql` lets people put tickets in any order within a column. Run it before you put the new website online: the old website works with it.
   - `038_emailed_by.sql` shows who emailed a ticket as a note on it. Run it before you put the new website online: the old website works with it.
   - `037_email_tickets.sql` lets emails become tickets. Run it before you put the new website online: the old website works with it. Then follow "Tickets by email" below.
   - `036_board_codes.sql` gives every board a ticket code from its name, so `TKT-012` on Board Portal becomes `BP-12`. Numbers and links stay the same. Run it before you put the new website online (the old website works with it, but the new one can't save a board's settings without it), then deploy `notify` and `remind` again.
   - `033_import_comments.sql` lets an import from Trello or Jira bring comments. Run it before you put the new website online: without it, comments don't load.
   - `032_trello.sql` lets an import from Trello bring checklists. Run it before you put the new website online: without it, tickets arrive without them.
   - `031_contact.sql` is needed for the contact page. Run it, then set up and deploy `contact` (step 8 below), then put the new website online.
   - `030_more_emails.sql` emails whoever added a ticket when someone else finishes it, and a team's owner when someone joins. Deploy `notify` first, then run it. The new website can go before or after.
   - `029_numbers.sql` adds the Numbers tab on the admin page. Only that tab needs it, so it can go before or after the new website.
   - `028_search.sql` adds searching every board at once. Run it before you put the new website online: the old website works with it, but the new one's Search page doesn't work without it.
   - `027_private_boards.sql` adds private boards. Run it before you put the new website online: the old website works with it, but the new one can't make a private board without it. Boards you already have stay shared.
   - `026_simple_columns.sql` makes every column work the same way, with a colour you choose. Run it just before you put the new website online: the new one can't show boards without it, and the old one lists the four usual columns twice once it has been run.
   - `025_ticket_extras.sql` adds editing comments, ticket history, duplicating and due date reminders. Run it before you put the new website online: without it, comments don't load. Then set up reminders (step 8).
   - `024_slack.sql` lets a team's owner connect a Slack channel. Deploy `notify` and `slack-connect` first (step 9), then run it, then put the new website online. `notify` works without it.
   - `021_several_teams.sql` lets one account be in several teams. Run it first, then deploy `invite-member`, `notify`, `delete-account`, `admin-account` and `delete-team` (and the payment functions, if you use them), and put the new website online last.
   - `020_column_order.sql` lets columns be put in any order. Run it before you put the new website online: without it, boards don't show their extra columns or live updates.
   - `019_columns.sql` adds extra columns, and people from Jira to invite. Run it before you put the new website online: without it, live updates and board columns don't work.
   - `018_import.sql` adds importing from Jira. Run it before you put the new website online: without it, importing doesn't work.
   - `017_checklists.sql` adds checklists. Run it before you put the new website online: without it, checklists and downloads don't work.
   - `016_labels.sql` adds labels. Run it before you put the new website online: without it, boards won't load.
   - `014_server_access.sql` is needed for every server function: invitations, notification emails, payments and deleting accounts. Nothing needs deploying again after it.
   - `013_manage_accounts.sql` is needed for the three-dot menus on the admin page. Run it before deploying any function: they all check for banned people now. Deploy `admin-account`, and deploy again any you had already deployed.
3. Open **Project Settings > API Keys**. Copy the **publishable** key (it starts `sb_publishable_`) and the **Project URL** into `public/config.js`. Check there's a **secret** key too, called `default`: the server functions get it from Supabase by themselves, so never copy it anywhere.
   The anon key is meant to be public. The database rules in step 2 are what keep each team's tickets private.
4. Open **Authentication > Sign In / Providers > Email** and set the minimum password length to **8**. Keep "Confirm email" switched on.
5. Open **Authentication > URL Configuration**. Set **Site URL** to your website address (for example `https://tickets.example.com`) and add the same address under **Redirect URLs**. For local testing also add `http://localhost:8000`.
6. Before real people sign up, set up email sending. Supabase's built-in sender allows only **2 emails an hour for the whole project**. Create a free Resend account, verify your domain, then go to **Authentication > SMTP Settings** in Supabase and enter Resend's SMTP details. Invitations use this too.

   Then open **Authentication > Emails > Templates** and replace the message in four of them with the files in `supabase/emails/`. They're made for `https://kanbarn.com`: for another address, first run `deno run -A supabase/emails/build.ts https://tickets.example.com` (needs Deno). The logo in them comes from your website, so put that online first. **Links in emails don't work until this is done:** the site ignores Supabase's usual ones, which carry the whole login in the address.

   | Template in Supabase | File |
   |---|---|
   | Confirm sign up | `confirm.html` |
   | Invite user | `invite.html` |
   | Magic link or OTP | `login.html` (also sent when someone who has an account is invited) |
   | Reset password | `reset.html` |

   In Resend, keep click tracking off for your domain, as it changes the links.
7. Set up invitations. Install the Supabase command line tool, then run these inside this folder. `SITE_URL` is your website address, the same as in step 5:

   ```
   supabase login
   supabase link --project-ref YOUR-PROJECT-ID
   supabase secrets set SITE_URL=https://tickets.example.com
   supabase functions deploy invite-member
   supabase functions deploy delete-account
   supabase functions deploy delete-team
   supabase functions deploy admin-account
   ```

   You can change the wording in **Authentication > Emails > Invite user**, but keep the link as it is. `{{ .Data.invited_to }}` is the team's name. The link in the email stops working after the time set in Supabase (a day by default), but the invitation itself lasts 14 days. After the link ends, the person can use **Forgot password** with that address, or the owner can press **Send again**.
8. Set up notification emails (optional: without this, everything else works and no notification emails are sent). In Resend, create an **API key** that can only send email. Then run these, using an address on the domain you verified in step 6:

   ```
   supabase secrets set RESEND_API_KEY=re_xxx
   supabase secrets set NOTIFY_FROM="Kanbarn <tickets@example.com>"
   supabase functions deploy notify
   ```

   For due date reminders, deploy one more function, then paste `supabase/reminders.sql` into the SQL Editor and run it (change the address in it first if this isn't the original project). That starts a timer in your database, which calls the function each morning:

   ```
   supabase functions deploy remind --no-verify-jwt
   ```

   For the contact page, first run `031_contact.sql` if your database is older than it. In Cloudflare, open **Turnstile**, choose your widget and copy its **Secret key** (the one you gave Supabase in "Keep bots out" below). Then:

   ```
   supabase secrets set TURNSTILE_SECRET_KEY=xxx
   supabase functions deploy contact --no-verify-jwt
   ```

   Messages are emailed to `support@` at your website's address, and replying answers the person who wrote. To use another address, set `SUPPORT_EMAIL` the same way, and change it in `public/config.js`, `public/contact.html` and the legal pages.

   Keep the API key out of `public/`. These emails count towards Resend's daily limit. Emails that were waiting for less than a day when you set this up are sent the next time someone in that team assigns a ticket or comments.

   **Tickets by email** (optional) needs your domain on Cloudflare. It uses one address, such as `board@example.com`, and each board's own goes after a plus.

   1. Run `037_email_tickets.sql` and `038_emailed_by.sql` if your database is older than them.
   2. Make a long password with your password manager, using only letters and numbers. Save it, then give it to Supabase and deploy the function:

      ```
      supabase secrets set EMAIL_IN_SECRET=xxx
      supabase functions deploy email-in --no-verify-jwt
      ```

   3. In Cloudflare, open **Workers & Pages** and create a Worker from the "Hello World" starter, called `email-to-board`. Choose **Edit code**, replace everything with `cloudflare/email-worker.js` and deploy it.
   4. In that Worker's settings, add two variables: `FUNCTION_URL`, which is `https://YOUR-PROJECT.supabase.co/functions/v1/email-in`, and `EMAIL_IN_SECRET`, as a **Secret**, with the same password.
   5. Open your domain's **Email Routing**. Check in its settings that subaddressing (addresses with a plus) is on. Then create a routing rule for `board`, with the action **Send to a Worker**, and choose `email-to-board`. Leave your other rules as they are.
   6. Put that address in `TICKETS_EMAIL` in `public/config.js` and put the website online. While it's empty, the website doesn't mention emails to boards.
   7. On a board, open **Board settings > Tickets by email**, turn it on and send it an email from your login address. If nothing arrives, that window says why the last one was turned away.

9. Set up Slack (optional: without this, everything else works, and **Add to Slack** says it isn't set up). It's free.

   1. At api.slack.com/apps choose **Create New App**, then the option to use a manifest, and paste this with your own website address, ending in `/`:

      ```yaml
      display_information:
        name: Kanbarn
        description: Posts updates from your Kanbarn boards to a Slack channel.
        background_color: "#2f3b4a"
      features:
        bot_user:
          display_name: Kanbarn
          always_online: false
      oauth_config:
        redirect_urls:
          - https://tickets.example.com/
        scopes:
          bot:
            - incoming-webhook
      settings:
        org_deploy_enabled: false
        socket_mode_enabled: false
        token_rotation_enabled: false
      ```
   2. Open **Incoming Webhooks** and switch it on. The manifest can't do that.
   3. Copy the **Client ID** and **Client Secret** from the app's settings into Supabase, under **Edge Functions > Secrets**, as `SLACK_CLIENT_ID` and `SLACK_CLIENT_SECRET`. Keep the secret out of `public/`.
   4. Deploy the functions:

      ```
      supabase functions deploy slack-connect
      supabase functions deploy notify
      ```
   5. Try it from the **Team** tab with your own workspace. Then open **Manage Distribution** in the Slack app and turn on public distribution, or nobody else's workspace can connect.

   If you change your website address, change it in the Slack app too.

   **Attachments need no setup.** `schema.sql` (or `007_attachments.sql`) creates a private bucket called `attachments`, which you can see under **Storage** in Supabase. Leave it private.

## Part 2. Put the website online (Cloudflare Pages, free)

Easiest route: in the Cloudflare dashboard go to **Workers & Pages > Create > Pages > Upload assets**, name the project and upload the contents of the `public` folder.

Or from a terminal inside this folder: `npx wrangler pages deploy public --project-name kanbarn`

Then **Custom domains > Set up a domain** to use your own address. Update the Site URL in Supabase (Part 1, step 5) to match.

The file `public/_headers` adds security headers. It only allows scripts from the site itself and from Cloudflare Turnstile, and connections to your own Supabase project. **Put your project's address in it, in both places (`https://` and `wss://`), the same as in `config.js`, or nobody can log in.** It also tells browsers to use only `https` for your address for a year. The Supabase library is included in `public/vendor`.

**Keep bots out (Cloudflare Turnstile, free).** It checks that a person is there before they sign in, sign up or reset a password. Do these in order, as nobody can sign in if step 3 comes before step 2:

1. In Cloudflare, open **Turnstile** and add a widget for your domain and `localhost`, in **Managed** mode.
2. Put its **Site key** in `public/config.js` as `TURNSTILE_SITE_KEY`, and put the website online.
3. In Supabase, open **Authentication**, find the bot and abuse protection settings, turn on CAPTCHA protection, choose **Turnstile** and paste in the **Secret key**. Never put that key in `public/`.

To turn it off, switch it off in Supabase first, then empty `TURNSTILE_SITE_KEY`.

To try it on your own computer first: `cd public && python3 -m http.server 8000`, then open http://localhost:8000.

## The admin page

`admin.html` is for the people who run the website. It lists every team, totals for sign-ups and how many teams keep using it, the errors people ran into, and what admins have changed. Nobody can become an admin from the website. To add one, they first create a normal account, then you run this in Supabase **SQL Editor** with their email address:

```sql
insert into site_admins (user_id) select id from auth.users where email = 'you@example.com';
```

It should say one row was added. **Then open `/admin.html`, sign in and set up an authenticator app straight away.** Until that's done, someone with that password could set up their own.

- To remove an admin: `delete from site_admins where user_id = (select id from auth.users where email = 'you@example.com');`
- If an admin loses their phone: `delete from auth.mfa_factors where user_id = (select id from auth.users where email = 'you@example.com');` They set up a new app the next time they open the admin page, so do this only when they're ready to.
- Codes need **Authentication > Multi-Factor** to allow app codes (TOTP) in Supabase. It's on unless you've turned it off.
- Admins can't see board names, tickets, comments or files. The person who owns the Supabase project can still see everything there.
- **Messages** lists what people sent from the contact page, for up to two years. Each one is emailed to you too. Any that weren't, because the day's emails were used up or sending failed, say so. Mark them as dealt with once you've replied, or delete them.
- **Settings** has the choices in the contact page's list, one on each line.
- **Numbers** is totals only, worked out from what's already in the database, so nothing extra is recorded about anyone. "Active 7 days on" means someone in the team changed something at least 7 days after it started. Your own teams and test accounts are counted too, and deleted ones aren't.
- The three dots next to a person have these choices. Each asks for a reason and is listed under **Activity**. Plans belong to teams, so only the owner's menu has the first two.
  - **Make free for life** gives the team a plan of the size you choose, for nothing. If they were paying, their Stripe plan is cancelled at once. To end it, choose **Downgrade plan**.
  - **Downgrade plan** moves a paying team to a smaller size now, or to the free plan when their year ends. It never refunds anything, and never deletes anything.
  - **Ban account** signs the person out and stops them signing in, or signing up again with the same email address. It can be lifted. Their team carries on, so suspend the team to stop all of it. A banned person can't delete their own account, so do it for them if they ask.
  - **Delete account** can't be undone. An owner's whole team goes too, including everyone else's work in it, and its Stripe plan is cancelled without a refund. This needs the `admin-account` function, and so does any plan change for a team that's paying.
- Site admins can't be banned or deleted from the page. Remove them as an admin first.
- A suspended team can read and download its work, but not change it, invite people or choose a plan. Its people can still leave or delete their accounts. A paid plan keeps renewing, so cancel it in Stripe if you don't want to charge them.
- Error reports hold the message, which part of the site it was, the browser, and which signed-in people it affected. Anything in quotation marks, email addresses and IDs are removed. They're deleted 30 days after the error last happened.

## Part 3. Test it free

Create an account and team, add tickets, invite a second email address of yours, sign in as that person on your phone. Payments are off, so everything is free. Get a few real people to try it before you charge anyone.

## Part 4. Turn on the paid plans (Stripe)

Do this only when you are ready to charge.

**In Stripe** (create an account, complete the business verification):

1. **Product catalogue > Add product**: name "Kanbarn", with four prices, each **GBP, recurring, yearly**: **£1.99, £4.99, £9.99 and £14.99**. Copy each **Price ID** (starts `price_`).
2. **Settings > Billing > Customer portal**: switch it on. Allow customers to cancel subscriptions and update payment methods. Leave **switching plans off**: the app does that itself, so it can check the team fits the smaller plan.
3. **Settings > Billing > Subscriptions and emails**: switch on **renewal reminder emails**. The new UK subscription rules (due January 2027) expect clear reminders before renewal.
4. **Developers > API keys**: copy the **Secret key**.

**In Supabase**, open **SQL Editor** and save the four price IDs:

```sql
update plans set stripe_price_id = 'price_xxx' where id = 'team2';   -- £1.99
update plans set stripe_price_id = 'price_xxx' where id = 'team8';   -- £4.99
update plans set stripe_price_id = 'price_xxx' where id = 'team15';  -- £9.99
update plans set stripe_price_id = 'price_xxx' where id = 'team20';  -- £14.99
```

Then in a terminal inside this folder (after Part 1, step 7):

```
supabase secrets set STRIPE_SECRET_KEY=sk_live_xxx

supabase functions deploy create-checkout
supabase functions deploy billing-portal
supabase functions deploy list-invoices
supabase functions deploy stripe-webhook --no-verify-jwt
```

Then back in Stripe: **Developers > Webhooks > Add endpoint**.

- URL: `https://YOUR-PROJECT-ID.supabase.co/functions/v1/stripe-webhook`
- Events: `checkout.session.completed`, `customer.subscription.created`, `customer.subscription.updated`, `customer.subscription.deleted`
- Copy the **Signing secret** (starts `whsec_`) and run:
  `supabase secrets set STRIPE_WEBHOOK_SECRET=whsec_xxx`

In Stripe's billing settings, under failed payments, choose to **cancel the subscription** once all retries have failed. Otherwise an unpaid one can come back to life after the team has bought another.

**To check nobody can pay twice,** in test mode: open the payment page in two tabs. The first should say it has expired when you try to pay on it. Pay on the second, then try to choose a plan again straight away: it should say your team already has one. Your Stripe customer should show one active subscription.

Test first with Stripe's **test mode** keys and card `4242 4242 4242 4242`. Then switch to live keys, and update the secrets and the four price IDs (live ones are different). If you change a price, change `price_pence` in `plans` too: that is what the website shows.

**Switch payments on.** In Supabase **SQL Editor** run:

```sql
update app_settings set billing_enabled = true;
```

From then on, every team without a subscription is on the free plan. If a team has more people or boards than the free plan allows, nothing is deleted: only the owner can make changes, and only on the team's oldest board. Everything else can still be read and downloaded. The same happens when a paid plan ends. To switch payments off again, set `billing_enabled = false`.

## Before you charge anyone

I'm not a lawyer or accountant. Check these with one.

- **Privacy policy and terms.** Drafts are in `public/privacy.html` and `public/terms.html`, linked from `public/config.js`. They cover the free service only, so add prices, renewals, cancelling and refunds before charging, and a business address where the files say `ADDRESS GOES HERE`. Change them whenever the site stores something new or uses another company. The privacy policy should name Supabase, Cloudflare (including Turnstile), Stripe and your email provider, and mention profile pictures, comments, attachments, notification emails, Slack and error reports.
- **ICO registration.** Most UK businesses handling personal data pay the data protection fee (usually £52 a year).
- **VAT and tax.** Sole traders below the VAT threshold don't charge VAT, but check your position. Stripe Tax can add VAT automatically once you need it.
- **UK subscription rules.** The new regime starts in January 2027: clear pre-purchase information, renewal reminders, a renewal cooling-off period and easy online cancellation. The app already shows a summary before payment and links to Stripe's portal for cancelling. Confirm the details and the cooling-off wording with your adviser.
- **Donations.** While payments are off, every team gets the largest plan free. The Ko-fi address is in `DONATE_URL` in `public/config.js` (empty hides it) to show a Donate link in the footer and under Account > Plan. The other public pages have their own copy of the footer, so add the link there too.
- **Support email.** Put an address in `SUPPORT_EMAIL`, and have a plan for refund requests.

## Running costs

| Item | Cost |
|---|---|
| Cloudflare Pages | £0 |
| Supabase free plan | £0 (pauses after a week of inactivity, no automatic backups, 1 GB of attachments across all teams) |
| Supabase Pro | about $25 a month, with daily backups and no pausing. Move to it once people are paying. Includes 100 GB of attachments, then about $0.02 per GB a month. |
| Resend free plan | £0 (100 emails a day) |
| Domain name | about £10 a year |
| Stripe | 1.5% + 20p on standard UK cards, plus 0.7% for Billing |

## Backups

The free Supabase plan backs nothing up. `supabase/backups/backup.yml` does it instead: every night GitHub copies the database, encrypts it, keeps it for 30 days and checks that it can be restored. **Attached files aren't copied**, only their names and sizes. This repository is public, so the backups live in a separate private one.

### Set it up
1. On GitHub, make a new repository called `kanbarn-backups`. Choose **Private**, and tick **Add a README file**.
2. In your password manager, make a new password of 30 letters and numbers, called "Kanbarn backups". **If you lose it, the backups can't be opened.**
3. In Supabase, click **Connect** at the top, choose **Session pooler** and copy the address. It ends `:5432/postgres`. Put your database password in place of `[YOUR-PASSWORD]`. If you don't know it, make a new one in the database settings, with its **Generate a password** button. Use only letters and numbers: `#`, `?`, `/` or `%` in it stops the backup with "failed to parse connection string". Kanbarn itself doesn't use it, so nothing breaks.
4. In `kanbarn-backups`, open **Settings > Secrets and variables > Actions** and add two repository secrets: `DATABASE_URL` (the address from step 3) and `BACKUP_PASSWORD` (the password from step 2).
5. Choose **Add file > Create new file**, name it `.github/workflows/backup.yml`, paste in everything from `supabase/backups/backup.yml`, and commit it.
6. Open **Actions > Back up Kanbarn > Run workflow**. After a few minutes it should have a green tick, and its summary says how many accounts, teams, boards and tickets it restored.

### Check it
Once a month, open **Actions** in `kanbarn-backups`. The latest run should be from last night, with a green tick and sensible numbers. GitHub should also email you when a run fails. Changing the database password stops the backups until you update `DATABASE_URL`.

### Restore one
1. In `kanbarn-backups`, open a run under **Actions** and download the file at the bottom. Unzip it.
2. Make a new, empty Supabase project. Never restore over the real one: the script refuses to.
3. Open Docker, then run `bash supabase/backups/restore.sh` followed by the path of the file ending `.enc`. It asks for the backup password and the new project's **Session pooler** address.
4. To use that project for real, set up what a backup doesn't hold: the login settings and emails, the server functions and their secrets, `supabase/reminders.sql`, and the address and key in `public/config.js` and `public/_headers`. People have to log in again, and attached files will be missing.
5. Delete again any account or team that was deleted after the backup was made.

## How it works

- After signing in, people land on the Boards page. Each one shows its ticket count, a bar that fills as tickets are done, when it last changed, and a button listing the tickets in progress on it, each linking straight to that ticket. Opening a board shows its columns. Each board can be renamed, given a colour or deleted from **Board settings**, and a paid team can have up to 50 boards.
- **Private boards** can only be seen by the person who made them, not even by the team's owner. People choose **Only me** when they make a board. The boards page and the side list then show two groups, **Team boards** and **Private to you**. Tickets on a private board can't be given to anyone else, nobody is emailed about them and Slack isn't told. It can be shared with the team later from **Board settings**, but a shared board can't be made private. Private boards count towards the team's boards and file space, so the owner is told how many there are. Its maker can delete one for good from the bin. If someone leaves, their private boards become private to the owner, including any in the bin.
- **Deleted boards** go to a bin for 30 days with their tickets, comments and files. The link appears at the bottom of the homepage when there's something in it. People can put back boards they made, and the owner can put back any board or delete it for good. Boards in the bin don't count towards the plan's board limit, but their files still use storage. After 30 days a board is removed the next time someone in the team opens the site.
- Boards and tickets belong to the team. The database refuses to show another team's rows, even if someone edits the website code.
- One account can be in several teams, each with its own boards, people, files and plan. People can own up to 3 and join any number. The menu beside the logo changes team, creates one and joins one you're invited to. Each browser tab remembers its own. Every team has its own link, shown in the address bar on its boards page, to bookmark or send to a team-mate. Links to boards and tickets open the right team by themselves. My tickets, downloads and the email setting are for the team that's open. Invitations to more teams also appear on the homepage, where they can be declined. The Team tab is only about the open team. A team can only be deleted once its owner is the last person in it.
- In each team, the **owner** (whoever created it, until they hand it over) invites and removes people, renames the team and pays. **Members** can add and edit boards and tickets, but only delete boards they made themselves.
- Each person can change their name, colour and picture, from the Account page. They show beside Account, in the owner's team list, on comments and on tickets assigned to them. They're the same in all of a person's teams, and only team-mates can see them. The website crops and shrinks the picture before saving it, which also removes hidden details such as where a photo was taken. It is deleted when the person leaves their last team or deletes their account.
- A ticket is assigned by picking someone in the team. If that person later leaves, the ticket keeps their name.
- Tickets can have a due date. Open tickets past it say "Overdue" on the board, in the in-progress list and in My tickets. Nothing is overdue on the day itself. They can have a start date too, which can't be after it. Until then, the card says when it starts.
- **My tickets** lists every open ticket assigned to you on all boards, soonest due first. People can group the list by due date or by board, and the choice is remembered on that device. Tickets you follow are listed underneath.
- **Search**, beside My tickets, finds tickets on every board you can open in the team that's open, including the backlog and archived tickets. Type words from the title or description, a person, a label or a ticket's number (`14`, `#14`, `BP-14` and the older `TKT-014` all work). A ticket has to match every word. It doesn't look in comments, checklists or files, and leaves out the bin and other people's private boards.
- **Archive all**, in the three-dot menu on the last finished column, takes every done ticket off the board. They aren't deleted: **View archived** in the same menu lists them, and any of them can be put back. One finished ticket can be archived from the three-dot menu on the ticket itself, which is also where **Delete** is. Archived tickets don't count in the board's totals, but they are included when people download their tickets.
- **Messages** pop up in the corner and go by themselves after a few seconds. Moving or archiving tickets offers **Undo**, which leaves alone any ticket someone has changed since. Problems stay until they're closed.
- **Moving several tickets:** tick them on the board (once one is ticked, each column's heading has a box that ticks the whole column), then choose a column in the bar at the bottom, or drag any one of them to take them all. Tickets hidden by the search or filters aren't moved.
- **Order of tickets:** drag a ticket up or down its column, and a line shows where it will go. Everyone in the team sees the same order, and **Undo** puts it back. Without dragging, use the up and down arrows on a card, or **Move to top of column** and **Move to bottom of column** in the ticket's three-dot menu. A column stays in order of priority until someone moves a ticket in it. After that, tickets stay where they are, and new ones go in by priority. Moving a ticket with the left and right arrows also places it by priority.
- **Long boards:** each column's title stays in view as you scroll down. A board with more columns than fit on the screen scrolls in a box of its own.
- **Backlog:** each board has its own backlog, on a tab beside the board, for jobs that aren't being worked on yet. It's a table, highest priority first. **Move to Board** puts a ticket in To do. To move several at once, tick them (or **Select all**) and use the button above the table; tickets hidden by the search or filters aren't moved. The back arrow on a To do ticket, or dropping a ticket on the Backlog tab, puts it back. Both tabs count the tickets that match the search and filters.
- **Calendar:** the third tab on each board shows a month of tickets on the days they're due, including any in the backlog. Drag one to another day to change its due date (with **Undo**), or use the plus on a day to start a ticket due then. Late ones say "Overdue" and finished ones are paler. A day shows three tickets, then a button for the rest. The search and filters work here too, and a line above it says how many open tickets have no due date. On phones it's a list of the days that have tickets, and dates are changed in the ticket. A ticket with a start date has a bar from that day until it's due, and dragging it moves both dates.
- **Epics:** the fourth tab on each board. An epic is a bigger piece of work that groups tickets, with its own colour, person and due date. The tab shows how many of its tickets are done, and **Show tickets** lists them. Put a ticket in an epic from the ticket itself, or add tickets from the epic. Epics aren't cards on the board and aren't counted with its tickets: each card names its epic, and the board can be filtered by one. An epic is open or finished, and it's up to you when it's finished.
- **Sub-tasks:** choose **Add a sub-task** from the three-dot menu on a ticket, then type a name, or the number of a ticket that's already on the board, such as `BP-12`. A sub-task is a ticket of its own, with its own person, date and column, so it's a card on the board too, marked "Sub-task of" with the ticket it belongs to. The ticket's card shows how many are done: click that to list them on the card, each with its column and person, and click one to open it. They can't be moved from that list, only from their own cards. For small steps that don't need any of that, use a checklist. A sub-task can't have sub-tasks. Deleting a ticket or an epic keeps everything that was in it.
- **Checklists:** choose **Add a checklist** from the three-dot menu on a ticket. It can have up to 50 small steps to tick off, and its card shows how far it has got, such as 3/5. Anyone who can edit the board can add, tick, reword or delete steps, and each change is saved straight away. A new ticket has to be saved before steps can be added.
- **Home screen:** people can add Kanbarn to a phone's home screen, where it has its own icon and opens full screen. The Profile tab says how. It still needs a connection. `public/manifest.json` and `public/icons/` set the name and icons.
- **Columns:** a new board starts with To do, In progress, Review and Done. Any column can be renamed, coloured, moved or deleted from Board settings, and a board can have up to 14. Drag a column by its heading to move it, or use the arrows in Board settings on a phone. Tickets in a column ticked **Finished** are done: they're never overdue and can be archived. Deleting a column moves its tickets to another one like it, and says which first. A board always keeps at least one finished column and one that isn't.
- **Import from Trello**, under Import on the Boards page, reads the file from Trello's Export as JSON, up to 2,000 cards at a time. You choose the board, which column each list goes to and who each person is. Names, descriptions with their formatting, due dates, labels with their colours, checklists (with each item's person and date in its words), comments and the first person on each card come across; archived cards don't. Files aren't copied: each ticket lists its own as links, which need a Trello login to open. The file only has a board's latest 1,000 changes, so the oldest comments on a busy board may be missing, and the window says how many. Each ticket ends with a link to its card, which is how importing the same board again adds only what's new.
- **Import from Jira**, in the same place, reads the CSV file from Jira's Export menu, up to 2,000 tickets at a time. You choose the board, which column each Jira status goes to and who each person is. Titles, descriptions, priorities, due dates, labels, assignees and comments come across, and epics, tickets and sub-tasks stay linked; sprints don't come. Levels above epics, and anything whose epic or parent isn't in the file or on the board, are named in the description instead. Importing a file again also links tickets you brought in before there were epics. Files aren't copied: each ticket lists its own as links, which need a Jira login to open. Jira statuses that don't match a column become new ones, unless you choose otherwise. A new board only keeps the columns its tickets use. People who aren't in the team are listed in Account, under Team, for the owner to invite; when they join, their imported tickets become theirs. Nobody is emailed until then. Importing the same file again adds only what's new. Imported comments, from either, keep their writer's name and date and say where they're from. They aren't linked to anyone's account, nobody is emailed or told in Slack, and only the team's owner can delete them. Importing again also adds any comments that tickets already here are missing.
- **Labels**, such as "Bug" or "Client A", are set up per board from Board settings or the ticket form: up to 20 on a board and 5 on a ticket, each with a name and one of the eight colours. Cards show them, and the board can be filtered or searched by label. Deleting a label takes it off every ticket.
- **Hide sub-tasks**, beside the filters on the board and backlog, leaves only the main tickets, and says how many it has hidden. Each main ticket still shows how many of its sub-tasks are done. The choice is remembered on that device, and the box only appears on boards with sub-tasks. **Archive all** still archives finished sub-tasks that are hidden, as it does with tickets hidden by a filter.
- **Filters** on a board narrow it by priority, person, label and epic, and work together with the search. The person filter includes unassigned tickets and people who have left, and is hidden when there's only one person to choose. **Save filter** keeps the ones in use under a name. Saved filters are only for the person who made them, up to 20 each, and work on every board in the team unless they use a label or an epic.
- Anyone who can edit a board can comment on its tickets. People can edit and delete their own comments, and the owner can delete any. An edited comment says so, and only someone newly mentioned in it is emailed.
- **Reactions:** people can add any of six emojis to a comment. Pointing at one shows who chose it. Nobody is emailed about them.
- **Following:** **Follow**, at the top of a ticket, emails you when someone comments on it or finishes it. It isn't offered for tickets you made or have been given, as you're emailed about those anyway. Nobody can see who follows a ticket.
- **Cover pictures:** choose **Make cover** beside a picture in a ticket's files to show it along the top of its card. Deleting the picture takes it off.
- **Faded cards:** an unfinished ticket that has been in the same column for two weeks fades, and says for how long. Moving it brings it back.
- **Keyboard shortcuts:** `N` starts a ticket, `/` searches, `1` to `4` change tab and `?` lists them. They can be turned off on each device, under Profile.
- **History**, at the bottom of a ticket, lists who moved it, gave it to someone or changed its dates. It starts when `025_ticket_extras.sql` is run, and keeps the newest 50 changes on a ticket and 20,000 in a team.
- **Duplicate ticket**, in a ticket's menu, copies its title, description, priority, labels and checklist (unticked). It doesn't copy the person, due date, files or comments. A copy of a finished ticket goes in To do.
- **Due date reminders:** each morning, people get one email listing their tickets that are due tomorrow and those that became late yesterday. It goes once a day at most, between 7am and noon UK time, and the same switch in their profile turns it off. Reminders can use up to half of `emails_a_day`: if there isn't room for everyone, who gets one that day is random.
- **Formatting:** descriptions and comments have buttons for bold, italic, bulleted and numbered lists, and links (Ctrl or Cmd with B, I and K work too). Typing `1.` or `-` and a space at the start of a line starts a list, and Enter twice ends it. Web addresses become links by themselves once the comment or ticket is saved. Clicking a link opens it in a new tab. Pasting brings in the words only. The database keeps plain text with simple marks, such as `**bold**`, and emails leave the marks out, so deploy `notify` again when updating.
- **Attachments:** anyone who can edit a board can add files to its tickets, up to 10 MB each and 20 on a ticket. The person who added a file or the owner can delete it. Only the team can open them. The total for each plan is `storage_mb` in `plans` (100 MB for every team while payments are off, set in `storage_max()`), and the Plan tab shows how much is used. When a plan ends, files stay and can still be downloaded, but no more can be added above the limit.
- Pictures show a small preview, made when they're added, so the full picture is only fetched when someone downloads it. Every other file is stored as plain data, so it can only be downloaded and never opens as a page. Files are not scanned for viruses.
- Deleting a ticket, a board or a file removes it from the database at once, and the website then deletes the stored copy. If that's interrupted, the next time someone in the team opens the site it finishes the job. Until then the space still counts.
- **Emails** go to the person a ticket is given to, and when someone comments, to the person it's assigned to, whoever made it and everyone who has commented on it. Typing `@` in a comment lists the team, and anyone mentioned gets an email saying so instead. Whoever added a ticket is told when someone else finishes it (several finished together are one email), and a team's owner when someone joins. Nobody is emailed about their own actions, and each person can switch these off in their profile.
- **Tickets by email:** in Board settings, anyone who can edit a board can turn on its own email address. The subject becomes the title, the words the description, and up to 10 files of 10 MB each are added (20 MB an email). Small pictures inside the words, such as logos, are left out, and files that can't be added are listed on the ticket. It takes emails only from the team, sent from the address they log in with, unless **Let anyone send to it** is on. A note on the card and the ticket says who sent it, and can't be edited. Only the team's owner can delete files from someone outside the team. In 24 hours, one address can send a team 50, and a team can get 200. Anything refused goes back to its sender with the reason.
- **Slack:** a team's owner can connect one channel on the Team tab, and choose what it's told about: tickets given to someone, comments, tickets moved to Done and new tickets (off at first). It never gets what a comment says. Changes made together are one message, and a team can send up to 200 updates a day. If Slack is busy, they're sent the next time someone changes something, for up to a day. If the app is removed or the channel archived, updates stop and the Team tab says why.
- **Make owner**, on the Team tab, hands the team to another member straight away. The plan stays with the team and keeps using the same card, so the new owner should change it under Plan > Manage subscription.
- **Account** has tabs for Profile, Team, Plan and Your data. The owner's Plan tab also lists the team's invoices, which come straight from Stripe.
- **Limits on emails**, so nobody can use the site to send spam. In any 24 hours: 30 invitations from one person or team, 3 to the same address from one team and 5 from all teams, 40 notification emails to one person and 200 from one team. Everyone together can send 80, and one person's ticket emails stop at half of that, so some of Resend's free 100 a day are always left for logging in and new passwords. After moving to a bigger Resend plan, raise it in the SQL Editor: `update app_settings set emails_a_day = 1000;`. Past a limit, an invitation is refused with a message. A ticket or comment is still saved, only its email is skipped. To change them, edit the numbers in `add_invite()` and `queue_email()`. Addresses are kept for these counts for about two days. Sign-up and password emails are limited by Supabase, under **Authentication > Rate Limits**.
- **Limits on what a team can store**, so one account can't fill the database everyone shares: 5,000 tickets, 10,000 comments, 20,000 checklist steps, 2,000 files and 100 boards, counting the bin. Past one, people can still change and delete things. The numbers are in the `keep_room()` lines in `schema.sql`.
- An invitation counts towards the plan's size until it is used, cancelled or 14 days old. Only someone with that confirmed email address can accept it.
- A team-mate's changes appear within a second or so. Only the tickets that changed are downloaded, and a tab nobody is looking at waits until it's opened again. They wait while you have a form open, so nothing you're typing is lost. A ticket stays open until it has been saved, and closing one with unsaved changes asks first.
- **Ticket codes:** each board has a short code that goes before its ticket numbers, such as BP-1 and BP-2 on Board Portal. It's suggested from the board's name, and can be changed when making the board or in Board settings. Renaming a board doesn't change it. No two boards in a team have the same one, so a second gets a number (BP2). Changing a code changes it on every ticket there. Links keep working, but searching for the old code won't find them. The database hands out the numbers, one counter per board.
- Team size, board limits and who can edit are decided by the database, not the website, so nobody can skip the payment by changing the page.
- Only the Stripe webhook can record a subscription.
- A team can only pay once. Opening a payment page closes any other, and Stripe is asked whether the team already pays first. If a second payment ever got through, the webhook keeps the older subscription, ends the newer one and refunds it. It only does this to subscriptions less than 7 days old: anything older is written to the function's log for you to look at.
- **Changing plan:** a bigger plan charges the difference for the rest of the year straight away. A smaller one costs less from the next renewal, and is refused if the team has too many people.
- **Delete account** removes the login. A member's boards and tickets stay with the team. An owner must remove everyone else from each team they own, or hand it over, first. The teams they still own go too, with their boards and tickets, and any subscriptions are cancelled.

## Next steps

- **Phone apps:** this website can be wrapped with Capacitor for the App Store and Google Play. Apple and Google require their own in-app purchase for subscriptions bought inside the app, which is a separate piece of work.
- **Ideas:** board templates or archiving old boards.
