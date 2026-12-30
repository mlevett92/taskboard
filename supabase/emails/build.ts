// Writes the four login emails in this folder, to paste into Supabase. Run it after changing
// the wording here or the look in ../functions/_shared/email.ts, then paste them in again.
//   deno run -A supabase/emails/build.ts https://your-address.example
import { layout, para } from "../functions/_shared/email.ts";

// The link holds a code that works once: see showLink() in public/app.js.
const link = (site: string, kind: string) => `${site}/#/link/${kind}/{{ .TokenHash }}`;

export const loginEmails = (site: string): Record<string, string> => ({
  confirm: layout({
    site, title: "Confirm your email", preview: "One quick step to finish creating your account.",
    body: para("Thanks for joining Kanbarn. Confirm your email address to finish creating your account."),
    button: "Confirm your email", url: link(site, "confirm"),
    foot: "The link works once. If you didn't create an account, you can ignore this email.",
  }),
  invite: layout({
    site, title: "You've been invited to Kanbarn", preview: "Choose a password and join the team.",
    body: para("You've been invited to join <strong>{{ .Data.invited_to }}</strong> on Kanbarn, where teams can see what everyone's working on."),
    button: "Accept the invitation", url: link(site, "invite"),
    foot: "The link works once. If you weren't expecting this, you can ignore this email.",
  }),
  login: layout({
    site, title: "Log in to Kanbarn", preview: "Here's your link to log in.",
    body: para("Use this button to log in. If someone has invited you to their team, you'll see the invitation once you're in."),
    button: "Log in to Kanbarn", url: link(site, "login"),
    foot: "The link works once. If you weren't expecting this, you can ignore this email.",
  }),
  reset: layout({
    site, title: "Choose a new password", preview: "Here's your link to choose a new password.",
    body: para("Someone asked to reset the password for your Kanbarn account."),
    button: "Choose a new password", url: link(site, "reset"),
    foot: "The link works once. If it wasn't you, you can ignore this email and your password stays the same.",
  }),
});

if (import.meta.main) {
  const site = (Deno.args[0] ?? "https://kanbarn.com").replace(/\/$/, "");
  for (const [name, html] of Object.entries(loginEmails(site))) await Deno.writeTextFile(new URL(`${name}.html`, import.meta.url), html);
}
