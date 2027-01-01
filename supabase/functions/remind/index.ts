// Emails people about their tickets that are due tomorrow or have just become late. The
// database's own timer calls it each morning (see supabase/reminders.sql). Deploy it with
// --no-verify-jwt, as the timer has no login. That's safe: it takes nothing from whoever
// calls it and tells them nothing, and claim_reminders() in schema.sql decides who is
// emailed, once a day at most and only in the morning.
import { esc, layout, para, ticketBox } from "../_shared/email.ts";
import { canEmail, type Message, sendAll } from "../_shared/resend.ts";
import { admin, json, siteUrl, ticketKey } from "../_shared/shared.ts";

type Item = { late: boolean; num: number; title: string; board_id: string; board: string; code?: string };
type Reminder = { id: string; email: string; name: string; total: number; items: Item[] };

const label = (t: Item) => `${ticketKey(t.code, t.num)} ${t.title}`;
const link = (t: Item) => `${siteUrl}/#/b/${t.board_id}/${t.num}`;
const profile = `${siteUrl}/#/account/profile`;

function email(r: Reminder): Message {
  const late = r.items.filter((t) => t.late), soon = r.items.filter((t) => !t.late), more = r.total - r.items.length;
  const only = r.total === 1 ? r.items[0] : null;
  const subject = only ? `${only.late ? "Now late" : "Due tomorrow"}: ${label(only)}`
    : !late.length ? `${r.total} tickets due tomorrow` : !soon.length ? `${r.total} tickets are now late` : `${r.total} tickets are due tomorrow or now late`;
  const groups: [string, Item[]][] = [["Now late (due yesterday)", late], ["Due tomorrow", soon]];
  const shown = groups.filter(([, list]) => list.length), rest = more ? `And ${more} more. My tickets lists them all.` : "";
  const text = [`Hello ${r.name},`];
  for (const [title, list] of shown) text.push("", `${title}:`, ...list.map((t) => `- ${label(t)} (${t.board})\n  ${link(t)}`));
  if (rest) text.push("", rest);
  text.push("", `See all your tickets: ${siteUrl}/#/mine`, "", `To stop emails about tickets and comments, open your profile: ${profile}`);
  // Titles and board names are typed by people, so ticketBox() escapes them.
  const body = shown.map(([title, list]) => para(`<strong>${esc(title)}</strong>`) + list.map((t) => ticketBox(label(t), t.board)).join("")).join("") + (rest ? para(esc(rest)) : "");
  return {
    to: r.email, subject, text: text.join("\n"),
    html: layout({
      site: siteUrl, title: only ? (only.late ? "A ticket is now late" : "A ticket is due tomorrow") : "Your tickets", preview: r.items.map(label).join(", ").slice(0, 200), body,
      button: only ? "Open the ticket" : "See my tickets", url: only ? link(only) : `${siteUrl}/#/mine`,
      foot: `Don't want these? <a href="${profile}" style="color:#55616f">Turn off emails about tickets and comments</a>.`,
    }),
  };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Not found" }, 404);
  try {
    if (!canEmail || !siteUrl) return json({ error: "Emails aren't set up yet." }, 503);
    const { data, error } = await admin.rpc("claim_reminders");
    if (error) throw error;
    const { unsent } = await sendAll((data ?? []) as Reminder[], email);
    if (unsent.length) {
      const { error } = await admin.rpc("release_reminders", { ids: unsent.map((r) => r.id) });
      if (error) throw error;
    }
    return json({ ok: true });
  } catch (e) {
    console.error("remind", e);
    return json({ error: "The reminders couldn't be sent." }, 500);
  }
});
