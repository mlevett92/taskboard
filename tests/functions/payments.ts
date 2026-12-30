// Runs the real server functions against stand-ins for Stripe and Supabase.
//   deno run -A tests/functions/payments.ts
// Nothing leaves this computer. Every request the functions make is answered here.
// To test another copy of the functions, give its folder as an argument.

const root = Deno.args[0] ? `file://${await Deno.realPath(Deno.args[0])}/` : new URL("../../supabase/functions/", import.meta.url).href;
for (const [k, v] of Object.entries({
  SUPABASE_URL: "https://db.test", SUPABASE_ANON_KEY: "anon", SUPABASE_SERVICE_ROLE_KEY: "service",
  SUPABASE_PUBLISHABLE_KEYS: '{"default":"sb_publishable_test"}', SUPABASE_SECRET_KEYS: '{"other":"sb_no","default":"sb_secret_test"}',
  STRIPE_SECRET_KEY: "sk_test_x", STRIPE_WEBHOOK_SECRET: "whsec_x", SITE_URL: "https://site.test",
  RESEND_API_KEY: "re", NOTIFY_FROM: "Kanbarn <t@site.test>",
})) Deno.env.set(k, v);

// deno-lint-ignore-file no-explicit-any
type Row = Record<string, any>;
let db: Record<string, Row[]>, stripeData: Record<"customers" | "sessions" | "subs" | "refunds", Row[]>;
let isAdmin = true, deleted: string[] = [], notes: any[] = [], asked: any[] = [], emails: any[] = [], cleared: string[] = [];
let n = 0, clock = 0, fail = "", unknown: string[] = [];
const answers = new Map<string, Row>();   // replies already given, by idempotency key
const PRICE: Row = { p2: 199, p8: 499 };

function reset() {
  isAdmin = true; deleted = []; notes = []; asked = []; emails = []; cleared = []; fail = ""; answers.clear(); clock = Math.floor(Date.now() / 1000) - 60;
  db = {
    plans: [{ id: "team2", seats: 2, price_pence: 199, stripe_price_id: "p2" }, { id: "team8", seats: 8, price_pence: 499, stripe_price_id: "p8" }],
    teams: [{ id: "T", name: "Acme", owner_id: "U" }], team_members: [{ team_id: "T", user_id: "U" }], team_invites: [], subscriptions: [], banned_people: [], site_admins: [], notifications: [],
  };
  stripeData = { customers: [], sessions: [], subs: [], refunds: [] };
}
const reply = (body: unknown, status = 200, headers = {}) => new Response(body === null ? null : JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });
const bad = (code: string, status = 400) => reply({ error: { type: "invalid_request_error", code, message: code } }, status);

