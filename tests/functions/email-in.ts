// Runs the email-in function and the Cloudflare Worker against a stand-in for Supabase.
//   deno run -A tests/functions/email-in.ts
// Nothing leaves this computer. Every request they make is answered here.
// deno-lint-ignore-file no-explicit-any
for (const [k, v] of Object.entries({
  SUPABASE_URL: "https://db.test", SUPABASE_PUBLISHABLE_KEYS: '{"default":"sb_publishable_test"}', SUPABASE_SECRET_KEYS: '{"default":"sb_secret_test"}',
  SITE_URL: "https://www.site.test", EMAIL_IN_SECRET: "shh-secret",
})) Deno.env.set(k, v);

type Row = Record<string, any>;
let asked: Row[] = [], stored: Row[] = [], finished: Row[] = [], slack: Row[] = [], unknown: string[] = [], logged = "", answer: (a: Row) => Row, dbDown = false, storeDown = "", toFunction = true;
const reply = (body: unknown, status = 200) => new Response(body === null ? null : JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
function reset() {
  asked = []; stored = []; finished = []; slack = []; logged = ""; dbDown = false; storeDown = ""; toFunction = true;
  answer = (a) => ({ ticket: "t1", team: "team1", missed: [], files: a.files.map((_: Row, n: number) => ({ n, id: `a${n}`, path: `team1/a${n}` })) });
}
let handler: any;
globalThis.fetch = async (input: any, init?: any) => {
  const req = new Request(input, init), url = new URL(req.url);
  if (url.href === "https://fn.test/email-in") return toFunction ? handler(req) : reply({}, 503);
  if (url.pathname.startsWith("/storage/v1/object/attachments/")) {
    const path = url.pathname.slice(30), form = init.body, file = form instanceof FormData ? [...form.values()].find((v) => v instanceof Blob) as Blob : null;
    if (path.endsWith(storeDown || "-")) return reply({ message: "no" }, 500);
    stored.push({ path: path.replace(/^\//, ""), type: file?.type, text: await file?.text() }); return reply({ Key: path, Id: "1" });
  }
  const body = JSON.parse(await req.text() || "null");
  if (url.pathname === "/rest/v1/rpc/email_ticket") { asked.push(body); return dbDown ? reply({ message: "secret words", code: "XX000" }, 500) : reply(answer(body)); }
  if (url.pathname === "/rest/v1/rpc/finish_email_files") { finished.push(body); return reply(null, 204); }
  if (url.pathname === "/rest/v1/rpc/claim_slack") { slack.push(body); return reply([]); }
  unknown.push(req.url); return reply({}, 500);
};
Object.defineProperty(Deno, "serve", { configurable: true, value: (h: any) => { handler = h; } });
await import(new URL("../../supabase/functions/email-in/index.ts", import.meta.url).href);
const worker = (await import(new URL("../../cloudflare/email-worker.js", import.meta.url).href)).default;
console.error = (...a: any[]) => { logged += a.map((x) => x instanceof Error ? x.stack : typeof x === "string" ? x : JSON.stringify(x)).join(" ") + "\n"; };

const AUTH = "Authentication-Results: mx.cloudflare.net; spf=pass smtp.mailfrom=x.com; dkim=pass header.d=x.com; dmarc=pass header.from=x.com policy.dmarc=none";
const mail = (o: { auth?: string; head?: string; from?: string; subject?: string; body?: string } = {}) =>
  [o.auth ?? AUTH, `From: ${o.from ?? "Ann Lee <Ann@X.com>"}`, "To: board+bp-0123456789ab@site.test", `Subject: ${o.subject ?? "Broken sink"}`, "Message-ID: <m1@x.com>", ...(o.head ? [o.head] : ["Content-Type: text/plain; charset=utf-8"]), "", o.body ?? "It drips.\nPlease help"].filter((l, i) => l || i > 2).join("\r\n");
const b64 = (s: string | Uint8Array) => { let t = ""; for (const c of typeof s === "string" ? new TextEncoder().encode(s) : s) t += String.fromCharCode(c); return btoa(t).replace(/.{76}/g, "$&\r\n"); };
const part = (head: string[], body: string) => ["--B", ...head, "", body].join("\r\n");
const parts = (...list: string[]) => ({ head: 'Content-Type: multipart/mixed; boundary="B"', body: [part(["Content-Type: text/plain"], "See files"), ...list, "--B--"].join("\r\n") });
const file = (name: string, type: string, body: string | Uint8Array, how = "attachment") => part([`Content-Type: ${type}`, `Content-Disposition: ${how}; filename="${name}"`, "Content-Transfer-Encoding: base64", ...(how === "inline" ? ["Content-ID: <c1>"] : [])], b64(body));
const call = async (raw = mail(), to = "board+bp-0123456789ab@site.test", secret = "shh-secret", method = "POST"): Promise<Row> => {
  const r = await handler(new Request("https://fn.test/email-in", { method, headers: { "x-email-secret": secret, "x-email-to": to }, ...(method === "POST" ? { body: raw } : {}) }));
  return { status: r.status, ...(await r.json()) };
};
let failed = 0, count = 0;
async function test(name: string, run: () => Promise<boolean> | boolean) {
  reset(); let ok = false; count++;
  try { ok = await run(); } catch (e) { console.log(e); }
  if (/shh|ann|drips|sink|secret words/i.test(logged)) { ok = false; console.log("a secret, or what someone wrote, was logged:", logged); }
  if (!ok) { failed++; console.log(JSON.stringify({ asked, stored, finished }).slice(0, 900)); } console.log(ok ? "PASS" : "FAIL", name);
}
const verified = async (o: Parameters<typeof mail>[0]) => { await call(mail(o)); return asked.at(-1)!.verified; };

await test("an email is passed to the database, and Slack is told", async () => {
  const r = await call(), [a] = asked;
  return r.status === 200 && r.ok && a.to_key === "0123456789ab" && a.sender === "ann@x.com" && a.sender_name === "Ann Lee" && a.verified === true && a.subject === "Broken sink" && a.words === "It drips.\nPlease help" && a.message === "<m1@x.com>" && !a.files.length && !finished.length && slack[0].teams.join() === "team1";
});
await test("without the secret, nothing happens", async () => (await call(mail(), undefined, "")).status === 403 && (await call(mail(), undefined, "shh-secreT")).status === 403 && (await call(mail(), undefined, undefined, "GET")).status === 404 && !asked.length);
await test("only the end of the address counts, in any capitals", async () => { await call(mail(), "Board+NEW-0123456789AB@site.test"); await call(mail(), "board+0123456789ab@site.test"); return asked.length === 2 && asked.every((a) => a.to_key === "0123456789ab"); });
await test("an address with no board's key is refused", async () => { const got = []; for (const to of ["board@site.test", "board+bp@site.test", "board+bp-0123456789abc@site.test", ""]) got.push((await call(mail(), to)).refused); return got.every((x) => x?.includes("no board")) && !asked.length; });
await test("the database's refusal is passed on", async () => { answer = () => ({ refused: "Team only." }); const r = await call(); return r.status === 200 && r.refused === "Team only." && !slack.length; });
await test("an email that's been here before does nothing more", async () => { answer = () => ({ again: true }); const r = await call(mail(parts(file("a.txt", "text/plain", "x")))); return r.ok && !stored.length && !finished.length; });
await test("a problem with the database is an error, so it's tried again", async () => { dbDown = true; return (await call()).status === 500; });

await test("proved: only when Cloudflare says so", async () => !await verified({ auth: "X-Nothing: 1" }) && !await verified({ auth: AUTH.replace("dmarc=pass", "dmarc=fail") }) && !await verified({ auth: AUTH.replace("dmarc=pass", "dmarc=none") }) && !await verified({ auth: AUTH.replace("mx.cloudflare.net", "mx.evil.test") }));
await test("proved: an answer that came with the email isn't believed", async () => !await verified({ auth: AUTH.replace("dmarc=pass", "dmarc=fail") + "\r\n" + AUTH }) && !await verified({ auth: AUTH.replace("mx.cloudflare.net", "mx.evil.test") + "\r\n" + AUTH }));
await test("proved: nor one hidden in the sender's address", async () => !await verified({ auth: 'Authentication-Results: mx.cloudflare.net; spf=pass smtp.mailfrom="; dmarc=pass header.from=x.com"@evil.test; dmarc=fail header.from=x.com' }) && !await verified({ auth: AUTH + " (; dmarc=pass)" }));
await test("proved: not for a different address, or two", async () => !await verified({ from: "a@y.com" }) && !await verified({ from: "a@x.com\r\nFrom: b@x.com" }) && !await verified({ from: "" }));
await test("proved: a long answer split over lines still counts", async () => await verified({ auth: AUTH.replace("; dmarc", ";\r\n\tdmarc") }) && await verified({ auth: AUTH.replace(" header.from=x.com policy.dmarc=none", "") }));

await test("Fwd and Re come off the subject, and accents survive", async () => { await call(mail({ subject: "Fwd: RE: =?utf-8?B?" + btoa(unescape(encodeURIComponent("Café résumé"))) + "?=" })); await call(mail({ subject: "Repaint: hall" })); return asked[0].subject === "Café résumé" && asked[1].subject === "Repaint: hall"; });
await test("an email that's only a web page becomes plain words", async () => {
  await call(mail({ head: "Content-Type: text/html; charset=utf-8", body: "<html><head><title>T</title><style>p{color:red}</style></head><body><p>Hi &amp; bye&nbsp;&#163;5</p><ul><li>One</li><li>Two</li></ul><script>alert(1)</script>a<br>b &lt;b&gt;</body></html>" }));
  const w = asked[0].words; return /^Hi & bye.£5\n+- One\n+- Two\n+a\nb <b>$/.test(w) && !/color|alert/.test(w);
});
await test("\"I'm away\" replies and failed deliveries are ignored, without an answer", async () => { const got = []; for (const head of ["Auto-Submitted: auto-replied", "X-Autoreply: yes", "Precedence: auto_reply", "Content-Type: multipart/report; boundary=B"]) got.push(await call(mail({ head }))); return got.every((r) => r.ok) && !asked.length; });
await test("ones sent by a form or a forwarding check still count", async () => { await call(mail({ head: "Auto-Submitted: auto-generated" })); await call(mail({ head: "Auto-Submitted: no" })); return asked.length === 2; });
await test("one with no ID is recognised by what's in it", async () => { const raw = mail().replace("Message-ID: <m1@x.com>\r\n", ""); await call(raw); await call(raw); await call(raw + "!"); const [a, b, c] = asked.map((x) => x.message); return /^[0-9a-f]{64}$/.test(a) && a === b && a !== c; });
await test("an empty email gets through", async () => { const r = await call(mail({ subject: "", body: "" })); return r.ok && asked[0].subject === "" && asked[0].words === ""; });

await test("files are stored where the database says, and only pictures keep their type", async () => {
  const r = await call(mail(parts(file("a.png", "image/png", "PNG"), file("page.html", "text/html", "<script>1</script>"), file("pic.svg", "image/svg+xml", "<svg/>"), file("list.pdf", "application/pdf", "%PDF"))));
  return r.ok && asked[0].files.map((f: Row) => f.name + f.size).join() === "a.png3,page.html18,pic.svg6,list.pdf4" && stored.map((s) => s.path + s.type).join() === "team1/a0image/png,team1/a1application/octet-stream,team1/a2application/octet-stream,team1/a3application/octet-stream" && stored[1].text === "<script>1</script>" && finished[0].ticket === "t1" && !finished[0].missed.length;
});
await test("small pictures in the words, such as logos, are left out, and bigger ones kept", async () => { await call(mail(parts(file("logo.png", "image/png", "tiny", "inline"), file("shot.png", "image/png", new Uint8Array(30000).fill(65), "inline"), file("small.png", "image/png", "tiny")))); return asked[0].files.map((f: Row) => f.name).join() === "shot.png,small.png"; });
await test("names that could mislead are cleaned", async () => { await call(mail(parts(file("../../x\u202egnp.exe".replace("\u202e", ""), "text/plain", "x"), file("n".repeat(300) + ".pdf", "application/pdf", "x")))); const [a, b] = asked[0].files; return a.name === ".._.._xgnp.exe" && b.name.length === 200 && b.name.endsWith("n.pdf"); });
await test("one over 10 MB is listed, not stored", async () => { await call(mail(parts(file("big.zip", "application/zip", new Uint8Array(10 * 1024 * 1024 + 1)), file("ok.txt", "text/plain", "x")))); return asked[0].files.length === 1 && stored.length === 1 && finished[0].missed.join() === "big.zip"; });
await test("ones the database turns down, or that can't be stored, are listed", async () => { answer = () => ({ ticket: "t1", team: "team1", missed: ["a.txt"], files: [{ n: 1, id: "a1", path: "team1/a1" }, { n: 2, id: "a2", path: "team1/a2" }] }); storeDown = "a1"; const r = await call(mail(parts(file("a.txt", "text/plain", "1"), file("b.txt", "text/plain", "2"), file("c.txt", "text/plain", "3")))); return r.ok && stored.length === 1 && stored[0].text === "3" && finished[0].missed.join() === "a.txt,b.txt"; });
await test("over 20 MB in all is refused", async () => (await call("x".repeat(20 * 1024 * 1024 + 1))).refused?.includes("too big") && !asked.length);

const deliver = async (raw = mail(), size = raw.length) => { const no: string[] = []; await worker.email({ to: "board+bp-0123456789ab@site.test", from: "ann@x.com", raw: new Blob([raw]).stream(), rawSize: size, setReject: (why: string) => no.push(why) }, { FUNCTION_URL: "https://fn.test/email-in", EMAIL_IN_SECRET: "shh-secret" }); return no; };
await test("the Worker: passes an email on whole", async () => { const no = await deliver(); return !no.length && asked[0].words === "It drips.\nPlease help" && asked[0].to_key === "0123456789ab"; });
await test("the Worker: passes a refusal back to the sender", async () => { answer = () => ({ refused: "Team only." }); return (await deliver()).join() === "Team only."; });
await test("the Worker: refuses one that's too big without reading it", async () => (await deliver(mail(), 30e6))[0].includes("too big") && !asked.length);
await test("the Worker: a problem here means trying again later, not a refusal", async () => { toFunction = false; let threw = false; try { await deliver(); } catch { threw = true; } return threw; });
await test("nothing else was contacted", () => !unknown.length || (console.log(unknown), false));
console.log(`${count - failed} passed, ${failed} failed`);
Deno.exit(failed ? 1 : 0);
