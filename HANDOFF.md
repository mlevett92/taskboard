# Handoff from the Claude chat

> **Update, December 2026.** The product was renamed from Ticket Board to **Kanbarn** on 19 December 2026. The notes below describe the first version. Since then the owner asked for teams: people sign up by creating a team, then invite others. This replaced the £1.99 per person price and the 30-day trial with a free plan (1 account, 1 board) and yearly team plans: £1.99 (2 accounts), £4.99 (8), £9.99 (15), £14.99 (20). The website was also redesigned: plain white and grey with dark slate buttons, and green only as a small accent, not the primary colour. `README.md` and `CLAUDE.md` are current. `public/config.js` now holds a real project's details. Due dates, comments, My tickets, notification emails, name changes, team handover and live updates were added on 19 December 2026, followed by archiving and attachments. Invitations, real emails, live updates, attachments and the Stripe functions have not been tested against the real services.

Background for Claude Code. This summarises the earlier chat where the app was designed and built.

## What the owner wants
A ticket-based kanban board (like Trello) sold as a service for **£1.99 per user per year**. Web app first, then iPhone and Android apps. Forest green is the primary colour. Cheapest possible hosting to start. UK business (GBP, UK GDPR, UK consumer rules).

## What exists (all in this repo)
- Website in `public/`: sign up and sign in, password reset, a homepage listing each person's boards (ticket count, progress bar, last updated), a board view with five columns (Backlog, To do, In progress, Review, Done), ticket create/edit/delete, drag and drop plus arrow buttons, search, priority filter, download all tickets, delete account.
- Database in `supabase/schema.sql`: boards and tickets with row level security, per-board ticket numbers (TKT-001), 50 boards per person limit, trial and subscription access check (`has_access()`), `my_boards()` summary function. `supabase/migrations/001_boards.sql` upgrades the earlier one-board-per-person version.
- Payments in `supabase/functions/`: Stripe Checkout, billing portal, webhook, delete-account. **Payments are off** until `app_settings.billing_enabled = true`. Each new person then gets `trial_days` (default 30) free.
- Tests in `tests/` (30 database checks, 29 browser checks). See `CLAUDE.md` for how to run them.

## Verified vs not verified
- Verified: database rules against a local Postgres (including the upgrade path), and the website in a real browser against a stand-in for Supabase (desktop, phone, dark mode, strict CSP).
- NOT verified: the real Supabase connection, email sign-up and reset links, the Stripe functions (only syntax-checked; no Deno or Stripe account was available), and the Supabase library loading from jsdelivr (it could not be downloaded in the chat sandbox, so it loads from a pinned CDN URL). Since then the library has been moved into `public/vendor`.
- `public/config.js` still holds placeholder values. The owner has not yet created a Supabase project.

## Decisions and facts worth keeping
- Stack: plain HTML/CSS/JS on Cloudflare Pages (free), Supabase (free plan to start, Pro about $25 a month once people pay), Resend for email (free plan: 100 a day), Stripe for web payments. Supabase's built-in email sender allows only 2 emails an hour, so custom SMTP is needed before real sign-ups.
- Supabase free projects pause after a week of inactivity and have no automatic backups.
- Assumed one person per account with private boards. Teams or sharing boards have not been built. This was asked in the chat and not answered.
- Store fees researched during the chat (check again before relying on them): Apple 15% under the small business programme, Google 10% service plus 5% billing, Stripe 1.5% + 20p on standard UK cards plus 0.7% for Billing. Roughly £1.41 to £1.75 kept per £1.99 sale. About 320 paying users cover about £450 a year of running costs.
- Apple and Google require their own in-app purchase for subscriptions bought inside the apps. Google requires new personal developer accounts to run a closed test (12 testers, 14 days) before launch. Apple rejects apps that are only a repackaged website.
- UK subscription rules are due in January 2027 (renewal reminders, easy online cancellation, cooling-off). The app shows a summary before payment and uses Stripe's portal to cancel. Needs checking with an adviser. Also needed before charging: privacy policy and terms (links go in `config.js`), ICO registration (usually £52 a year), and a VAT check.
- Demo of the app with sample data was published as a Claude artifact. It is separate and not needed.

## Suggested next steps
1. Create the Supabase project, run `schema.sql`, fill in `public/config.js`, run the site locally (`cd public && python3 -m http.server 8000`) and test sign-up end to end.
2. Deploy to Cloudflare Pages and set up Resend SMTP.
3. Test Stripe in test mode with card 4242 4242 4242 4242, then write the privacy policy and terms.
4. Then decide on team sharing and the phone apps (Capacitor wrapper plus in-app purchase).