// The admin function only takes real IDs, so it's sent these. The stand-in knows them by the short names.
const IDS: Row = Object.fromEntries(["U", "M", "BOSS", "gone"].map((x, i) => [x, `0000000${i}-0000-4000-8000-000000000000`]));
const keysUsed = new Set<string>();       // each kind of key and sign-in the database was sent
function database(url: URL, method: string, body: any, headers: Headers) {
  keysUsed.add(`${headers.get("apikey")} ${headers.get("authorization") ? "with a sign-in" : "alone"}`);
  if (/^Bearer sb_/.test(headers.get("authorization") ?? "")) keysUsed.add("a key sent as a sign-in");
  if (url.pathname === "/auth/v1/user") return reply({ id: "U", email: "ann@x.com" });
  if (url.pathname.startsWith("/auth/v1/admin/users/")) {
    const last = url.pathname.split("/").pop()!, id = Object.keys(IDS).find((k) => IDS[k] === last) ?? last; if (method === "GET") return id === "gone" ? reply({ msg: "not found" }, 404) : reply({ id, email: `${id}@x.com`.toLowerCase() });
    if (db.teams.some((t) => t.owner_id === id)) { const gone = db.teams.filter((t) => t.owner_id === id).map((t) => t.id); db.teams = db.teams.filter((t) => t.owner_id !== id); db.subscriptions = db.subscriptions.filter((s) => !gone.includes(s.team_id)); }
    deleted.push(id!); return reply({});
  }
  if (url.pathname === "/auth/v1/invite") { emails.push(["invite", body.email, body.data?.invited_to]); return reply({ id: "new" }); }
  if (url.pathname.startsWith("/storage/")) { if (body.prefix !== undefined) cleared.push(body.prefix); return reply([]); }
  if (url.pathname === "/rest/v1/rpc/my_admin") return reply({ admin: true, verified: isAdmin });
  if (url.pathname === "/rest/v1/rpc/claim_slack") return reply([]);   // tested in slack.ts
  if (url.pathname.startsWith("/rest/v1/rpc/")) {
    const name = url.pathname.split("/").pop()!; notes.push([name, body.what ?? body.new_plan, body.about_what]);
    if (name === "add_invite") { asked.push([headers.get("x-team"), body.invite_email]); return reply("i1"); }
    if (name === "set_free_plan") { if (body.new_plan === "team2") return reply({ code: "P0001", message: "That size is too small." }, 400); db.teams[0].free_plan = body.new_plan; }
    return reply(null, 204);
  }
  const table = url.pathname.replace("/rest/v1/", ""), rows = db[table];
  const hits = rows.filter((r) => [...url.searchParams].every(([k, v]) =>
    v.startsWith("eq.") ? String(r[k]) === v.slice(3) : v.startsWith("in.(") ? v.slice(4, -1).split(",").includes(String(r[k])) : v === "is.null" ? r[k] == null : true));
  if (method === "HEAD") return new Response(null, { headers: { "content-range": `*/${hits.length}` } });
  if (method === "GET") return headers.get("accept")?.includes("object") ? reply(hits[0]) : reply(hits);
  if (method === "POST") {
    const old = rows.find((r) => r.team_id === body.team_id);
    if (!old) rows.push({ stripe_customer_id: null, stripe_subscription_id: null, ...body });
    else if (!headers.get("prefer")?.includes("ignore-duplicates")) Object.assign(old, body);
    return reply(null, 201);
  }
  if (method === "DELETE") { db[table] = rows.filter((r) => !hits.includes(r)); if (table === "teams") db.subscriptions = db.subscriptions.filter((s) => !hits.some((t) => t.id === s.team_id)); return reply(null, 204); }
  if (method === "PATCH") { hits.forEach((r) => Object.assign(r, body)); return reply(hits); }
  unknown.push(`${method} ${url}`); return reply({}, 500);
}

function stripeApi(url: URL, method: string, form: URLSearchParams, headers: Headers) {
  const [, , kind, a, b, c] = url.pathname.split("/"), q = url.searchParams, d = stripeData;
  const key = headers.get("idempotency-key") ?? "", named = key.startsWith("duplicate-");
  if (named && answers.has(key)) return reply(answers.get(key));
  if (fail && `${method} ${url.pathname}`.includes(fail)) return bad("broken");
  const list = (all: Row[]) => reply({ object: "list", data: all, has_more: false });
  const mine = (all: Row[]) => all.filter((x) => x.customer === q.get("customer") && (!q.get("status") || q.get("status") === "all" || x.status === q.get("status")));
  if (kind === "customers" && method === "POST") { const x = { id: `cus_${++n}` }; d.customers.push(x); return reply(x); }
  if (kind === "customers" && method === "DELETE") { d.customers = d.customers.filter((x) => x.id !== a); return reply({ id: a, deleted: true }); }
  if (kind === "checkout" && !b && method === "POST") {
    const x = { id: `cs_${++n}`, created: clock, status: "open", customer: form.get("customer"), price: form.get("line_items[0][price]"), team: form.get("client_reference_id"), url: `https://pay.test/${n}` };
    d.sessions.push(x); return reply(x);
  }
  if (kind === "checkout" && !b) return list(mine(d.sessions));
  if (kind === "checkout") {
    const x = d.sessions.find((x) => x.id === b)!;
    if (c === "expire") { if (x.status !== "open") return bad("not_open"); x.status = "expired"; }
    return reply(x);
  }
  if (kind === "subscriptions" && !a) return list(mine(d.subs));
  if (kind === "subscriptions") {
    const x = d.subs.find((x) => x.id === a); if (!x) return bad("resource_missing", 404);
    if (method === "DELETE") { if (x.status === "canceled") return bad("resource_missing", 404); x.status = "canceled"; }
    if (method === "POST" && form.get("cancel_at_period_end")) x.cancel_at_period_end = true;
    else if (method === "POST") x.items.data[0].price = { id: form.get("items[0][price]"), unit_amount: PRICE[form.get("items[0][price]")!] };
    return reply(x);
  }
  if (kind === "invoices") { const x = d.subs.find((x) => x.latest_invoice === a)!; return reply({ id: a, amount_paid: x.paid, payment_intent: `pi_${x.id}` }); }
  if (kind === "refunds") {
    const pi = form.get("payment_intent");
    if (d.refunds.some((x) => x.payment_intent === pi)) return bad("charge_already_refunded");
    const x = { id: `re_${++n}`, payment_intent: pi }; d.refunds.push(x); if (named) answers.set(key, x); return reply(x);
  }
  unknown.push(`${method} ${url}`); return bad("unknown");
}

