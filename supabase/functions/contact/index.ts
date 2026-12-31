// Takes a message from the contact page: checks with Cloudflare that a person sent it, keeps
// it for the admin page, then emails it to the support address. Deploy it with
// --no-verify-jwt, as most people using that page aren't logged in. That's safe: without a
// fresh token from Turnstile it does nothing, and save_contact() in schema.sql has the limits.
import { esc, layout, para, ticketBox } from "../_shared/email.ts";
import { canEmail, type Message, sendAll } from "../_shared/resend.ts";
import { admin, corsHeaders, json, siteUrl } from "../_shared/shared.ts";

// The same secret key as in Supabase's own CAPTCHA settings, which functions can't read.
const secret = Deno.env.get("TURNSTILE_SECRET_KEY");
// support@ at the website's own address, unless SUPPORT_EMAIL says otherwise.
const support = Deno.env.get("SUPPORT_EMAIL") || (siteUrl ? `support@${new URL(siteUrl).hostname.replace(/^www\./, "")}` : "");

type Saved = { id: string; name: string; email: string; topic: string; body: string; send: boolean };

async function isPerson(token: string): Promise<boolean> {
  const res = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ secret, response: token }),
  });
  const said = await res.json();
  if (said.success === true) return true;
  // A wrong secret key would turn everyone away, so make that easy to find in the logs.
  console.error("contact: Turnstile said", said["error-codes"]);
  return false;
}

// Replying to the email answers the person who wrote.
function email(m: Saved): Message {
  const about = m.topic || "No subject chosen", who = `${m.name} (${m.email})`, page = `${siteUrl}/admin.html#/messages`;
  return {
    to: support, reply_to: m.email, subject: `Contact form: ${about}, from ${m.name}`,
    text: [`${who} wrote:`, "", m.body, "", `About: ${about}`, "", "Reply to this email to answer them.", `See all messages: ${page}`].join("\n"),
    // Everything here was typed by a stranger. ticketBox() escapes what it's given.
    html: layout({
      site: siteUrl, title: "A message from the contact page", preview: m.body.slice(0, 200),
      body: para(`${esc(who)} wrote:`) + ticketBox(about, m.body), button: "See all messages", url: page, foot: "Reply to this email to answer them.",
    }),
  };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Not found" }, 404);
  try {
    if (!secret) return json({ error: "This form isn't set up yet." }, 503);
    const body = await req.json().catch(() => null);
    const typed = (x: unknown) => typeof x === "string" ? x : "";
    const token = typed(body?.token);
    // Cloudflare's tokens are never longer than this.
    if (!token || token.length > 2048 || !await isPerson(token)) return json({ error: "We couldn't check that you're a person. Please try again." }, 403);

    const { data, error } = await admin.rpc("save_contact", { person: typed(body.name), addr: typed(body.email), about: typed(body.topic), words: typed(body.message) });
    if (error?.code === "P0001") return json({ error: error.message }, 400);
    if (error) throw error;

    // It's kept by now, so a problem with the email isn't theirs to fix: the admin page shows it.
    const saved = data as Saved;
    if (saved.send && canEmail && support && (await sendAll([saved], email)).sent) {
      const { error } = await admin.from("contact_messages").update({ emailed: true }).eq("id", saved.id);
      if (error) console.error("contact emailed", error);
    }
    return json({ ok: true });
  } catch (e) {
    console.error("contact", e);
    return json({ error: "Your message couldn't be sent." }, 500);
  }
});
