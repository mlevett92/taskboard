// The contact page's form. It goes to the contact server function, which checks with
// Cloudflare that a person sent it. Nothing typed is lost unless the message has gone.
(() => {
"use strict";
const CFG = window.APP_CONFIG || {}, $ = id => document.getElementById(id);
const OR_EMAIL = " You can email " + (CFG.SUPPORT_EMAIL || "us") + " instead.";
const headers = { apikey: CFG.SUPABASE_ANON_KEY, "Content-Type": "application/json" };
const post = (path, body) => Reports.fetch(CFG.SUPABASE_URL + path, { method: "POST", headers, body: JSON.stringify(body) });
let listed = false;

function say(text, bad) { $("msg").textContent = text; $("msg").hidden = !text; $("msg").classList.toggle("bad", !!bad); }
function wrong(id, text) { $(id).setAttribute("aria-invalid", "true"); $(id).focus(); say(text, true); }

// The choices are set on the admin page. Without them the form still works, minus the list.
async function topics() {
  const reply = await post("/rest/v1/rpc/contact_topics", {}), list = reply.ok ? await reply.json() : [];
  if (!Array.isArray(list) || !list.length) return;
  $("topic").append(...list.map(t => new Option(t, t)));
  listed = true; $("topic-box").hidden = false;
}

$("contact").onsubmit = async e => {
  e.preventDefault();
  if ($("send").disabled) return;
  const name = $("name").value.trim(), email = $("email").value.trim(), topic = $("topic").value, message = $("message").value.trim();
  document.querySelectorAll("[aria-invalid]").forEach(n => n.removeAttribute("aria-invalid"));
  if (!name) return wrong("name", "Enter your name.");
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return wrong("email", "Enter your email address, so we can reply.");
  if (listed && !topic) return wrong("topic", "Choose what it's about.");
  if (!message) return wrong("message", "Write a message.");
  $("send").disabled = true; say("Sending…");
  let problem = "";
  try {
    const token = await Human.token($("human"), () => say("Tick the box to show you're a person."));
    say("Sending…");
    try {
      const reply = await post("/functions/v1/contact", { name, email, topic, message, token });
      if (!reply.ok) problem = (await reply.json().catch(() => ({}))).error || "Your message couldn't be sent.";
      if (reply.status >= 500 || reply.status === 404) problem += OR_EMAIL;
    } catch (_) { problem = "Couldn't reach the server. Check your connection and try again." + OR_EMAIL; }
  } catch (err) { problem = err.message + OR_EMAIL; }
  $("send").disabled = false;
  if (problem) return say(problem, true);
  $("contact").reset(); $("contact").hidden = true; say("");
  $("title").textContent = "Thanks, we've got your message"; $("intro").textContent = `We'll reply to ${email}.`;
  $("title").focus();
};

if (!CFG.SUPABASE_URL || CFG.SUPABASE_URL.includes("YOUR-PROJECT")) return;   // not set up: the page still gives the email address
Reports.start(r => { post("/rest/v1/rpc/report_error", r).catch(() => {}); }, () => "contact");
$("contact").hidden = false;
$("contact").addEventListener("focusin", () => Human.ready(), { once: true });   // nothing comes from Cloudflare until someone starts writing
topics().catch(() => {});
})();
