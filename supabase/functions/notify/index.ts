// Sends the emails waiting for the caller's teams, through Resend, and the updates for
// their Slack channels. The database decides what's sent (see queue_email and queue_slack
// in schema.sql). The website calls this after someone assigns a ticket, comments,
// mentions someone, finishes a ticket, joins a team or hands one over, and with Slack,
// adds a ticket too.
import { esc, layout, para, ticketBox, plain } from "../_shared/email.ts";
import { canEmail, type Message, sendAll } from "../_shared/resend.ts";
import { admin, corsHeaders, getUser, json, siteUrl, ticketKey } from "../_shared/shared.ts";
import { sendSlack } from "../_shared/slack.ts";

type Waiting = {
  id: string; kind: string; actor_name: string; body: string;
  team_members: { name: string; email: string; email_me: boolean };
  teams: { name: string };
  tickets: { num: number; title: string; board_id: string; boards: { name: string; code?: string } } | null;
};

function email(n: Waiting): Message {
  // For finished tickets, the body is how many others were finished at the same time.
  const done = n.kind === "finished" || n.kind === "followed", mine = n.kind === "followed" ? "follow" : "added";
  const others = done ? Number(n.body) || 0 : 0, said = done ? "" : plain(n.body);
  const t = n.tickets, ticket = t && `${ticketKey(t.boards.code, t.num)} ${t.title}`;
  const subject = n.kind === "assigned" ? `${n.actor_name} gave you a ticket: ${ticket}`
    : n.kind === "mention" ? `${n.actor_name} mentioned you on ${ticket}`
    : n.kind === "comment" ? `${n.actor_name} commented on ${ticket}`
    : done ? (others ? `${n.actor_name} finished ${others + 1} tickets you ${mine}` : `${n.actor_name} finished a ticket you ${mine}: ${ticket}`)
    : n.kind === "joined" ? `${n.actor_name} has joined ${n.teams.name} on Kanbarn`
    : `You now own ${n.teams.name} on Kanbarn`;
  // What they did, to follow their name.
  const did = n.kind === "assigned" ? "gave you a ticket" : n.kind === "mention" ? "mentioned you in a comment on a ticket"
    : done ? (others ? `finished ${others + 1} tickets you ${mine}` : `finished a ticket you ${mine}`) : "commented on a ticket";
  const where = t && `${t.boards.name}${others ? ", including this one" : ""}:`;
  const lines = [`Hello ${n.team_members.name},`, ""];
  if (t) {
    lines.push(`${n.actor_name} ${did} on ${where}`, "", ticket!);
    if (said) lines.push("", said);
    lines.push("", `Open the ticket: ${siteUrl}/#/b/${t.board_id}/${t.num}`);
  } else if (n.kind === "joined") {
    lines.push(`${n.actor_name} has accepted your invitation and joined ${n.teams.name}. You can now give them tickets.`, "", `See your team: ${siteUrl}/#/account/team`);
  } else {
    lines.push(`${n.actor_name} has made you the owner of ${n.teams.name}. You can now add and remove people and manage its plan.`,
      "", "If the team has a paid plan, check which card it uses. Open Account, then the Plan tab, and choose Manage subscription.", "", `${siteUrl}/#/account/plan`);
  }
  lines.push("", `To stop emails about tickets and comments, open your profile: ${siteUrl}/#/account/profile`);
  // Everything people typed goes through esc() or ticketBox(), so it can't change how the email looks.
  const who = `<strong>${esc(n.actor_name)}</strong>`, off = (words: string) => `<a href="${siteUrl}/#/account/profile" style="color:#55616f">${words}</a>`;
  const html = t
    ? layout({
      site: siteUrl, title: n.kind === "assigned" ? "You have a new ticket" : n.kind === "mention" ? "You were mentioned"
        : done ? (mine === "follow" ? (others ? "Tickets you follow are finished" : "A ticket you follow is finished") : others ? "Your tickets are finished" : "Your ticket is finished") : "New comment", preview: said || ticket!,
      body: para(`${who} ${did} on ${esc(where!)}`) + ticketBox(ticket!, said),
      button: "Open the ticket", url: `${siteUrl}/#/b/${t.board_id}/${t.num}`,
      foot: `Don't want these? ${off("Turn off emails about tickets and comments")}.`,
    })
    : n.kind === "joined"
    ? layout({
      site: siteUrl, title: "Someone has joined your team", preview: `${n.actor_name} has joined ${n.teams.name}.`,
      body: para(`${who} has accepted your invitation and joined <strong>${esc(n.teams.name)}</strong>. You can now give them tickets.`),
      button: "See your team", url: `${siteUrl}/#/account/team`,
      foot: `Don't want these? ${off("Turn off emails about your team and tickets")}.`,
    })
    : layout({
      site: siteUrl, title: "You're now the owner", preview: `You now own ${n.teams.name} on Kanbarn.`,
      body: para(`${who} has made you the owner of <strong>${esc(n.teams.name)}</strong>. You can now add and remove people and manage its plan.`)
        + para("If the team has a paid plan, check which card it uses. Open Account, then the Plan tab, and choose Manage subscription."),
      button: "Open your team's plan", url: `${siteUrl}/#/account/plan`,
      foot: `You can ${off("turn off emails about tickets and comments")} in your profile.`,
    });
  return { to: n.team_members.email, subject, text: lines.join("\n"), html };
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
    if (!canEmail) return json({ error: "Emails aren't set up yet." }, 503);

    // Claim them first, so two calls at once can't send the same email twice.
    // Anything over a day old is too late to be useful.
    const { data, error } = await admin.from("notifications")
      .update({ sent_at: new Date().toISOString() })
      .in("team_id", mine.map((m) => m.team_id)).is("sent_at", null)
      .gt("created_at", new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString())
      .select("id,kind,actor_name,body,team_members(name,email,email_me),teams(name),tickets(num,title,board_id,boards(name,code))");
    if (error) throw error;

    const waiting = data as unknown as Waiting[];
    const { sent, unsent } = await sendAll(waiting, email);
    // Put them back, so the next call tries again.
    if (unsent.length) await admin.from("notifications").update({ sent_at: null }).in("id", unsent.map((n) => n.id));
    return json({ sent });
  } catch (e) {
    console.error("notify", e);
    return json({ error: "The emails couldn't be sent." }, 500);
  } finally {
    await slack; // the function can be stopped as soon as it answers
  }
});
