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
const TABS = { teams: "Teams", numbers: "Numbers", messages: "Messages", errors: "Errors", activity: "Activity", settings: "Settings" };
const SCRIPTS = { admin_numbers: "029_numbers.sql", admin_messages: "031_contact.sql", contact_topics: "031_contact.sql" };   // what each one needs, if not the first two
const SIZES = [2, 8, 15, 20];                  // the paid plans are team2, team8...
const paying = t => ["active", "trialing", "past_due"].includes(t.status);
const payment = t => t.free_for_life ? (paying(t) ? "Free for life, but still paying in Stripe" : "Free for life") : paying(t) && t.ending ? "Paid, not renewing" : STATUS[t.status] || "Not paying";
let sb, factor = null, page = 0, errors = [], open = null, seq = 0, chosen = null, billing = true, mpage = 0, letter = null, topics = null;

function say(node, text, bad) { node.textContent = text || ""; node.hidden = !text; node.classList.toggle("bad", !!bad); }
const note = (t, bad) => say($("notice"), t, bad);
const problem = (e, files = "012_admin.sql, then 013_manage_accounts.sql") => e.code === "P0001" ? e.message : /fetch|network|load failed/i.test(e.message || "") ? "Couldn't reach the server. Check your connection and try again."
  : /^(PGRST20[25]|42883)$/.test(e.code || "") ? `The database isn't ready for this page. Run supabase/migrations/${files}, in Supabase.` : "That didn't work. Please try again.";
function gate(which) {
  $("boot").hidden = true; $("app").hidden = true; $("gate").hidden = false;
  ["pdlg", "tdlg", "mdlg"].forEach(id => { if ($(id).open) $(id).close(); });
  ["signin", "code-form", "denied"].forEach(id => { $(id).hidden = id !== which; });
  if (which === "signin") Human.ready();
  $("gate-out").hidden = which === "signin"; say($("gate-msg"), "");
}

// ------------------------------------------------------------------ logging in
async function start() {
  if (!window.supabase || !CFG.SUPABASE_URL || CFG.SUPABASE_URL.includes("YOUR-PROJECT")) { $("boot").textContent = "This site isn't set up yet. Add your Supabase details to config.js."; return; }
  sb = window.supabase.createClient(CFG.SUPABASE_URL, CFG.SUPABASE_ANON_KEY, { global: { fetch: Reports.fetch }, auth: { detectSessionInUrl: false } });   // never take a login from the address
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
  billing = data.billing;
  await route();
  if (billing === undefined) note("The menus next to people need one more database script. Run supabase/migrations/013_manage_accounts.sql in Supabase.", true);
}
$("signin").onsubmit = async e => {
  e.preventDefault();
  const go = $("signin").querySelector(".primary"); if (go.disabled) return;
  go.disabled = true; say($("gate-msg"), "Logging in…");
  let captchaToken;
  try { captchaToken = await Human.token($("human"), () => say($("gate-msg"), "Tick the box to show you're a person.")); }
  catch (err) { go.disabled = false; return say($("gate-msg"), err.message, true); }
  const { error } = await sb.auth.signInWithPassword({ email: $("email").value.trim(), password: $("password").value, options: { captchaToken } });
  go.disabled = false;
  if (error) return say($("gate-msg"), /invalid login/i.test(error.message) ? "That email and password don't match." : /captcha/i.test(error.message) ? "We couldn't check that you're a person. Reload the page and try again." : problem(error), true);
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
  seq++; errors = []; open = chosen = letter = topics = null; page = mpage = 0; $("search").value = ""; $("topics").value = ""; say($("topics-msg"), ""); note("");
  tabCount("messages", 0); tabCount("errors", 0);
  ["teams", "totals", "weeks", "messages", "m-name", "m-facts", "m-body", "errors", "activity", "t-people", "t-facts"].forEach(id => $(id).replaceChildren());
}

