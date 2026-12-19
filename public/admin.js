// The site admin page. The database decides what an admin may see and do: each admin_
// function in schema.sql checks the person is on the list and has entered a code.
(() => {
"use strict";
const CFG = window.APP_CONFIG || {};
const $ = id => document.getElementById(id);
const el = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; };
const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
const day = iso => iso ? new Date(iso).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }) : "";
const moment = iso => new Date(iso).toLocaleString("en-GB", { day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" });
const size = b => b < 1048576 ? Math.ceil(b / 1024) + " KB" : b < 1073741824 ? (b / 1048576).toFixed(1) + " MB" : (b / 1073741824).toFixed(1) + " GB";
const STATUS = { active: "Paid", trialing: "Trial", past_due: "Payment failed", canceled: "Ended", unpaid: "Unpaid" };
const planName = p => p === "free" ? "Free" : "Up to " + p.replace("team", "") + " people";
const TABS = { teams: "Teams", errors: "Errors", activity: "Activity" };
let sb, factor = null, page = 0, errors = [], open = null, seq = 0;

function say(node, text, bad) { node.textContent = text || ""; node.hidden = !text; node.classList.toggle("bad", !!bad); }
const note = (t, bad) => say($("notice"), t, bad);
const problem = e => e.code === "P0001" ? e.message : /fetch|network|load failed/i.test(e.message || "") ? "Couldn't reach the server. Check your connection and try again."
  : /^(PGRST20[25]|42883)$/.test(e.code || "") ? "The database isn't ready for this page. Run supabase/migrations/012_admin.sql in Supabase." : "That didn't work. Please try again.";
function gate(which) {
  $("boot").hidden = true; $("app").hidden = true; $("gate").hidden = false;
  if ($("tdlg").open) $("tdlg").close();
  ["signin", "code-form", "denied"].forEach(id => { $(id).hidden = id !== which; });
  $("gate-out").hidden = which === "signin"; say($("gate-msg"), "");
}

// ------------------------------------------------------------------ signing in
async function start() {
  if (!window.supabase || !CFG.SUPABASE_URL || CFG.SUPABASE_URL.includes("YOUR-PROJECT")) { $("boot").textContent = "This site isn't set up yet. Add your Supabase details to config.js."; return; }
  sb = window.supabase.createClient(CFG.SUPABASE_URL, CFG.SUPABASE_ANON_KEY, { global: { fetch: Reports.fetch } });
  Reports.start(r => { sb.rpc("report_error", r).then(() => {}, () => {}); }, () => "admin");
  sb.auth.onAuthStateChange(event => { if (event === "SIGNED_OUT") setTimeout(() => { clear(); gate("signin"); }, 0); });
  await enter();
}
async function enter() {
  const { data: { session } } = await sb.auth.getSession();
  if (!session) return gate("signin");
  const { data, error } = await sb.rpc("my_admin");
  if (error) { gate("denied"); $("denied").hidden = true; return say($("gate-msg"), problem(error), true); }
  if (!data.admin) { gate("denied"); $("denied-who").textContent = session.user.email || ""; return; }
  if (!data.verified) return askCode();
  $("boot").hidden = true; $("gate").hidden = true; $("app").hidden = false;
  route();
}
$("signin").onsubmit = async e => {
  e.preventDefault(); say($("gate-msg"), "Signing in…");
  const { error } = await sb.auth.signInWithPassword({ email: $("email").value.trim(), password: $("password").value });
  if (error) return say($("gate-msg"), /invalid login/i.test(error.message) ? "That email and password don't match." : problem(error), true);
  $("password").value = ""; await enter();
};
// Someone with an authenticator app types its code. The first time, they add the app.
async function askCode() {
  const { data, error } = await sb.auth.mfa.listFactors();
  gate("code-form"); $("enrol").hidden = true; $("code").value = ""; $("code-go").disabled = false; $("code-title").textContent = "Enter your code";
  if (error) { $("code-go").disabled = true; return say($("gate-msg"), problem(error), true); }
  factor = data.totp.length ? data.totp[0].id : null;
  if (!factor) {
    // Clear away any attempt that was never finished.
    for (const f of data.all.filter(f => f.status === "unverified")) await sb.auth.mfa.unenroll({ factorId: f.id });
    const made = await sb.auth.mfa.enroll({ factorType: "totp", issuer: "Kanbarn", friendlyName: "Kanbarn admin" });
    if (made.error) { $("code-go").disabled = true; return say($("gate-msg"), "Your authenticator app couldn't be set up. In Supabase, check that Authentication > Multi-Factor has app codes (TOTP) turned on.", true); }
    factor = made.data.id;
    const svg = made.data.totp.qr_code.replace(/^data:image\/svg\+xml;utf-8,/, "");
    $("qr").src = "data:image/svg+xml;utf-8," + (svg.trim().startsWith("<") ? encodeURIComponent(svg) : svg);
    $("secret").textContent = made.data.totp.secret;
    $("enrol").hidden = false; $("code-title").textContent = "Set up your second step";
  }
  $("code").focus();
}
$("code-form").onsubmit = async e => {
  e.preventDefault();
  const code = $("code").value.replace(/\D/g, "");
  if (code.length !== 6) return say($("gate-msg"), "Enter the 6 digits your app shows.", true);
  $("code-go").disabled = true; say($("gate-msg"), "Checking…");
  const { error } = await sb.auth.mfa.challengeAndVerify({ factorId: factor, code });
  $("code-go").disabled = false; $("code").value = "";
  if (error) return say($("gate-msg"), /invalid|expired/i.test(error.message) ? "That code isn't right, or it has just changed. Try the new one." : problem(error), true);
  $("qr").removeAttribute("src"); $("secret").textContent = "";
  await enter();
};
$("signout").onclick = $("gate-out").onclick = () => sb.auth.signOut();
function clear() {
  seq++; errors = []; open = null; page = 0; $("search").value = ""; note("");
  ["teams", "errors", "activity", "t-people", "t-facts"].forEach(id => $(id).replaceChildren());
}

// ------------------------------------------------------------------ the tabs
const tab = () => { const t = location.hash.slice(2); return TABS[t] ? t : "teams"; };
function route() {
  if ($("app").hidden) return;
  const now = tab(); note("");
  $("heading").textContent = TABS[now];
  document.querySelectorAll("[data-panel]").forEach(p => { p.hidden = p.dataset.panel !== now; });
  document.querySelectorAll("[data-tab]").forEach(a => { if (a.dataset.tab === now) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current"); });
  return { teams: loadTeams, errors: loadErrors, activity: loadActivity }[now]();
}
addEventListener("hashchange", route);

// Asks the database, and drops the answer if the person has moved on since. If the
// second step has lapsed, they're asked for a new code.
async function ask(name, args) {
  const mine = ++seq, { data, error } = await sb.rpc(name, args);
  if (mine !== seq) return null;
  if (error && error.code === "42501") { await enter(); return null; }
  if (error) { note(problem(error), true); return null; }
  return data;
}
// Columns are [heading, class]. Cells are text, or a node.
function table(box, columns, rows, none) {
  if (!rows.length) return box.replaceChildren(el("p", "none", none));
  const t = el("table", "atable"), head = el("tr"), body = el("tbody"), top = el("thead");
  columns.forEach(([h]) => { const th = el("th", h ? null : "", h); th.scope = "col"; head.append(th); });
  rows.forEach(cells => {
    const tr = el("tr");
    cells.forEach((c, i) => { const td = el("td", columns[i][1]); if (i && columns[i][0]) td.dataset.label = columns[i][0]; td.append(c instanceof Node ? c : document.createTextNode(c)); tr.append(td); });
    body.append(tr);
  });
  top.append(head); t.append(top, body); box.replaceChildren(t);
}
const two = (first, second) => { const d = el("div"); d.append(first instanceof Node ? first : el("span", null, first), el("span", "hint", second)); return d; };

async function loadTeams() {
  const list = await ask("admin_teams", { search: $("search").value, page });
  if (!list) return;
  const total = list.length ? list[0].total : 0;
  $("count").textContent = total ? `${plural(total, "team")}${total > 50 ? `, showing ${page * 50 + 1} to ${page * 50 + list.length}` : ""}` : "";
  table($("teams"), [["Team"], ["Owner"], ["Size", "fit"], ["Plan", "fit"], ["Storage", "fit"], ["Last active", "fit"]], list.map(t => {
    const name = el("button", "link", t.name); name.type = "button"; name.onclick = () => showTeam(t);
    const first = el("div"); first.append(name); if (t.suspended_at) first.append(el("span", "mark hint", "Suspended " + day(t.suspended_at)));
    return [first, two(t.owner_name, t.owner_email), two(plural(t.people, "person").replace("persons", "people"), plural(t.boards, "board")),
      two(planName(t.plan), STATUS[t.status] || "Not paying"), size(t.storage), day(t.active_at)];
  }), "No teams found.");
  $("prev").hidden = !page; $("next").hidden = (page + 1) * 50 >= total;
}
$("search-form").onsubmit = e => { e.preventDefault(); page = 0; loadTeams(); };
$("prev").onclick = () => { page--; loadTeams(); };
$("next").onclick = () => { page++; loadTeams(); };

async function showTeam(t) {
  const more = await ask("admin_team", { team: t.id });
  if (!more) return;
  open = t; $("t-name").textContent = t.name;
  const facts = [["Plan", `${planName(t.plan)}, ${(STATUS[t.status] || "not paying").toLowerCase()}`], ["Started", day(t.created_at)], ["Last active", day(t.active_at)],
    ["Boards", t.boards], ["Tickets", more.tickets], ["Files", `${more.files}, using ${size(t.storage)}`], ["Open invitations", more.invites], ["Emails in the last day", more.emails_today]];
  if (more.current_period_end) facts.splice(1, 0, [more.cancel_at_period_end ? "Plan ends" : "Plan renews", day(more.current_period_end)]);
  $("t-facts").replaceChildren(...facts.flatMap(([k, v]) => [el("dt", null, k), el("dd", null, String(v))]));
  $("t-people").replaceChildren(...(more.people || []).map(p => {
    const li = el("li", "member"), who = el("div", "id");
    who.append(el("strong", null, p.name + (p.owner ? " (owner)" : "")), el("span", "hint", `${p.email}, joined ${day(p.joined_at)}`)); li.append(who); return li;
  }));
  const off = !!t.suspended_at, paying = ["active", "trialing", "past_due"].includes(t.status);
  $("t-what").textContent = off ? `Suspended on ${day(t.suspended_at)}. Lifting it lets the team make changes again straight away.`
    : "A suspended team can still read and download its work, but can't change anything or invite people." + (paying ? " Its plan keeps renewing until you cancel it in Stripe." : "");
  $("t-why-box").hidden = off; $("t-why").value = ""; say($("t-msg"), "");
  $("t-go").textContent = off ? "Lift the suspension" : "Suspend team"; $("t-go").classList.toggle("danger", !off); $("t-go").disabled = false;
  $("tdlg").showModal();
}
$("t-close").onclick = () => $("tdlg").close();
$("t-suspend").onsubmit = async e => {
  e.preventDefault();
  const suspend = !open.suspended_at, why = $("t-why").value.trim();
  if (suspend && !why) { $("t-why").focus(); return say($("t-msg"), "Give a reason, so there's a record of why.", true); }
  $("t-go").disabled = true;
  const { error } = await sb.rpc("admin_suspend", { team: open.id, suspend, why });
  $("t-go").disabled = false;
  if (error) return say($("t-msg"), problem(error), true);
  const name = open.name; $("tdlg").close(); await loadTeams();
  note(suspend ? `${name} is suspended.` : `${name} can make changes again.`);
};

async function loadErrors() { const list = await ask("admin_errors"); if (list) { errors = list; paintErrors(); } }
function paintErrors() {
  const left = errors.filter(e => !e.fixed_at).length, list = errors.filter(e => $("show-fixed").checked || !e.fixed_at);
  document.querySelector('[data-tab="errors"]').textContent = left ? `Errors (${left})` : "Errors";
  table($("errors"), [["What went wrong", "wide"], ["Where"], ["Browser"], ["How often", "fit"], ["Last seen", "fit"], ["", "fit"]], list.map(e => {
    const b = el("button", null, e.fixed_at ? "Reopen" : "Mark as fixed"); b.type = "button"; b.append(el("span", "sr", ": " + e.message));
    b.onclick = async () => {
      b.disabled = true;
      const { error } = await sb.rpc("admin_fix_error", { report: e.id, fixed: !e.fixed_at });
      if (error) { b.disabled = false; return note(problem(error), true); }
      await loadErrors(); note(e.fixed_at ? "Error reopened." : "Marked as fixed. It opens again if it comes back."); $("heading").focus();
    };
    return [e.fixed_at ? two(e.message, "Fixed " + day(e.fixed_at)) : e.message, two(e.page[0].toUpperCase() + e.page.slice(1), e.place), e.browser,
      two(plural(e.times, "time"), e.people ? (e.people === 1 ? "1 person" : `${e.people} people`) : "signed out"), two(moment(e.last_seen), "First " + day(e.first_seen)), b];
  }), errors.length && !left ? "Nothing to fix. Every error has been marked as fixed." : "No errors reported in the last 30 days.");
}
$("show-fixed").onchange = paintErrors;

async function loadActivity() {
  const list = await ask("admin_activity");
  if (list) table($("activity"), [["What", "wide"], ["Reason"], ["Who"], ["When", "fit"]], list.map(a => [two(a.action, a.about), a.reason || "None given", a.admin_email, moment(a.created_at)]), "Nothing has been changed yet.");
}

start();
})();
