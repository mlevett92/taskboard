// Runs slack-connect, notify and remind against stand-ins for Slack, Resend and Supabase.
//   deno run -A tests/functions/slack.ts
// Nothing leaves this computer. Every request the functions make is answered here.
// deno-lint-ignore-file no-explicit-any
for (const [k, v] of Object.entries({
  SUPABASE_URL: "https://db.test", SUPABASE_PUBLISHABLE_KEYS: '{"default":"sb_publishable_test"}', SUPABASE_SECRET_KEYS: '{"default":"sb_secret_test"}',
  SITE_URL: "https://site.test", RESEND_API_KEY: "re", NOTIFY_FROM: "Kanbarn <t@site.test>", SLACK_CLIENT_ID: "123.456", SLACK_CLIENT_SECRET: "shh",
})) Deno.env.set(k, v);

const HOOK = "https://hooks.slack.com/services/T1/B1/secretpart";
type Row = Record<string, any>;
let owner = "U", suspended: string | null = null, claims: Row[] = [], rpcs: [string, Row][] = [], posts: Row[] = [], answer: () => Response, oauth: Row, oauthAsked: Row[] = [], emails: Row[] = [], mailDown = false, reminders: Row[] = [], waiting: Row[] = [], testError: Row | null = null, claimError = false, unknown: string[] = [], logged = "";
function reset() {
  owner = "U"; suspended = null; claims = []; rpcs = []; posts = []; oauthAsked = []; emails = []; mailDown = false; reminders = []; waiting = []; testError = null; claimError = false; logged = "";
  answer = () => new Response("ok");
  oauth = { ok: true, access_token: "xoxb-never-keep", team: { name: "Acme HQ" }, incoming_webhook: { url: HOOK, channel: "#general", configuration_url: "https://acme.slack.com/services/B1" } };
}
const reply = (body: unknown, status = 200) => new Response(body === null ? null : JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
globalThis.fetch = async (input: any, init?: any) => {
  const req = new Request(input, init), url = new URL(req.url), text = await req.text();
  if (url.host === "hooks.slack.com") { posts.push({ url: req.url, body: JSON.parse(text), redirect: init.redirect }); return answer(); }
  if (req.url === "https://slack.com/api/oauth.v2.access") { oauthAsked.push({ auth: req.headers.get("authorization"), ...Object.fromEntries(new URLSearchParams(text)) }); return reply(oauth); }
  if (url.host === "api.resend.com") { if (mailDown) return reply({ message: "no" }, 500); emails.push(...JSON.parse(text)); return reply({}); }
  if (url.host === "db.test") {
    const path = url.pathname.replace(/^\/(rest|auth)\/v1\//, "");
    if (path === "user") return req.headers.get("authorization") === "Bearer t" ? reply({ id: "U", email: "a@x.com" }) : reply({ msg: "no" }, 401);
    if (path === "banned_people") return reply([]);
    if (path === "team_members") return reply([{ team_id: "T" }, { team_id: "T2" }]);
    if (path === "teams") return url.searchParams.has("owner_id") ? reply(owner === "U" ? [{ id: "T", name: "<Acme>" }] : []) : reply({ suspended_at: suspended });
    if (path === "notifications") { const w = waiting; waiting = []; return reply(w); }
    if (path.startsWith("rpc/")) {
      const name = path.slice(4), args = JSON.parse(text); rpcs.push([name, args]);
      if (name === "claim_slack") return claimError ? reply({ code: "PGRST202", message: "no such function" }, 404) : reply(claims);
      if (name === "claim_reminders") return reply(reminders);
      if (name === "release_reminders") return reply(null, 204);
      if (name === "new_slack_code") return reply("slack-code1");
      if (name === "use_slack_code") return reply(args.person === "U" && args.given === "slack-code1" ? "T" : null);
      if (name === "test_slack") return testError ? reply(testError, 400) : reply(HOOK);
      if (["save_slack", "retry_slack", "stop_slack"].includes(name)) return reply(null, 204);
    }
  }
  unknown.push(req.url); return reply({}, 500);
};
const handlers: Row = {}; let loading = "";
Object.defineProperty(Deno, "serve", { configurable: true, value: (h: any) => { handlers[loading] = h; } });
for (loading of ["notify", "slack-connect", "remind"]) await import(new URL(`../../supabase/functions/${loading}/index.ts`, import.meta.url).href);
console.error = (...a: any[]) => { logged += a.map((x) => x instanceof Error ? x.stack : typeof x === "string" ? x : JSON.stringify(x)).join(" ") + "\n"; };

const call = async (name: string, body: Row = {}, token = "t"): Promise<Row> => {
  const r = await handlers[name](new Request("https://fn.test", { method: "POST", headers: { Authorization: `Bearer ${token}` }, body: JSON.stringify(body) }));
  return { status: r.status, ...(await r.json()) };
};
const did = (name: string) => rpcs.filter((r) => r[0] === name).map((r) => r[1]);
let failed = 0;
async function test(name: string, run: () => Promise<boolean> | boolean) {
  reset(); let ok = false;
  try { ok = await run(); } catch (e) { console.log(e); }
  if (/secretpart|xoxb|shh/.test(logged)) { ok = false; console.log("a secret was logged:", logged); }
  if (!ok) failed++; console.log(ok ? "PASS" : "FAIL", name);
}
const ticket = (n: number, more = {}) => ({ id: `k${n}`, num: n, title: `Job ${n}`, board_id: "B", board: "Work", ...more });
const update = (kind: string, tickets: Row[], more = {}) => ({ id: `${kind}${tickets.map((t) => t.num)}`, kind, actor: "Ann", whom: "", tickets, ...more });
const team = (...items: Row[]) => ({ team_id: "T", url: HOOK, items });
const pieces = (p = posts[0]): Row[] => p.body.blocks[0].elements.flatMap((e: Row) => e.elements);
const said = (p = posts[0]) => pieces(p).map((x) => x.text).join("");

// connecting
await test("start: sends the owner to Slack, asking only to post to one channel", async () => {
  const r = await call("slack-connect", { action: "start", team: "T" }), u = new URL(r.url);
  return u.origin + u.pathname === "https://slack.com/oauth/v2/authorize" && u.searchParams.get("scope") === "incoming-webhook" && u.searchParams.get("state") === "slack-code1" && u.searchParams.get("redirect_uri") === "https://site.test/" && u.searchParams.get("client_id") === "123.456" && !r.url.includes("shh");
});
await test("start: only the owner, signed in, of a team that isn't suspended", async () => {
  owner = "someone"; const a = await call("slack-connect", { action: "start", team: "T" }), b = await call("slack-connect", { action: "start", team: "T" }, "bad"), t = await call("slack-connect", { action: "test", team: "T" });
  owner = "U"; const other = await call("slack-connect", { action: "start", team: "T9" }), none = await call("slack-connect", { action: "start" });
  suspended = "2026-01-01"; const c = await call("slack-connect", { action: "start", team: "T" });
  return [a, b, t, other, none, c].map((r) => r.status).join() === "403,401,403,403,403,403" && !did("new_slack_code").length && !posts.length;
});
await test("finish: swaps the code and saves the channel, but not the access token", async () => {
  const r = await call("slack-connect", { action: "finish", state: "slack-code1", code: "abc" }), [saved] = did("save_slack");
  return r.team === "T" && r.channel === "#general" && oauthAsked[0].code === "abc" && oauthAsked[0].redirect_uri === "https://site.test/" && oauthAsked[0].auth === `Basic ${btoa("123.456:shh")}`
    && saved.new_url === HOOK && saved.new_workspace === "Acme HQ" && !JSON.stringify(rpcs).includes("xoxb") && !JSON.stringify(r).includes("secretpart");
});
await test("finish: a wrong or used code gets nowhere near Slack", async () => {
  const r = await call("slack-connect", { action: "finish", state: "slack-nope", code: "abc" }); return r.status === 400 && !oauthAsked.length && !did("save_slack").length;
});
await test("finish: nothing is saved if Slack refuses or gives an odd address", async () => {
  oauth = { ok: false, error: "code_expired" }; const a = await call("slack-connect", { action: "finish", state: "slack-code1", code: "x" });
  const odd = ["https://bad.test/services/T/B/x", "https://hooks.slack.com.bad.test/services/T/B/x", "http://hooks.slack.com/services/T/B/x", "https://hooks.slack.com/services/T/B/x\nhttps://bad.test", undefined];
  const rest = []; for (const url of odd) { oauth = { ok: true, incoming_webhook: { url } }; rest.push((await call("slack-connect", { action: "finish", state: "slack-code1", code: "x" })).status); }
  return a.status === 502 && rest.every((s) => s === 502) && !did("save_slack").length;
});
await test("finish: an odd settings link is left out", async () => {
  oauth.incoming_webhook.configuration_url = "javascript:alert(1)"; await call("slack-connect", { action: "finish", state: "slack-code1", code: "x" }); return did("save_slack")[0].new_settings === null;
});
await test("test message: sent, and names the team safely", async () => {
  const r = await call("slack-connect", { action: "test", team: "T" });
  return r.ok && posts[0].url === HOOK && said().includes("Updates from <Acme> will") && posts[0].body.text.includes("&lt;Acme&gt;") && posts[0].redirect === "manual";
});
await test("test message: the limit is explained, and nothing is sent", async () => {
  testError = { code: "P0001", message: "You've sent enough" }; const r = await call("slack-connect", { action: "test", team: "T" }); return r.status === 400 && r.error === "You've sent enough" && !posts.length;
});
await test("test message: if the app was removed, the connection is stopped", async () => {
  answer = () => new Response("no_service", { status: 404 }); const r = await call("slack-connect", { action: "test", team: "T" }); return r.stopped && did("stop_slack")[0].why === "removed";
});

// sending
await test("updates: say who did what, with links", async () => {
  claims = [team(update("assigned", [ticket(1, { code: "BP" })], { whom: "Bo" }), update("assigned", [ticket(2)], { id: "a2" }), update("comment", [ticket(3)]), update("done", [ticket(4)]), update("new", [ticket(5)]))];
  const r = await call("notify"), links = pieces().filter((p) => p.type === "link");
  return r.sent === 0 && posts.length === 1 && said() === ["Ann gave Bo BP-1 Job 1 on Work", "Ann took TKT-2 Job 2 on Work", "Ann commented on TKT-3 Job 3 on Work", "Ann moved TKT-4 Job 4 to Done on Work", "Ann added TKT-5 Job 5 on Work"].join("\n")
    && links[0].url === "https://site.test/#/b/B/1" && did("claim_slack")[0].teams.join() === "T,T2" && rpcs.length === 1;
});
await test("updates: many together are one line, counting each ticket once", async () => {
  claims = [team(update("done", [1, 2, 3].map((n) => ticket(n))), update("done", [3, 4, 5].map((n) => ticket(n))))]; await call("notify");
  return said() === "Ann moved 5 tickets to Done on Work" && pieces().find((p) => p.type === "link")!.url === "https://site.test/#/b/B";
});
await test("updates: tickets on several boards are counted without naming one", async () => {
  claims = [team(update("done", [1, 2, 3, 4].map((n) => ticket(n, { board_id: `B${n}`, board: `W${n}` }))))]; await call("notify"); return said() === "Ann moved 4 tickets to Done";
});
await test("updates: a busy time is cut short at ten lines", async () => {
  claims = [team(...Array.from({ length: 14 }, (_, i) => update("comment", [ticket(i)], { actor: `P${i}` })))]; await call("notify"); const l = said().split("\n"); return l.length === 11 && l[10] === "And 4 more updates.";
});
await test("updates: nothing is sent if every ticket has gone", async () => { claims = [team(update("done", []), update("comment", []))]; await call("notify"); return !posts.length; });
await test("updates: what people typed can't make links, mentions or markup", async () => {
  const nasty = "<!channel> <https://bad.test|Click> *x* & @here"; claims = [team(update("assigned", [ticket(1, { title: nasty, board: nasty })], { actor: nasty, whom: nasty }))]; await call("notify");
  const b = posts[0].body, kinds = new Set(pieces().map((p) => p.type));
  return [...kinds].sort().join() === "link,text" && pieces().filter((p) => p.type === "link").every((p) => p.url === "https://site.test/#/b/B/1") && !/[<>]/.test(b.text) && b.text.includes("&lt;!channel&gt;") && b.text.includes("&amp;") && b.unfurl_links === false;
});
await test("updates: long titles are shortened, without breaking an emoji", async () => {
  claims = [team(update("new", [ticket(1, { title: "😀".repeat(300) })]))]; await call("notify"); const t = pieces().find((p) => p.type === "link")!.text; return [...t].length === 156 && t.endsWith("😀…");
});

// when Slack says no
const outcome = async (a: () => Response) => { reset(); answer = a; claims = [team(update("done", [ticket(1)]))]; const r = await call("notify"); return [r.status, did("retry_slack")[0]?.secs, did("stop_slack")[0]?.why].join(); };
await test("busy: waits as long as Slack asks", async () => await outcome(() => new Response("", { status: 429, headers: { "retry-after": "42" } })) === "200,42," && did("retry_slack")[0].ids.join() === "done1");
await test("down, or can't be reached: tries again later", async () => await outcome(() => new Response("rollup_error", { status: 500 })) === "200,60," && await outcome(() => { throw new TypeError(`error sending request for url (${HOOK})`); }) === "200,60,");
await test("gone, archived or blocked: stops, with the reason", async () => await outcome(() => new Response("no_service", { status: 404 })) === "200,,removed" && await outcome(() => new Response("channel_is_archived", { status: 410 })) === "200,,archived"
  && await outcome(() => new Response("action_prohibited", { status: 403 })) === "200,,blocked" && await outcome(() => new Response("invalid_token", { status: 403 })) === "200,,removed" && await outcome(() => new Response("no_team", { status: 400 })) === "200,,removed");
await test("a message Slack can't read is dropped, and the connection kept", async () => await outcome(() => new Response("invalid_payload", { status: 400 })) === "200,," && await outcome(() => new Response(null, { status: 302, headers: { location: "https://bad.test" } })) === "200,,");
await test("one team's problem doesn't stop another's updates", async () => {
  let n = 0; answer = () => ++n === 1 ? new Response("no_service", { status: 404 }) : new Response("ok"); claims = [team(update("done", [ticket(1)])), { ...team(update("done", [ticket(2)])), team_id: "T2" }]; await call("notify"); return posts.length === 2 && did("stop_slack").length === 1;
});
await test("nothing is ever sent anywhere but Slack", async () => { claims = [{ ...team(update("done", [ticket(1)])), url: "https://bad.test/services/T/B/x" }]; await call("notify"); return !posts.length && !unknown.length; });
const mail = { id: "n", kind: "owner", actor_name: "Ann", body: "", team_members: { name: "Bo", email: "b@x.com" }, teams: { name: "Acme" }, tickets: null };
await test("emails still go when Slack fails, or its migration hasn't been run", async () => {
  waiting = [mail]; claimError = true; const a = await call("notify"); waiting = [mail]; claimError = false; claims = [team(update("done", [ticket(1)]))]; answer = () => { throw new Error("no"); }; const b = await call("notify"); return a.sent === 1 && b.sent === 1 && emails.length === 2;
});
await test("a comment's formatting marks are left out of its email, and a link shows where it goes", async () => {
  claims = []; answer = () => reply("ok");
  waiting = [{ ...mail, kind: "comment", body: "**Big _job_** <b>\n- see [the page](https://x.com/a_(b)) my_file_name 2**3", tickets: { ...ticket(1), num: 1, title: "Job", board_id: "b", boards: { name: "Work" } } }];
  await call("notify"); const sent = JSON.stringify(emails.at(-1));
  return sent.includes("Big job <b>\\n- see the page (https://x.com/a_(b)) my_file_name 2**3") && sent.includes("Big job &lt;b&gt;") && !sent.includes('href=\\"https://x.com');
});
await test("finished tickets: one, or several together, with the title made safe", async () => {
  const done = (body: string) => ({ ...mail, kind: "finished", body, tickets: { num: 1, title: "<b>Hall</b>", board_id: "B", boards: { name: "R&D", code: "RD" } } });
  waiting = [done(""), done("2")]; await call("notify"); const [a, b] = emails;
  return a.subject === "Ann finished a ticket you added: RD-1 <b>Hall</b>" && a.text.includes("Ann finished a ticket you added on R&D:") && a.text.includes("https://site.test/#/b/B/1") && a.html.includes("Your ticket is finished") && a.html.includes("&lt;b&gt;Hall") && !a.html.includes("<b>Hall")
    && b.subject === "Ann finished 3 tickets you added" && b.text.includes("Ann finished 3 tickets you added on R&D, including this one:") && b.html.includes("Your tickets are finished") && !/\n2\n/.test(b.text);
});
await test("followed tickets: says they follow it, one or several", async () => {
  const done = (body: string) => ({ ...mail, kind: "followed", body, tickets: { num: 1, title: "<b>Hall</b>", board_id: "B", boards: { name: "R&D", code: "RD" } } });
  waiting = [done(""), done("2")]; await call("notify"); const [a, b] = emails;
  return a.subject === "Ann finished a ticket you follow: RD-1 <b>Hall</b>" && a.text.includes("Ann finished a ticket you follow on R&D:") && a.html.includes("A ticket you follow is finished") && !a.html.includes("<b>Hall")
    && b.subject === "Ann finished 3 tickets you follow" && b.html.includes("Tickets you follow are finished") && !/\n2\n/.test(b.text);
});
await test("joining: the owner is told who and which team, and sent to the Team tab", async () => {
  waiting = [{ ...mail, kind: "joined", actor_name: "<i>Bo", teams: { name: "A&B" } }]; await call("notify"); const [m] = emails;
  return m.subject === "<i>Bo has joined A&B on Kanbarn" && m.html.includes("&lt;i&gt;Bo") && m.html.includes("A&amp;B") && !m.html.includes("<i>Bo") && m.html.includes('href="https://site.test/#/account/team"') && !m.text.includes("owner");
});
const due = (n: number, late: boolean, title = `Job ${n}`) => ({ late, num: n, title, board_id: "B", board: "R&D", code: "RD" });
await test("reminders: one email each, late ones first, with links and nothing typed left raw", async () => {
  reminders = [{ id: "r1", email: "a@x.com", name: "Ann", total: 22, items: [due(1, true, "<b>Hall</b>"), due(2, false)] }, { id: "r2", email: "b@x.com", name: "Bo", total: 1, items: [due(3, false)] }];
  const r = await call("remind"), [a, b] = emails;
  return r.status === 200 && JSON.stringify(r) === '{"status":200,"ok":true}' && emails.length === 2 && a.to[0] === "a@x.com" && a.subject === "22 tickets are due tomorrow or now late"
    && a.text.includes("RD-1 <b>Hall</b> (R&D)") && a.text.indexOf("RD-1") < a.text.indexOf("RD-2") && a.text.includes("https://site.test/#/b/B/2") && a.text.includes("And 20 more") && a.html.includes("&lt;b&gt;Hall") && !a.html.includes("<b>Hall") && a.html.includes("R&amp;D")
    && b.subject === "Due tomorrow: RD-3 Job 3" && b.html.includes('href="https://site.test/#/b/B/3"') && b.from === "Kanbarn <t@site.test>" && !did("release_reminders").length;
});
await test("reminders: put back if they can't be sent, and nothing sent when there are none", async () => {
  reminders = [{ id: "r1", email: "a@x.com", name: "Ann", total: 1, items: [due(1, true)] }]; mailDown = true; await call("remind"); const back = did("release_reminders"); mailDown = false; reminders = []; await call("remind");
  return JSON.stringify(back) === '[{"ids":["r1"]}]' && !emails.length;
});
await test("every request was one the stand-ins know", () => { if (unknown.length) console.log(unknown); return !unknown.length; });
Deno.exit(failed ? 1 : 0);
