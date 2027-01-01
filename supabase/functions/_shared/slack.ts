// Posting to a team's Slack channel, for notify and slack-connect.
import { admin, siteUrl, ticketKey } from "./shared.ts";

// The only addresses anything is ever sent to. The database checks this too.
export const SLACK_URL = /^https:\/\/hooks\.slack\.com\/services\/[A-Za-z0-9]+\/[A-Za-z0-9]+\/[A-Za-z0-9]+$/;

type Ticket = { id: string; num: number; title: string; board_id: string; board: string; code?: string };
type Update = { id: string; kind: string; actor: string; whom: string; tickets: Ticket[] };
type Piece = { type: "text"; text: string; style?: { bold: true } } | { type: "link"; text: string; url: string };

const plain = (text: string): Piece => ({ type: "text", text });
const bold = (text: string): Piece => ({ type: "text", text, style: { bold: true } });
const short = (words: string, most: number) => {
  const all = [...words.replace(/\s+/g, " ").trim()];
  return all.length > most ? all.slice(0, most - 1).join("") + "…" : all.join("");
};

// What happened, as one line for each thing. Several tickets become one line once there are
// more than three. Slack shows these pieces exactly as written, so what people typed
// can't make a link or call for anyone's attention.
export function message(updates: Update[]) {
  const groups = new Map<string, { u: Update; tickets: Map<string, Ticket> }>();
  for (const u of updates) {
    const key = JSON.stringify([u.actor, u.kind, u.whom]);
    if (!groups.has(key)) groups.set(key, { u, tickets: new Map() });
    for (const t of u.tickets) groups.get(key)!.tickets.set(t.id, t);
  }
  const lines: Piece[][] = [];
  for (const { u, tickets } of groups.values()) {
    const list = [...tickets.values()], whom = short(u.whom, 60);
    const line = (what: Piece, where: string) => {
      const start = [bold(short(u.actor, 60))];
      if (u.kind === "assigned" && whom) lines.push([...start, plain(" gave "), bold(whom), plain(" "), what, plain(where)]);
      else lines.push([...start, plain(u.kind === "assigned" ? " took " : u.kind === "comment" ? " commented on " : u.kind === "new" ? " added " : " moved "), what,
        plain((u.kind === "done" ? " to Done" : "") + where)]);
    };
    if (list.length > 3) {
      const one = list.every((t) => t.board_id === list[0].board_id);
      line(one ? { type: "link", text: `${list.length} tickets`, url: `${siteUrl}/#/b/${list[0].board_id}` } : plain(`${list.length} tickets`), one ? ` on ${short(list[0].board, 60)}` : "");
    } else {
      for (const t of list) line({ type: "link", text: `${ticketKey(t.code, t.num)} ${short(t.title, 150)}`, url: `${siteUrl}/#/b/${t.board_id}/${t.num}` }, ` on ${short(t.board, 60)}`);
    }
  }
  if (!lines.length) return null;
  const over = lines.length - 10;
  if (over > 0) lines.splice(10, over, [plain(`And ${over} more ${over === 1 ? "update" : "updates"}.`)]);
  return layout(lines);
}
// `text` is what a phone's notification shows. Slack reads that as markup, so it's escaped.
export function layout(lines: Piece[][]) {
  const words = lines.map((l) => l.map((p) => p.text).join("")).join("\n");
  return {
    text: words.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"),
    blocks: [{ type: "rich_text", elements: [{ type: "rich_text_section", elements: lines.flatMap((l, i) => i ? [plain("\n"), ...l] : l) }] }],
    unfurl_links: false, unfurl_media: false,
  };
}

// The answers that mean Slack won't take any more, and what the owner is told.
const STOP: Record<string, string> = {
  no_service: "removed", no_service_id: "removed", no_active_hooks: "removed", no_team: "removed", team_disabled: "removed", invalid_token: "removed", channel_not_found: "removed", user_not_found: "removed",
  channel_is_archived: "archived", action_prohibited: "blocked", posting_to_general_channel_denied: "blocked",
};
export type Outcome = { did: "sent" | "refused" } | { did: "wait"; secs: number } | { did: "stop"; why: string };

export async function post(url: string, body: unknown): Promise<Outcome> {
  if (!SLACK_URL.test(url)) return { did: "refused" };
  let res: Response, said: string;
  try {
    res = await fetch(url, {
      method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
      redirect: "manual", signal: AbortSignal.timeout(10_000),
    });
    said = (await res.text()).trim().slice(0, 60);
  } catch (e) {
    console.error("slack: couldn't be reached,", (e as Error).name); // never the message, which can hold the address
    return { did: "wait", secs: 60 };
  }
  if (res.ok) return { did: "sent" };
  console.error("slack said", res.status, /^[a-z_]+$/.test(said) ? said : "");
  if (res.status === 429) return { did: "wait", secs: Math.ceil(Number(res.headers.get("retry-after"))) || 60 };
  if (res.status >= 500) return { did: "wait", secs: 60 };
  const why = STOP[said] ?? ({ 403: "blocked", 404: "removed", 410: "archived" } as Record<number, string>)[res.status];
  return why ? { did: "stop", why } : { did: "refused" };
}

// Sends what's waiting for these teams, one message each. A problem with one team's Slack
// doesn't hold up the others.
export async function sendSlack(teams: string[]): Promise<void> {
  const { data, error } = await admin.rpc("claim_slack", { teams });
  if (error) throw error;
  await Promise.all((data as { team_id: string; url: string; items: Update[] }[]).map(async ({ team_id: team, url, items }) => {
    const body = message(items);
    if (!body) return;
    const out = await post(url, body);
    const { error } = out.did === "wait" ? await admin.rpc("retry_slack", { team, old_url: url, ids: items.map((i) => i.id), secs: out.secs })
      : out.did === "stop" ? await admin.rpc("stop_slack", { team, old_url: url, why: out.why }) : { error: null };
    if (error) console.error("slack", error);
  }));
}
