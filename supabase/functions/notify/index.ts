// Sends the emails waiting for the caller's teams, through Resend, and the updates for
// their Slack channels. The database decides what's sent (see queue_email and queue_slack
// in schema.sql). The website calls this after someone assigns a ticket, comments,
// mentions someone or hands over the team, and with Slack, adds or finishes a ticket too.
import { esc, layout, para, ticketBox, plain } from "../_shared/email.ts";
import { admin, corsHeaders, getUser, json, siteUrl } from "../_shared/shared.ts";
import { sendSlack } from "../_shared/slack.ts";

const key = Deno.env.get("RESEND_API_KEY");
const from = Deno.env.get("NOTIFY_FROM"); // e.g. Kanbarn <tickets@example.com>

type Waiting = {
  id: string; kind: string; actor_name: string; body: string;
  team_members: { name: string; email: string; email_me: boolean };
  teams: { name: string };
  tickets: { num: number; title: string; board_id: string; boards: { name: string } } | null;
};

function email(n: Waiting) {
  const said = plain(n.body);
  const t = n.tickets, ticket = t && `TKT-${String(t.num).padStart(3, "0")} ${t.title}`;
  const subject = n.kind === "assigned" ? `${n.actor_name} gave you a ticket: ${ticket}`
    : n.kind === "mention" ? `${n.actor_name} mentioned you on ${ticket}`
    : n.kind === "comment" ? `${n.actor_name} commented on ${ticket}`
    : `You now own ${n.teams.name} on Kanbarn`;
  // What they did, to follow their name.
  const did = n.kind === "assigned" ? "gave you a ticket" : n.kind === "mention" ? "mentioned you in a comment on a ticket" : "commented on a ticket";
  const lines = [`Hello ${n.team_members.name},`, ""];
  if (t) {
    lines.push(`${n.actor_name} ${did} on ${t.boards.name}:`, "", ticket!);
    if (said) lines.push("", said);
    lines.push("", `Open the ticket: ${siteUrl}/#/b/${t.board_id}/${t.num}`);
  } else {
    lines.push(`${n.actor_name} has made you the owner of ${n.teams.name}. You can now add and remove people and manage its plan.`,
      "", "If the team has a paid plan, check which card it uses. Open Account, then the Plan tab, and choose Manage subscription.", "", `${siteUrl}/#/account/plan`);
  }
  lines.push("", `To stop emails about tickets and comments, open your profile: ${siteUrl}/#/account/profile`);
  // Everything people typed goes through esc() or ticketBox(), so it can't change how the email looks.
  const who = `<strong>${esc(n.actor_name)}</strong>`, off = (words: string) => `<a href="${siteUrl}/#/account/profile" style="color:#55616f">${words}</a>`;
  const html = t
    ? layout({
      site: siteUrl, title: n.kind === "assigned" ? "You have a new ticket" : n.kind === "mention" ? "You were mentioned" : "New comment", preview: said || ticket!,
      body: para(`${who} ${did} on ${esc(t.boards.name)}:`) + ticketBox(ticket!, said),
      button: "Open the ticket", url: `${siteUrl}/#/b/${t.board_id}/${t.num}`,
      foot: `Don't want these? ${off("Turn off emails about tickets and comments")}.`,
    })
    : layout({
      site: siteUrl, title: "You're now the owner", preview: `You now own ${n.teams.name} on Kanbarn.`,
      body: para(`${who} has made you the owner of <strong>${esc(n.teams.name)}</strong>. You can now add and remove people and manage its plan.`)
        + para("If the team has a paid plan, check which card it uses. Open Account, then the Plan tab, and choose Manage subscription."),
      button: "Open your team's plan", url: `${siteUrl}/#/account/plan`,
      foot: `You can ${off("turn off emails about tickets and comments")} in your profile.`,
    });
  return { from, to: [n.team_members.email], subject: subject.replace(/\s+/g, " ").slice(0, 200), text: lines.join("\n"), html };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  let slack: Promise<void> | undefined;
  try {
    const user = await getUser(req);
    if (!user) return json({ error: "Please sign in again." }, 401);
    if (!siteUrl) return json({ error: "Emails aren't set up yet." }, 503);

    const { data: mine, error: mineError } = await admin.from("team_members").select("team_id").eq("user_id", user.id);
    if (mineError) throw mineError;
    if (!mine.length) return json({ sent: 0 });
    // Alongside the emails, so a problem with either never stops the other.
    slack = sendSlack(mine.map((m) => m.team_id)).catch((e) => console.error("notify: slack", e));
    if (!key || !from) return json({ error: "Emails aren't set up yet." }, 503);

    // Claim them first, so two calls at once can't send the same email twice.
    // Anything over a day old is too late to be useful.
    const { data, error } = await admin.from("notifications")
      .update({ sent_at: new Date().toISOString() })
      .in("team_id", mine.map((m) => m.team_id)).is("sent_at", null)
      .gt("created_at", new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString())
      .select("id,kind,actor_name,body,team_members(name,email,email_me),teams(name),tickets(num,title,board_id,boards(name))");
    if (error) throw error;

    const waiting = data as unknown as Waiting[];
    let sent = 0;
    for (let i = 0; i < waiting.length; i += 100) { // Resend takes up to 100 at a time
      const batch = waiting.slice(i, i + 100);
      const res = await fetch("https://api.resend.com/emails/batch", {
        method: "POST",
        headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
        body: JSON.stringify(batch.map(email)),
      }).catch((e) => { console.error("notify", e); return null; });
      if (res?.ok) { sent += batch.length; continue; }
      if (res) console.error("notify: Resend said", res.status, await res.text());
      // Put them back, so the next call tries again.
      await admin.from("notifications").update({ sent_at: null }).in("id", batch.map((n) => n.id));
    }
    return json({ sent });
  } catch (e) {
    console.error("notify", e);
    return json({ error: "The emails couldn't be sent." }, 500);
  } finally {
    await slack; // the function can be stopped as soon as it answers
  }
});