// Replies take a random moment, so requests made together overlap differently each time.
const pause = () => new Promise((r) => setTimeout(r, Math.random() * 3));
globalThis.fetch = async (input: any, init?: any) => {
  const req = new Request(input, init), url = new URL(req.url), text = await req.text();
  await pause();
  const out = url.host === "api.stripe.com" ? stripeApi(url, req.method, new URLSearchParams(text), req.headers)
    : url.host === "api.resend.com" ? (emails.push(...JSON.parse(text)), reply({}))
    : url.host === "db.test" ? database(url, req.method, text && text[0] === "{" ? JSON.parse(text) : {}, req.headers)
    : (unknown.push(req.url), reply({}, 500));
  await pause();
  return out;
};

const handlers: Record<string, (r: Request) => Promise<Response>> = {};
let loading = "";
Object.defineProperty(Deno, "serve", { configurable: true, value: (h: any) => { handlers[loading] = h; } });
for (loading of ["create-checkout", "stripe-webhook", "delete-account", "admin-account", "delete-team", "invite-member", "notify", "billing-portal", "list-invoices"]) {
  try { await import(`${root}${loading}/index.ts`); } catch (e) { if (!/admin-account|delete-team/.test(loading)) throw e; }  // older copies don't have them
}
const { stripe } = await import(`${root}_shared/shared.ts`);
const log = console.error; console.error = () => {}; console.warn = () => {};

const call = async (name: string, body = {}) => {
  const r = await handlers[name](new Request("https://fn.test", { method: "POST", headers: { Authorization: "Bearer t" }, body: JSON.stringify(body) }));
  return { status: r.status, ...(await r.json()) } as Row;
};
const open = (plan = "team2") => call("create-checkout", { plan });
async function tell(type: string, object: Row) {
  const payload = JSON.stringify({ id: `evt_${++n}`, object: "event", type, data: { object } });
  const header = await stripe.webhooks.generateTestHeaderStringAsync({ payload, secret: "whsec_x" });
  return (await handlers["stripe-webhook"](new Request("https://fn.test", { method: "POST", headers: { "stripe-signature": header }, body: payload }))).status;
}
// Someone pays on a payment page. Returns null if the page has been closed.
function pay(url: string) {
  const s = stripeData.sessions.find((x) => x.url === url)!;
  if (s.status !== "open") return null;
  s.status = "complete";
  return subscribe(s.customer, s.price, s);
}
function subscribe(customer: string, price: string, session?: Row) {
  const id = `sub_${++n}`;
  const sub = { id, object: "subscription", created: ++clock, customer, status: "active", metadata: { team_id: "T" }, latest_invoice: `in_${id}`, paid: PRICE[price],
    cancel_at_period_end: false, current_period_end: clock + 31536000, items: { data: [{ id: `si_${id}`, price: { id: price, unit_amount: PRICE[price] } }] }, session };
  stripeData.subs.push(sub); return sub;
}
const told = (sub: Row) => Promise.all([tell("customer.subscription.created", { id: sub.id }),
  tell("checkout.session.completed", { id: "cs", mode: "subscription", subscription: sub.id, client_reference_id: "T" })]);