// ------------------------------------------------------------------ the tabs
const tab = () => { const t = location.hash.slice(2); return TABS[t] ? t : "teams"; };
function route() {
  if ($("app").hidden) return;
  const now = tab(); note("");
  $("heading").textContent = TABS[now];
  document.querySelectorAll("[data-panel]").forEach(p => { p.hidden = p.dataset.panel !== now; });
  document.querySelectorAll("[data-tab]").forEach(a => { if (a.dataset.tab === now) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current"); });
  return { teams: loadTeams, numbers: loadNumbers, messages: loadMessages, errors: loadErrors, activity: loadActivity, settings: loadSettings }[now]();
}
addEventListener("hashchange", route);

const tabCount = (name, n) => { document.querySelector(`[data-tab="${name}"]`).textContent = TABS[name] + (n ? ` (${n})` : ""); };

// Asks the database, and drops the answer if the person has moved on since. If the
// second step has lapsed, they're asked for a new code.
async function ask(name, args) {
  const mine = ++seq, { data, error } = await sb.rpc(name, args);
  if (mine !== seq) return null;
  if (error && error.code === "42501") { await enter(); return null; }
  if (error) { note(problem(error, SCRIPTS[name]), true); return null; }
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
    const owner = el("div", "owner");
    owner.append(two(t.owner_name, t.owner_email + (t.owner_banned ? ", banned" : "")), ...dots(t, { id: t.owner_id, name: t.owner_name, email: t.owner_email, owner: true, banned: t.owner_banned, admin: t.owner_admin }));
    return [first, owner, two(plural(t.people, "person").replace("persons", "people"), plural(t.boards, "board")),
      two(planName(t.plan), payment(t)), size(t.storage), day(t.active_at)];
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
  const facts = [["Plan", `${planName(t.plan)}, ${payment(t)[0].toLowerCase() + payment(t).slice(1)}`], ["Started", day(t.created_at)], ["Last active", day(t.active_at)],
    ["Boards", t.boards], ["Tickets", more.tickets], ["Files", `${more.files}, using ${size(t.storage)}`], ["Open invitations", more.invites], ["Emails in the last day", more.emails_today]];
  if (more.current_period_end) facts.splice(1, 0, [more.cancel_at_period_end ? "Plan ends" : "Plan renews", day(more.current_period_end)]);
  $("t-facts").replaceChildren(...facts.flatMap(([k, v]) => [el("dt", null, k), el("dd", null, String(v))]));
  $("t-people").replaceChildren(...(more.people || []).map(p => {
    const li = el("li", "member"), who = el("div", "id");
    who.append(el("strong", null, p.name + (p.owner ? " (owner)" : "")), el("span", "hint", `${p.email}, joined ${day(p.joined_at)}`));
    if (p.banned) who.append(el("span", "mark hint", "Banned"));
    li.append(who, ...dots(t, p)); return li;
  }));
  const off = !!t.suspended_at;
  $("t-what").textContent = off ? `Suspended on ${day(t.suspended_at)}. Lifting it lets the team make changes again straight away.`
    : "A suspended team can still read and download its work, but can't change anything or invite people." + (paying(t) ? " Its plan keeps renewing until you cancel it in Stripe." : "");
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

// ------------------------------------------------- the three dots next to a person
// Plans belong to teams, so only the owner's menu has the plan choices.
function dots(t, p) {
  if (!p.id) return [];                      // 013_manage_accounts.sql hasn't been run
  const b = el("button", "dots"), icon = el("span", null, "⋯"); icon.setAttribute("aria-hidden", "true");
  b.type = "button"; b.title = "Account options"; b.append(icon, el("span", "sr", `Options for ${p.name || p.email}`));
  b.popoverTargetElement = $("p-menu");
  b.onclick = () => {                        // runs just before the browser opens the menu
    const menu = $("p-menu");
    if (menu.matches(":popover-open")) { if (menu.from === b) return; menu.hidePopover(); }
    menu.from = b; (b.closest("dialog") || document.body).append(menu);   // a menu outside an open dialog can't be clicked
    fillMenu(menu, t, p);
    const at = b.getBoundingClientRect(), above = at.bottom + 230 > innerHeight && at.top > 230;
    menu.style.right = Math.max(8, document.documentElement.clientWidth - at.right) + "px";
    menu.style.top = above ? "auto" : at.bottom + 4 + "px"; menu.style.bottom = above ? innerHeight - at.top + 4 + "px" : "auto";
  };
  return [b];
}
["scroll", "resize", "hashchange"].forEach(e => addEventListener(e, () => { if ($("p-menu").matches(":popover-open")) $("p-menu").hidePopover(); }, true));
const people = t => Math.max(t.people, 1);
const freeSizes = t => SIZES.filter(n => n >= people(t) && !(t.free_for_life && t.plan === "team" + n && !paying(t)));
// What a team can be moved down to: [plan, wording].
function lower(t) {
  if (t.free_for_life) return paying(t) ? [] : [["free", "Free plan"]];
  if (!paying(t)) return [];
  const now = +t.plan.replace("team", "");
  return [...(t.ending ? [] : [["free", "Free plan, when the year they've paid for ends"]]), ...SIZES.filter(n => n < now && n >= people(t)).reverse().map(n => ["team" + n, `Up to ${n} people, from now`])];
}
function fillMenu(menu, t, p) {
  const item = (what, words, off) => { const b = el("button", what === "delete" ? "danger" : "", words); b.type = "button"; b.dataset.do = what; b.disabled = !!off; b.onclick = () => { menu.hidePopover(); confirmChange(what, t, p); }; return b; };
  const plan = p.owner ? [item("free", t.free_for_life ? "Change free-for-life size" : "Make free for life", !freeSizes(t).length), item("downgrade", "Downgrade plan", !lower(t).length)] : [];
  menu.replaceChildren(...plan, item(p.banned ? "unban" : "ban", p.banned ? "Lift ban" : "Ban account", p.admin), item("delete", "Delete account", p.admin));
  if (!p.owner) menu.append(el("p", "hint", "The plan belongs to the team. Change it from the owner's menu."));
  if (p.admin) menu.append(el("p", "hint", "Site admins can't be banned or deleted here."));
}
function confirmChange(what, t, p) {
  chosen = { what, t, p }; note("");
  const who = p.name || p.email, others = t.people - 1, later = billing === false ? ["Payments are switched off, so every team has the largest plan for now. This counts once you switch them on."] : [];
  const options = what === "free" ? freeSizes(t).map(n => ["team" + n, `Up to ${n} people`]) : what === "downgrade" ? lower(t) : [];
  const [title, go, lines] = {
    free: [`Make ${t.name} free for life?`, "Make free for life", ["The whole team gets this plan and never pays for it.", ...(paying(t) ? ["Their Stripe plan is cancelled straight away. Nothing is refunded: do that in Stripe if you want to."] : []), ...later]],
    downgrade: [`Downgrade ${t.name}?`, "Downgrade", [...(t.free_for_life ? ["The team goes back to the free plan straight away."] : ["Nothing is refunded. A smaller size starts now and costs less from the next renewal."]),
      "Nothing is deleted, but boards over the smaller plan's limit can't be changed.", ...later]],
    ban: [`Ban ${who}?`, "Ban account", ["They're logged out, and can't log in or sign up again with this email address.", "Nothing is deleted, and you can lift the ban later.",
      ...(p.owner ? [...(others ? ["The rest of the team can carry on, but nobody can manage it. To stop the whole team, suspend it instead."] : []), ...(paying(t) ? ["Their plan keeps renewing until you cancel it in Stripe."] : [])] : [])]],
    unban: [`Lift the ban on ${who}?`, "Lift ban", ["They can log in again, and everything is as they left it."]],
    delete: [`Delete ${who}'s account?`, "Delete account", [...(p.owner ? [`The whole team goes too: ${t.name}, with ${plural(t.boards, "board")} and every ticket and file.`,
      ...(others ? [`${others === 1 ? "1 other person loses" : `${others} other people lose`} access to that work.`] : []), ...(paying(t) ? ["Their Stripe plan is cancelled straight away. Nothing is refunded."] : [])] : ["Their boards and tickets stay with the team."]), "This can't be undone."]],
  }[what];
  $("p-title").textContent = title; $("p-what").replaceChildren(...lines.map(l => el("li", null, l)));
  $("p-size-box").hidden = !options.length; $("p-size").replaceChildren(...options.map(([v, words]) => { const o = el("option", null, words); o.value = v; return o; }));
  if (what === "free" && options.some(([v]) => v === t.plan)) $("p-size").value = t.plan;
  $("p-email-box").hidden = what !== "delete"; $("p-email-label").textContent = `Type ${p.email} to confirm`; $("p-email").value = "";
  $("p-why").value = ""; say($("p-msg"), "");
  $("p-go").textContent = go; $("p-go").disabled = false; $("p-go").classList.toggle("danger", what === "delete" || what === "ban");
  $("pdlg").showModal();
}
$("p-close").onclick = () => $("pdlg").close();
$("pdlg").addEventListener("cancel", e => { if ($("p-go").disabled) e.preventDefault(); });   // wait for the answer
// Changes that involve Stripe or a login go through a server function.
async function onServer(body) {
  const { error } = await sb.functions.invoke("admin-account", { method: "POST", body });
  if (!error) return "";
  let words = ""; try { words = (await error.context.json()).error; } catch (_) {}
  return words || "The admin-account function couldn't be reached. Check it's deployed in Supabase, then reload this page to see whether the change was made.";
}
$("p-form").onsubmit = async e => {
  e.preventDefault();
  if ($("p-go").disabled) return;
  const { what, t, p } = chosen, why = $("p-why").value.trim(), plan = $("p-size").value;
  if (what === "delete" && $("p-email").value.trim().toLowerCase() !== p.email.toLowerCase()) { $("p-email").focus(); return say($("p-msg"), "That isn't the account's email address.", true); }
  if (what !== "unban" && !why) { $("p-why").focus(); return say($("p-msg"), "Give a reason, so there's a record of why.", true); }
  $("p-go").disabled = $("p-close").disabled = true; say($("p-msg"), "Working…");
  let bad;
  if (what === "delete") bad = await onServer({ action: "delete", person: p.id, email: $("p-email").value, why });
  else if (what !== "ban" && what !== "unban" && paying(t)) bad = await onServer({ action: what, team: t.id, plan, why });
  else {
    const { error } = what === "ban" || what === "unban" ? await sb.rpc("admin_ban", { person: p.id, ban: what === "ban", why })
      : await sb.rpc("admin_set_plan", { team: t.id, new_plan: what === "free" ? plan : null, why });
    if (error && error.code === "42501") { $("p-close").disabled = false; return enter(); }
    bad = error ? problem(error) : "";
  }
  $("p-go").disabled = $("p-close").disabled = false;
  if (bad) return say($("p-msg"), bad, true);
  const who = p.name || p.email, slow = paying(t) ? " Stripe can take a minute to show here." : "";
  $("pdlg").close(); if ($("tdlg").open) $("tdlg").close();
  await loadTeams();
  note({ free: `${t.name} is free for life.` + slow, downgrade: `${t.name} has been downgraded.` + slow, ban: `${who} is banned.`, unban: `${who} can log in again.`, delete: `${who}'s account is deleted.` }[what]);
  $("heading").focus();
};

// Totals only: the database never says whose they are. Null means it's too early to tell.
async function loadNumbers() {
  const n = await ask("admin_numbers");
  if (!n) return;
  const count = v => v.toLocaleString("en-GB"), soon = v => v == null ? el("span", "hint", "Too soon") : count(v);
  $("totals").replaceChildren(...[["Accounts", n.signups], ["Teams", n.teams], ["Teams that added tickets", n.used], ["Teams active in the last 7 days", n.active_week], ["Teams active in the last 30 days", n.active_month]]
    .map(([k, v]) => { const d = el("div"); d.append(el("dt", null, k), el("dd", null, count(v))); return d; }));
  table($("weeks"), [["Week starting"], ["Sign-ups", "num"], ["New teams", "num"], ["Added tickets", "num"], ["Active 7 days on", "num"], ["Active 30 days on", "num"]],
    n.weeks.map(w => [day(w.week), count(w.signups), count(w.teams), count(w.used), soon(w.week_on), soon(w.month_on)]), "Nobody has signed up yet.");
}

// ------------------------------------------------- messages from the contact page
async function loadMessages() {
  const all = $("show-done").checked, list = await ask("admin_messages", { show_done: all, page: mpage });
  if (!list) return;
  if (!list.length && mpage) { mpage--; return loadMessages(); }   // the last one on this page has gone
  const total = list.length ? list[0].total : 0;
  // An empty list of everything, or of what's waiting, means none are waiting.
  tabCount("messages", list.length ? list[0].waiting : 0);
  table($("messages"), [["From"], ["About"], ["Message", "wide"], ["Sent", "fit"]], list.map(m => {
    const name = el("button", "link", m.name), from = el("div"); name.type = "button"; name.onclick = () => showMessage(m);
    from.append(name, el("span", "hint", m.email));
    const sent = el("div"); sent.append(el("span", null, moment(m.created_at)));
    if (m.done_at) sent.append(el("span", "hint", "Dealt with " + day(m.done_at)));
    if (!m.emailed) sent.append(el("span", "mark hint", "Not emailed to you"));
    return [from, m.topic || "No choice made", el("span", "preview", m.body), sent];
  }), all ? "No messages yet." : "No messages waiting.");
  $("m-prev").hidden = !mpage; $("m-next").hidden = (mpage + 1) * 50 >= total;
}
$("show-done").onchange = () => { mpage = 0; loadMessages(); };
$("m-prev").onclick = () => { mpage--; loadMessages(); };
$("m-next").onclick = () => { mpage++; loadMessages(); };
function showMessage(m) {
  letter = m; $("m-name").textContent = m.name; $("m-body").textContent = m.body;
  $("m-facts").replaceChildren(...[["Email", m.email], ["About", m.topic || "No choice made"], ["Sent", moment(m.created_at)], ...(m.done_at ? [["Dealt with", moment(m.done_at)]] : []), ...(m.emailed ? [] : [["Emailed", "No, it's only here"]])]
    .flatMap(([k, v]) => [el("dt", null, k), el("dd", null, v)]));
  $("m-reply").href = `mailto:${encodeURIComponent(m.email).replace("%40", "@")}?subject=${encodeURIComponent("Your message to Kanbarn" + (m.topic ? ": " + m.topic : ""))}`;
  $("m-done").textContent = m.done_at ? "Reopen" : "Mark as dealt with"; $("m-delete").textContent = "Delete";
  $("m-done").disabled = $("m-delete").disabled = false; say($("m-msg"), "");
  $("mdlg").showModal();
}
async function changeMessage(name, args, said) {
  $("m-done").disabled = $("m-delete").disabled = true;
  const { error } = await sb.rpc(name, { message: letter.id, ...args });
  $("m-done").disabled = $("m-delete").disabled = false;
  if (error && error.code === "42501") return enter();
  if (error) return say($("m-msg"), problem(error), true);
  $("mdlg").close(); await loadMessages(); note(said); $("heading").focus();
}
$("m-close").onclick = () => $("mdlg").close();
$("m-done").onclick = () => { const done = !letter.done_at; changeMessage("admin_message_done", { done }, done ? "Marked as dealt with." : "Message reopened."); };
$("m-delete").onclick = () => {             // the first press asks, the second deletes
  if ($("m-delete").textContent !== "Delete") return changeMessage("admin_delete_message", {}, "Message deleted.");
  $("m-delete").textContent = "Delete for good"; say($("m-msg"), "This can't be undone. The copy in your email stays there.");
};

// -------------------------------------------------------------------- settings
const lines = text => text.split("\n").map(l => l.trim()).filter(Boolean);
async function loadSettings() {
  if (topics !== null && $("topics").value !== topics) return;   // keep changes that aren't saved yet
  const list = await ask("contact_topics");
  if (!list) return;
  $("topics").value = topics = list.join("\n"); $("topics").disabled = $("topics-save").disabled = false; say($("topics-msg"), "");
}
$("topics-form").onsubmit = async e => {
  e.preventDefault();
  if ($("topics-save").disabled) return;
  $("topics-save").disabled = $("topics").disabled = true; say($("topics-msg"), "Saving…");
  const { data, error } = await sb.rpc("admin_set_topics", { topics: lines($("topics").value) });
  $("topics-save").disabled = $("topics").disabled = false;
  if (error && error.code === "42501") return enter();
  if (error) return say($("topics-msg"), problem(error, SCRIPTS.contact_topics), true);
  $("topics").value = topics = data.join("\n"); say($("topics-msg"), "Saved. The contact page shows these now.");
};

async function loadErrors() { const list = await ask("admin_errors"); if (list) { errors = list; paintErrors(); } }
function paintErrors() {
  const left = errors.filter(e => !e.fixed_at).length, list = errors.filter(e => $("show-fixed").checked || !e.fixed_at);
  tabCount("errors", left);
  table($("errors"), [["What went wrong", "wide"], ["Where"], ["Browser"], ["How often", "fit"], ["Last seen", "fit"], ["", "fit"]], list.map(e => {
    const b = el("button", null, e.fixed_at ? "Reopen" : "Mark as fixed"); b.type = "button"; b.append(el("span", "sr", ": " + e.message));
    b.onclick = async () => {
      b.disabled = true;
      const { error } = await sb.rpc("admin_fix_error", { report: e.id, fixed: !e.fixed_at });
      if (error) { b.disabled = false; return note(problem(error), true); }
      await loadErrors(); note(e.fixed_at ? "Error reopened." : "Marked as fixed. It opens again if it comes back."); $("heading").focus();
    };
    return [e.fixed_at ? two(e.message, "Fixed " + day(e.fixed_at)) : e.message, two(e.page[0].toUpperCase() + e.page.slice(1), e.place), e.browser,
      two(plural(e.times, "time"), e.people ? (e.people === 1 ? "1 person" : `${e.people} people`) : "logged out"), two(moment(e.last_seen), "First " + day(e.first_seen)), b];
  }), errors.length && !left ? "Nothing to fix. Every error has been marked as fixed." : "No errors reported in the last 30 days.");
}
$("show-fixed").onchange = paintErrors;

async function loadActivity() {
  const list = await ask("admin_activity");
  if (list) table($("activity"), [["What", "wide"], ["Reason"], ["Who"], ["When", "fit"]], list.map(a => [two(a.action, a.about), a.reason || "None given", a.admin_email, moment(a.created_at)]), "Nothing has been changed yet.");
}

start();
})();
