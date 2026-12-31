// Runs the contact function against stand-ins for Cloudflare, Resend and Supabase.
//   deno run -A tests/functions/contact.ts
// Nothing leaves this computer. Every request the function makes is answered here.
// deno-lint-ignore-file no-explicit-any
for (const [k, v] of Object.entries({
  SUPABASE_URL: "https://db.test", SUPABASE_PUBLISHABLE_KEYS: '{"default":"sb_publishable_test"}', SUPABASE_SECRET_KEYS: '{"default":"sb_secret_test"}',
  SITE_URL: "https://www.site.test", RESEND_API_KEY: "re", NOTIFY_FROM: "Kanbarn <t@site.test>", TURNSTILE_SECRET_KEY: "shh",
})) Deno.env.set(k, v);
Deno.env.delete("SUPPORT_EMAIL");

type Row = Record<string, any>;
let checks: Row[] = [], saves: Row[] = [], emails: Row[] = [], marks: string[] = [], unknown: string[] = [], logged = "", mailDown = false, send = true, saveError: Row | null = null, cloudflare: () => Response;
const reply = (body: unknown, status = 200) => new Response(body === null ? null : JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
function reset() {
  checks = []; saves = []; emails = []; marks = []; logged = ""; mailDown = false; send = true; saveError = null;
  cloudflare = () => { const { response } = checks.at(-1)!; return reply(response === "good" ? { success: true, "error-codes": [] } : { success: false, "error-codes": ["invalid-input-response"] }); };
}
globalThis.fetch = async (input: any, init?: any) => {
  const req = new Request(input, init), url = new URL(req.url), text = await req.text();
  if (req.url === "https://challenges.cloudflare.com/turnstile/v0/siteverify") { checks.push(JSON.parse(text)); return cloudflare(); }
  if (url.host === "api.resend.com") { if (mailDown) return reply({ message: "no" }, 500); emails.push(...JSON.parse(text)); return reply({}); }
  if (url.pathname === "/rest/v1/rpc/save_contact") {
    const a = JSON.parse(text); saves.push(a);
    return saveError ? reply(saveError, 400) : reply({ id: "m1", name: a.person, email: a.addr, topic: a.about, body: a.words, send });
  }
  if (url.pathname === "/rest/v1/contact_messages" && req.method === "PATCH") { marks.push(url.searchParams.get("id") + text); return reply(null, 204); }
  unknown.push(req.url); return reply({}, 500);
};
let handler: any;
Object.defineProperty(Deno, "serve", { configurable: true, value: (h: any) => { handler = h; } });
const file = new URL("../../supabase/functions/contact/index.ts", import.meta.url).href;
await import(file);
console.error = (...a: any[]) => { logged += a.map((x) => x instanceof Error ? x.stack : typeof x === "string" ? x : JSON.stringify(x)).join(" ") + "\n"; };

const good = { name: "Ann", email: "ann@x.com", topic: "An idea", message: "Hello\nthere", token: "good" };
const call = async (body: unknown = good, method = "POST"): Promise<Row> => {
  const r = await handler(new Request("https://fn.test", { method, ...(method === "POST" ? { body: typeof body === "string" ? body : JSON.stringify(body) } : {}) }));
  return { status: r.status, origin: r.headers.get("access-control-allow-origin"), ...(await r.json().catch(() => ({}))) };
};
let failed = 0;
async function test(name: string, run: () => Promise<boolean> | boolean) {
  reset(); let ok = false;
  try { ok = await run(); } catch (e) { console.log(e); }
  if (/shh|ann@x|Hello/.test(logged)) { ok = false; console.log("a secret, or what someone wrote, was logged:", logged); }
  if (!ok) failed++; console.log(ok ? "PASS" : "FAIL", name);
}

await test("a message is checked, kept and emailed to support, and replies go to its writer", async () => {
  const r = await call(), [m] = emails;
  return r.status === 200 && r.ok && r.origin === "https://www.site.test" && JSON.stringify(checks) === '[{"secret":"shh","response":"good"}]' && saves.length === 1 && saves[0].words === "Hello\nthere"
    && emails.length === 1 && m.to.join() === "support@site.test" && m.reply_to === "ann@x.com" && m.from === "Kanbarn <t@site.test>" && m.subject === "Contact form: An idea, from Ann" && m.text.includes("Hello\nthere") && m.html.includes("Hello<br>there")
    && marks.join() === 'eq.m1{"emailed":true}';
});
await test("without a good token, nothing is kept or sent", async () => {
  const got = []; for (const token of ["bad", "", undefined, 5, "x".repeat(3000)]) got.push((await call({ ...good, token })).status);
  got.push((await call("not json")).status, (await call("null")).status);
  return got.every((s) => s === 403) && checks.length === 1 && !saves.length && !emails.length;
});
await test("if Cloudflare can't be reached, nothing is kept or sent", async () => {
  cloudflare = () => { throw new TypeError("no connection"); }; const a = await call(); cloudflare = () => new Response("oops", { status: 502 }); const b = await call();
  return a.status === 500 && b.status === 500 && !saves.length && !emails.length;
});
await test("what the database refuses is explained, and nothing is sent", async () => {
  saveError = { code: "P0001", message: "Write a message." }; const a = await call(); saveError = { code: "XX000", message: "secret detail" }; const b = await call();
  return a.status === 400 && a.error === "Write a message." && b.status === 500 && !b.error.includes("detail") && !emails.length;
});
await test("only words are taken", async () => { await call({ ...good, name: { a: 1 }, topic: ["x"] }); return saves[0].person === "" && saves[0].about === ""; });
await test("what a stranger types can't change the email", async () => {
  await call({ ...good, name: '<a href="https://bad.test">Bank</a>\nBcc: x@y.com', topic: "", message: '<img src="https://bad.test/x">' }); const [m] = emails;
  return !m.html.includes('href="https://bad.test') && !m.html.includes('<img src="https://bad') && m.html.includes("&lt;img") && !/[\r\n]/.test(m.subject) && m.subject.includes("No subject chosen");
});
await test("one over the email limit is kept, not sent", async () => { send = false; const r = await call(); return r.ok && saves.length === 1 && !emails.length && !marks.length; });
await test("nor does it matter to its writer if the email fails", async () => { mailDown = true; const r = await call(); return r.ok && saves.length === 1 && !marks.length; });
await test("only posting works, and browsers may ask first", async () => (await call(good, "GET")).status === 404 && (await handler(new Request("https://fn.test", { method: "OPTIONS" }))).status === 200 && !checks.length);
await test("another address can be used, and without the secret key it's closed", async () => {
  Deno.env.set("SUPPORT_EMAIL", "help@other.test"); await import(file + "?a"); await call(); const to = emails[0].to[0];
  Deno.env.delete("TURNSTILE_SECRET_KEY"); await import(file + "?b"); const r = await call(); return to === "help@other.test" && r.status === 503 && saves.length === 1;
});
await test("every request was one the stand-ins know", () => { if (unknown.length) console.log(unknown); return !unknown.length; });
Deno.exit(failed ? 1 : 0);