const live = () => stripeData.subs.filter((s) => s.status === "active");
const kept = () => stripeData.subs.filter((s) => s.paid && !stripeData.refunds.some((r) => r.payment_intent === `pi_${s.id}`)).length;
const record = () => db.subscriptions[0];

let failed = 0;
const check = (name: string, ok: boolean) => { if (!ok) failed++; console.log(`${ok ? "PASS" : "FAIL"} ${name}`); };
async function test(name: string, run: () => Promise<boolean>, times = 1) {
  let ok = true;
  for (let i = 0; i < times && ok; i++) { reset(); try { ok = await run(); } catch (e) { ok = false; log(name, e); } }
  check(name, ok);
}

await test("one payment gives the team its plan", async () => {
  const a = await open(); const sub = pay(a.url)!; const codes = await told(sub);
  return codes.every((c) => c === 200) && record().plan === "team2" && record().status === "active" && record().stripe_subscription_id === sub.id && kept() === 1;
});
await test("opening a second payment page closes the first", async () => {
  const a = await open(), b = await open("team8");
  return !!b.url && pay(a.url) === null && pay(b.url) !== null && stripeData.customers.length === 1;
});
await test("can't start paying again before our own record catches up", async () => {
  pay((await open()).url); const b = await open("team8");
  return b.status === 409 && /already has a plan/.test(b.error) && stripeData.sessions.every((s) => s.status !== "open");
});
await test("two tabs at the same moment: at most one page can be paid, one customer", async () => {
  const both = await Promise.all([open(), open("team8")]);
  const paid = both.filter((r) => r.url).map((r) => pay(r.url)).filter(Boolean);
  return paid.length <= 1 && both.some((r) => r.url) && stripeData.customers.length === 1;
}, 150);
await test("a page paid while another is being opened: charged once", async () => {
  const a = await open(); const later = open("team8");
  await new Promise((r) => setTimeout(r, Math.random() * 60));
  const first = pay(a.url), b = await later, second = b.url ? pay(b.url) : null;
  return (first ? 1 : 0) + (second ? 1 : 0) === 1;
}, 150);
await test("if two payments still get through, the second is refunded and ended", async () => {
  await open(); const c = record().stripe_customer_id, a = subscribe(c, "p2"), b = subscribe(c, "p8");
  await Promise.all([told(a), told(b)]); await told(b);
  return live().length === 1 && live()[0].id === a.id && stripeData.refunds.length === 1 && stripeData.refunds[0].payment_intent === `pi_${b.id}` && record().stripe_subscription_id === a.id && record().plan === "team2";
}, 60);
await test("the same under two Stripe customers", async () => {
  await open(); const a = subscribe(record().stripe_customer_id, "p2"); await told(a); const b = subscribe("cus_other", "p8"); await told(b);
  return live().length === 1 && live()[0].id === a.id && kept() === 1 && record().stripe_subscription_id === a.id;
});
await test("a refund that fails is tried again", async () => {
  await open(); const c = record().stripe_customer_id, a = subscribe(c, "p2"); await told(a); const b = subscribe(c, "p8");
  fail = "POST /v1/refunds"; const first = await tell("customer.subscription.created", { id: b.id }); const still = live().length === 2;
  fail = ""; const again = await tell("customer.subscription.created", { id: b.id });
  return first === 500 && still && again === 200 && live().length === 1 && kept() === 1;
});
await test("so is an ending that fails, without refunding twice", async () => {
  await open(); const c = record().stripe_customer_id, a = subscribe(c, "p2"); await told(a); const b = subscribe(c, "p8");
  fail = `DELETE /v1/subscriptions/${b.id}`; const first = await tell("customer.subscription.created", { id: b.id });
  fail = ""; answers.clear(); const again = await tell("customer.subscription.created", { id: b.id });
  return first === 500 && again === 200 && live().length === 1 && stripeData.refunds.length === 1;
});
await test("an old duplicate is left for a person to look at", async () => {
  await open(); const c = record().stripe_customer_id, a = subscribe(c, "p2"), b = subscribe(c, "p8");
  a.created -= 40 * 86400; b.created -= 30 * 86400; await told(b);
  return live().length === 2 && !stripeData.refunds.length && record().stripe_subscription_id === a.id;
});
await test("paying again after a plan has ended works, and nothing is refunded", async () => {
  const a = pay((await open()).url)!; await told(a); a.status = "canceled"; await tell("customer.subscription.deleted", { id: a.id });
  const ended = record().status === "canceled"; const b = pay((await open("team8")).url)!; await told(b);
  await tell("customer.subscription.deleted", { id: a.id });   // arrives late
  return ended && record().stripe_subscription_id === b.id && record().plan === "team8" && record().status === "active" && !stripeData.refunds.length;
});
await test("changing plan keeps the one subscription", async () => {
  const a = pay((await open()).url)!; await told(a); const r = await open("team8"); await tell("customer.subscription.updated", { id: a.id });
  return r.changed && live().length === 1 && record().plan === "team8" && !stripeData.refunds.length;
});
await test("a suspended team can't start paying", async () => {
  db.teams[0].suspended_at = "2026-01-01"; const r = await open();
  return r.status === 403 && !stripeData.sessions.length;
});
await test("deleting the account closes open payment pages", async () => {
  const a = await open(); const r = await call("delete-account");
  return r.ok && pay(a.url) === null;
});
await test("and ends a plan we hadn't heard about yet", async () => {
  pay((await open()).url); const r = await call("delete-account");
  return r.ok && live().length === 0;
});
const manage = (body: Row) => call("admin-account", { why: "Because", ...body, ...(body.person ? { person: IDS[body.person] ?? body.person } : {}) });
const paying = async () => { const a = pay((await open("team8")).url)!; await told(a); return a; };
await test("admin: refused without the second step, or without a reason", async () => {
  await paying(); isAdmin = false; const a = await manage({ action: "delete", person: "U", email: "u@x.com" }); isAdmin = true;
  const b = await manage({ action: "delete", person: "U", email: "u@x.com", why: " " });
  return a.status === 403 && b.status === 400 && !deleted.length && live().length === 1;
});
await test("admin: a banned person can't use any of it", async () => {
  db.banned_people = [{ user_id: "U" }];
  return (await open()).status === 401 && (await call("delete-account")).status === 401 && (await manage({ action: "free", team: "T", plan: "team8" })).status === 401;
});
await test("admin: deleting an owner ends the plan and takes the team", async () => {
  await paying(); const r = await manage({ action: "delete", person: "U", email: " U@X.com " });
  return r.ok && live().length === 0 && deleted.join() === "U" && !db.teams.length && notes.some((x) => x[1] === "Deleted an account" && x[2] === "u***@x.com, with the team Acme");
});
await test("admin: deleting a member leaves the team and its plan alone", async () => {
  await paying(); const r = await manage({ action: "delete", person: "M", email: "m@x.com" });
  return r.ok && deleted.join() === "M" && live().length === 1 && db.teams.length === 1;
});
await test("admin: the wrong email, an admin, or someone already gone isn't deleted", async () => {
  db.site_admins = [{ user_id: "BOSS" }];
  const a = await manage({ action: "delete", person: "U", email: "other@x.com" }), b = await manage({ action: "delete", person: "BOSS", email: "boss@x.com" }), c = await manage({ action: "delete", person: "gone", email: "x" });
  return a.status === 400 && b.status === 409 && c.status === 404 && !deleted.length;
});
await test("admin: only a real ID is looked up", async () => {
  const all = await Promise.all(["U", "../../../rest/v1/teams", `${IDS.U}/../x`, "", { id: IDS.U }].map((person) => call("admin-account", { why: "Because", action: "delete", person, email: "u@x.com" })));
  return all.every((r) => r.status === 404) && !deleted.length && !unknown.length;
});
await test("admin: if Stripe can't end the plan, nothing is deleted", async () => {
  await paying(); fail = "DELETE /v1/subscriptions"; const r = await manage({ action: "delete", person: "U", email: "u@x.com" });
  return r.status === 500 && !deleted.length && db.teams.length === 1;
});
await test("admin: free for life gives the plan, then stops the payments", async () => {
  await paying(); const small = await manage({ action: "free", team: "T", plan: "team2" }); const before = live().length;
  fail = "DELETE /v1/subscriptions"; const first = await manage({ action: "free", team: "T", plan: "team8" }); fail = "";
  const again = await manage({ action: "free", team: "T", plan: "team8" }); const buy = await open();
  return small.status === 400 && before === 1 && first.status === 502 && again.ok && live().length === 0 && db.teams[0].free_plan === "team8" && buy.status === 409;
});
await test("admin: downgrading to free keeps the plan until the year ends", async () => {
  const a = await paying(); const r = await manage({ action: "downgrade", team: "T", plan: "free" }); await tell("customer.subscription.updated", { id: a.id });
  return r.ok && live().length === 1 && record().cancel_at_period_end === true && record().plan === "team8";
});
await test("admin: downgrading to a smaller plan, but never a bigger one or too small", async () => {
  const a = await paying(); db.team_members = ["U", "M", "N"].map((user_id) => ({ team_id: "T", user_id })); const tight = await manage({ action: "downgrade", team: "T", plan: "team2" });
  db.team_members.pop(); const same = await manage({ action: "downgrade", team: "T", plan: "team8" }), r = await manage({ action: "downgrade", team: "T", plan: "team2" }); await tell("customer.subscription.updated", { id: a.id });
  return tight.status === 409 && same.status === 400 && r.ok && record().plan === "team2" && live().length === 1;
});
// Someone who owns two teams, and is in a third.
const more = () => {
  db.teams.push({ id: "T2", name: "Second", owner_id: "U" }, { id: "T3", name: "Theirs", owner_id: "X" });
  db.team_members.push({ team_id: "T2", user_id: "U" }, { team_id: "T3", user_id: "U" }, { team_id: "T3", user_id: "X" });
};
await test("several teams: a payment is for the one that's open", async () => {
  more(); const r = await call("create-checkout", { plan: "team2", team: "T2" });
  return !!r.url && stripeData.sessions[0].team === "T2" && db.subscriptions.length === 1 && db.subscriptions[0].team_id === "T2";
});
await test("several teams: nothing is guessed, and only owners can pay", async () => {
  more(); const all = await Promise.all(["create-checkout", "billing-portal", "list-invoices", "delete-team"].flatMap((f) => [call(f, { plan: "team2" }), call(f, { plan: "team2", team: "T3" }), call(f, { plan: "team2", team: "nope" })]));
  return all.every((r) => r.status === 403) && !stripeData.sessions.length && db.teams.length === 3;
});
await test("several teams: deleting one ends its plan and leaves the rest", async () => {
  const a = await paying(); more(); const second = await call("delete-team", { team: "T2" }), still = live().length === 1 && db.teams.length === 2 && cleared.join() === "T2";
  const first = await call("delete-team", { team: "T" });
  return second.ok && still && first.ok && a.status === "canceled" && db.teams.map((t) => t.id).join() === "T3" && !deleted.length;
});
await test("several teams: one with people in it, or suspended, isn't deleted", async () => {
  more(); db.team_members.push({ team_id: "T2", user_id: "M" }); db.teams[0].suspended_at = "2026-01-01";
  const a = await call("delete-team", { team: "T2" }), b = await call("delete-team", { team: "T" });
  return a.status === 409 && b.status === 403 && db.teams.length === 3 && !cleared.length;
});
await test("several teams: if Stripe can't end the plan, the team isn't deleted", async () => {
  await paying(); fail = "DELETE /v1/subscriptions"; const r = await call("delete-team", { team: "T" });
  return r.status === 500 && db.teams.length === 1 && !cleared.length;
});
await test("several teams: an account isn't deleted while any of them has other people", async () => {
  await paying(); more(); db.team_members.push({ team_id: "T2", user_id: "M" }); const r = await call("delete-account");
  const kept = r.status === 409 && /Second/.test(r.error) && !deleted.length && live().length === 1 && !cleared.length;
  db.team_members.pop(); const again = await call("delete-account");
  return kept && again.ok && deleted.join() === "U" && live().length === 0 && cleared.sort().join() === "T,T2" && db.teams.map((t) => t.id).join() === "T3";
});
await test("several teams: an invitation is to the one that's open", async () => {
  more(); const r = await call("invite-member", { email: "New@X.com", team: "T2" });
  return r.ok && r.emailed && asked.join() === "T2,new@x.com" && emails[0].join() === "invite,new@x.com,Second";
});
await test("several teams: waiting emails go out for each, but not for other teams", async () => {
  more(); const one = (id: string, team_id: string) => ({ id, team_id, kind: "owner", actor_name: "Ann", body: "", sent_at: null, team_members: { name: "Bo", email: `${id}@x.com` }, teams: { name: team_id }, tickets: null });
  db.notifications = [one("a", "T"), one("b", "T3"), one("c", "OTHER")]; const r = await call("notify");
  return r.sent === 2 && emails.map((e) => e.to[0]).join() === "a@x.com,b@x.com" && db.notifications[2].sent_at === null;
});
await test("emails: what people typed can't add links or change the look", async () => {
  const nasty = `<a href="https://bad.test">Click</a> & "more"`;
  db.notifications = ["assigned", "comment", "owner", "mention"].map((kind) => ({ id: kind, team_id: "T", kind, actor_name: nasty, body: kind === "comment" || kind === "mention" ? `${nasty}\nline two` : "", sent_at: null, team_members: { name: "Bo", email: "bo@x.com" },
    teams: { name: nasty }, tickets: kind === "owner" ? null : { num: 7, title: nasty, board_id: "B", boards: { name: nasty } } }));
  const r = await call("notify"), links = (html: string) => [...html.matchAll(/<a [^>]*href="([^"]*)"/g)].map((m) => m[1]);
  return r.sent === 4 && / mentioned you on TKT-007/.test(emails[3].subject) && emails[3].html.includes("mentioned you in a comment") && emails[3].text.includes("mentioned you in a comment") && emails.every((e) => !/bad\.test"/.test(e.html) && !e.html.includes("<a href=\"https://bad") && links(e.html).length === 2 && links(e.html).every((l) => l.startsWith("https://site.test/#/")) && e.html.includes("&lt;a href=&quot;https://bad.test&quot;&gt;"))
    && links(emails[0].html)[0] === "https://site.test/#/b/B/7" && emails[1].html.includes("<br>line two") && emails.every((e) => e.text.includes("https://site.test/#/"));
});
if (!Deno.args[0]) {
  const { loginEmails } = await import("../../supabase/emails/build.ts"), made = loginEmails("https://kanbarn.com");
  check("emails: the login ones to paste into Supabase are up to date", Object.keys(made).length === 4 && Object.entries(made).every(([name, html]) => Deno.readTextFileSync(new URL(`../../supabase/emails/${name}.html`, import.meta.url)) === html));
}
check("keys: only the new ones are used, and never sent as a sign-in", [...keysUsed].sort().join() === "sb_publishable_test with a sign-in,sb_secret_test alone");
for (const [what, value] of [["missing", ""], ["unreadable", "oops"], ["empty", "{}"]]) {
  Deno.env.set("SUPABASE_SECRET_KEYS", value); keysUsed.clear(); reset();
  const { admin } = await import(`${root}_shared/shared.ts?${what}`); await admin.from("teams").select("id");
  check(`keys: the old one still works if the new ones are ${what}`, [...keysUsed].join() === "service with a sign-in");
}
reset();
check("a forged message from Stripe is refused", (await handlers["stripe-webhook"](new Request("https://fn.test", { method: "POST", headers: { "stripe-signature": "t=1,v1=00" }, body: "{}" }))).status === 400);
check("every request was one the stand-ins know", unknown.length === 0); if (unknown.length) console.log([...new Set(unknown)]);
Deno.exit(failed ? 1 : 0);
