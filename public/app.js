(() => {
"use strict";

const CFG = window.APP_CONFIG || {};
const STATUSES = ["backlog", "todo", "doing", "review", "done"];
const PRI = ["Urgent","High","Medium","Low"];
// On phones the columns stack, so what's in progress comes first, and worded
// buttons replace the arrows.
const PHONE_ORDER = ["doing","review","todo","done"];
const NEXT_STEP = { "To do > In progress": "Start", "In progress > Review": "Send to review", "Review > Done": "Finish" };
const phone = window.matchMedia("(max-width:600px)");
const calm = window.matchMedia("(prefers-reduced-motion: reduce)");   // people who asked for less movement
const $ = id => document.getElementById(id);
const el = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; };
// A ticket's number with its board's code in front, such as BP-12. Boards have had codes
// since 036_board_codes.sql, and before that every ticket was written like TKT-012.
const codeOf = id => (boards.find(b => b.id === id) || {}).code || "TKT";
const key = (t, code = codeOf(t.board_id)) => `${code}-${t.num}`;
// The code for a new board's name, and the next one free if another board has it. These are
// copies of code_from() and free_code() in the database, which decides, as it also counts
// boards this person can't see.
function codeFrom(name) {
  const words = (name.normalize("NFKD").replace(/[\u0300-\u036f'’]/g, "").match(/[A-Za-z0-9]+/g) || []).map(w => w.toUpperCase());
  const firsts = words.map(w => w[0]).join("").replace(/^[0-9]+/, "").slice(0, 4);
  return firsts.length > 1 ? firsts : (words.find(w => /^[A-Z]/.test(w)) || "TKT").slice(0, 3);
}
function freeCode(code, taken) {
  const [, stem, end] = /^(.*?)(\d*)$/.exec(code);
  let n = Number(end || 1), next = code;
  if (n > 900) n = 1;
  while (taken.includes(next)) next = stem.slice(0, 6 - String(++n).length) + n;
  return next;
}
const priOf = t => PRI.includes(t.priority) ? t.priority : "Low";
const flag = t => el("span", "flag " + priOf(t), priOf(t));
const byPriority = (a, b) => PRI.indexOf(a.priority) - PRI.indexOf(b.priority) || a.num - b.num;
const statusOf = t => STATUSES.includes(t.status) ? t.status : "backlog";
// Where a board's tickets can be: the backlog, then its columns (board_columns rows) in the
// order people have put them. Any that aren't in the order yet go last. A column's status is
// "done" if tickets in it are finished. The others only say what it was made as.
const BACKLOG = { id: "backlog", name: "Backlog", status: "backlog", colour: "grey" };
const STARTERS = [["To do", "todo", "orange"], ["In progress", "doing", "blue"], ["Review", "review", "teal"], ["Done", "done", "purple"]]
  .map(([name, status, colour]) => ({ id: status, name, status, colour }));   // what a new board gets
const MOST_COLUMNS = 14;
const placesWith = (own, order) => {
  const at = c => { const i = order.indexOf(c.id); return i < 0 ? order.length : i; };
  return [BACKLOG, ...[...own].sort((a, b) => at(a) - at(b))];
};
// Where a ticket goes when only a status is known, or its column is deleted: the same
// choice as column_for() in the database.
const bestFor = (list, status) => list.find(p => p.status === status) || list.find(p => p.status !== "backlog" && (p.status === "done") === (status === "done"));
// An epic isn't in a column. It's open or finished, which work like two places of its own.
const EPIC_PLACES = [{ id: "epic-open", name: "Open", status: "todo", colour: "blue" }, { id: "epic-done", name: "Finished", status: "done", colour: "green" }];
let columns = [], columnOrder = [];    // the open board's columns, and their order
// Column names typed (or imported) in capitals are shown in sentence case. What's stored
// doesn't change, and nor do names with any small letters, which may have a person's in.
const INITIALS = /^(QA|UAT|UI|UX|API|SEO|HR|PR|PO|WIP|SIT|CAB|MVP|FAQ|VIP|R&D|UK|\p{L}|\P{L}+)$/u;
function shownName(name) {
  if (name !== name.toUpperCase() || INITIALS.test(name)) return name;
  const small = name.replace(/[\p{L}\p{N}&'’]+/gu, w => INITIALS.test(w) && w !== "A" ? w : w.toLowerCase());
  return small.replace(/\p{L}/u, c => c.toUpperCase());
}
const places = () => placesWith(columns, columnOrder).map(p => ({ ...p, name: shownName(p.name) }));
const placeOf = t => {
  if (t.epic) return EPIC_PLACES[statusOf(t) === "done" ? 1 : 0].id;
  if (statusOf(t) === "backlog") return "backlog";
  return columns.some(c => c.id === t.column_id) ? t.column_id : (bestFor(places(), statusOf(t)) || BACKLOG).id;
};
const placeAt = id => [...places(), ...EPIC_PLACES].find(p => p.id === id) || bestFor(places(), "todo") || BACKLOG;
// What to save to put a ticket there. The database works out its status from the column.
const goingTo = to => to.id === "backlog" ? { status: "backlog", column_id: null } : EPIC_PLACES.includes(to) ? { status: to.status } : { column_id: to.id };
const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
const fmtDate = iso => iso ? new Date(iso).toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric" }) : "";
const money = pence => "£" + (pence / 100).toFixed(2);
const COLOURS = ["green", "teal", "blue", "purple", "pink", "red", "orange", "grey"];
const TAB_ROUTE = /^#\/account(?:\/(profile|team|plan|data))?$/;
const isoDay = d => [d.getFullYear(), d.getMonth() + 1, d.getDate()].map(n => String(n).padStart(2, "0")).join("-");
const dayFromNow = n => { const d = new Date(); d.setDate(d.getDate() + n); return isoDay(d); };
const isLate = t => !!t.due_date && statusOf(t) !== "done" && t.due_date < dayFromNow(0);
// "12 Dec", with the year if it isn't this one.
function shortDay(iso) {
  const [y, m, d] = iso.split("-").map(Number), other = y !== new Date().getFullYear();
  return new Date(y, m - 1, d).toLocaleDateString("en-GB", { day: "numeric", month: "short", ...(other && { year: "numeric" }) });
}
// "Overdue, 12 Dec". Finished tickets and those without a date get nothing.
function dueText(t) {
  if (!t.due_date || statusOf(t) === "done") return "";
  if (t.due_date === dayFromNow(0)) return "Due today";
  if (t.due_date === dayFromNow(1)) return "Due tomorrow";
  return (isLate(t) ? "Overdue, " : "Due ") + shortDay(t.due_date);
}
// The same, after when it starts if that's still to come: "Starts 3 Dec, due 12 Dec".
function datesText(t) {
  const due = dueText(t), starts = t.start_date && statusOf(t) !== "done" && t.start_date > dayFromNow(0) ? "Starts " + shortDay(t.start_date) : "";
  return starts && due ? `${starts}, ${due[0].toLowerCase()}${due.slice(1)}` : starts || due;
}
const dueLine = t => el("p", "due" + (isLate(t) ? " late" : ""), datesText(t));
const LOGIN_ROUTE = /^#\/(login|signup|forgot)$/;
const FORMS = { login: "in", signup: "up", forgot: "forgot" };   // the address of each form, and its mode
const LINK_ROUTE = /^#\/link\/(confirm|login|invite|reset)\/([\w-]{16,200})$/;   // from an email: see showLink()
const TEAM_ROUTE = /^#\/t\/([\w-]+)$/;           // a team's boards. "#/" is whichever team is open
const BOARD_ROUTE = /^#\/b\/([0-9a-f-]{36})(?:\/(\d+|backlog|calendar|epics))?$/i;   // a board, its other tabs, or one ticket on it

function ago(iso) {
  if (!iso) return "";
  const mins = Math.max(0, Math.round((Date.now() - new Date(iso)) / 60000));
  if (mins < 1) return "just now";
  if (mins < 60) return plural(mins, "minute") + " ago";
  const hrs = Math.round(mins / 60);
  if (hrs < 24) return plural(hrs, "hour") + " ago";
  const days = Math.round(hrs / 24);
  if (days < 31) return plural(days, "day") + " ago";
  return "on " + fmtDate(iso);
}

let sb = null;
let session = null;
let inAs = null;                       // who the app is open for
let boards = [];                       // summaries for the homepage
let boardsLoaded = false;
let doing = null;                      // in-progress tickets on every board, or null if not loaded
let board = null;                      // the board open right now
let tickets = [];                      // tickets on that board
const ticked = new Set();             // IDs of the tickets ticked on the board or in the backlog, whichever is showing
let planning = false;                  // showing its backlog rather than its columns
let dated = false;                     // showing its calendar instead
let grouped = false;                   // or its epics
const epicOpen = new Set();            // the epics showing their tickets
const subsOpen = new Set();            // the cards showing their sub-tasks
let calMonth = "";                     // the month on the calendar, such as "2027-05", or empty for this one
const calOpen = new Set();             // the days showing all their tickets
let labels = [];                       // that board's labels
let teamId = "";                       // the team open in this tab, named in every request (see my_team in schema.sql)
let asks = [];                         // invitations to other teams
let access = {};                       // the team, its plan and what this person may do (my_access)
let members = [], invites = [];        // people in the team, and invitations not used yet
let expected = [], inviting = null;    // people from an import to invite (owner only), and the one being invited
let picked = null;                     // the picture in the profile dialog, or null for initials
let plans = [];                        // loaded the first time they're needed
let needPassword = false;              // people arriving from an invitation have no password yet
// An emailed link holds a code that works once. It's taken out of the address straight
// away, so it isn't left in the browser's history. A whole login in the address is never
// used, as anyone could make a link like that: it's treated as a link that has expired.
let link = location.hash.match(LINK_ROUTE);
let badLink = !link && /^#\/link\/|[#&](error(_code)?|access_token)=/.test(location.hash);
if (link || badLink) history.replaceState(null, "", "#/login");
// Coming back from Slack's page (see slack-connect). The code in the address works once, and
// only for the person who started, so it's taken out straight away too.
let fromSlack = null;
{
  const q = new URLSearchParams(location.search), state = q.get("state") || "";
  if (state.startsWith("slack-")) { fromSlack = { state, code: q.get("code") || "" }; history.replaceState(null, "", location.pathname + "#/account/team"); }
}
const TITLE = document.title;
let editing = null, boardArmed = false, dragId = null, dragIds = [], dragCol = null, loaded = false;
let boardMode = "new";                 // "new" or "edit" in the board dialog
let mode = "in";                       // "in", "up" or "forgot" on the log in form
let navSeq = 0;
let carryNote = "";                    // message to keep across a redirect
const queue = {};
let writing = 0, writes = 0;           // saves under way, and how many there have been
let stale = false;                     // something changed while we couldn't redraw
let live = null, liveTeam = null, refreshTimer = 0;
let peopleAt;                          // when the people we have last changed

// ------------------------------------------------------------------ helpers
function say(node, text, bad) {
  node.textContent = text || "";
  node.hidden = !text;
  node.classList.toggle("bad", !!bad);
}
// Messages pop up in the corner (#notice): the latest ordinary one, and the latest problem,
// which stays until it's closed. The others go by themselves, but not while they're pointed
// at, in use or in a hidden tab. Problems with loading a page (`page`) go when it does.
// `undo` adds a button for taking back what was just done.
const cards = { ok: null, bad: null };
function dropNote(kind) {
  const card = cards[kind];
  if (!card) return;
  clearTimeout(card.timer); cards[kind] = null;
  const inside = card.contains(document.activeElement);
  card.remove();
  if (!cards.ok && !cards.bad && $("notice").matches(":popover-open")) $("notice").hidePopover();
  if (inside && !$("board-view").hidden) $("on-board").focus({ preventScroll: true });
}
function note(text, { bad = false, stay = bad, page = false, undo = null } = {}) {
  dropNote("ok");
  if (bad || !text) dropNote("bad");
  if (!text) return;
  const kind = bad ? "bad" : "ok", box = $("notice"), card = el("div", "note" + (bad ? " bad" : "")), close = el("button", "shut", "×");
  card.append(el("p", null, text)); card.page = page;
  if (undo) { const b = el("button", "undo", "Undo"); b.type = "button"; b.onclick = () => { dropNote(kind); undo(); }; card.append(b); }
  close.type = "button"; close.title = "Close"; close.setAttribute("aria-label", "Close message"); close.onclick = () => dropNote(kind); card.append(close);
  if (bad) card.setAttribute("role", "alert"); else $("moved").textContent = text;    // read out
  cards[kind] = card; box.append(card);
  // Above any window that's open
  if (box.matches(":popover-open") && document.querySelector("dialog[open]")) box.hidePopover();
  if (!box.matches(":popover-open")) box.showPopover();
  if (stay) return;
  const wait = () => {
    clearTimeout(card.timer);
    card.timer = setTimeout(() => { if (document.hidden || card.matches(":hover") || card.contains(document.activeElement)) wait(); else dropNote(kind); }, Math.max(undo ? 10000 : 6000, text.length * 80));
  };
  card.onmouseleave = wait; wait();
}
// Moving to another page leaves only problems people may not have read.
function clearNotes() { dropNote("ok"); if (cards.bad && cards.bad.page) dropNote("bad"); }
function show(view) {
  $("boot").hidden = view !== "boot"; document.documentElement.classList.toggle("opening", view === "boot");
  $("welcome").hidden = view !== "welcome"; $("auth").hidden = view !== "auth";
  $("front-top").hidden = view !== "welcome" && view !== "auth"; $("front-links").hidden = view !== "welcome";
  $("setup").hidden = view !== "setup";
  $("app").hidden = view !== "app";
  $("site-foot").hidden = view === "boot";
}
function footerLinks() {
  const bits = [];
  if (CFG.PRIVACY_URL) bits.push(["Privacy policy", CFG.PRIVACY_URL]);
  if (CFG.TERMS_URL) bits.push(["Terms", CFG.TERMS_URL]);
  if (CFG.SUPPORT_EMAIL) bits.push(["Contact", "contact.html"]);
  if (CFG.DONATE_URL) bits.push(["Donate", CFG.DONATE_URL]);
  bits.forEach(([label, href]) => { const a = el("a", null, label); a.href = href; $("site-links").append(a); });
}
const BANNED = "This account has been banned." + (CFG.SUPPORT_EMAIL ? ` Email ${CFG.SUPPORT_EMAIL} if you think this is a mistake.` : "");
const niceError = e => {
  const m = (e && e.message) || "";
  if (/banned/i.test(m)) return BANNED;
  if (/captcha/i.test(m)) return "We couldn't check that you're a person. Reload the page and try again.";
  if (/invalid login/i.test(m)) return "That email and password don't match.";
  if (/already registered|already been registered/i.test(m)) return "There's already an account with that email. Try logging in.";
  if (/email not confirmed/i.test(m)) return "Please confirm your email first. Check your inbox for the link.";
  if (/rate limit|too many/i.test(m)) return "Too many attempts. Wait a few minutes and try again.";
  if (/password/i.test(m) && /(least|short|weak)/i.test(m)) return "Choose a password of at least 8 characters.";
  return m || "Something went wrong. Please try again.";
};

const flagTint = c => "f-" + (COLOURS.includes(c.colour) ? c.colour : "grey");   // a column's flag
const tint = thing => "p-" + (COLOURS.includes(thing.colour) ? thing.colour : "grey");
function colourChoices(box, name, onchange, list = COLOURS) {
  list.forEach(c => {
    const pick = el("input"), label = el("label", list === COLOURS ? "p-" + c : ""); if (list !== COLOURS) label.dataset.main = c;
    pick.type = "radio"; pick.name = name; pick.value = c; pick.onchange = onchange;
    label.title = c[0].toUpperCase() + c.slice(1); pick.setAttribute("aria-label", label.title);
    label.append(pick); box.append(label);
  });
}
const pickColour = (name, c) => { document.querySelector(`input[name=${name}][value="${COLOURS.includes(c) ? c : "grey"}"]`).checked = true; };
const pickedColour = name => document.querySelector(`input[name=${name}]:checked`).value;

// ----------------------------------------------------------------- main colour
// Each person's own, kept with their login (user_metadata) so it's the same on every device
// and in every team. Red isn't offered, because it means deleting. People can write anything
// there, so only a name in this list is used. style.css has the colours.
const MAINS = ["green", "teal", "blue", "purple", "pink", "orange", "grey"];
const mainColour = () => { const c = session && (session.user.user_metadata || {}).main_colour; return MAINS.includes(c) ? c : MAINS[0]; };
function paintMain(c = mainColour()) {
  document.documentElement.dataset.main = c;
  document.querySelector(`input[name=main][value=${c}]`).checked = true;
}
let mainTry = 0;
function pickMain() {
  const c = pickedColour("main"), at = ++mainTry;
  paintMain(c); say($("mains-msg"), "");
  attempt("main", async () => {
    if (at !== mainTry || !session) return;              // they've picked another since
    const user = session.user, { error } = await sb.auth.updateUser({ data: { main_colour: c } });
    if (error) throw error;
    user.user_metadata = { ...user.user_metadata, main_colour: c };
    if (session && session.user.id === user.id) session.user.user_metadata = user.user_metadata;
    if (at === mainTry) say($("mains-msg"), "Saved.");
  }).then(err => { if (err && at === mainTry) { offline(err); paintMain(); say($("mains-msg"), "Your colour wasn't saved. Please try again.", true); } });
}

// ------------------------------------------------------------- which team is open
// Each tab keeps its own, so two can be open side by side. A new tab starts on the last
// one chosen. Storage can be switched off, and then it's the first team they joined.
function recall(where, name = "team") { try { return where.getItem(name) || ""; } catch (_) { return ""; } }
function keep(where, name, value) { try { if (value) where.setItem(name, value); else where.removeItem(name); } catch (_) {} }
function withTeam(input, init = {}) {
  if (!teamId || !String(input).includes("/rest/v1/")) return Reports.fetch(input, init);
  const headers = new Headers(init.headers); headers.set("x-team", teamId);
  return Reports.fetch(input, { ...init, headers });
}
// Opens another team by starting the page again, so nothing from the old one can be left on
// screen or arrive late. Saves under way finish first. `text` is shown once it's open.
async function openTeam(id, text, hash) {
  await Promise.all(Object.values(queue));
  keep(sessionStorage, "team", id); if (id) keep(localStorage, "team", id);
  keep(sessionStorage, "note", text);
  if (hash != null) history.replaceState(null, "", hash);
  location.reload();
  return new Promise(() => {});        // nothing after this should run
}
const myTeams = () => access.teams || [];

// -------------------------------------------------------------------- start
async function start() {
  footerLinks();
  PRI.forEach(p => { $("filter").add(new Option(p, p)); $("priority").add(new Option(p, p)); });
  colourChoices($("colours"), "colour", paintLook);
  colourChoices($("bcolours"), "bcolour", null);
  colourChoices($("mains"), "main", pickMain, MAINS);

  if (!window.supabase || !CFG.SUPABASE_URL || CFG.SUPABASE_URL.includes("YOUR-PROJECT")) {
    show("boot");
    $("boot").textContent = "This site isn't set up yet. Add your Supabase details to config.js.";
    return;
  }
  sb = window.supabase.createClient(CFG.SUPABASE_URL, CFG.SUPABASE_ANON_KEY, { global: { fetch: withTeam }, auth: { detectSessionInUrl: false } });
  teamId = (location.hash.match(TEAM_ROUTE) || [])[1] || recall(sessionStorage) || recall(localStorage);
  Reports.start(r => { sb.rpc("report_error", r).then(() => {}, () => {}); },
    () => ["welcome", "auth", "setup"].find(id => !$(id).hidden) || ["home", "mine", "find", "account"].find(id => !$(id).hidden) || "board");

  sb.auth.onAuthStateChange((event, s) => {
    session = s;
    if (event === "PASSWORD_RECOVERY") { showNewPassword(); return; }
    // The library reports the same sign-in several times: as it starts, and again
    // when someone comes back to the tab. Only the first one opens the app.
    if (event === "USER_UPDATED" || event === "TOKEN_REFRESHED" || event === "INITIAL_SESSION") return;
    // Defer: calling Supabase inside this callback can deadlock the client.
    setTimeout(() => { if (!session || inAs !== session.user.id) route(event); }, 0);
  });
  const { data } = await sb.auth.getSession();
  session = data.session;
  if (link) return showLink();
  if (!session || inAs !== session.user.id) await route("INITIAL_SESSION");
}

async function route(event) {
  if (link) return;                      // waiting for them to press the button
  // Keep the "choose a new password" form on screen while the recovery session is active.
  if (!$("newpw-form").hidden && session) return;
  if (session && needPassword) { showNewPassword(); return; }
  if (!session) {
    inAs = null; teamId = ""; asks = []; note(""); mainTry++; paintMain(); say($("mains-msg"), "");
    keep(sessionStorage, "team"); keep(localStorage, "team"); $("asks").replaceChildren();
    access = {}; members = []; invites = []; expected = []; inviting = null;
    $("members").replaceChildren(); $("invoices").replaceChildren(); $("invoices").hidden = true; $("boards").replaceChildren(); $("own-boards").replaceChildren(); $("board").replaceChildren(); $("me").replaceChildren();
    document.querySelectorAll("dialog[open]").forEach(d => d.close());
    $("rlist").replaceChildren(); bin = []; binAsked = false; $("bin-open").hidden = $("side-bin").hidden = true; $("mine-list").replaceChildren(); clearFind(); $("clist").replaceChildren(); $("flist").replaceChildren(); $("slist").replaceChildren(); steps = []; saved = []; covers.clear(); access = {}; goLive();
    boards = []; boardsLoaded = false; renderSide(); doing = null; board = null; tickets = []; loaded = false;
    clearTimeout(tellTimer); slack = null; renderSlack(); say($("slack-msg"), "");
    $("newpw-form").hidden = true; $("auth-form").hidden = false;
    showSignedOut(); return;
  }
  if (LOGIN_ROUTE.test(location.hash)) history.replaceState(null, "", "#/");
  $("who").textContent = session.user.email || "";
  inAs = session.user.id; paintMain();
  await enter();
  if (access.team_id) clearStrays();
  const said = recall(sessionStorage, "note"); keep(sessionStorage, "note"); if (said) note(said);
  if (fromSlack) await finishSlack();
  const q = new URLSearchParams(location.search).get("checkout");
  if (q) { history.replaceState(null, "", location.pathname + location.hash); if (q === "success") waitForSubscription(); }
}

// Opens the app, or the team step for someone who isn't in a team. If their team
// can't be checked the app opens anyway and shows why its data didn't load.
async function enter() {
  const ok = await loadAccess();
  if (!session) return;
  goLive();
  if (ok && !access.team_id) { await openSetup(); return; }
  show("app");
  await Promise.all([showRoute(), loadPeople(), loadAsks()]);
}

// The homepage, or the log in page. A link to a board, a ticket or the settings asks
// people to log in, and keeps its address so it opens afterwards.
function showSignedOut(focus) {
  const form = location.hash.match(LOGIN_ROUTE);
  if (!form && !badLink && !BOARD_ROUTE.test(location.hash) && !TEAM_ROUTE.test(location.hash) && !TAB_ROUTE.test(location.hash) && !/^#\/(mine|search)$/.test(location.hash)) {
    document.title = TITLE; show("welcome");
  } else {
    Human.ready();                     // not on the homepage, so just looking loads nothing from Cloudflare
    const want = form ? FORMS[form[1]] : "in";
    show("auth");
    if (mode !== want) setMode(want); else titleForm();
    if (focus) $(want === "up" ? "up-name" : "email").focus();
    if (badLink) {
      badLink = false; history.replaceState(null, "", "#/login");
      say($("auth-msg"), "That link has expired or has already been used. Log in, or choose \"Forgot your password?\" to get a new one.", true);
    }
  }
  if (focus) window.scrollTo(0, 0);
}

window.addEventListener("hashchange", () => {
  if (LINK_ROUTE.test(location.hash)) return location.reload();
  if (link) return;
  if (!session && $("boot").hidden && $("newpw-form").hidden) return showSignedOut(true);
  if (!session || $("app").hidden) return;
  const keep = carryNote; carryNote = "";
  clearNotes(); if (keep) note(keep);
  showRoute();
});

// ------------------------------------------------------------------ routing
async function showRoute() {
  const m = location.hash.match(BOARD_ROUTE);
  if (m) await openBoard(m[1], m[2]);
  else if (TAB_ROUTE.test(location.hash)) await openAccount(location.hash.match(TAB_ROUTE)[1] || "profile");
  else if (location.hash === "#/mine") await openMine();
  else if (location.hash === "#/search") await openFind();
  else await openHome((location.hash.match(TEAM_ROUTE) || [])[1]);
  if (session && access.team_id && !binAsked) loadBin();     // the homepage has already asked
}

const showPage = id => { ["home", "mine", "find", "board-view", "account"].forEach(p => { $(p).hidden = p !== id; }); renderSide(); };
// Private boards are only ever in the list of the person they're private to.
const shared = () => boards.filter(b => !b.private), own = () => boards.filter(b => b.private);
// The links down the side on a wide screen: which page is open, and every board.
function renderSide() {
  const mark = (a, on) => { if (on) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current"); };
  mark($("boards-link"), !$("home").hidden); mark($("mine-link"), !$("mine").hidden); mark($("find-link"), !$("find").hidden); mark($("account-link"), !$("account").hidden);
  const open = !$("board-view").hidden && board ? board.id : "", shown = JSON.stringify([open, boards.map(b => [b.id, b.name, b.colour, b.private])]);
  $("side").hidden = !boards.length;
  if ($("side-list").dataset.shown === shown) return;      // so a live update doesn't move the keyboard
  $("side-list").dataset.shown = shown;
  const links = list => list.map(b => {
    const a = el("a"); a.href = "#/b/" + b.id; a.title = b.name;
    a.append(el("i", tint(b)), el("span", null, b.name)); mark(a, b.id === open);
    return a;
  });
  $("side-list").replaceChildren(...links(shared())); $("side-own").replaceChildren(...links(own()));
  $("side-title").hidden = !shared().length; $("side-own-title").hidden = !own().length;
}
const teamLink = id => "#/t/" + id;
async function openHome(id) {
  const seq = ++navSeq;
  if (id && id !== access.team_id) {             // a link to another team
    const mine = () => myTeams().some(t => t.id === id);
    if (!mine()) await loadAccess();             // they may have only just joined it
    if (seq !== navSeq) return;
    if (mine()) return openTeam(id);
    note(`That link is to a team you're not in, or one that's been deleted. This is ${access.team_name}.`);
  }
  // The address always names the team, so it can be bookmarked or sent to someone.
  if (access.team_id) history.replaceState(null, "", teamLink(access.team_id));
  board = null; tickets = [];
  showPage("home");
  document.title = "Kanbarn";
  renderHome();
  await Promise.all([loadBoards(), loadDoing(), loadAccess(), loadBin(), loadAsks()]);
  if (seq !== navSeq) return;
  renderHome();
}

async function openMine() {
  const seq = ++navSeq;
  board = null; tickets = [];
  showPage("mine");
  document.title = "My tickets · Kanbarn";
  $("mine-summary").textContent = ""; $("group").hidden = true;
  $("mine-list").replaceChildren(el("p", "hint", "Loading…"));
  const [, list] = await Promise.all([loadBoards(), fetchMine()]);
  if (seq !== navSeq) return;
  if (!list) { $("mine-list").replaceChildren(el("p", "hint", "Your tickets couldn't be loaded. Reload the page to try again.")); return; }
  renderMine(list);
}
async function fetchMine() {
  const own = sb.from("board_columns").select("id,name");
  const { data, error } = await allRows(() => sb.from("tickets").select("id,board_id,num,title,status,column_id,priority,due_date,epic")
    .eq("assignee_id", session.user.id).neq("status", "done").order("num", { ascending: true }).order("id", { ascending: true }));
  if (error) { offline(error); return null; }   // logs the details
  const names = new Map(((await own).data || []).map(c => [c.id, shownName(c.name)]));
  // Then the ones they follow. If these can't be fetched, their own tickets still show.
  const ids = ((await allRows(() => sb.from("ticket_followers").select("ticket_id").eq("user_id", session.user.id).order("ticket_id", { ascending: true }))).data || [])
    .map(f => f.ticket_id).filter(id => !data.some(t => t.id === id));
  for (let i = 0; i < ids.length; i += 100) {
    const more = await sb.from("tickets").select("id,board_id,num,title,status,column_id,priority,due_date,epic").in("id", ids.slice(i, i + 100)).neq("status", "done").order("num", { ascending: true }).order("id", { ascending: true });
    (more.data || []).forEach(t => data.push({ ...t, followed: true }));
  }
  return data.map(t => ({ ...t, at: t.epic ? "Epic" : names.get(t.column_id) }));
}
let mineShown = "", mineList = [];
// How My tickets is grouped, remembered on this device.
function groupBy(choice) {
  try {
    if (choice) localStorage.setItem("group-by", choice);
    return localStorage.getItem("group-by") === "board" ? "board" : "due";
  } catch (_) { return choice || "due"; }   // storage can be switched off
}
const byDue = (a, b) => (a.due_date || "9999").localeCompare(b.due_date || "9999") || byPriority(a, b);
const boardName = t => (boards.find(b => b.id === t.board_id) || { name: "" }).name;
function renderMine(every, by = groupBy()) {
  mineList = every; mineShown = JSON.stringify([every, boards.map(b => [b.name, b.code])]);
  const list = every.filter(t => !t.followed), followed = every.filter(t => t.followed).sort(byDue);
  const also = followed.length ? [el("h2", "also", "Following"), nameTable(mineTable([["", followed]], "due"), "Tickets you follow")] : [];
  const late = list.filter(isLate), soon = dayFromNow(7), all = [...list].sort(byDue);
  $("mine-summary").textContent = list.length ? `${list.length} open ${list.length === 1 ? "ticket" : "tickets"}` + (late.length ? `, ${late.length} overdue` : "") : "";
  $("group").hidden = !list.length;
  document.getElementsByName("group").forEach(r => { r.checked = r.value === by; });
  if (!list.length) return $("mine-list").replaceChildren(el("p", "hint", "Nothing is assigned to you. Tickets you're given will appear here."), ...also);
  const groups = by === "board"
    ? [...new Set(all.map(t => t.board_id))].map(id => all.filter(t => t.board_id === id))
        .map(some => [boardName(some[0]), some]).sort((a, b) => a[0].localeCompare(b[0]))
    : [
      ["Overdue", all.filter(isLate)],
      ["Due in the next 7 days", all.filter(t => t.due_date && !isLate(t) && t.due_date <= soon)],
      ["Due later", all.filter(t => t.due_date && t.due_date > soon)],
      ["No due date", all.filter(t => !t.due_date)],
    ].filter(g => g[1].length);
  $("mine-list").replaceChildren(nameTable(mineTable(groups, by), "My tickets"), ...also);
}
// `groups` is [name, tickets] for each. One with no name has no heading.
function mineTable(groups, by) {
  const table = el("table", "tlist by-" + by), head = el("thead"), names = el("tr");
  const titles = ["Ticket", "Title", ...(by === "board" ? [] : ["Board"]), "Status", "Priority", "Due date"];
  names.append(...titles.map(n => part("columnheader", "th", "", n)), part("columnheader", "th", "", el("span", "sr", "Link")));
  head.append(names);
  table.append(head, ...groups.map(([name, some]) => {
    const body = el("tbody"), row = el("tr", "group"), title = part("rowheader", "th", "", name);
    title.colSpan = titles.length + 1; title.append(" ", el("span", "count", String(some.length)));
    row.append(title); if (name) body.append(row);
    body.append(...some.map(t => ticketRow(t, [
      ...(by === "board" ? [] : [["where", boardName(t)]]), ["at", t.at || "Backlog"]])));
    return body;
  }));
  return table;
}
// Roles are written out because phones lay these tables out as blocks.
function nameTable(table, name) {
  table.setAttribute("role", "table"); table.setAttribute("aria-label", name);
  table.querySelectorAll("thead,tbody").forEach(x => x.setAttribute("role", "rowgroup"));
  table.querySelectorAll("tr").forEach(x => x.setAttribute("role", "row"));
  return table;
}
document.getElementsByName("group").forEach(r => { r.onchange = () => renderMine(mineList, groupBy(r.value)); });

// Searching every board. The database does it (search_tickets), as the tickets on other
// boards aren't on the page, and leaves out any this person can't open. The words stay in
// the box, not the address, so going back from a ticket shows the same results.
let findTry = 0, findTimer = 0, foundShown = "";
const FIND_HINT = "Looks on every board you can open, including the backlog and archived tickets. Type any words, a ticket's number, a person or a label.";
function clearFind() {
  clearTimeout(findTimer); findTry++; foundShown = "";
  $("find-words").value = ""; $("find-summary").textContent = ""; $("find-list").replaceChildren();
}
async function openFind() {
  const seq = ++navSeq;
  board = null; tickets = [];
  showPage("find");
  document.title = "Search · Kanbarn";
  if (!$("find-words").value.trim()) { renderFound("", []); $("find-words").focus(); }
  await loadBoards();                    // for their names
  if (seq === navSeq) await find();
}
// `quiet` is for live updates, which leave what's there if they don't work.
async function find(quiet) {
  clearTimeout(findTimer);
  const words = $("find-words").value.trim(), turn = ++findTry;
  if (!words) return renderFound("", []);
  if (!boardsLoaded) return;             // openFind() asks again once they have
  if (!foundShown) $("find-summary").textContent = "Searching…";
  const { data, error } = await sb.rpc("search_tickets", { words });
  if (turn !== findTry || !session) return;     // they've typed something else since
  if (!error) return renderFound(words, data);
  if (quiet) return;
  foundShown = ""; $("find-list").replaceChildren();
  $("find-summary").textContent = offline(error) ? "The search didn't work. Check your connection and try again." : "The search didn't work" + OUR_SIDE;
}
function renderFound(words, list) {
  const now = JSON.stringify([words, list, boards.map(b => [b.name, b.code])]);
  if (now === foundShown) return;        // so a live update doesn't move the keyboard
  foundShown = words ? now : "";
  const total = list.length ? list[0].total : 0;
  $("find-summary").textContent = !words ? FIND_HINT
    : !total ? `No tickets match “${words}”. Check the spelling, or try fewer words.`
    : `${plural(total, "ticket")} found` + (total > list.length ? `. These are the first ${list.length}, so add another word to narrow it down.` : "");
  if (!list.length) return $("find-list").replaceChildren();
  const table = el("table", "tlist"), head = el("thead"), names = el("tr"), body = el("tbody");
  names.append(...["Ticket", "Title", "Board", "Status", "Priority", "Due date"].map(n => part("columnheader", "th", "", n)), part("columnheader", "th", "", el("span", "sr", "Link")));
  head.append(names);
  body.append(...list.map(t => ticketRow(t, [["where", boardName(t)], ["at", t.archived ? "Archived" : t.epic ? "Epic" : t.column_name ? shownName(t.column_name) : "Backlog"]])));
  table.append(head, body);
  $("find-list").replaceChildren(nameTable(table, "Tickets found"));
}
$("find-words").oninput = () => { clearTimeout(findTimer); findTry++; findTimer = setTimeout(find, $("find-words").value.trim() ? 250 : 0); };
$("find-form").onsubmit = e => { e.preventDefault(); find(); };

function part(role, tag, cls, what) {
  const cell = el(tag, cls); cell.setAttribute("role", role); cell.append(what);
  return cell;
}
// A row in a list of tickets. `extra` is the cells that differ between lists: [class, content].
function ticketRow(t, extra, onOpen) {
  const row = el("tr"), open = el("a", "open", "Open");
  row.setAttribute("role", "row");
  open.href = `#/b/${t.board_id}/${t.num}`;
  open.append(el("span", "sr", ` ${key(t)}: ${t.title}`));
  if (onOpen) open.onclick = onOpen;
  row.append(...[["key", key(t)], ["ntext", t.title], ...extra, ["pri", flag(t)],
    ["when" + (isLate(t) ? " late" : ""), dueText(t) || "No date"], ["go", open]].map(([cls, what]) => part("cell", "td", cls, what)));
  return row;
}

const partNow = () => planning ? "backlog" : dated ? "calendar" : grouped ? "epics" : "";
const boardLink = id => "#/b/" + id + (partNow() && "/" + partNow());
const tabNow = () => $(partNow() ? "in-" + partNow() : "on-board");
// `part` is "backlog", "calendar", "epics", a ticket's number, or nothing for the board itself.
async function openBoard(id, part) {
  const seq = ++navSeq, num = /^\d+$/.test(part || "") ? part : "";
  // Going between a board's tabs only needs what has changed.
  const switched = board && board.id === id && loaded && !num && partNow() !== (part || "");
  planning = part === "backlog"; dated = part === "calendar"; grouped = part === "epics";
  if (switched || !board || board.id !== id) ticked.clear();
  if (switched) { render(); return refresh(); }
  showPage("board-view");
  // Coming back to the same board, such as from another tab, keeps the search.
  if (!board || board.id !== id) { $("search").value = ""; $("filter").value = ""; $("pfilter").value = ""; $("efilter").value = ""; calMonth = ""; calOpen.clear(); epicOpen.clear(); subsOpen.clear(); board = boards.find(b => b.id === id) || { id, name: "" }; tickets = []; loaded = false; columns = []; columnOrder = []; setLabels([]); }
  paintBoardName();
  render(); loadFilters();
  const [found] = await Promise.all([loadBoards(id), loadTickets(id)]);
  if (seq !== navSeq) return;
  if (found === null) return;
  if (!found && myTeams().length > 1) {          // a link to a board in another of their teams
    const { data } = await sb.rpc("board_team", { board: id });
    if (seq !== navSeq) return;
    if (data && data !== access.team_id) return openTeam(data, `This board is in ${myTeams().find(t => t.id === data).name}, so that team is now open.`);
  }
  if (!found) { carryNote = members.length > 1 ? "That board has been deleted, or it's private to someone else." : "That board has been deleted."; note(carryNote); location.hash = "#/"; return; }
  render();
  if (!num || !loaded) return;
  // Open the ticket once. The address goes back to the board's, so closing the
  // ticket and reloading or switching tabs doesn't open it again.
  const t = tickets.find(x => x.num === Number(num));
  if (t && (t.epic || statusOf(t) === "backlog")) { planning = !t.epic; grouped = !!t.epic; render(); }   // show it where it is
  history.replaceState(null, "", boardLink(id));
  if (t) return openEditor(t);
  const { data } = await sb.from("tickets").select("id").eq("board_id", id).eq("num", Number(num)).eq("archived", true);
  if (seq !== navSeq) return;
  if (data && data.length) { await openArchive(); say($("amsg"), "That ticket has been archived. Put it back to open it."); }
  else note("That ticket doesn't exist any more.");
}

// Adding Kanbarn to a home screen (manifest.json). Some browsers offer to do it from a
// button. The rest need the instructions, which go once it has been opened from its icon.
let installer = null;
const fullScreen = window.matchMedia("(display-mode: standalone)");
function showInstall() {
  $("install").hidden = fullScreen.matches || navigator.standalone === true;
  $("install-go").hidden = !installer;
}
window.addEventListener("beforeinstallprompt", e => { e.preventDefault(); installer = e; showInstall(); });
window.addEventListener("appinstalled", () => { installer = null; showInstall(); });
fullScreen.addEventListener("change", showInstall);
$("install-go").onclick = async () => {
  const ask = installer; installer = null;   // each offer works once
  if (ask) await ask.prompt();
  showInstall();
};
showInstall();

async function openAccount(tab) {
  const seq = ++navSeq;
  board = null; tickets = [];
  showPage("account");
  document.querySelectorAll("[data-panel]").forEach(p => { p.hidden = p.dataset.panel !== tab; });
  document.querySelectorAll("#tabs a").forEach(a => {
    if (a.dataset.tab !== tab) return a.removeAttribute("aria-current");
    a.setAttribute("aria-current", "page"); document.title = a.textContent + " · Account settings · Kanbarn";
  });
  say($("invite-msg"), ""); say($("slack-msg"), "");
  renderAccess(); renderTeam();
  const [, ok] = await Promise.all([loadAccess(), loadPeople(), tab === "team" && loadSlack()]);
  if (seq !== navSeq) return;
  if (!ok) note("Your team couldn't be loaded. Reload the page to try again.", { bad: true, page: true });
  renderTeam();
  if (tab === "plan") await Promise.all([loadInvoices(seq), showStorage()]);
}
// Invoices live in Stripe, so only ask once the team has been through payment.
async function loadInvoices(seq) {
  if (!access.is_owner) return;
  const tell = text => { $("invoice-msg").textContent = text; $("invoice-msg").hidden = !text; };
  if (!access.status) { $("invoices").hidden = true; return tell("No invoices yet. They'll appear here once your team has a paid plan."); }
  if ($("invoices").hidden) tell("Loading your invoices…");
  let list;
  try { list = (await callFunction("list-invoices")).invoices; }
  catch (err) { if (seq === navSeq) { $("invoices").hidden = true; tell(err.message); } return; }
  if (seq !== navSeq) return;
  tell(list.length ? "" : "No invoices yet.");
  $("invoices").hidden = !list.length;
  $("invoices").replaceChildren(...list.map(v => {
    const li = el("li", "member"), id = el("div", "id"), date = fmtDate(v.date);
    const amount = new Intl.NumberFormat("en-GB", { style: "currency", currency: v.currency }).format(v.total / 100);
    id.append(el("strong", null, date), el("span", "hint", v.number || ""));
    li.append(id, el("span", null, amount), el("span", "hint", INVOICE_STATUS[v.status] || ""));
    [["View", v.view_url], ["Download PDF", v.pdf_url]].forEach(([text, url]) => {
      if (!/^https:\/\//.test(url || "")) return;
      const a = el("a", null, text); a.href = url; a.target = "_blank"; a.rel = "noopener noreferrer";
      a.append(el("span", "sr", ` invoice for ${date}, opens in a new tab`)); li.append(a);
    });
    return li;
  }));
}
const INVOICE_STATUS = { paid: "Paid", open: "Not paid yet", uncollectible: "Not paid", void: "Cancelled" };

// --------------------------------------------------------------- team setup
const typed = id => $(id).value.trim();

async function openSetup() {
  const meta = session.user.user_metadata || {};
  const { data, error } = await sb.rpc("my_invites");
  if (!session) return;
  const asked = error ? [] : data;
  // Someone who typed a team name when signing up goes straight in. An invitation
  // comes first, so they can choose.
  if (!error && !asked.length && meta.team_name && meta.person_name && await createTeam(meta.team_name, meta.person_name)) return;
  if (!typed("setup-name")) $("setup-name").value = meta.person_name || "";
  if (!typed("setup-team")) $("setup-team").value = meta.team_name || "";
  $("setup-lede").textContent = asked.length ? "Join the team you've been invited to, or start your own."
    : "Create a team to get started. If you're expecting an invitation, ask the team's owner to send it to " + session.user.email + ".";
  $("setup-invites").replaceChildren(...asked.map(i => {
    const box = el("div", "ask"), join = el("button", "primary", "Join " + i.team_name);
    join.type = "button";
    join.onclick = () => joinTeam(i.id, join);
    box.append(el("p", null, `${i.invited_by} invited you to ${i.team_name}.`), join);
    return box;
  }));
  $("setup-create").classList.toggle("primary", !asked.length);
  if (error) say($("setup-msg"), teamError(error), true);
  show("setup");
}
// Messages raised on purpose by the database (P0001) are written for people.
function teamError(e) {
  if (e && e.code === "P0001") return e.message;
  return offline(e) ? "That didn't work. Check your connection and try again." : "That didn't work" + OUR_SIDE;
}
// Forget the name typed at sign-up, so someone who later leaves a team isn't
// put into a new one without asking.
async function settled() {
  say($("setup-msg"), ""); $("setup-name").value = $("setup-team").value = "";
  const meta = session.user.user_metadata || {};
  if (meta.team_name) { meta.team_name = null; sb.auth.updateUser({ data: { team_name: null } }); }
  await enter();
}
async function createTeam(team, person) {
  const { error } = await sb.rpc("create_team", { team_name: team, person_name: person });
  // Another tab may have just created it, in which case there's nothing to fix.
  if (error && !(await loadAccess() && access.team_id)) { say($("setup-msg"), teamError(error), true); return false; }
  await settled(); return true;
}
async function joinTeam(id, button) {
  const name = typed("setup-name");
  if (!name) { say($("setup-msg"), "Enter your name.", true); $("setup-name").focus(); return; }
  button.disabled = true;
  const { data, error } = await sb.rpc("accept_invite", { invite: id, person_name: name });
  button.disabled = false;
  if (error) return say($("setup-msg"), teamError(error), true);
  sendJoined(data);
  await settled();
}
$("setup-form").onsubmit = async e => {
  e.preventDefault();
  if (!typed("setup-name") || !typed("setup-team")) return say($("setup-msg"), "Enter a team name and your name.", true);
  $("setup-create").disabled = true;
  await createTeam(typed("setup-team"), typed("setup-name"));
  $("setup-create").disabled = false;
};
$("setup-signout").onclick = () => sb.auth.signOut();

// --------------------------------------------------------------------- auth
function setMode(m) {
  mode = m;
  $("to-up").hidden = m !== "in"; $("to-in").hidden = m !== "up";
  $("auth-title").textContent = m === "forgot" ? "Forgot your password?" : m === "in" ? "Log in" : "Create account";
  $("auth-submit").textContent = m === "forgot" ? "Send reset link" : $("auth-title").textContent;
  $("password-box").hidden = m === "forgot"; $("forgot-words").hidden = $("forgot-back").hidden = m !== "forgot";
  titleForm();
  $("password").autocomplete = m === "in" ? "current-password" : "new-password";
  $("auth-hint").hidden = $("email-hint").hidden = $("up-fields").hidden = m !== "up";
  $("forgot").hidden = m !== "in";
  $("agree").hidden = m !== "up" || !CFG.TERMS_URL || !CFG.PRIVACY_URL;
  $("agree-terms").href = CFG.TERMS_URL || ""; $("agree-privacy").href = CFG.PRIVACY_URL || "";
  peek(false);
  say($("auth-msg"), "");
}
const titleForm = () => { document.title = { in: "Log in", up: "Create account", forgot: "Forgot your password" }[mode] + " · Kanbarn"; };
function peek(on) { $("password").type = on ? "text" : "password"; $("peek").setAttribute("aria-pressed", on); $("peek").firstChild.data = on ? "Hide" : "Show"; }
$("peek").onclick = () => peek($("password").type === "password");
// Changes the address too, unless it's a link waiting to be opened after logging in.
function switchForm(m) { setMode(m); if (LOGIN_ROUTE.test(location.hash)) history.pushState(null, "", "#/" + Object.keys(FORMS).find(f => FORMS[f] === m)); }
$("tab-in").onclick = () => { switchForm("in"); $("email").focus(); };
$("tab-up").onclick = () => { switchForm("up"); $("up-name").focus(); };
$("forgot").onclick = () => { switchForm("forgot"); $("email").focus(); };   // keeps an email they've already typed
$("forgot-back").onclick = $("tab-in").onclick;

async function personCheck() {
  const t = await Human.token($("human"), () => say($("auth-msg"), "Tick the box to show you're a person."));
  say($("auth-msg"), ""); return t;
}
$("auth-form").onsubmit = async e => {
  e.preventDefault();
  const email = $("email").value.trim(), password = $("password").value, kind = mode;
  if (kind === "forgot" && !email) return say($("auth-msg"), "Enter your email.", true);
  if (kind !== "forgot" && (!email || !password)) return say($("auth-msg"), "Enter your email and password.", true);
  if (kind === "up" && (!typed("up-name") || !typed("up-team"))) return say($("auth-msg"), "Enter your name and a team name.", true);
  if (kind === "up" && password.length < 8) return say($("auth-msg"), "Choose a password of at least 8 characters.", true);
  $("auth-submit").disabled = $("forgot").disabled = true; peek(false);
  say($("auth-msg"), "");
  try {
    const captchaToken = await personCheck();
    if (kind === "in") {
      const { error } = await sb.auth.signInWithPassword({ email, password, options: { captchaToken } });
      if (error) throw error;
    } else if (kind === "forgot") {
      const { error } = await sb.auth.resetPasswordForEmail(email, { redirectTo: location.origin + "/", captchaToken });
      if (error) throw error;
      say($("auth-msg"), "If there's an account for that email, a reset link is on its way.");
    } else {
      const { data, error } = await sb.auth.signUp({ email, password, options: { captchaToken,
        emailRedirectTo: location.origin + "/", data: { person_name: typed("up-name"), team_name: typed("up-team") } } });
      if (error) throw error;
      if (!data.session) say($("auth-msg"), "Almost done. We've emailed you a link to confirm your address.");
    }
  } catch (err) {
    say($("auth-msg"), niceError(err), true);
  } finally {
    $("auth-submit").disabled = $("forgot").disabled = false;
  }
};

// Someone has followed a link from an email. Nothing happens until they press the button:
// email scanners open links by themselves, and a link from a stranger could be for the
// stranger's account, so it also says who is logged in already and who they'll be.
const LINKS = {
  confirm: ["email", "Confirm your email", "Press the button to confirm your address and log in.", "Confirm and log in"],
  login: ["email", "Log in to Kanbarn", "Press the button to log in.", "Log in"],
  invite: ["invite", "You've been invited", "Press the button to accept your invitation to Kanbarn. Next, you'll choose a password.", "Continue"],
  reset: ["recovery", "Choose a new password", "Press the button to carry on.", "Continue"]
};
function showLink() {
  const [, title, words, go] = LINKS[link[1]];
  show("auth"); $("auth-form").hidden = $("newpw-form").hidden = true; $("link-form").hidden = false;
  document.title = title + " · Kanbarn";
  $("link-title").textContent = title; $("link-words").textContent = words; $("link-go").textContent = go;
  $("link-who").textContent = session ? `You're already logged in here as ${session.user.email}. If the link is for a different account, you'll be logged out of this one.` : "";
  $("link-who").hidden = !session;
  $("link-go").focus();
}
function endLink() { link = null; $("link-form").hidden = true; $("auth-form").hidden = false; }
$("link-stop").onclick = () => { endLink(); route("INITIAL_SESSION"); };
$("link-form").onsubmit = async e => {
  e.preventDefault();
  const [, kind, code] = link;
  $("link-go").disabled = $("link-stop").disabled = true; say($("link-msg"), "Checking…");
  const { data, error } = await sb.auth.verifyOtp({ token_hash: code, type: LINKS[kind][0] });
  $("link-go").disabled = $("link-stop").disabled = false; say($("link-msg"), "");
  if (error && (offline(error) || error.status === 0 || error.status >= 500)) return say($("link-msg"), "That didn't work. Check your connection and try again.", true);
  if (error && /banned/i.test(error.message)) return say($("link-msg"), BANNED, true);
  endLink();
  if (error || !data.session) {
    if (session) keep(sessionStorage, "note", "That link has expired or has already been used."); else badLink = true;
    return route("INITIAL_SESSION");
  }
  session = data.session; teamId = ""; keep(sessionStorage, "team"); keep(localStorage, "team");
  needPassword = kind === "invite" || kind === "reset";
  if (!needPassword) keep(sessionStorage, "note", `You're logged in as ${session.user.email}.`);
  await route("SIGNED_IN");
};

function showNewPassword() {
  if (link) return;
  $("newpw-who").textContent = session ? `For ${session.user.email}` : "";
  show("auth");
  $("auth-form").hidden = true;
  $("newpw-form").hidden = false;
}
$("newpw-form").onsubmit = async e => {
  e.preventDefault();
  const pw = $("newpw").value;
  if (pw.length < 8) return say($("newpw-msg"), "Choose a password of at least 8 characters.", true);
  // Site admins have a second sign-in step, and need its code to change their password.
  if (!$("newpw-code-box").hidden) {
    const { data } = await sb.auth.mfa.listFactors(), app = data && data.totp[0];
    const { error } = app ? await sb.auth.mfa.challengeAndVerify({ factorId: app.id, code: $("newpw-code").value.replace(/\D/g, "") }) : { error: true };
    if (error) return say($("newpw-msg"), "That code isn't right, or it has just changed. Try the new one.", true);
  }
  const { error } = await sb.auth.updateUser({ password: pw });
  if (error && error.code === "insufficient_aal") {
    $("newpw-code-box").hidden = false; $("newpw-code").focus();
    return say($("newpw-msg"), "Enter the 6-digit code from your authenticator app too.");
  }
  if (error) return say($("newpw-msg"), niceError(error), true);
  $("newpw-code-box").hidden = true; $("newpw-code").value = "";
  needPassword = false;
  $("newpw-form").hidden = true; $("auth-form").hidden = false; $("newpw").value = "";
  await route("USER_UPDATED");
};

$("signout").onclick = async () => {
  await sb.auth.signOut();
  location.hash = "#/";                // the next person to log in here starts at the homepage
};

// --------------------------------------------------------------------- data
async function loadAccess() {
  let { data, error } = await sb.rpc("my_access");
  if (!error && data && !data.team_id && !data.banned && teamId) {
    // Removed from the team that was open, or someone else used this browser before.
    teamId = ""; keep(sessionStorage, "team"); keep(localStorage, "team");
    ({ data, error } = await sb.rpc("my_access"));
  }
  if (!error && data && data.banned) {
    history.replaceState(null, "", "#/login");
    await sb.auth.signOut({ scope: "local" });
    setTimeout(() => say($("auth-msg"), BANNED, true), 0);   // after the sign-in form is shown
    return false;
  }
  if (!error && data && data.team_id) {
    if (liveTeam && data.team_id !== liveTeam) return openTeam(data.team_id, `You're no longer in ${access.team_name || "that team"}. This is ${data.team_name}.`, "#/");
    if (teamId !== data.team_id) { teamId = data.team_id; keep(sessionStorage, "team", teamId); }
  }
  if (!error && data) access = data;
  else if (error) offline(error);       // logs the details
  renderAccess();
  return !error && !!data;
}
let asking = null;                       // so two at once share a request
function loadAsks() {
  return asking = asking || (async () => {
    const { data, error } = await sb.rpc("my_invites");
    asking = null;
    if (error || !session) return;
    asks = data; $("asks").replaceChildren(...asks.map(askBox)); renderTeams();
  })();
}
async function joinAnother(i, button) {
  button.disabled = true;
  const { data, error } = await sb.rpc("accept_invite", { invite: i.id, person_name: (myself() || {}).name });
  if (!error) { await sendJoined(data); return openTeam(data, `You've joined ${i.team_name}.`, "#/"); }
  $("team-menu").hidePopover(); note(teamError(error), { bad: true }); await loadAsks();
}
// An invitation to another team. Their name comes with them.
function askBox(i) {
  const box = el("div", "ask"), row = el("div", "row"), join = el("button", "primary", "Join " + i.team_name), no = el("button", null, "Decline");
  join.type = no.type = "button"; no.append(el("span", "sr", " the invitation to " + i.team_name));
  join.onclick = () => joinAnother(i, join);
  twoStep(no, "Confirm: decline", async () => {
    const { error } = await sb.rpc("decline_invite", { invite: i.id });
    note(error ? teamError(error) : `You've turned down the invitation to ${i.team_name}.`, { bad: !!error }); await loadAsks();
  });
  row.append(join, no); box.append(el("p", null, `${i.invited_by} invited you to join ${i.team_name}.`), row);
  return box;
}
async function loadPeople() {
  const at = access.people_at;
  const [m, i, x] = await Promise.all([
    sb.from("team_members").select("*").order("joined_at", { ascending: true }),
    sb.from("team_invites").select("id,email,expires_at").order("created_at", { ascending: true }),
    sb.from("expected_people").select("id,name,email").order("name", { ascending: true }),
  ]);
  if (m.error || i.error) return false;
  peopleAt = at;
  const changed = JSON.stringify(members) !== JSON.stringify(m.data);
  members = m.data; invites = i.data; expected = x.data || [];
  if ($("dlg").open) { const was = $("assignee").value; listAssignees(tickets.find(t => t.id === editing), was); paintTicket(); loadFollow(); }
  renderAccess();
  const mine = myself();
  $("me").replaceChildren(...(mine ? [avatar(mine)] : []));
  $("profile").hidden = !mine;
  $("account-look").replaceChildren(...(mine ? [avatar(mine, "mid")] : []));
  $("account-name").textContent = mine ? mine.name : "";
  if (changed && board && loaded) render();   // tickets show who they're assigned to
  return true;
}
const myself = () => session && members.find(p => p.user_id === session.user.id);
// Tickets point at a person. The name on the ticket is only used for someone who
// isn't in the team any more.
const personOf = t => t.assignee_id && members.find(p => p.user_id === t.assignee_id);
const nameOf = t => (personOf(t) || { name: t.assignee || "" }).name;
// The team, plus whoever the ticket already names if they've left, so opening and
// saving a ticket never changes who it's for.
const KEEP = "keep";
// Two people with the same name are told apart by their email address.
const listName = p => members.some(m => m !== p && m.name === p.name) ? `${p.name} (${p.email})` : p.name;
// On a private board that's only the person it's private to.
const canSee = () => board && board.private ? members.filter(p => p === myself()) : members;
function listAssignees(t, pick) {
  const list = [new Option("Unassigned", ""), ...canSee().map(p => new Option(listName(p), p.user_id))];
  const gone = t && !personOf(t) && nameOf(t);
  if (gone) list.push(new Option(gone + (members.length ? " (not in your team)" : ""), KEEP));
  $("assignee").replaceChildren(...list);
  $("assignee").value = pick != null ? pick : gone ? KEEP : t && t.assignee_id || "";
}
// Decoration only: the person's name is always written next to it.
function avatar(p, size) {
  const a = el("span", `avatar ${tint(p)}${size ? " " + size : ""}`);
  a.setAttribute("aria-hidden", "true");
  if (p.picture) { const i = el("img"); i.alt = ""; i.src = p.picture; a.append(i); }
  else {
    const words = p.name.trim().split(/\s+/), first = w => [...w][0] || "";
    a.textContent = (first(words[0]) + (words.length > 1 ? first(words[words.length - 1]) : "")).toUpperCase();
  }
  return a;
}
// Loads the homepage summaries. When an id is given, returns the matching board,
// undefined if there isn't one, or null if the list couldn't be loaded.
async function loadBoards(id) {
  const { data, error } = await sb.rpc("my_boards");
  if (error) { note(offline(error) ? "Your boards couldn't be loaded. Check your connection and reload the page." : "Your boards couldn't be loaded" + OUR_SIDE, { bad: true, page: true }); return null; }
  boards = data; boardsLoaded = true; renderSide();
  if (id) {
    const found = boards.find(b => b.id === id);
    if (found && board && board.id === id) { board = found; paintBoardName(); }
    return found;
  }
}
// What's in progress, for the homepage. If it can't be loaded the homepage falls
// back to the counts, so there's no separate message.
async function loadDoing() {
  const { data, error } = await allRows(() => sb.from("tickets").select("id,board_id,num,title,status,priority,assignee,assignee_id,due_date")
    .eq("status", "doing").order("num", { ascending: true }).order("id", { ascending: true }));
  doing = error ? null : data;
}
const labelsOn = id => sb.from("labels").select("id,name,colour").eq("board_id", id).order("created_at", { ascending: true }).order("id", { ascending: true });
async function columnsOn(id) {
  const { data, error } = await sb.from("boards").select("column_order,board_columns(id,name,status,colour,created_at)").eq("id", id);
  if (error) return { error };
  const { column_order: order = [], board_columns: own = [] } = data[0] || {};
  return { order, data: [...own].sort((a, b) => a.created_at < b.created_at ? -1 : a.created_at > b.created_at ? 1 : a.id < b.id ? -1 : 1) };
}
async function loadTickets(boardId) {
  const [{ data, error }, tags, own] = await Promise.all([boardTickets(boardId), labelsOn(boardId), columnsOn(boardId)]);
  if (!own.error && board && board.id === boardId) { columns = own.data; columnOrder = own.order; }
  if (!tags.error && board && board.id === boardId) setLabels(tags.data);
  if (error) { note(offline(error) ? "Your tickets couldn't be loaded. Check your connection and reload the page." : "Your tickets couldn't be loaded" + OUR_SIDE, { bad: true, page: true }); return; }
  tickets = data; loaded = true; seenAt = newest(data); countTucked();
}
const canWrite = () => !board || board.can_edit !== false;
const canAddBoard = () => access.can_add_board !== false;

// Tells "couldn't reach the server" apart from "the server said no", so people
// aren't told to check a connection that is fine. Details go to the console for
// whoever runs the site.
function offline(err) {
  if (!navigator.onLine || (err && !err.code && /fetch|network|load failed/i.test(err.message || ""))) return true;
  console.warn("Supabase error:", err && err.code, err && err.message);
  if (err && /^(PGRST20[25]|42P01|42883)$/.test(err.code || ""))
    console.warn("Part of the database is missing. Run supabase/schema.sql (new project) or the newest file in supabase/migrations (existing project) in the Supabase SQL Editor.");
  return false;
}
const OUR_SIDE = " because of a problem on our side. Please try again later.";

const SUSPENDED = "Your team has been suspended. You can still read and download everything, but nothing can be changed.";
function whyNot(err) {
  if (access.suspended || (err && /team is suspended/.test(err.message || ""))) return SUSPENDED;
  if (err && (err.code === "42501" || /row-level security|permission denied/i.test(err.message || "")))
    return "That change wasn't saved because your team's plan doesn't allow it.";
  if (err && /board limit/i.test(err.message || ""))
    return access.max_boards ? `That board wasn't added. Your team's plan allows ${plural(access.max_boards, "board")}.` : "That board wasn't added. Your team has reached its limit.";
  if (err && /ticket isn't on this board any more/.test(err.message || "")) return "That change wasn't saved, because the epic or ticket it's part of has been deleted.";
  if (err && /sub-tasks of its own|can't be part of another/.test(err.message || "")) return "That change wasn't saved, because a sub-task can't have sub-tasks of its own.";
  if (err && /start after it's due/.test(err.message || "")) return "That change wasn't saved, because the ticket would start after it's due.";
  if (err && /column isn't on this board/.test(err.message || "")) return "That column has been deleted. Choose another one.";
  return offline(err) ? "That change wasn't saved. Check your connection and try again." : "That change wasn't saved" + OUR_SIDE;
}
function failed(err) {
  if (err && err.code === "42501") loadAccess().then(render);
  note(whyNot(err), { bad: true });
  return showRoute();
}
// One write at a time per item so quick drags and edits land in order.
function serial(id, fn) {
  return attempt(id, fn).then(err => { if (err) return failed(err); });
}
// The same, but returns the error, for forms that stay open until they're saved.
function attempt(id, fn) {
  writing++; writes++;
  const run = (queue[id] || Promise.resolve()).then(fn).then(() => null, err => err || new Error("Not saved"));
  queue[id] = run.finally(() => { writing--; if (stale) refreshSoon(); });
  return queue[id];
}
function move(id, place) {
  const t = tickets.find(x => x.id === id), to = placeAt(place);
  if (!t || !canWrite() || placeOf(t) === to.id) return;
  const at = goingTo(to), was = [{ id, place: placeOf(t), order: orderIf(t) }];
  Object.assign(t, at, { status: to.status }, justMoved()); render();
  note(`${key(t)} moved to ${to.name}` + (to.status === "done" ? stillOpen(t) : ""), { undo: () => undoMove(was, to) });
  serial(id, async () => {
    const { error } = await sb.from("tickets").update(at).eq("id", id);
    if (error) throw error;
    if (to.status === "done") sendSoon();
  });
}
// Puts a column at a place along the board, counting from 0 without it.
function moveColumn(id, to) {
  const was = columnOrder, now = places().slice(1).map(p => p.id), next = now.filter(x => x !== id), boardId = board.id;
  next.splice(to, 0, id);
  if (!canWrite() || next.join() === now.join()) return;
  columnOrder = next; render();
  $("moved").textContent = `${placeAt(id).name} is now column ${to + 1} of ${next.length}`;
  return attempt("order:" + boardId, async () => {
    const { error } = await sb.from("boards").update({ column_order: next }).eq("id", boardId);
    if (error) throw error;
  }).then(err => { if (err) { if (columnOrder === next) columnOrder = was; return failed(err); } });
}
// Moves the ticked tickets on screen to a column or the backlog. One that a team-mate has
// already given another status is left where they put it. The IDs go in the address, so
// only 100 fit in each request.
function moveTicked(place) {
  const to = placeAt(place), list = tickedNow().filter(t => placeOf(t) !== to.id);
  if (!canWrite()) return;
  const at = goingTo(to);
  const from = list.map(t => ({ id: t.id, place: placeOf(t), order: orderIf(t) }));
  const was = list.map(t => ({ t, status: t.status, column_id: t.column_id, moved_at: t.moved_at, rank: t.rank })), before = list.map(t => queue[t.id]);
  tickedNow().forEach(t => ticked.delete(t.id));
  list.forEach(t => Object.assign(t, at, { status: to.status }, justMoved())); render();
  if (!list.length) return;
  note(`${plural(list.length, "ticket")} moved to ${to.name}`, { undo: () => undoMove(from, to) });
  const run = attempt("ticked:" + board.id, async () => {
    await Promise.all(before);
    for (const from of new Set(was.map(w => w.status))) {
      const ids = was.filter(w => w.status === from).map(w => w.t.id);
      for (let i = 0; i < ids.length; i += 100) {
        const { error } = await sb.from("tickets").update(at).in("id", ids.slice(i, i + 100)).eq("status", from);
        if (error) throw error;
      }
    }
    if (to.status === "done") sendSoon();
  });
  list.forEach(t => { queue[t.id] = run; });   // later changes to these tickets wait for this one
  run.then(err => {
    if (!err) return;
    was.forEach(({ t, status, column_id, moved_at, rank }) => { Object.assign(t, { status, column_id, moved_at, rank }); ticked.add(t.id); });   // still ticked, to try again
    return failed(err);
  });
}
// Puts tickets back where they were (`was`, with the place each came from). Any that someone
// has moved on from `to` since are left alone.
function undoMove(was, to) {
  if (!board || !canWrite()) return;
  const back = was.map(w => ({ ...w, t: tickets.find(t => t.id === w.id) })).filter(w => w.t && placeOf(w.t) === to.id);
  if (!back.length) return note(was.length === 1 ? "That ticket has been moved again since, so it was left where it is." : "Those tickets have been moved again since, so they were left where they are.");
  const before = back.map(w => queue[w.id]), groups = new Map(), froms = new Map(back.map(w => [w.place, placeAt(w.place)]));
  back.forEach(w => { const from = froms.get(w.place); groups.set(from, [...(groups.get(from) || []), w.id]); Object.assign(w.t, goingTo(from), { status: from.status }, justMoved()); });
  render();
  $("moved").textContent = back.length === 1 ? `${key(back[0].t)} is back in ${placeAt(back[0].place).name}` : `${plural(back.length, "ticket")} put back`;
  const run = attempt("ticked:" + board.id, async () => {
    await Promise.all(before);
    for (const [from, ids] of groups) for (let i = 0; i < ids.length; i += 100) {
      const { error } = await sb.from("tickets").update(goingTo(from)).in("id", ids.slice(i, i + 100)).eq(...(to.id === "backlog" ? ["status", "backlog"] : ["column_id", to.id]));
      if (error) throw error;
    }
  });
  back.forEach(w => { queue[w.id] = run; });
  run.then(err => { if (err) return failed(err); });
  for (const from of groups.keys()) { const some = back.filter(w => w.order && placeAt(w.place).id === from.id); if (some.length) putBack(some.map(w => w.id), from.id, some[0].order); }
}
// Unfinished cards fade once they've been in the same column this many days, and say so.
const STILL_DAYS = 14;
function stillFor(t) {
  const days = t.moved_at && !t.epic && !["backlog", "done"].includes(statusOf(t)) ? Math.floor((Date.now() - Date.parse(t.moved_at)) / 864e5) : 0;
  return days < STILL_DAYS ? "" : days < 60 ? plural(Math.floor(days / 7), "week") : plural(Math.floor(days / 30), "month");
}
const justMoved = () => ({ moved_at: new Date().toISOString(), rank: null });   // as the database does, until the page hears from it
// Where a dragged ticket is dropped. A ticked one takes the other ticked ones with it. In a
// column, `spot` is the ticket it was dropped `before` or `after`.
function dropTicket(id, place, spot) {
  const ids = goingWith(id), to = placeAt(place), here = tickets.filter(t => ids.includes(t.id)).every(t => placeOf(t) === to.id);
  if (here && spot) { ids.forEach(x => ticked.delete(x)); return reorder(ids, to, spot); }
  if (ticked.has(id)) moveTicked(place); else move(id, place);
  if (spot) putAt(ids, to.id, spot);
}
const goingWith = id => ticked.has(id) ? tickedNow().map(t => t.id) : [id];

// ------------------------------------------------------- order within a column
// Tickets that people have put somewhere have a `rank`. Each of the others goes after the
// last one that comes before it by priority, so a column nobody has arranged is in order of
// priority, and a new urgent ticket still goes near the top of one that has been.
function inOrder(list) {
  const out = list.filter(t => t.rank != null).sort((a, b) => a.rank - b.rank || byPriority(a, b));
  list.filter(t => t.rank == null).sort(byPriority).forEach(t => {
    let i = out.length; while (i && byPriority(out[i - 1], t) > 0) i--;
    out.splice(i, 0, t);
  });
  return out;
}
// Everything in a column, including what the search and filters are hiding.
const inColumn = id => inOrder(tickets.filter(t => !t.epic && placeOf(t) === id));
// The order of a ticket's column, to put it back with Undo. Only needed if it has been arranged.
const orderIf = t => t.rank == null ? null : inColumn(placeOf(t)).map(x => x.id);
// Fills the gaps (null) in a list of ranks, evenly between the ones either side.
const GAP = 1024;
function fillRanks(list) {
  const out = [...list];
  for (let i = 0; i < out.length; i++) {
    if (out[i] != null) continue;
    let end = i; while (end < out.length && out[end] == null) end++;
    const n = end - i + 1, low = i ? out[i - 1] : end < out.length ? out[end] - n * GAP : 0, high = end < out.length ? out[end] : low + n * GAP;
    for (let k = i; k < end; k++) out[k] = low + (high - low) * (k - i + 1) / n;
    i = end;
  }
  return out;
}
// Saves a column in the order of `list`, after the tickets in `moved` were put somewhere in it.
// Usually only theirs change. The rest get a rank the first time, or if there's no room left
// between two of them.
function saveOrder(col, list, moved) {
  let ranks = fillRanks(list.map(t => moved.includes(t.id) ? null : t.rank));
  if (ranks.some((r, i) => i && r <= ranks[i - 1])) ranks = fillRanks(list.map(() => null));
  const news = list.map((t, i) => [t, ranks[i]]).filter(([t, r]) => t.rank !== r), before = moved.map(id => queue[id]);
  news.forEach(([t, r]) => { t.rank = r; }); render();
  const ids = news.map(([t]) => t.id), values = news.map(([, r]) => r);
  const run = attempt("ranks:" + col, async () => {
    await Promise.all(before);
    const { error } = await sb.rpc("arrange_tickets", { col, ids, ranks: values });
    if (error) throw error;
  });
  moved.forEach(id => { queue[id] = run; });   // later changes to these tickets wait for this one
  run.then(err => { if (err) return failed(err); });
}
// Puts tickets somewhere in the column they're in, staying in the order they were. Returns
// false if they're there already.
function putAt(ids, col, spot) {
  const all = inColumn(col), mine = all.filter(t => ids.includes(t.id)), next = all.filter(t => !ids.includes(t.id));
  const at = id => next.findIndex(t => t.id === id);
  const i = at(spot.before) >= 0 ? at(spot.before) : at(spot.after) >= 0 ? at(spot.after) + 1 : next.length;
  next.splice(i, 0, ...mine);
  if (!canWrite() || !mine.length || next.every((t, n) => t === all[n])) return false;
  saveOrder(col, next, mine.map(t => t.id));
  return true;
}
function reorder(ids, to, spot) {
  const was = inColumn(to.id).map(t => t.id), lead = ids[0];
  if (!putAt(ids, to.id, spot)) return render();
  const now = inColumn(to.id), left = new Map(now.filter(t => ids.includes(t.id)).map(t => [t.id, t.rank]));
  const t = now.find(x => x.id === lead), up = now.indexOf(t) < was.indexOf(lead);
  note(ids.length > 1 ? `${ids.length} tickets moved in ${to.name}` : `${key(t)} moved ${up ? "up" : "down"} in ${to.name}`, { undo: () => undoOrder(ids, to, was, left) });
}
// Puts tickets back after whichever ticket they used to follow. Ones added since stay put.
function putBack(ids, col, order) {
  const all = inColumn(col), next = all.filter(t => !ids.includes(t.id));
  order.forEach((id, n) => {
    const t = ids.includes(id) && all.find(x => x.id === id); if (!t) return;
    let i = -1; for (let k = n - 1; k >= 0 && i < 0; k--) i = next.findIndex(x => x.id === order[k]);
    next.splice(i + 1, 0, t);
  });
  saveOrder(col, next, ids);
}
function undoOrder(ids, to, was, left) {
  if (!board || !canWrite()) return;
  const back = tickets.filter(t => left.has(t.id) && placeOf(t) === to.id && t.rank === left.get(t.id)).map(t => t.id);
  if (!back.length) return note(ids.length === 1 ? "That ticket has been moved again since, so it was left where it is." : "Those tickets have been moved again since, so they were left where they are.");
  putBack(back, to.id, was);
  $("moved").textContent = back.length === 1 ? `${key(tickets.find(t => t.id === back[0]))} is back where it was` : `${plural(back.length, "ticket")} put back`;
}

// ------------------------------------------------------------------ homepage
const doingOn = id => (doing || []).filter(t => t.board_id === id).sort(byPriority);
// What's on a board, in one line. The number in progress opens a list of them.
function countsOn(b) {
  if (!b.total) return el("p", null, b.archived ? "All tickets archived" : "Open it to add your first ticket");
  const line = el("p", null, plural(b.total, "ticket")), n = doing ? doingOn(b.id).length : b.doing;
  if (b.done) line.append(` · ${b.done} done`);
  if (!n) return line;
  line.append(" · ");
  if (!doing) line.append(`${n} in progress`);   // the list couldn't be loaded
  else {
    const open = el("button", "doing-on", `${n} in progress`); open.type = "button";
    open.append(el("span", "sr", " on " + b.name));
    open.onclick = () => showDoing(b);
    line.append(open);
  }
  return line;
}
function showDoing(b) {
  $("ntitle").textContent = "In progress on " + b.name;
  $("nlist").replaceChildren(...doingOn(b.id).map(t => {
    const who = el("span", "person"), person = personOf(t);
    if (person) who.append(avatar(person));
    who.append(el("span", null, nameOf(t) || "Unassigned"));
    return ticketRow(t, [["whose", who]], () => $("ndlg").close());
  }));
  $("ndlg").showModal();
}
$("nclose").onclick = () => $("ndlg").close();
function renderHome() {
  ["new-board", "first-board", "add-shared", "add-own"].forEach(id => { $(id).disabled = !canAddBoard(); });
  $("import-open").disabled = !importInto().length && !canAddBoard();
  $("home-empty").hidden = boards.length > 0 || !boardsLoaded;

  const open = boards.reduce((n, b) => n + b.total - b.done, 0);
  const done = boards.reduce((n, b) => n + b.done, 0);
  $("home-summary").textContent = boards.length
    ? `${plural(boards.length, "board")} · ${open} open ${open === 1 ? "ticket" : "tickets"} · ${done} done`
    : "";

  const hidden = access.others_private || 0;
  $("shared-lane").hidden = !boards.length; $("own-lane").hidden = !own().length;
  $("shared-none").hidden = shared().length > 0;
  $("shared-count").textContent = shared().length; $("own-count").textContent = own().length;
  $("others-private").hidden = !hidden;
  $("others-private").textContent = `Other people in your team have ${plural(hidden, "private board")}. You can't open ${hidden === 1 ? "it, but it counts" : "them, but they count"} towards your team's ${plural(access.max_boards || 0, "board")} and file space.`;
  const cards = list => list.map(b => {
    // The whole card opens the board (the link is stretched over it), except the
    // button, which sits on top.
    const a = el("article", "bcard"), name = el("h3"), link = el("a", null, b.name);
    link.href = "#/b/" + b.id; name.append(el("i", tint(b)), link);
    a.append(name);
    if (b.total) {
      // How much is done. Rounded down, so it's only full when everything is.
      const bar = el("div", "bar"), fill = el("span"), part = Math.floor(b.done / b.total * 100);
      bar.setAttribute("role", "img"); bar.setAttribute("aria-label", part + "% done");
      fill.style.width = part + "%"; bar.append(fill); a.append(bar);
    }
    a.append(countsOn(b), el("p", "ago", "Updated " + ago(b.last_activity)));
    return a;
  });
  $("boards").replaceChildren(...cards(shared())); $("own-boards").replaceChildren(...cards(own()));
}

// ------------------------------------------------------------ deleted boards
let bin = [], binAsked = false;
// If it can't be loaded the link stays away, so there's no message.
async function loadBin() {
  const { data, error } = await sb.rpc("my_bin");
  bin = error ? [] : data;
  binAsked = true;
  // It's in the side bar on a wide screen, and under the boards on a narrow one.
  [$("bin-open"), $("side-bin")].forEach(b => { b.hidden = !bin.length; b.textContent = `Deleted boards (${bin.length})`; });
  return !error;
}
function renderBin() {
  $("rlist").hidden = !bin.length;
  $("rlist").replaceChildren(...bin.map(b => {
    const li = el("li", "member"), text = el("div", "id"), back = el("button", null, "Put back"), acts = el("div", "acts");
    const when = `${plural(b.tickets, "ticket")}. Deleted ${b.deleted_by ? "by " + b.deleted_by + " " : ""}${ago(b.deleted_at)}, kept until ${fmtDate(b.ends_at)}`;
    text.append(el("strong", null, b.name), el("span", "hint", when));
    back.type = "button"; back.append(el("span", "sr", " " + b.name));
    back.onclick = async () => { back.disabled = true; await binAction("restore_board", b, `${b.name} is back with your boards.`); back.disabled = false; };
    acts.append(back);
    if (access.is_owner || b.private) {
      const go = el("button", "danger", "Delete for good"); go.type = "button"; go.append(el("span", "sr", " " + b.name));
      twoStep(go, "Confirm: can't be undone", async () => { await binAction("purge_board", b, `${b.name} has been deleted for good.`); clearStrays(); });
      acts.append(go);
    }
    li.append(text, acts);
    return li;
  }));
}
async function binAction(name, b, done) {
  writes++;
  const { error } = await sb.rpc(name, { board: b.id });
  if (error) return say($("rmsg"), teamError(error), true);
  await Promise.all([loadBin(), loadBoards(), loadDoing(), loadAccess()]);
  if (!$("home").hidden) renderHome();
  renderBin(); say($("rmsg"), done); $("rtitle").focus();
}
$("bin-open").onclick = $("side-bin").onclick = () => { say($("rmsg"), ""); renderBin(); $("rdlg").showModal(); };
$("rclose").onclick = () => $("rdlg").close();

// -------------------------------------------------------------------- board
// Supabase returns at most 1,000 rows at a time. `query` builds the same request
// for each page, and must put the rows in an order that never ties.
async function allRows(query) {
  const rows = [];
  for (;;) {
    const { data, error } = await query().range(rows.length, rows.length + 999);
    if (error) return { data: null, error };
    rows.push(...data);
    if (data.length < 1000) return { data: rows, error: null };
  }
}
// A board's tickets, each with how many files it has.
const ticketsOn = id => sb.from("tickets").select("*,ticket_attachments(count)").eq("board_id", id)
  .eq("ticket_attachments.ready", true).order("num", { ascending: true });
const boardTickets = id => allRows(() => ticketsOn(id).eq("archived", false));

// After the first load, only tickets changed since then are fetched. `seenAt` is the
// newest change we have. Looking back 20 seconds further catches a save that started
// earlier but finished later.
let seenAt = "";
const newest = (rows, from = "") => rows.reduce((at, t) => t.updated_at > at ? t.updated_at : at, from);
// Returns { sums, list, seen }, or null if it couldn't be fetched.
async function catchUp(id) {
  const part = loaded && seenAt, since = part && new Date(Date.parse(seenAt) - 20000).toISOString();
  const [sums, rows, tags, own] = await Promise.all([sb.rpc("my_boards"),
    part ? allRows(() => ticketsOn(id).gte("updated_at", since)) : boardTickets(id), labelsOn(id), columnsOn(id)]);
  if (sums.error || rows.error || tags.error || own.error) return null;
  const found = sums.data.find(b => b.id === id), done = { sums: sums.data, list: rows.data, seen: newest(rows.data, part ? seenAt : ""), labels: tags.data, columns: own.data, order: own.order };
  if (!part || !found) return done;
  const all = new Map(tickets.map(t => [t.id, t]));
  rows.data.forEach(t => { if (t.archived) all.delete(t.id); else all.set(t.id, t); });
  done.list = [...all.values()];
  if (all.size === found.total + (found.epics || 0)) return done;
  // The totals differ, so something was deleted. Ask for just the IDs to see what.
  const ids = await allRows(() => sb.from("tickets").select("id").eq("board_id", id).eq("archived", false).order("num", { ascending: true }));
  if (ids.error) return null;
  if (ids.data.every(t => all.has(t.id))) { done.list = ids.data.map(t => all.get(t.id)); return done; }
  const full = await boardTickets(id);
  return full.error ? null : { sums: sums.data, list: full.data, seen: newest(full.data, done.seen), labels: tags.data, columns: own.data, order: own.order };
}
const fileCount = t => t.ticket_attachments && t.ticket_attachments[0] ? t.ticket_attachments[0].count : 0;
// Who a ticket is for, as a value in the person filter. Someone who has left is known
// only by the name their tickets keep.
const whoFor = t => personOf(t) ? t.assignee_id : nameOf(t) ? "left:" + nameOf(t) : "none";
// Hidden when there is only one person to choose.
function listPeople() {
  const me = session && session.user.id, left = [...new Set(tickets.map(whoFor).filter(w => w.startsWith("left:")))].sort();
  const list = [["", "Everyone"], ...members.filter(p => p.user_id === me).map(p => [p.user_id, "Assigned to me"]), ["none", "Unassigned"],
    ...canSee().filter(p => p.user_id !== me).map(p => [p.user_id, listName(p)]),
    ...left.map(w => [w, w.slice(5) + (members.length ? " (not in your team)" : "")])];
  const box = $("pfilter"), shown = JSON.stringify(list);
  if (box.dataset.shown === shown) return;   // leave it alone if it's open
  const pick = box.value;
  box.replaceChildren(...list.map(([v, name]) => new Option(name, v)));
  box.value = list.some(([v]) => v === pick) ? pick : "";
  box.hidden = canSee().length + left.length < 2;
  if (box.hidden) box.value = "";
  box.dataset.shown = shown;
}
const matching = () => {
  const q = $("search").value.trim().toLowerCase(), f = $("filter").value, lf = $("lfilter").value, pf = $("pfilter").value, ef = $("efilter").value;
  const inEpic = t => ef === "none" ? !t.epic && !epicOf(t) : t.id === ef || (epicOf(t) || {}).id === ef;
  return tickets.filter(t => (!ef || inEpic(t)) && (!f || t.priority === f) && (!pf || whoFor(t) === pf) && (!lf || labelsOf(t).some(l => l.id === lf)) &&
    (!q || `${key(t)} ${q.startsWith("tkt") ? "TKT-" + String(t.num).padStart(3, "0") : ""} ${t.title} ${plain(t.description)} ${t.emailed_by || ""} ${nameOf(t)} ${labelsOf(t).map(l => l.name).join(" ")}`.toLowerCase().includes(q)));
};
// Filters people have saved, only for themselves. One that uses a label or an epic is only
// for that board, which the database works out, and the rest are on every board.
let saved = [], dropping = "";          // dropping: the one Delete filter is set up for
const filterNow = () => { const epic = $("efilter").value; return { words: $("search").value.trim(), priority: $("filter").value, person: $("pfilter").value, label_id: $("lfilter").value || null, epic_id: epic && epic !== "none" ? epic : null, no_epic: epic === "none" }; };
const sameFilter = (f, now = filterNow()) => Object.keys(now).every(k => String(f[k] || "").toLowerCase() === String(now[k] || "").toLowerCase());
const anyFilter = () => Object.values(filterNow()).some(Boolean);
function setFilter(f) {
  $("search").value = f ? f.words : ""; $("filter").value = f ? f.priority : ""; $("pfilter").value = f ? f.person : "";
  $("lfilter").value = f && f.label_id || ""; $("efilter").value = f ? f.no_epic ? "none" : f.epic_id || "" : "";
  render();
}
async function loadFilters() {
  const { data, error } = await sb.from("saved_filters").select("id,name,words,priority,person,label_id,epic_id,no_epic,board_id")
    .eq("user_id", session.user.id).order("created_at", { ascending: true }).order("id", { ascending: true });
  if (error) return offline(error);      // the filters themselves still work
  saved = data; if (board) paintFilters();
}
function paintFilters() {
  const list = saved.filter(f => !f.board_id || f.board_id === board.id), on = list.find(f => sameFilter(f)), box = $("saved"), shown = JSON.stringify(list);
  if (box.dataset.shown !== shown) { box.replaceChildren(new Option("Saved filters", ""), ...list.map(f => new Option(f.name, f.id))); box.dataset.shown = shown; }
  box.value = on ? on.id : ""; box.hidden = !list.length;
  const left = [$("save-filter"), $("drop-filter")].includes(document.activeElement);
  $("save-filter").hidden = !loaded || !!on || !anyFilter(); $("drop-filter").hidden = !on;
  if (left && !document.activeElement.checkVisibility()) ($("save-filter").hidden ? $("drop-filter").hidden ? $("search") : $("drop-filter") : $("save-filter")).focus();
  if (dropping === (on ? on.id : "")) return;
  dropping = on ? on.id : ""; $("drop-filter").textContent = "Delete filter";
  if (on) twoStep($("drop-filter"), "Confirm: delete filter", async () => {
    const { error } = await sb.from("saved_filters").delete().eq("id", on.id);
    dropping = ""; $("drop-filter").textContent = "Delete filter";
    if (error) { note(whyNot(error), { bad: true }); return paintFilters(); }
    saved = saved.filter(f => f !== on && f.id !== on.id); note(`Deleted the filter “${on.name}”`); if (board) paintFilters();
    if ([document.body, $("drop-filter")].includes(document.activeElement)) ($("save-filter").hidden ? $("search") : $("save-filter")).focus();
  });
}
$("saved").onchange = () => {
  const f = saved.find(x => x.id === $("saved").value);
  setFilter(f);
  if (!f || sameFilter(f)) return;
  setFilter(null); note(`“${f.name}” can't be used on this board, because it's for a person, label or epic that isn't here.`);
};
$("save-filter").onclick = () => {
  const now = filterNow(), named = ["filter", "pfilter", "lfilter", "efilter"].filter(id => $(id).value).map(id => $(id).selectedOptions[0].text);
  $("fname").value = [...named, ...(now.words ? [now.words] : [])].join(", ").slice(0, 40).trim(); say($("fsaid"), "");
  $("fwhere").textContent = now.label_id || now.epic_id ? `Only you will see it, and only on this board, as it uses ${now.label_id ? "a label" : "an epic"} from here.` : "Only you will see it, on every board in this team.";
  $("fdlg").showModal(); $("fname").select();
};
$("fcancel").onclick = () => $("fdlg").close();
$("fform").onsubmit = async e => {
  e.preventDefault();
  const name = $("fname").value.replace(/\s+/g, " ").trim(), now = filterNow();
  if (!name) return say($("fsaid"), "Type a name for the filter.", true);
  $("fsave").disabled = true;
  const { data, error } = await sb.from("saved_filters").insert({ name, ...now }).select().single();
  $("fsave").disabled = false;
  if (error) return say($("fsaid"), error.code === "P0001" && !access.suspended ? error.message : whyNot(error), true);
  saved.push(data); $("fdlg").close(); if (board) paintFilters(); note(`Saved the filter “${data.name}”`);
};
// A ticked ticket hidden by the search or a filter keeps its tick but isn't counted or moved.
// Nothing can be ticked on the calendar or the Epics tab.
const onView = t => !dated && !grouped && !t.epic && (statusOf(t) === "backlog") === planning;
// Sub-tasks can be hidden on the board and the backlog, which is remembered on this device. One
// whose ticket is archived isn't a sub-task here (see isSub), so it can't go missing.
let noSubs = false;
try { noSubs = localStorage.getItem("hide-subs") === "yes"; } catch (_) { /* storage can be switched off */ }
const hiddenSub = t => noSubs && isSub(t);
function paintSubs(shown) {
  $("subs-box").hidden = !!partNow() || !tickets.some(isSub); $("subs").checked = noSubs;
  const n = shown.filter(t => hiddenSub(t) && onView(t)).length;
  $("subs-count").textContent = n ? ` (${n})` : "";   // how many are out of sight, so a search isn't a puzzle
}
$("subs").onchange = () => {
  noSubs = $("subs").checked;
  try { if (noSubs) localStorage.setItem("hide-subs", "yes"); else localStorage.removeItem("hide-subs"); } catch (_) { /* as above */ }
  render();
};
const tickedNow = () => matching().filter(t => ticked.has(t.id) && onView(t) && !hiddenSub(t));
function tickBox(t, change) {
  const tick = el("input"), hit = el("label", "tick"); tick.type = "checkbox"; tick.dataset.act = "pick"; tick.checked = ticked.has(t.id);
  tick.onchange = () => { if (tick.checked) ticked.add(t.id); else ticked.delete(t.id); change(); };
  hit.append(tick, el("span", "sr", "Select " + t.title));
  return [tick, hit];
}
// The box on a column's heading that ticks everything showing in it. It takes the flag's
// place once any ticket on the board is ticked, so nothing moves.
function tickColumn(at, list) {
  const tick = el("input"), hit = el("label", "tick"); tick.type = "checkbox"; tick.dataset.column = at.id;
  hit.title = "Select all in " + at.name; hit.append(tick, el("span", "sr", hit.title));
  tick.onchange = () => { list.forEach(t => { if (tick.checked) ticked.add(t.id); else ticked.delete(t.id); }); paintPicked(); };
  return hit;
}
// The bar for tickets ticked on the board, and the ticks themselves. The backlog's is above its table.
function paintPicked() {
  const n = partNow() || !canWrite() ? 0 : tickedNow().length, bar = $("picked"), to = $("pick-to"), was = to.value;
  const on = document.activeElement, inBar = bar.contains(on), column = on && on.dataset.column && on.closest(".col");
  bar.hidden = !n; $("board-view").classList.toggle("picking", n > 0);
  document.querySelectorAll("#board .col").forEach(col => {
    const cards = [...col.querySelectorAll(".card")], some = cards.filter(c => ticked.has(c.dataset.id)).length, all = col.querySelector("[data-column]");
    cards.forEach(c => { const yes = ticked.has(c.dataset.id), tick = c.querySelector("[data-act=pick]"); c.classList.toggle("on", yes); if (tick) tick.checked = yes; });
    if (all) { all.checked = some === cards.length; all.indeterminate = some > 0 && some < cards.length; }
  });
  $("pick-count").textContent = `${plural(n, "ticket")} selected`;
  const list = places(); list.push(list.shift());   // the backlog last
  to.replaceChildren(new Option("Move to...", ""), ...list.map(p => new Option(p.name, p.id)));
  to.value = n && list.some(p => p.id === was) ? was : "";
  $("pick-go").disabled = !to.value;
  if (!n && inBar) $("on-board").focus({ preventScroll: true });
  if (!n && column) column.querySelector("[data-act=pick]").focus({ preventScroll: true });   // its box has just gone
}
$("pick-to").onchange = () => { $("pick-go").disabled = !$("pick-to").value; };
$("pick-go").onclick = () => { if ($("pick-to").value) moveTicked($("pick-to").value); };
$("pick-clear").onclick = () => { ticked.clear(); render(); };
function render() {
  countKin(); listPeople(); listEpics();
  const filtered = !!($("search").value.trim() || ["filter", "lfilter", "pfilter", "efilter"].some(id => $(id).value));
  const writable = canWrite();
  $("new").disabled = !writable; $("new").textContent = grouped ? "New epic" : "New ticket";
  const shown = matching(), work = shown.filter(t => !t.epic && !hiddenSub(t));     // epics are only on their own tab and the calendar
  paintSubs(shown);
  if (loaded) ticked.forEach(id => { if (!tickets.some(t => t.id === id && onView(t))) ticked.delete(id); });

  const spot = focusSpot(), was = cardSpots();
  // The backlog has its own list. Its tab counts what matches, so a search on the board
  // also shows when there's something in the backlog.
  const all = places(), order = phone.matches ? PHONE_ORDER.flatMap(k => all.filter(p => p.status === k)) : all.filter(p => p.id !== "backlog");
  const lastDone = all.filter(p => p.status === "done").pop();     // which has the menu for archiving
  const waiting = work.filter(t => statusOf(t) === "backlog"), showing = new Set(work);
  $("on-board").href = "#/b/" + board.id; $("in-backlog").href = "#/b/" + board.id + "/backlog"; $("in-calendar").href = "#/b/" + board.id + "/calendar"; $("in-epics").href = "#/b/" + board.id + "/epics";
  const epics = epicsWith(shown);
  $("on-count").textContent = loaded ? work.length - waiting.length : ""; $("in-count").textContent = loaded ? waiting.length : ""; $("epic-count").textContent = loaded && epics.length ? epics.length : "";
  ["on-board", "in-backlog", "in-calendar", "in-epics"].forEach(id => $(id).removeAttribute("aria-current"));
  tabNow().setAttribute("aria-current", "page");
  $("board").className = planning ? "mine" : dated ? "cal" : grouped ? "epics" : "board" + ($("board").matches(".wide") ? " wide" : ""); $("cal-bar").hidden = !dated;
  const none = !loaded ? "" : filtered ? "No matches" : grouped ? "No epics yet. An epic groups the tickets for a bigger piece of work, and shows how much of it is done." : planning ? "Nothing in the backlog. Keep jobs for later here, then move them to the board when you're ready." : "No tickets";
  if (dated) $("board").replaceChildren(...calendar(shown, writable, filtered));
  else if (grouped) $("board").replaceChildren(...(epics.length ? epics.map(t => epicBox(t, shown, writable, filtered)) : [el("p", "hint", none)]));
  else if (planning) $("board").replaceChildren(...(waiting.length ? backlogTable(waiting.sort(byPriority), writable) : [el("p", "hint", none)]));
  else $("board").replaceChildren(...order.map(at => {
    const i = all.indexOf(at), k = at.status;
    const c = el("section", `col col-${k} ${flagTint(at)}`), h = el("h2"); h.append(el("span", "name", at.name));
    const list = inColumn(at.id).filter(t => showing.has(t));
    const n = el("span", "count", String(list.length)), top = el("div", "ctop"), add = el("button", "add"); h.append(n); if (writable && list.length) top.append(tickColumn(at, list)); top.append(h); c.append(top);
    n.dataset.word = list.length === 1 ? " ticket" : " tickets";     // shown by style.css where there's room
    add.type = "button"; add.title = "New ticket in " + at.name; add.setAttribute("aria-label", add.title); add.disabled = !writable; add.onclick = () => openEditor(null, at.id);
    if (at === lastDone) top.append(doneDots());
    top.append(add);
    // Tickets are dropped in a column, and columns to its left or right. A column is
    // dragged by its heading. On phones they're stacked, so Board settings moves them.
    const past = e => { const r = c.getBoundingClientRect(); return e.clientX > r.left + r.width / 2; }, clear = () => { c.classList.remove("over", "left", "right"); c.querySelectorAll(".above,.below").forEach(x => x.classList.remove("above", "below")); };
    // Where a ticket would go: above the first card whose middle is below the pointer, or after them all.
    const spotAt = e => {
      const cards = [...c.querySelectorAll(".card")].filter(x => !dragIds.includes(x.dataset.id));
      const next = cards.find(x => { const r = x.getBoundingClientRect(); return e.clientY < r.top + r.height / 2; }), last = cards[cards.length - 1];
      return next ? { card: next, before: next.dataset.id } : last ? { card: last, after: last.dataset.id } : {};
    };
    c.ondragover = e => {
      if (!dragId && !dragCol) return;
      e.preventDefault(); clear();
      if (dragId) { const spot = spotAt(e); c.classList.add("over"); if (spot.card) spot.card.classList.add(spot.before ? "above" : "below"); } else if (dragCol !== at.id) c.classList.add(past(e) ? "right" : "left");
    };
    c.ondragleave = e => { if (!c.contains(e.relatedTarget)) clear(); };
    c.ondrop = e => {
      e.preventDefault(); clear();
      const spot = spotAt(e), id = dragId, col = dragCol; dragId = dragCol = null;
      if (id) return dropTicket(id, at.id, spot);
      if (col && col !== at.id) { const rest = order.map(p => p.id).filter(x => x !== col); moveColumn(col, rest.indexOf(at.id) + (past(e) ? 1 : 0)); }
    };
    h.draggable = writable && !phone.matches;
    if (h.draggable) h.title = "Drag to move this column";
    h.ondragstart = e => { dragCol = at.id; e.dataTransfer.setData("text/plain", at.name); e.dataTransfer.setDragImage(c, 20, 20); };
    h.ondragend = () => { dragCol = null; if (stale) refreshSoon(); };
    list.forEach((t, nth) => {
      const card = el("article", "card"); card.draggable = writable; card.dataset.id = t.id;
      card.ondragstart = e => {
        dragId = t.id; dragIds = goingWith(t.id); e.dataTransfer.setData("text/plain", t.id);
        const n = dragIds.length;
        if (n < 2) return;
        const pile = el("div", "pile", plural(n, "ticket")); document.body.append(pile);   // what follows the pointer
        e.dataTransfer.setDragImage(pile, 12, 12); setTimeout(() => pile.remove());
      };
      card.ondragend = () => { dragId = null; if (stale) refreshSoon(); };
      const title = el("button", "title", t.title); title.dataset.act = "open"; title.onclick = () => openEditor(t);
      const foot = el("div", "foot"); const who = el("span", "who", nameOf(t) || "Unassigned"); who.title = who.textContent;
      const person = personOf(t); if (person) foot.append(avatar(person));
      foot.append(who);
      if (fileCount(t)) foot.append(clipOf(t));
      if (phone.matches) {
        const prev = all[i - 1], next = all[i + 1];
        const step = (text, to, cls) => {
          const b = el("button", "step" + cls, text);
          b.disabled = !writable; b.append(el("span", "sr", ": " + t.title)); b.onclick = () => move(t.id, to.id); b.dataset.act = cls ? "next" : "back"; foot.append(b);
        };
        if (prev) step(k === "done" && prev.status !== "done" ? "Reopen" : "Put back", prev, "");
        if (next) step(NEXT_STEP[at.name + " > " + next.name] || "Move to " + next.name, next, " next");
      } else {
        const moves = el("span", "moves"); foot.append(moves);
        const arrow = (s, act, words, go) => {
          const b = el("button", "move", s); b.dataset.act = act; b.disabled = !go || !writable;
          if (go) { b.title = words; b.setAttribute("aria-label", words); b.onclick = go; }
          moves.append(b);
        };
        const prev = all[i - 1], next = all[i + 1], over = list[nth - 1], under = list[nth + 1];
        arrow("←", "back", prev && "Move to " + prev.name, prev && (() => move(t.id, prev.id)));
        arrow("↑", "up", "Move up", over && (() => reorder([t.id], at, { before: over.id })));
        arrow("↓", "down", "Move down", under && (() => reorder([t.id], at, { after: under.id })));
        arrow("→", "next", next && "Move to " + next.name, next && (() => move(t.id, next.id)));
      }
      const meta = el("div", "meta"); {
        const num = el("span", "keyed"); if (writable) num.append(tickBox(t, paintPicked)[1]);
        num.append(el("span", "key", key(t))); meta.append(num);
      }
      meta.append(flag(t));
      if (t.cover) card.append(coverOf(t));
      card.append(meta, ...[partLine(t)].filter(Boolean), title);
      if (t.emailed_by) { const from = el("p", "mailed", `Emailed by ${mailedBy(t)}`); from.title = `Emailed by ${t.emailed_by}`; card.append(from); }
      // The links back to Trello or Jira's files are only worth showing inside the ticket.
      const about = plain(t.description).replace(FROM.Trello, "").replace(ATTACHED, "").trim();
      if (about && (k === "doing" || !phone.matches)) card.append(el("p", "about", about));
      if (labelsOf(t).length || epicOf(t)) card.append(tagsOf(t));
      const clip = partsOf(t).n && !kids(t).length;     // all archived, so there are none to list
      if (datesText(t) || t.steps || clip) {
        const line = el("div", "facts"); if (datesText(t)) line.append(dueLine(t)); if (clip) line.append(partsClip(t)); if (t.steps) line.append(ticksOf(t));
        card.append(line);
      }
      if (kids(t).length) card.append(...subList(t));
      const still = stillFor(t); if (still) { card.classList.add("still"); card.append(el("p", "unmoved", `Not moved for ${still}`)); }
      card.append(foot); c.append(card);
    });
    if (!list.length) c.append(el("p", "empty", none));
    return c;
  }));
  paintPicked(); paintFilters(); fitBoard();
  glide(was);
  spot();
  loadCovers();
}
// Whether there are more columns than fit, which changes what scrolls (see .wide in style.css).
function fitBoard() {
  const b = $("board"); if (b.matches(".board")) b.classList.toggle("wide", !phone.matches && b.scrollWidth > b.clientWidth);
}
window.addEventListener("resize", fitBoard);
// The name of whoever emailed a ticket, without the address after it.
const mailedBy = t => (t.emailed_by || "").replace(/ \([^()]*\)$/, "");
// How far a ticket's checklist has got, such as 3/5.
function ticksOf(t) {
  const n = el("span", "clip ticks"), words = `${t.steps_done} of ${plural(t.steps, "step")} done`, short = el("span", null, `${t.steps_done}/${t.steps}`);
  n.title = words; short.setAttribute("aria-hidden", "true"); n.append(short, el("span", "sr", words));
  return n;
}
function clipOf(t) {
  const clip = el("span", "clip", String(fileCount(t))); clip.title = plural(fileCount(t), "file");
  clip.append(el("span", "sr", fileCount(t) === 1 ? " file" : " files"));
  return clip;
}
// Clicking anywhere on a row opens the ticket, except its button. Roles are written out
// because phones lay the table out as blocks. Returns the bar for the ticked tickets too,
// unless nothing can be changed.
function backlogTable(list, writable) {
  const table = el("table", "tlist backlog"), head = el("thead"), names = el("tr"), body = el("tbody"), ticks = new Map();
  if (writable) names.append(part("columnheader", "th", "", el("span", "sr", "Select")));
  names.append(...["Ticket", "Title", "Assignee", "Priority", "Due date"].map(n => part("columnheader", "th", "", n)), part("columnheader", "th", "", el("span", "sr", "Move")));
  head.append(names); table.append(head, body);
  body.append(...list.map(t => {
    const row = el("tr"), title = el("button", "title open", t.title), what = el("div"), who = el("span", "person"), person = personOf(t), go = el("button", null, "Move to Board");
    row.dataset.id = t.id;
    title.type = go.type = "button"; title.dataset.act = "open"; title.onclick = () => openEditor(t);
    go.dataset.act = "next"; go.disabled = !writable; go.append(el("span", "sr", ": " + t.title)); go.onclick = () => move(t.id, "todo");
    what.append(title);
    if (partLine(t)) what.append(partLine(t));
    if (t.steps || partsOf(t).n || labelsOf(t).length || epicOf(t)) { const tags = tagsOf(t); if (t.steps) tags.prepend(ticksOf(t)); if (partsOf(t).n) tags.prepend(partsClip(t)); what.append(tags); }
    if (person) who.append(avatar(person));
    who.append(el("span", null, nameOf(t) || "Unassigned"));
    const num = el("div", "keyed", key(t)); if (fileCount(t)) num.append(clipOf(t));
    if (writable) {
      const [tick, hit] = tickBox(t, paint); row.append(part("cell", "td", "pick", hit)); ticks.set(t.id, [tick, row]);
    }
    row.append(...[["key", num], ["ntext", what], ["whose", who], ["pri", flag(t)], ["when" + (isLate(t) ? " late" : ""), dueText(t) || "No date"], ["go", go]]
      .map(([cls, x]) => part("cell", "td", cls, x)));
    return row;
  }));
  table.setAttribute("role", "table"); table.setAttribute("aria-label", "Backlog");
  [head, body].forEach(x => x.setAttribute("role", "rowgroup"));
  table.querySelectorAll("tr").forEach(x => x.setAttribute("role", "row"));
  if (!writable) return [table];

  const bar = el("div", "picks"), all = el("input"), hit = el("label"), go = el("button", "primary");
  all.type = "checkbox"; all.id = "pick-all"; go.type = "button"; go.id = "move-picked";
  hit.append(all, "Select all"); bar.append(hit, go);
  function paint() {
    const n = list.filter(t => ticked.has(t.id)).length;
    ticks.forEach(([tick, row], id) => { tick.checked = ticked.has(id); row.classList.toggle("on", tick.checked); });
    all.checked = n === list.length; all.indeterminate = n > 0 && n < list.length;
    go.hidden = !n; go.textContent = `Move ${plural(n, "ticket")} to Board`;
  }
  all.onchange = () => { list.forEach(t => { if (all.checked) ticked.add(t.id); else ticked.delete(t.id); }); paint(); };
  go.onclick = () => moveTicked("todo");
  paint();
  return [bar, table];
}
// ----------------------------------------------------------------- calendar
// A month of the board's tickets, each on the day it's due: weeks from Monday, or on phones
// a list of the days that have any. The bar above it is in the page, so changing month
// doesn't take the keyboard off its buttons.
const DAY_FULL = 3;                    // how many tickets a day shows before "more"
const BARS_FULL = 3;                   // and how many bars, for tickets that have started but aren't due yet
const dateOf = iso => { const [y, m, d] = iso.split("-").map(Number); return new Date(y, m - 1, d); };
const dayWords = (iso, how = { weekday: "long", day: "numeric", month: "long" }) => dateOf(iso).toLocaleDateString("en-GB", how);
const dayAfter = (iso, n) => { const d = dateOf(iso); d.setDate(d.getDate() + n); return isoDay(d); };
const daysFrom = (from, to) => Math.round((dateOf(to) - dateOf(from)) / 864e5);
const monthNow = () => calMonth || dayFromNow(0).slice(0, 7);
function showMonth(by) {
  const [y, m] = monthNow().split("-").map(Number), to = isoDay(new Date(y, m - 1 + by, 1)).slice(0, 7);
  calMonth = to === dayFromNow(0).slice(0, 7) ? "" : to; calOpen.clear(); render();
}
$("cal-back").onclick = () => showMonth(-1);
$("cal-next").onclick = () => showMonth(1);
$("cal-today").onclick = () => {
  calMonth = ""; render();
  // The list on a phone may have nothing today, so go to the next day that has.
  const days = [...document.querySelectorAll("#board [data-day]")], to = days.find(d => d.dataset.day >= dayFromNow(0)) || days.pop();
  if (to) to.scrollIntoView({ block: phone.matches ? "start" : "nearest", behavior: calm.matches ? "auto" : "smooth" });
};
function calendar(shown, writable, filtered) {
  const month = monthNow(), first = dateOf(month + "-01"), today = dayFromNow(0), words = dayWords(month + "-01", { month: "long", year: "numeric" });
  const before = (first.getDay() + 6) % 7, length = new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate();
  // Whole weeks, so a few days of the months either side show too. A phone lists only this month.
  const all = Array.from({ length: Math.ceil((before + length) / 7) * 7 }, (_, i) => isoDay(new Date(first.getFullYear(), first.getMonth(), 1 - before + i)));
  const days = phone.matches ? all.filter(d => d.startsWith(month)) : all, on = new Map(days.map(d => [d, []]));
  shown.forEach(t => { if (on.has(t.due_date)) on.get(t.due_date).push(t); });
  on.forEach(list => list.sort((a, b) => (statusOf(a) === "done") - (statusOf(b) === "done") || byPriority(a, b)));
  // Tickets that start before they're due have a bar from that day until the day before, where
  // their card is. One with no due date has a bar on the day it starts.
  const running = shown.filter(t => t.start_date && (!t.due_date || t.start_date < t.due_date)).sort((a, b) => a.start_date.localeCompare(b.start_date) || a.num - b.num);
  const lastOf = t => t.due_date ? dayAfter(t.due_date, -1) : t.start_date;
  const here = [...on.values()].flat().length, elsewhere = shown.filter(t => t.due_date).length - here;
  const undated = shown.filter(t => !t.epic && !t.due_date && statusOf(t) !== "done").length;
  $("cal-month").textContent = words;
  $("cal-note").textContent = !loaded ? "" : [
    !here && (filtered ? "No matches here" : "Nothing due this month"),
    (!here || filtered) && elsewhere && `${plural(elsewhere, "ticket")} due in other months`,
    undated && `${plural(undated, "open ticket")} with no due date`].filter(Boolean).join(" · ");
  // Each ticket keeps one line all week, so its bar is straight. Returns each day's lines.
  const linesFor = week => {
    const lines = new Map(week.map(d => [d, []]));
    running.forEach(t => {
      const days = week.filter(d => d >= t.start_date && d <= lastOf(t)); if (!days.length) return;
      let i = 0; while (days.some(d => lines.get(d)[i])) i++;
      days.forEach(d => { lines.get(d)[i] = { t, days }; });
    });
    return lines;
  };
  // The bar is drawn in its first cell of the week and reaches over the rest, which leave a gap for it.
  const bars = (day, lines, all) => {
    const list = Array.from(lines.get(day)).slice(0, all ? undefined : BARS_FULL); if (!list.some(Boolean)) return [];
    const ul = el("ul", "spans");
    ul.append(...list.map(x => { if (x && x.days[0] === day) return spanBar(x.t, x.days, lastOf(x.t)); const gap = el("li", "gap"); gap.setAttribute("aria-hidden", "true"); return gap; }));
    return [ul];
  };
  const parts = (day, lines, allBars) => {
    const list = on.get(day), open = calOpen.has(day) || list.length <= DAY_FULL + 1, out = lines ? bars(day, lines, allBars) : [];   // never "1 more"
    const spare = lines ? lines.get(day).slice(BARS_FULL).filter(Boolean).length : 0;
    if (list.length) { const ul = el("ul"); ul.append(...(open ? list : list.slice(0, DAY_FULL)).map(t => dueCard(t, writable))); out.push(ul); }
    const hidden = (open ? 0 : list.length - DAY_FULL) + (allBars ? 0 : spare);
    if (hidden || calOpen.has(day) && (spare || list.length > DAY_FULL + 1)) {
      const open = !hidden, more = el("button", "more", open ? "Show fewer" : `${hidden} more`); more.type = "button"; more.dataset.act = "more"; more.setAttribute("aria-expanded", open);
      more.append(el("span", "sr", ", " + dayWords(day)));
      more.onclick = () => { if (open) calOpen.delete(day); else calOpen.add(day); render(); };
      out.push(more);
    }
    return out;
  };
  const adder = day => {
    const add = el("button", "add"); add.type = "button"; add.dataset.act = "add"; add.disabled = !writable;
    add.title = "New ticket due " + dayWords(day, { day: "numeric", month: "long" }); add.setAttribute("aria-label", add.title);
    add.onclick = () => openEditor(null, "", day);
    return add;
  };
  // A phone has no room for bars, so a ticket is listed on the day it starts as well.
  const begin = day => running.filter(t => t.start_date === day);
  if (phone.matches) return days.filter(d => on.get(d).length || begin(d).length).map(day => {
    const box = el("section", "cday"), top = el("div", "ctop"), h = el("h3", null, dayWords(day));
    box.dataset.day = day; if (day === today) { box.classList.add("now-day"); h.append(el("span", "count", "Today")); }
    const starts = el("ul"); starts.append(...begin(day).map(t => dueCard(t, false, true)));
    top.append(h, adder(day)); box.append(top, ...(begin(day).length ? [starts] : []), ...parts(day));
    return box;
  });

  const table = el("table"), head = el("thead"), names = el("tr"), body = el("tbody");
  table.setAttribute("aria-label", words);
  names.append(...all.slice(0, 7).map(d => { const th = el("th", null, dayWords(d, { weekday: "short" })); th.scope = "col"; return th; }));
  head.append(names); table.append(head, body);
  for (let i = 0; i < days.length; i += 7) {
    const row = el("tr"), week = days.slice(i, i + 7), lines = linesFor(week), allBars = week.some(d => calOpen.has(d)); body.append(row);
    row.append(...week.map(day => {
      const cell = el("td"), top = el("div", "dtop"), num = el("time", null), n = dateOf(day).getDate();
      cell.dataset.day = num.dateTime = day; cell.classList.toggle("out", !day.startsWith(month));
      const short = el("span", null, n === 1 ? dayWords(day, { day: "numeric", month: "short" }) : String(n)); short.setAttribute("aria-hidden", "true");
      num.append(short, el("span", "sr", dayWords(day)));
      if (day === today) cell.setAttribute("aria-current", "date");
      top.append(num, adder(day)); cell.append(top, ...parts(day, lines, allBars));
      cell.ondragover = e => { if (dragId) { e.preventDefault(); cell.classList.add("over"); } };
      cell.ondragleave = e => { if (!cell.contains(e.relatedTarget)) cell.classList.remove("over"); };
      cell.ondrop = e => { e.preventDefault(); cell.classList.remove("over"); const id = dragId; dragId = null; if (id) moveDue(id, day); };
      return cell;
    }));
  }
  return [table];
}
const openFrom = (link, t) => { link.href = `#/b/${t.board_id}/${t.num}`; link.draggable = false; link.onclick = e => { if (e.metaKey || e.ctrlKey || e.shiftKey) return; e.preventDefault(); openEditor(t); }; };
// A ticket's bar for one week, over `days`. An end that carries on into another week is square.
function spanBar(t, days, last) {
  const li = el("li", "dspan " + flagTint(t.epic ? t : placeAt(placeOf(t)))), link = el("a", null, t.title), from = t.start_date, n = days.length;
  const words = t.due_date ? `${dayWords(from)} to ${dayWords(t.due_date)}` : `starts ${dayWords(from)}`;
  li.classList.toggle("finished", statusOf(t) === "done"); li.classList.toggle("before", from < days[0]); li.classList.toggle("after", last > days[n - 1]);
  li.style.width = `calc(${n * 100}% + ${(n - 1) * 9}px)`;      // 9px is a cell's padding and border
  li.title = `${key(t)}: ${t.title}\n${words[0].toUpperCase()}${words.slice(1)}`;
  link.dataset.act = "span"; link.dataset.ticket = t.id; openFrom(link, t);
  link.append(el("span", "sr", `, ${words}`)); li.append(link);
  return li;
}
// One ticket on its day, or with `starts` the day it begins. The link covers all of it, and
// opens the ticket here unless someone asks for a new tab.
function dueCard(t, writable, starts) {
  const li = el("li", "dcard " + flagTint(t.epic ? t : placeAt(placeOf(t)))), link = el("a", "title"), at = t.epic ? (statusOf(t) === "done" ? "Finished epic" : "Epic") : placeAt(placeOf(t)).name, late = isLate(t), who = nameOf(t) || "Unassigned";
  if (!starts) li.dataset.id = t.id;
  li.classList.toggle("finished", statusOf(t) === "done"); li.title = `${key(t)}: ${t.title}\n${late ? "Overdue, " : ""}${at}, ${priOf(t)} priority, ${who}`;
  link.dataset.act = starts ? "span" : "open"; if (starts) link.dataset.ticket = t.id; openFrom(link, t);
  const where = el("span", "in"); if (starts) where.append(t.due_date ? `Starts, due ${shortDay(t.due_date)}. ` : "Starts. "); else if (late) where.append(el("strong", "late", "Overdue"), " "); where.append(at);
  link.append(where, el("span", "sr", ": "), el("span", "name", t.title));
  li.append(link);
  if (phone.matches) { const more = el("div", "dmeta"), person = personOf(t); more.append(flag(t)); if (person) more.append(avatar(person)); more.append(el("span", "who", who)); li.append(more); }
  else link.append(el("span", "sr", `, ${priOf(t)} priority, ${who}`));
  li.draggable = writable && !phone.matches;
  // Bars reach over other days, so they let a ticket through while it's being dragged.
  li.ondragstart = e => { dragId = t.id; e.dataTransfer.setData("text/plain", t.id); setTimeout(() => $("board").classList.add("moving")); };
  li.ondragend = () => { dragId = null; $("board").classList.remove("moving"); if (stale) refreshSoon(); };
  return li;
}
// A start date moves with it, so the ticket still takes as long.
function moveDue(id, day) {
  const t = tickets.find(x => x.id === id);
  if (!t || !canWrite() || t.due_date === day) return;
  const both = t.start_date && t.due_date, was = { due_date: t.due_date, ...(both && { start_date: t.start_date }) };
  const to = { due_date: day, ...(both && { start_date: dayAfter(t.start_date, daysFrom(t.due_date, day)) }) };
  Object.assign(t, to); render();
  note(`${key(t)} ${both ? `now starts ${dayWords(to.start_date)} and is due` : "is now due"} ${dayWords(day)}`, { undo: () => undoDue(id, was, to) });
  serial(id, async () => {
    const { error } = await sb.from("tickets").update(to).eq("id", id);
    if (error) throw error;
  });
}
// Puts the dates back, unless someone has changed them again since.
function undoDue(id, was, to) {
  const t = board && canWrite() && tickets.find(x => x.id === id);
  if (!t || Object.keys(to).some(k => t[k] !== to[k])) return note("That ticket has changed again since, so it was left as it is.");
  Object.assign(t, was); render();
  $("moved").textContent = `${key(t)} is due ${dayWords(was.due_date)} again`;
  serial(id, async () => {
    const { error } = await sb.from("tickets").update(was).eq("id", id).eq("due_date", to.due_date);
    if (error) throw error;
  });
}

// Where each ticket is on screen, so a redraw can slide them from there to their new
// places instead of jumping. Skipped for big boards and for people who want less movement.
function cardSpots() {
  const cards = document.querySelectorAll("#board [data-id]"), spots = new Map();
  if (calm.matches || cards.length > 200) return spots;
  cards.forEach(c => spots.set(c.dataset.id, c.getBoundingClientRect()));
  return spots;
}
function glide(was) {
  if (!was.size || !Element.prototype.animate) return;
  document.querySelectorAll("#board [data-id]").forEach(c => {
    const old = was.get(c.dataset.id), now = c.getBoundingClientRect();
    if (!old) return c.animate([{ opacity: 0, transform: "translateY(6px)" }, { opacity: 1, transform: "none" }], { duration: 200, easing: "ease-out" });
    const dx = old.left - now.left, dy = old.top - now.top;
    if (Math.abs(dx) + Math.abs(dy) > 1) c.animate([{ transform: `translate(${dx}px, ${dy}px)` }, { transform: "none" }], { duration: 260, easing: "cubic-bezier(.2, .8, .2, 1)" });
  });
}
// Redrawing the board replaces its buttons, which would send someone using a
// keyboard back to the top of the page. This remembers the button they were on and
// returns a function that goes back to it, wherever its ticket is now.
function focusSpot() {
  const on = document.activeElement, card = on && on.closest("#board [data-id]");
  if (on && /^(pick-all|move-picked)$/.test(on.id)) return () => {
    const to = [$(on.id), $("pick-all"), tabNow()].find(x => x && !x.hidden);
    to.focus({ preventScroll: !on.matches(":focus-visible") });
  };
  if (on && on.dataset.column) return () => {
    const to = document.querySelector(`#board [data-column="${on.dataset.column}"]`);
    (to && to.checkVisibility() ? to : tabNow()).focus({ preventScroll: !on.matches(":focus-visible") });
  };
  const day = !card && on && on.closest("#board [data-day]");      // a button on the calendar
  if (day) return () => {
    const to = on.dataset.ticket && document.querySelector(`#board [data-act=span][data-ticket="${on.dataset.ticket}"]`)
      || document.querySelector(`#board [data-day="${day.dataset.day}"] [data-act="${on.dataset.act}"]:enabled`) || tabNow();
    to.focus({ preventScroll: true });
  };
  if (!card && (!on || on.id !== "done-dots")) return () => {};
  const all = () => [...document.querySelectorAll("#board [data-id]")], at = all().indexOf(card);
  const id = card && card.dataset.id, act = on.dataset.act, preventScroll = !on.matches(":focus-visible");
  return () => {
    // A ticket that has gone to or from the backlog isn't here, so go to the one that took its place.
    const cards = id ? all() : [], now = cards.find(c => c.dataset.id === id) || cards[Math.min(at, cards.length - 1)];
    const to = !id ? $("done-dots") : now ? now.querySelector(`[data-act="${act}"]:not(:disabled)`) || now.querySelector(".title") : tabNow();
    if (to) to.focus({ preventScroll });
  };
}

phone.addEventListener("change", () => { if (board) render(); });
// Dropping a ticket on the Backlog tab puts it there.
$("in-backlog").ondragover = e => { if (dragId) { e.preventDefault(); $("in-backlog").classList.add("over"); } };
$("in-backlog").ondragleave = () => $("in-backlog").classList.remove("over");
$("in-backlog").ondrop = e => { e.preventDefault(); $("in-backlog").classList.remove("over"); const id = dragId; dragId = null; if (id) dropTicket(id, "backlog"); };

// ----------------------------------------------------------------- archiving
// The three dots on the last finished column's heading. The menu itself is in the page, not the
// column, so a live update that redraws the board doesn't close it.
function doneDots() {
  const b = el("button", "dots"), dots = el("span", null, "⋯");
  b.type = "button"; b.id = "done-dots"; b.title = "Options for finished tickets";
  dots.setAttribute("aria-hidden", "true");
  b.append(dots, el("span", "sr", "Options for finished tickets")); b.setAttribute("popovertarget", "done-menu");
  return b;
}
// Three-dot menus. `prepare` sets up the choices each time the menu opens.
function dotMenu(menuId, dotsId, prepare, left) {
  const menu = $(menuId);
  // Under the dots, or above them near the bottom of the screen. It's held by its
  // right edge, so it stays lined up when the wording changes. With `left` it's held by
  // the other one, for a button near the left.
  const place = () => {
    const at = $(dotsId) && $(dotsId).getBoundingClientRect();
    if (!at || !at.width || at.bottom < 0 || at.top > innerHeight || at.left > innerWidth) return menu.hidePopover();
    const above = at.bottom + 130 > innerHeight;
    if (left) menu.style.left = Math.max(8, at.left) + "px";
    else menu.style.right = Math.max(8, document.documentElement.clientWidth - at.right) + "px";
    menu.style.top = above ? "auto" : at.bottom + 4 + "px";
    menu.style.bottom = above ? innerHeight - at.top + 4 + "px" : "auto";
  };
  const follow = () => { if (menu.matches(":popover-open")) place(); };
  menu.addEventListener("beforetoggle", e => {
    if (e.newState !== "open" || !(board || left)) return;
    place();                             // before it shows, so it never appears elsewhere
    prepare();
  });
  menu.addEventListener("toggle", e => { if ($(dotsId)) $(dotsId).setAttribute("aria-expanded", e.newState === "open"); });
  window.addEventListener("scroll", follow, true);
  window.addEventListener("resize", follow);
  window.addEventListener("hashchange", () => menu.hidePopover());
}
dotMenu("team-menu", "team-pick", () => {}, true);
dotMenu("done-menu", "done-dots", () => {
  // It always means every finished ticket, even when a search hides some.
  const n = tickets.filter(t => !t.epic && statusOf(t) === "done").length, all = $("archive-all");
  // Columns that count as done are included, so the wording says so.
  all.textContent = columns.filter(c => c.status === "done").length > 1 ? "Archive all finished tickets" : "Archive all"; all.disabled = !n || !canWrite();
  twoStep(all, `Confirm: archive ${plural(n, "ticket")}`, async () => { $("done-menu").hidePopover(); await archiveDone(); });
  $("see-archived").textContent = "View archived" + (board.archived ? ` (${board.archived})` : "");
});
$("see-archived").onclick = () => { $("done-menu").hidePopover(); openArchive(); };
function archiveDone() {
  const id = board.id, saving = Object.values(queue);
  return serial("archive:" + id, async () => {
    await Promise.all(saving);           // a ticket just moved to Done should go too
    const { data, count, error } = await sb.from("tickets").update({ archived: true }, { count: "exact" })
      .eq("board_id", id).eq("status", "done").eq("archived", false).eq("epic", false).select("updated_at");
    if (error) throw error;
    if (!board || board.id !== id) return;
    tuck(t => !t.epic && statusOf(t) === "done");
    board.archived = (board.archived || 0) + count;
    // They all have the same time, and there can be more than the 1,000 rows sent back.
    render(); note(`${plural(count, "ticket")} archived.`, { undo: count ? () => undoArchive(id, count, ["updated_at", data[0].updated_at]) : null });
  });
}
// Puts back tickets that were just archived: the ones that match, unless they've changed since.
function undoArchive(id, n, match) {
  return serial("archive:" + id, async () => {
    const { count, error } = await sb.from("tickets").update({ archived: false }, { count: "exact" }).eq("board_id", id).eq("archived", true).eq(...match);
    if (error) throw error;
    if (!board || board.id !== id) return;
    board.archived = Math.max(0, (board.archived || 0) - count);
    await loadTickets(id);
    if (!board || board.id !== id) return;
    render(); note(`${plural(count, "ticket")} put back.` + (count < n ? ` ${plural(n - count, "ticket")} changed since, so look in View archived.` : ""));
  });
}
async function openArchive() {
  if (!board) return;
  $("atitle").textContent = "Archived from " + board.name;
  $("alist").replaceChildren(); $("alist").hidden = true;
  say($("amsg"), "Loading…");
  if (!$("adlg").open) $("adlg").showModal();
  const id = board.id;
  const { data, error } = await allRows(() => sb.from("tickets").select("id,num,title,priority,assignee,assignee_id,epic")
    .eq("board_id", id).eq("archived", true).order("num", { ascending: false }));
  if (!board || board.id !== id) return;
  if (error) { offline(error); return say($("amsg"), "The archived tickets couldn't be loaded. Please try again.", true); }
  say($("amsg"), data.length ? "" : "Nothing is archived on this board.");
  $("alist").hidden = !data.length;
  $("alist").replaceChildren(...data.map(t => {
    const li = el("li", "member"), text = el("div", "id"), back = el("button", null, "Put back");
    text.append(el("strong", null, t.title), el("span", "hint", `${key(t)} · ${t.epic ? "Epic · " : ""}${nameOf(t) || "Unassigned"}`));
    back.type = "button"; back.disabled = !canWrite(); back.append(el("span", "sr", ": " + t.title));
    back.onclick = async () => {
      back.disabled = true; writes++;
      const { error } = await sb.from("tickets").update({ archived: false }).eq("id", t.id);
      if (error) { offline(error); back.disabled = false; return say($("amsg"), "That ticket couldn't be put back. Please try again.", true); }
      li.remove(); $("atitle").focus();
      const left = $("alist").children.length;
      $("alist").hidden = !left; say($("amsg"), t.epic ? `${key(t)} is back in Epics.` : `${key(t)} is back in Done.`);
      if (!board || board.id !== id) return;
      board.archived = left;
      await loadTickets(id); if (board && board.id === id) render();
    };
    li.append(text, back);
    return li;
  }));
}
$("aclose").onclick = () => $("adlg").close();

function renderAccess() {
  const a = access;
  const free = a.plan === "free";
  const live = a.status === "active" || a.status === "trialing" || a.status === "past_due";
  const banner = $("banner");
  banner.hidden = true;
  $("manage").hidden = !(a.is_owner && a.billing_enabled && a.status && a.status !== "incomplete");
  $("plan").textContent = "";
  $("invoice-box").hidden = !a.is_owner || !(a.billing_enabled || a.status);
  $("donate").hidden = a.billing_enabled || !CFG.DONATE_URL;
  $("donate-link").href = CFG.DONATE_URL || "";
  $("account-plan").hidden = !a.is_owner || !a.billing_enabled;
  $("account-plan").textContent = free ? "See plans" : "Change plan";

  $("to-admin").hidden = !a.site_admin;
  renderTeams();
  if (!a.team_id) return;
  if (a.suspended) {
    banner.hidden = false; $("subscribe").hidden = true;
    $("banner-text").textContent = SUSPENDED + (CFG.SUPPORT_EMAIL ? ` Email ${CFG.SUPPORT_EMAIL} if you think this is a mistake.` : "");
    return;
  }
  if (a.free_for_life) {
    $("plan").textContent = `Free for life, for up to ${plural(a.seats, "account")}.`; $("account-plan").hidden = true;
    return;
  }
  if (!a.billing_enabled) { $("plan").textContent = `Kanbarn is free, for teams of up to ${a.seats} people and ${plural(a.max_boards, "board")}.`; return; }
  if (live) {
    $("plan").textContent = a.cancel_at_period_end
      ? `Plan for up to ${plural(a.seats, "account")}. Ends on ` + fmtDate(a.current_period_end) + "."
      : `Plan for up to ${plural(a.seats, "account")}. Renews on ` + fmtDate(a.current_period_end) + ".";
    if (a.status === "past_due") {
      banner.hidden = false; $("subscribe").hidden = true;
      $("banner-text").textContent = a.is_owner
        ? "Your last payment didn't go through. Open Account, then the Plan tab, and choose Manage subscription to update your card."
        : "Your team's last payment didn't go through. Ask the team owner to update the card.";
    }
    return;
  }
  if (!free) return;
  $("plan").textContent = "Free plan: 1 account and 1 board.";
  $("subscribe").hidden = !a.is_owner;
  if (!a.is_owner) {
    banner.hidden = false;
    $("banner-text").textContent = "Your team is on the free plan, so you can read its boards but not change them. Ask the team owner to choose a plan.";
  } else if (boards.length > 1 || members.length > 1) {
    banner.hidden = false;
    $("banner-text").textContent = "Your team is on the free plan, so only you can make changes, and only on your oldest board. Nothing has been deleted.";
  } else if (!board) {
    banner.hidden = false;
    $("banner-text").textContent = "You're on the free plan: 1 account and 1 board. Choose a plan to add people and more boards.";
  }
}

// --------------------------------------------------- team, on the account page
// Asks for a second click before doing something that's hard to undo.
function twoStep(button, ask, act) {
  let sure = false;
  button.onclick = async () => {
    if (!sure) { sure = true; button.textContent = ask; return; }
    button.disabled = true; await act(); button.disabled = false;
  };
}
// Runs a team action, then shows the result.
async function teamAction(name, args, done) {
  const { error } = await sb.rpc(name, args);
  note(error ? teamError(error) : done, { bad: !!error });
  if (await loadAccess() && !access.team_id) return enter();
  await loadPeople(); renderTeam();
}
const homeLinks = document.querySelectorAll("#app .brand, #app .back, #boards-link");      // the logo and "Boards"
// The menu beside the logo: changing team, joining one and making one.
function renderTeams() {
  const list = myTeams(), menu = $("team-menu"), many = list.length > 1;
  $("team-now").textContent = access.team_name || "";
  homeLinks.forEach(a => { a.href = access.team_id ? teamLink(access.team_id) : "#/"; });
  const add = el("button", "new", "New team"); add.type = "button";
  add.onclick = () => { menu.hidePopover(); openNewTeam(); };
  menu.replaceChildren(...list.map(t => {
    const a = el("a", null, t.name); a.href = teamLink(t.id);     // showRoute() changes team
    if (t.id === access.team_id) a.setAttribute("aria-current", "true");
    a.onclick = () => menu.hidePopover();
    return a;
  }), ...asks.map(i => {
    const row = el("div", "asked"), who = el("div"), join = el("button", null, "Join"); join.type = "button";
    join.append(el("span", "sr", " " + i.team_name)); join.onclick = () => joinAnother(i, join);
    who.append(el("strong", null, i.team_name), el("span", "hint", "Invited by " + i.invited_by));
    row.append(who, join);
    return row;
  }), add);
  $("mine-team").textContent = many ? "In " + access.team_name : "";
  $("pteams").hidden = !many; $("pteams").textContent = `You look the same in all your teams. Emails are set for each one: this is for ${access.team_name}.`;
}
function openNewTeam() {
  const full = myTeams().filter(t => t.is_owner).length >= 3;
  $("new-team-text").textContent = full ? "You own 3 teams, which is the most allowed. You can delete one, or make someone else its owner. You can still join other people's teams."
    : "It has its own boards, people and files. Nobody in your other teams can see it.";
  $("new-team-field").hidden = $("new-team-go").hidden = full; $("new-team-go").disabled = false;
  $("new-team-cancel").textContent = full ? "Close" : "Cancel";
  $("new-team-name").value = ""; say($("new-team-msg"), "");
  $("newdlg").showModal(); if (!full) $("new-team-name").focus();
}
$("new-team-cancel").onclick = () => $("newdlg").close();
$("new-team").onsubmit = async e => {
  e.preventDefault();
  const name = typed("new-team-name");
  if (!name) return say($("new-team-msg"), "Enter a team name.", true);
  $("new-team-go").disabled = true; say($("new-team-msg"), "");
  const { data, error } = await sb.rpc("create_team", { team_name: name, person_name: (myself() || {}).name });
  if (!error) return openTeam(data, `${name} is ready. Add a board, or invite people in Account, under Team.`, "#/");
  $("new-team-go").disabled = false; say($("new-team-msg"), teamError(error), true);
};
// Deleting a team. The server checks everything again.
$("team-delete").onclick = async () => {
  await loadPeople();
  const others = members.length > 1, name = access.team_name;
  $("tgone-title").textContent = `Delete ${name}?`; say($("tgone-msg"), "");
  $("tgone-text").textContent = others ? `${name} still has other people in it. Remove them first, or make someone else the owner.`
    : `This permanently deletes ${name}, with all its boards, tickets and files.` + (isLive() ? " Its subscription is cancelled straight away." : "") + " Your login and any other teams stay. This cannot be undone.";
  $("tgone-go").disabled = others; $("tgone").showModal();
};
$("tgone-go").onclick = async () => {
  const name = access.team_name, next = myTeams().find(t => t.id !== access.team_id);
  $("tgone-go").disabled = $("tgone-cancel").disabled = true; say($("tgone-msg"), "Deleting…");
  try { await callFunction("delete-team"); }
  catch (err) { say($("tgone-msg"), err.message, true); $("tgone-go").disabled = $("tgone-cancel").disabled = false; return; }
  $("tgone").close(); $("tgone-cancel").disabled = false;
  if (next) return openTeam(next.id, `${name} has been deleted.`, "#/");
  await enter();
};
async function leaveTeam() {
  const name = access.team_name, next = myTeams().find(t => t.id !== access.team_id), { error } = await sb.rpc("leave_team");
  if (!error && next) return openTeam(next.id, `You've left ${name}.`, "#/");
  note(error ? teamError(error) : "", { bad: !!error });
  await enter();
}
// People plus invitations that still work: both count towards the plan.
const isOwner = p => p.user_id === (access.owner_id || (members[0] || {}).user_id);
const usedSeats = () => members.length + invites.filter(i => new Date(i.expires_at) > Date.now()).length;
function renderTeam() {
  const owner = !!access.is_owner, used = usedSeats();
  $("team-name").textContent = access.team_name || "Team";
  $("team-summary").textContent = access.seats && members.length ? `${used} of ${plural(access.seats, "account")} used` : "";
  $("team").hidden = !owner;
  $("member-of").hidden = owner || !access.team_id;
  $("member-name").textContent = access.team_name || "Team";
  $("member-text").textContent = "You're a member of this team" + (members.length ? `, owned by ${(members.find(isOwner) || members[0]).name}.` : ".");
  $("leave").textContent = "Leave team"; $("leave").disabled = false;
  twoStep($("leave"), "Confirm: leave team", leaveTeam);
  $("team-end").textContent = members.length > 1 ? "Remove everyone else before deleting this team." : "Deleting this team removes its boards, tickets and files.";
  $("team-delete").disabled = !!access.suspended;
  renderTeams();

  const me = session && session.user.id;
  const rows = members.map(p => {
    const li = el("li", "member"), id = el("div", "id");
    const role = isOwner(p) ? "Owner" : "Member";
    id.append(el("strong", null, p.name + (p.user_id === me ? " (you)" : "")), el("span", "hint", p.email));
    li.append(avatar(p, "mid"), id, el("span", "hint", role));
    if (owner && p.user_id !== me) {
      const b = el("button", "danger", "Remove"); b.type = "button"; b.append(el("span", "sr", " " + p.name));
      const up = el("button", null, "Make owner"); up.type = "button"; up.append(el("span", "sr", ": " + p.name));
      twoStep(up, `Confirm: make ${p.name} the owner`, async () => {
        const paid = isLive();
        await teamAction("make_owner", { member: p.user_id }, `${p.name} now owns this team and you're a member.` + (paid ? " The plan keeps using the same card until they change it." : ""));
        sendEmails();
      });
      li.append(up);
      twoStep(b, "Confirm: remove " + p.name, () => teamAction("remove_member", { member: p.user_id }, `${p.name} has been removed. Their boards and tickets are still here, and any private boards they had are now private to you.`));
      li.append(b);
    }
    return li;
  });
  const waiting = invites.map(i => {
    const li = el("li", "member waiting"), id = el("div", "id"), ended = new Date(i.expires_at) < Date.now();
    const names = expected.filter(p => p.email === i.email).map(p => p.name).join(", ");
    id.append(el("strong", null, names || i.email), el("span", "hint", (names ? i.email + ". " : "") + (ended ? "Invitation ended" : "Invited. Can join until " + fmtDate(i.expires_at))));
    const again = el("button", null, "Send again"), stop = el("button", "danger", "Cancel invitation");
    again.type = stop.type = "button";
    again.append(el("span", "sr", " to " + i.email)); stop.append(el("span", "sr", " for " + i.email));
    again.onclick = async () => { again.disabled = true; await sendInvite(i.email); };
    stop.onclick = async () => { stop.disabled = true; await teamAction("cancel_invite", { invite: i.id }, ""); };
    li.append(id, again, stop);
    return li;
  });
  const typing = document.activeElement && document.activeElement.id === "expect-email";
  $("members").replaceChildren(...rows, ...waiting, ...expected.filter(p => !invites.some(i => i.email === p.email)).map(expectedRow));
  if (typing && $("expect-email")) $("expect-email").focus();
}
// Someone named on imported tickets. Trello and Jira give only their name, so inviting asks for an
// address. Once they join, accept_invite() makes those tickets theirs.
function expectedRow(p) {
  const li = el("li", "member waiting"), id = el("div", "id");
  id.append(el("strong", null, p.name), el("span", "hint", "From an import. Not invited yet"));
  li.append(id);
  if (inviting && inviting.id === p.id) {
    const form = el("form", "invite"), label = el("label", null, `Email address for ${p.name}`), box = el("input"), go = el("button", "primary", "Send invitation"), back = el("button", null, "Cancel"), msg = el("p", "msg"), ends = el("div", "row");
    form.noValidate = true; back.type = "button"; box.type = "email"; box.id = "expect-email"; box.autocomplete = "off"; box.placeholder = "name@example.com"; box.value = inviting.email;
    msg.setAttribute("role", "status"); say(msg, inviting.problem, true);
    box.oninput = () => { inviting.email = box.value; };
    back.onclick = () => { inviting = null; renderTeam(); focusInvite(p.id); };
    form.onsubmit = async e => {
      e.preventDefault();
      const email = box.value.trim().toLowerCase();
      if (!email || !box.checkValidity()) return say(msg, "Enter a valid email address.", true);
      go.disabled = back.disabled = true; say(msg, "Sending…");
      const { error } = await sb.rpc("expect_at", { person: p.id, addr: email });
      if (error) { go.disabled = back.disabled = false; return say(msg, teamError(error), true); }
      const problem = await sendInvite(email, p.id);
      if (!problem) $("team-name").focus();
    };
    label.append(box); ends.append(go, back); form.append(label, ends, msg); li.append(form);
    return li;
  }
  const go = el("button", null, "Invite"), stop = el("button", "danger", "Remove");
  go.type = stop.type = "button"; go.dataset.invite = p.id;
  go.append(el("span", "sr", " " + p.name)); stop.append(el("span", "sr", " " + p.name));
  go.onclick = () => { inviting = { id: p.id, email: p.email || "" }; renderTeam(); $("expect-email").focus(); };
  twoStep(stop, "Confirm: remove " + p.name, () => teamAction("forget_person", { person: p.id }, `${p.name} has been taken off this list. Their name stays on their tickets.`));
  li.append(go, stop);
  return li;
}
const focusInvite = id => { const b = document.querySelector(`[data-invite="${id}"]`); if (b) b.focus(); };
// -------------------------------------------------------------------- Slack
// The address Slack gave us never comes here: my_slack() says only where updates go.
let slack = null;
const SLACK_STOPPED = { removed: "Kanbarn was removed from Slack, or the channel was deleted.", archived: "The channel has been archived.", blocked: "Slack's settings don't let Kanbarn post there." };
// `quiet` leaves the box alone if nothing has changed, so a live update can't undo a first press.
async function loadSlack(quiet) {
  const { data, error } = await sb.rpc("my_slack");
  if (error) offline(error);             // the box stays away, so there's no message
  if (quiet && JSON.stringify(data) === JSON.stringify(slack)) return;
  slack = error ? null : data; renderSlack();
}
function renderSlack() {
  const owner = !!access.is_owner, s = slack || {}, on = !!s.connected, stopped = !on && !!s.problem;
  $("slack").hidden = !slack || !owner && !on;
  $("slack-text").textContent = on ? `Updates about this team's tickets go to ${s.channel} in ${s.workspace} on Slack. Anyone in that channel can see them, even if they aren't in this team.`
    : stopped ? `Updates have stopped going to ${s.channel} in ${s.workspace}. ${SLACK_STOPPED[s.problem]} Connect again to choose a channel.`
    : "Post updates about this team's tickets to a Slack channel. They give people's names and the titles of tickets and boards, but not what comments say. Anyone in the channel can see them, even if they aren't in this team.";
  $("slack-events").hidden = !owner || !on; $("slack-events").disabled = !!access.suspended;
  slackPicks().forEach(p => { p.checked = !!s[p.dataset.event]; });
  $("slack-add").hidden = !owner || on; $("slack-add").textContent = stopped ? "Reconnect Slack" : "Add to Slack";
  $("slack-test").hidden = !owner || !on;
  $("slack-stop").hidden = !owner || !(on || stopped); $("slack-stop").textContent = "Disconnect";
  $("slack-add").disabled = $("slack-test").disabled = $("slack-stop").disabled = !!access.suspended;
  twoStep($("slack-stop"), "Confirm: disconnect Slack", stopSlack);
}
const slackPicks = () => [...document.querySelectorAll("#slack-events input")];
slackPicks().forEach(p => {
  p.onchange = async () => {
    const want = Object.fromEntries(slackPicks().map(x => [x.dataset.event, x.checked]));
    if (slack) Object.assign(slack, want);
    const err = await attempt("slack", async () => { const { error } = await sb.rpc("set_slack", want); if (error) throw error; });
    say($("slack-msg"), err ? teamError(err) : "Saved.", !!err);
    if (err) await loadSlack();
  };
});
$("slack-add").onclick = async () => {
  $("slack-add").disabled = true; say($("slack-msg"), "Taking you to Slack…");
  try { const { url } = await callFunction("slack-connect", { action: "start" }); location.href = url; }
  catch (err) { say($("slack-msg"), err.message, true); $("slack-add").disabled = false; }
};
$("slack-test").onclick = async () => {
  $("slack-test").disabled = true; say($("slack-msg"), "Sending…");
  let text = `Sent. Check ${slack.channel} in Slack.`, bad = false;
  try { if ((await callFunction("slack-connect", { action: "test" })).stopped) { text = "The message couldn't be sent."; bad = true; } }
  catch (err) { text = err.message; bad = true; }
  await Promise.all([loadAccess(), loadSlack()]); say($("slack-msg"), text, bad);
};
async function stopSlack() {
  const at = slack && slack.settings_url, { error } = await sb.rpc("disconnect_slack");
  await Promise.all([loadAccess(), loadSlack()]);
  if (error) return say($("slack-msg"), teamError(error), true);
  say($("slack-msg"), "Slack is disconnected, and nothing more will be sent. The Kanbarn app is still in your Slack workspace."); $("slack-title").focus();
  // Another team may use the same workspace, so taking the app out is left to them.
  if (/^https:\/\/[a-z0-9.-]+\.slack\.com\//.test(at || "")) { const a = el("a", null, "Remove it in Slack"); a.href = at; a.target = "_blank"; a.rel = "noopener"; $("slack-msg").append(" ", a); }
}
async function finishSlack() {
  const { state, code } = fromSlack; fromSlack = null;
  if (!access.team_id) return;
  if (!code) return say($("slack-msg"), "Slack wasn't connected.");
  say($("slack-msg"), "Connecting to Slack…");
  let team, channel;
  try { ({ team, channel } = await callFunction("slack-connect", { action: "finish", state, code })); }
  catch (err) { return say($("slack-msg"), err.message, true); }
  const done = `Slack is connected. Updates will go to ${channel}.`;
  if (team !== access.team_id) return openTeam(team, done, "#/account/team");
  await Promise.all([loadAccess(), loadSlack()]); say($("slack-msg"), done);
}
// ------------------------------------------------------------------ profile
function paintLook() {
  $("look").replaceChildren(avatar({ name: typed("pname") || myself().name, colour: pickedColour("colour"), picture: picked }, "big"));
  $("pic-pick").textContent = picked ? "Change picture" : "Choose picture";
  $("pic-clear").hidden = !picked;
}
function openProfile() {
  const p = myself();
  if (!p) return;
  picked = p.picture; $("pic").value = "";
  $("pname").value = p.name; $("pemail").checked = p.email_me !== false;
  pickColour("colour", p.colour);
  say($("pmsg"), ""); $("psave").disabled = false; paintLook(); $("pdlg").showModal();
}
// Crops to a square, or to `tall`, and shrinks it, so any photo becomes a few kilobytes.
// Redrawing also drops hidden details such as where the photo was taken.
async function shrink(file, size = 192, most = 40000, tall = size) {
  const img = await createImageBitmap(file), by = Math.min(img.width / size, img.height / tall), wide = size * by, high = tall * by;
  const c = el("canvas"); c.width = size; c.height = tall;
  const g = c.getContext("2d");
  g.fillStyle = "#fff"; g.fillRect(0, 0, size, tall);
  g.imageSmoothingQuality = "high";
  g.drawImage(img, (img.width - wide) / 2, (img.height - high) / 2, wide, high, 0, 0, size, tall);
  img.close();
  // The database limits how long it can be: 40,000 characters, 30,000 for a cover or 8,000 for a preview.
  for (const q of [.85, .7, .5, .3]) { const out = c.toDataURL("image/jpeg", q); if (out.length <= most) return out; }
  throw new Error("Picture too detailed to shrink");
}
$("profile").onclick = openProfile;
$("pname").oninput = paintLook;
$("pic-pick").onclick = () => $("pic").click();
$("pic").onchange = async () => {
  const file = $("pic").files[0];
  $("pic").value = "";                  // so choosing the same file again still works
  if (!file) return;
  $("psave").disabled = true; say($("pmsg"), "");
  try { picked = await shrink(file); paintLook(); }
  catch (e) { say($("pmsg"), "That file couldn't be used. Choose a photo saved as JPG or PNG.", true); }
  $("psave").disabled = false;
};
$("pic-clear").onclick = () => { picked = null; say($("pmsg"), ""); paintLook(); $("pic-pick").focus(); };
$("pcancel").onclick = () => $("pdlg").close();
$("pform").onsubmit = async e => {
  e.preventDefault();
  if (!typed("pname")) return say($("pmsg"), "Enter your name.", true);
  $("psave").disabled = true; say($("pmsg"), "Saving…");
  const { error } = await sb.rpc("save_profile", { new_name: typed("pname"), new_email_me: $("pemail").checked, new_colour: pickedColour("colour"), new_picture: picked });
  $("psave").disabled = false;
  if (error) return say($("pmsg"), teamError(error), true);
  $("pdlg").close();
  await loadPeople(); renderTeam();
};

// `person` is the expected person being invited, if it's one of them. Returns any problem.
async function sendInvite(email, person) {
  let text, bad = false;
  try {
    const r = await callFunction("invite-member", { email });
    text = r && r.emailed ? `Invitation sent to ${email}.`
      : `${email} has been added, but the email couldn't be sent. Ask them to create an account with that address and they'll see your invitation.`;
    $("invite-email").value = "";
  } catch (err) { text = err.message; bad = true; }
  await Promise.all([loadAccess(), loadPeople()]);
  if (person) inviting = bad ? { id: person, email, problem: text } : null;
  renderTeam(); if (!person || !bad) say($("invite-msg"), text, bad);
  return bad ? text : "";
}
$("invite-form").onsubmit = async e => {
  e.preventDefault();
  const email = typed("invite-email").toLowerCase();
  if (!email || !$("invite-email").checkValidity()) return say($("invite-msg"), "Enter a valid email address.", true);
  $("invite-send").disabled = true; say($("invite-msg"), "Sending…");
  await sendInvite(email);
  $("invite-send").disabled = false;
};
$("team-rename").onclick = () => { $("tname").value = access.team_name || ""; $("tdlg").showModal(); };
$("tcancel").onclick = () => $("tdlg").close();
$("tform").onsubmit = e => {
  e.preventDefault();
  const name = typed("tname");
  if (!name) { $("tname").value = ""; $("tname").reportValidity(); return; }
  $("tdlg").close();
  teamAction("rename_team", { new_name: name }, "");
};

// ------------------------------------------------------------- board dialog
function paintBoardName() { renderSide(); $("board-name").textContent = board.name; $("board-colour").className = tint(board); $("board-private").hidden = !board.private; }
// Sharing takes two clicks, as it can't be taken back.
let shareArmed = false;
function paintShare() {
  $("bshare").textContent = shareArmed ? `Confirm: show it to everyone in ${access.team_name}` : `Share with ${access.team_name}`;
  $("bshare-hint").textContent = "Only you can see this board. Sharing it shows the team everything on it, including comments, files and history, and can't be undone.";
}
function paintWho() {
  const me = $("bform").elements.bwho.value === "me";
  $("bwho-hint").textContent = me ? `Nobody else can open it, not even the team's owner.${access.is_owner ? "" : " If you leave the team, the board passes to its owner."} You can share it later.`
    : "Everyone can open it and change it. You can't make it private later.";
}
document.querySelectorAll("input[name=bwho]").forEach(i => { i.onchange = paintWho; });
$("bshare").onclick = () => {
  if (!shareArmed) { shareArmed = true; return paintShare(); }
  const { id, name } = board; $("bdlg").close();
  serial("board:" + id, async () => {
    const { error } = await sb.rpc("share_board", { board: id });
    if (error) throw error;
    const mine = boards.find(b => b.id === id); if (mine) mine.private = false;
    if (board && board.id === id) { board.private = false; paintBoardName(); render(); }
    if (!$("home").hidden) renderHome();
    note(`Everyone in ${access.team_name} can now see ${name}.`);
  });
};
// The board's ticket code. For a new board it follows the name until someone types their own.
let codeTyped = false;
const codesTaken = () => boards.filter(b => boardMode === "new" || !board || b.id !== board.id).map(b => b.code);
const codeNow = () => freeCode($("bcode").value || codeFrom($("bname").value), codesTaken());
function paintCode() {
  const typed = $("bcode").value, code = codeNow(), other = typed && code !== typed && boards.find(b => b.code === typed);
  $("bcode-hint").textContent = (other ? `${other.name} already uses ${typed}. ` : "")
    + (boardMode === "edit" && code !== board.code ? `Every ticket here changes too, so ${board.code}-1 becomes ${code}-1. Links to them still work.`
      : typed ? `Tickets on this board are numbered ${code}-1, ${code}-2 and so on.` : "It goes in front of each ticket's number. Leave it empty to use the board's initials.");
}
$("bcode").oninput = () => {
  const box = $("bcode"), at = box.selectionStart, tidy = text => text.toUpperCase().replace(/[^A-Z0-9]/g, "").replace(/^[0-9]+/, "");
  const now = tidy(box.value), caret = tidy(box.value.slice(0, at)).length;
  if (now !== box.value) { box.value = now; box.setSelectionRange(caret, caret); }
  codeTyped = !!now; paintCode();
};
$("bname").oninput = () => {
  if (boardMode === "new" && !codeTyped) { $("bcode").value = ""; if ($("bname").value.trim()) $("bcode").value = codeNow(); }
  paintCode();
};
// The database may have had to give a different one. It isn't said why, as the board that has
// it could be private to someone else.
const codeNote = (wanted, got) => got && got !== wanted ? `${wanted} wasn't free, so this board's ticket code is ${got}.` : "";
// `who` is the choice to start with for a new board: "team" or "me".
function openBoardDialog(m, who = "team") {
  boardMode = m; boardArmed = shareArmed = false;
  $("bwho").hidden = m !== "new"; $("bform").elements.bwho.value = who; $("bwho-team").textContent = `Everyone in ${access.team_name}`; paintWho();
  $("bshare-row").hidden = m === "new" || !board.private || !canWrite(); paintShare();
  $("bdtitle").textContent = m === "new" ? "New board" : "Board settings";
  $("bname").value = m === "new" ? "" : board.name;
  $("bcode").value = m === "new" ? "" : board.code || ""; codeTyped = m !== "new"; paintCode();
  pickColour("bcolour", m === "new" ? "grey" : board.colour);
  $("bdel").hidden = m === "new" || board.can_delete === false; $("bdel").textContent = "Delete board";
  $("bsave").disabled = m === "new" ? !canAddBoard() : !canWrite();
  $("bcolumns").hidden = $("blabels").hidden = m !== "edit" || !canWrite();
  $("bemail").hidden = $("blabels").hidden || !CFG.TICKETS_EMAIL;
  $("bdlg").showModal();
}
$("new-board").onclick = $("first-board").onclick = $("add-shared").onclick = () => openBoardDialog("new");
$("add-own").onclick = () => openBoardDialog("new", "me");
$("board-settings").onclick = () => { if (board) openBoardDialog("edit"); };
$("bcancel").onclick = () => $("bdlg").close();
$("bdel").onclick = () => {
  if (!boardArmed) {
    boardArmed = true;
    const n = tickets.length + (board.archived || 0);
    $("bdel").textContent = n ? `Confirm: delete board and ${plural(n, "ticket")}` : "Confirm delete";
    return;
  }
  const { id, name } = board; $("bdlg").close();
  serial("board:" + id, async () => {
    const { error } = await sb.rpc("delete_board", { board: id });
    if (error) throw error;
    carryNote = `${name} has been deleted. You can put it back for 30 days, from Deleted boards below.`;
    boards = boards.filter(b => b.id !== id); board = null;
    location.hash = "#/";
    if (!$("home").hidden) renderHome();
  });
};
$("bform").onsubmit = e => {
  e.preventDefault();
  const name = $("bname").value.trim(), colour = pickedColour("bcolour"), secret = $("bform").elements.bwho.value === "me";
  const code = codeNow(), chosen = codeTyped;
  if (!name) { $("bname").value = ""; $("bname").reportValidity(); return; }
  if (boardMode === "new" ? !canAddBoard() : !canWrite()) return;
  $("bdlg").close();
  if (boardMode === "new") {
    serial("board:new", async () => {
      const { data, error } = await sb.from("boards").insert({ name, ...(colour !== "grey" && { colour }), ...(chosen && { code }), ...(secret && { private_to: session.user.id }) }).select().single();
      if (error) throw error;
      if (chosen) carryNote = codeNote(code, data.code);
      location.hash = "#/b/" + data.id;     // opens the new board
    });
  } else {
    const id = board.id;
    // Only send what changed, so a team-mate's edit to the other isn't undone.
    const changed = { ...(name !== board.name && { name }), ...(colour !== (board.colour || "grey") && { colour }), ...(code !== board.code && { code }) };
    if (!Object.keys(changed).length) return;
    Object.assign(board, changed); paintBoardName(); document.title = name + " · Kanbarn";
    if (changed.code) render();
    serial("board:" + id, async () => {
      const { data, error } = await sb.from("boards").update(changed).eq("id", id).select("id,code");
      if (error) throw error;
      const got = changed.code && data[0] && data[0].code, mine = boards.find(b => b.id === id);
      if (!got || got === code) return;
      if (mine) mine.code = got;
      if (board && board.id === id) { board.code = got; render(); }
      note(codeNote(code, got));
    });
  }
};

// -------------------------------------------------------- import from Trello or Jira
// trello.js and jira.js read the file on this device. Only the tickets people choose to import are sent.
const MAX_IMPORT = 2000, MAX_IMPORT_FILE = 30 * 1048576;
let job = null;           // what was read from the file, where it's `from`, and the new board once it's been made
let importing = false;
const importInto = () => boards.filter(b => b.can_edit !== false);
$("import-open").onclick = () => {
  job = null; $("jstart").hidden = false; $("jcheck").hidden = $("jgo").hidden = true;
  $("jtitle").textContent = "Import"; say($("jmsg"), ""); $("jdlg").showModal();
};
const cameFrom = () => $("jform").elements.jfrom.value;
$("jfrom").onchange = () => { $("how-trello").hidden = cameFrom() !== "Trello"; $("how-jira").hidden = !$("how-trello").hidden; say($("jmsg"), ""); };
$("jcancel").onclick = () => $("jdlg").close();
$("jdlg").addEventListener("cancel", e => { if (importing) e.preventDefault(); });
$("jpick").onclick = () => $("jfile").click();
$("jfile").onchange = async () => {
  const file = $("jfile").files[0]; $("jfile").value = "";
  if (!file) return;
  say($("jmsg"), "Reading the file…");
  let got, from = cameFrom();
  try {
    if (file.size > MAX_IMPORT_FILE) got = { problem: `That file is too big. ${from === "Jira" ? "Export one project at a time from Jira." : "Archive or delete some of the board's cards, then export it again."}` };
    else {
      // The file says where it's from, whichever was picked. A file from neither is explained for the one that was.
      const text = await file.text(), isTrello = /^\uFEFF?\s*[{[]/.test(text);
      got = isTrello ? Trello.read(text) : Jira.read(text);
      if (got.problem && !isTrello && from === "Trello") got.problem = Trello.WRONG;
      if (!got.problem) from = isTrello ? "Trello" : "Jira";
    }
  } catch { got = { problem: `That file couldn't be read. Export it from ${from} again and try once more.` }; }
  if (!got.problem && got.tickets.length > MAX_IMPORT)
    got = { problem: `That file has ${got.tickets.length.toLocaleString("en-GB")} tickets, and up to ${MAX_IMPORT.toLocaleString("en-GB")} can be imported at a time. ${from === "Jira" ? "Filter them in Jira and export fewer." : "Archive the cards you don't need in Trello, then export it again."}` };
  if (!$("jdlg").open) return;
  if (got.problem) return say($("jmsg"), got.problem, true);
  job = { ...got, from }; say($("jmsg"), ""); showImport();
};
// Each different value of `field`, with how many tickets have it, most used first. Trello's
// lists stay in their own order.
function tally(field) {
  const n = new Map();
  job.tickets.forEach(t => { if (t[field] && !(t.epic && field === "status")) n.set(t[field], (n.get(t[field]) || 0) + 1); });
  if (field === "status" && job.from === "Trello") return [...n];   // already in the order of its lists
  return [...n].sort((a, b) => b[1] - a[1]);
}
function matchRow(value, n, options, pick) {
  const row = el("label"), name = el("span", null, value), sel = el("select");
  name.append(el("span", "hint", " " + plural(n, "ticket")));
  options.forEach(([v, words]) => sel.add(new Option(words, v)));
  sel.value = pick; sel.dataset.value = value; sel.onchange = paintImport;
  row.append(name, sel);
  return row;
}
// How many epics and sub-tasks there are, for the line that says what was found.
function levelsIn(found) {
  const epics = new Set(found.filter(t => t.epic).map(t => t.key)), subs = found.filter(t => t.under && !epics.has(t.under)).length;
  const words = [epics.size && plural(epics.size, "epic"), subs && plural(subs, "sub-task")].filter(Boolean);
  return words.length ? ", including " + words.join(" and ") : "";
}
function showImport() {
  const { tickets: found, projects, skipped, badDates, from } = job, trello = from === "Trello";
  $("jtitle").textContent = "Import from " + from;
  $("jstatus-name").textContent = trello ? "Where each Trello list goes" : "Where each Jira status goes";
  $("jfound").textContent = `Found ${plural(found.length, "ticket")}${projects.length ? " in " + projects.slice(0, 3).join(", ") + (projects.length > 3 ? ` and ${projects.length - 3} more` : "") : ""}${levelsIn(found)}.`;
  $("jboard").replaceChildren(...(canAddBoard() ? [new Option("A new board", "")] : []), ...importInto().map(b => new Option(b.private ? `${b.name} (private)` : b.name, b.id)));
  $("jname").value = (projects[0] || "From " + from).slice(0, 80);
  $("jstatus").replaceChildren();                         // or choices from an earlier import would be kept
  job.columns = STARTERS; job.order = []; listStatuses();
  const people = tally("person");
  $("jpeople-row").hidden = !people.length; listImported();
  $("jsprint").checked = $("jended").checked = $("jsaid").checked = true;
  const notes = ["A new board only gets the columns its tickets use. You can rename, colour and move them afterwards.", trello ? "Attached files stay in Trello. Each ticket ends with links to its files and its card." : "Attached files stay in Jira, and each ticket ends with links to its own. Sprints stay there too.", "Nobody is emailed about imported tickets."];
  if (job.archived) notes.push(`${plural(job.archived, "archived card")} will be left out.`);
  if (job.templates) notes.push(`${plural(job.templates, "template card")} will be left out.`);
  if (job.shared) notes.push(`${plural(job.shared, "card")} ${job.shared === 1 ? "has" : "have"} more than one person. The first gets the ticket, and its description names the others.`);
  if (job.spareSteps) notes.push(`${plural(job.spareSteps, "checklist step")} won't fit, as a ticket can have up to 50.`);
  if (found.some(t => t.comments.length)) notes.push("Comments keep their writer's name and date. Everyone who can see the board can read them.");
  if (job.missed) notes.push(trello ? `${plural(job.missed, "older comment")} will stay in Trello, as its file only has a board's latest 1,000 changes.` : `${plural(job.missed, "comment")} couldn't be read, so ${job.missed === 1 ? "it" : "they"} will stay in Jira.`);
  const topKeys = new Set(found.filter(t => t.epic).map(t => t.key)), own = topKeys.size, subs = found.filter(t => t.under && !topKeys.has(t.under)).length;
  if (subs) notes.unshift("Sub-tasks go on the board as cards of their own, in the column for their status. Each card says which ticket it's a sub-task of.");
  if (own) notes.unshift("Epics go on the board's Epics tab, not in its columns.");
  const apart = found.filter(t => t.apart).length, alone = found.filter(t => t.alone).length;
  if (alone) notes.unshift(`${plural(alone, "sub-task")} will be ${alone === 1 ? "an ordinary ticket" : "ordinary tickets"}, because this file doesn't say which ticket ${alone === 1 ? "it's" : "they're"} part of. To keep them linked, choose "Export CSV - all fields" in Jira and use that file instead.`);
  if (apart) notes.push(`${plural(apart, "ticket")} ${apart === 1 ? "is" : "are"} part of something that isn't in this file, or is above an epic. ${apart === 1 ? "Its description says" : "Their descriptions say"} what.`);
  if (skipped) notes.push(`${plural(skipped, trello ? "card" : "row")} without a title will be left out.`);
  if (badDates) notes.push(`${plural(badDates, "due date")} couldn't be read, so ${badDates === 1 ? "that ticket" : "those tickets"} won't have one.`);
  $("jnotes").replaceChildren(...notes.map(n => el("li", null, n)));
  $("jstart").hidden = true; $("jcheck").hidden = $("jgo").hidden = false;
  paintImport(); $("jboard").focus(); $("jdlg").scrollTop = 0;
}
// Who each person in the file could be. Only its maker can have tickets on a private board,
// and there's nobody to invite to one.
function listImported() {
  const people = tally("person"), secret = own().some(b => b.id === $("jboard").value);
  $("jpeople").replaceChildren(...people.map(([who, n]) => {
    const same = sameMember(who, people.map(([p]) => p)), fits = members.filter(m => !secret || m === myself());
    return matchRow(who, n, [...(secret ? [] : [[EXPECT, "New person to invite"]]), [KEEP, "Just keep the name"], ...fits.map(m => [m.user_id, listName(m)]), ["", "Leave unassigned"]],
      fits.includes(same) ? same.user_id : secret ? KEEP : EXPECT);
  }));
}
// The team-mate a name in the file belongs to. Someone here as just "Sam" is taken to be "Sam Lee",
// unless there's another Sam it could be.
const EXPECT = "expect";
function sameMember(who, everyone) {
  const low = s => s.trim().toLowerCase(), first = s => low(s).split(" ")[0];
  return members.find(m => low(m.name) === low(who))
    || (everyone.filter(p => first(p) === first(who)).length === 1 && members.filter(m => first(m.name) === first(who)).length === 1
      && members.find(m => low(m.name) === first(who)));
}
// Each Trello list or Jira status, with the columns it could go to: a new one, or the chosen board's. New
// is picked for any that don't match a column, in the order of tally(), while there's room.
const NEW = "new", guessFor = s => job.tickets.find(t => t.status === s).column;
const columnName = s => s.replace(/\s+/g, " ").trim().slice(0, 30).trim();
function listStatuses() {
  const was = $("jstatus").childElementCount ? matched("jstatus") : {}, all = placesWith(job.columns, job.order);
  let room = MOST_COLUMNS - job.columns.length;
  $("jstatus").replaceChildren(...tally("status").map(([s, n]) => {
    const same = all.find(p => p.name.toLowerCase() === columnName(s).toLowerCase());
    const options = [...(same ? [] : [[NEW, "New column"]]), ...all.map(p => [p.id, p.name]), ["", "Leave out"]];
    const kept = was[s] != null && options.some(([v]) => v === was[s]) ? was[s] : null;
    const pick = same ? same.id : kept != null ? kept : room > 0 ? NEW : bestFor(all, guessFor(s)).id;
    if (pick === NEW) room--;
    return matchRow(s, n, options, pick);
  }));
}
// What a new column counts as comes from its name, and what Jira says about it.
const newColumns = (list = importList()) => new Map(list.filter(t => t.column === NEW).map(t => [columnName(t.status).toLowerCase(), { name: columnName(t.status), ...starterFor(t.status) }]));
const starterFor = s => { const { status, colour } = STARTERS.find(c => c.status === guessFor(s)) || STARTERS[0]; return { status, colour }; };
const todoColumn = () => (bestFor(placesWith(job.columns, job.order), "todo") || {}).id;    // where tickets not in a sprint would go
const matched = id => Object.fromEntries([...$(id).querySelectorAll("select")].map(s => [s.dataset.value, s.value]));
// Trello cards can be marked complete in any list, but here a ticket is finished if its column
// is. Those go to the first list that's going to a finished column, or the board's own one.
const endsIn = (s, to) => to[s] === NEW ? starterFor(s).status === "done" : (job.columns.find(c => c.id === to[s]) || {}).status === "done";
const completeIn = to => job.tickets.filter(t => t.finished && to[t.status] && !endsIn(t.status, to));
// The tickets being brought in, with the column each goes to.
function importList() {
  const to = matched("jstatus"), todo = todoColumn(), early = new Set($("jended").checked ? completeIn(to) : []);
  const ended = early.size && Object.keys(to).find(s => endsIn(s, to));
  // An epic isn't in a column: it's finished if its status is. One that only epics have isn't on the list, so Jira's word is taken for it.
  const over = t => to[t.status] ? endsIn(t.status, to) : t.column === "done";
  return job.tickets.filter(t => t.epic ? to[t.status] !== "" : to[t.status]).map(t => t.epic ? { ...t, column: "epic", over: over(t) } : early.has(t)
    ? { ...t, moved: true, status: ended || t.status, column: ended ? to[ended] : bestFor(placesWith(job.columns, job.order), "done").id }
    : ({ ...t, column: to[t.status] === todo && t.sprint === false && $("jsprint").checked ? "backlog" : to[t.status] }));
}
function paintImport() {
  const to = matched("jstatus"), todo = todoColumn(), waiting = job.tickets.filter(t => !t.epic && t.sprint === false && to[t.status] === todo).length, complete = completeIn(to).length, n = importList().length;
  $("jname-row").hidden = !!$("jboard").value; $("jname").required = !$("jboard").value;
  // Jira shows work that isn't in a sprint in its backlog. A file with no sprints at all says nothing.
  $("jsprint-row").hidden = !waiting || !job.tickets.some(t => t.sprint);
  if ($("jsprint-row").hidden) $("jsprint").checked = false;
  $("jsprint-text").textContent = `Put ${plural(waiting, "To do ticket")} that ${waiting === 1 ? "isn't" : "aren't"} in a sprint in the backlog`;
  $("jended-row").hidden = !complete;
  $("jended-text").textContent = `Put ${plural(complete, "card")} marked complete in a finished column`;
  const said = importList().reduce((n, t) => n + t.comments.length, 0);
  $("jsaid-row").hidden = !said; $("jsaid-text").textContent = `Bring ${plural(said, "comment")}`;
  const over = newColumns().size + job.columns.length - MOST_COLUMNS;
  say($("jmsg"), over > 0 ? `A board can have up to ${MOST_COLUMNS} columns. Choose a column that's already there for ${over} more of these.` : "", true);
  $("jgo").textContent = n ? `Import ${plural(n, "ticket")}` : "Import"; $("jgo").disabled = !n || over > 0 || importing;
}
$("jboard").onchange = async () => {
  const id = $("jboard").value, now = job; listImported(); paintImport();
  const { data, order, error } = id ? await columnsOn(id) : { data: STARTERS, order: [] };
  if (job !== now || $("jboard").value !== id || error) return;
  job.columns = data; job.order = order; listStatuses(); paintImport();
};
// The Jira key, or the address of the Trello card, goes at the end of the description, which
// is how a second import knows what's already here.
const FROM = { Trello: /^From Trello: (\S+)$/m, Jira: /^From Jira: (\S+)$/m };
// Files aren't copied. They're listed by name above that, each a link to where it is.
const ATTACHED = /^Attached in (?:Trello|Jira):\n(?:- .*(?:\n|$))+/m;
function fileLine({ name, url }) {
  const address = webAddress(url), words = (name.length > 100 ? name.slice(0, 99) + "…" : name).replace(/\[/g, "(").replace(/\]/g, ")");
  // A name that's an address could say one place and go to another, so the real one is shown.
  return "- " + (!address ? words || "A file" : !words || /https?:\/\/|www\./i.test(words) ? address : `[${words}](${address})`);
}
// As many as fit, then how many more there are.
function fileList(files, room) {
  const head = `Attached in ${job.from}:`, lines = files.map(fileLine), all = [head, ...lines].join("\n");
  if (all.length <= room) return all;
  const fit = []; let used = head.length + 20;
  lines.forEach(l => { if (used + l.length + 1 <= room) { fit.push(l); used += l.length + 1; } });
  const over = lines.length - fit.length;
  return [head, ...fit, fit.length ? `- and ${over} more` : `- ${plural(over, "file")}`].join("\n");
}
// `near` has the keys of the tickets here and on their way, to see whether the one above is there.
function importRow(t, who, tags, near) {
  const end = t.key ? `From ${job.from}: ${t.key}` : "", others = t.others || [];
  const top = [t.title.length > 140 && t.title, t.parent && !near.has(t.under) && "Part of: " + t.parent, others.length && "Also for: " + others.join(", ")].filter(Boolean).join("\n\n").slice(0, 1000);
  const body = [top, t.description].filter(Boolean).join("\n\n"), files = t.files || [];
  const most = 4000 - (end ? end.length + 2 : 0), room = most - (files.length ? 50 : 0);   // the words come first, with space to say there are files
  const pick = who[t.person] || "", said = body.length > room ? body.slice(0, room - 1) + "…" : body;
  return {
    title: t.title.length > 140 ? t.title.slice(0, 139) + "…" : t.title,
    description: [said, files.length && fileList(files, most - (said ? said.length + 2 : 0)), end].filter(Boolean).join("\n\n"),
    ...t.place, priority: t.priority, due_date: t.due,
    assignee: pick === KEEP || pick === EXPECT ? t.person : "", assignee_id: pick && pick !== KEEP && pick !== EXPECT ? pick : null,
    label_ids: t.labels.map(l => tags.get(l.toLowerCase())).filter(Boolean).slice(0, 5),
    ...(t.steps && t.steps.length ? { steps: t.steps } : {}), ...(t.epic && { epic: true, colour: t.colour }),
  };
}
// Labels the tickets need, by name in lower case. A board can have 20, so the most used go first.
async function importLabels(id, list) {
  const { data, error } = await labelsOn(id);
  if (error) throw error;
  const tags = new Map(data.map(l => [l.name.toLowerCase(), l.id])), wanted = new Map();
  list.forEach(t => t.labels.forEach(l => { const k = l.toLowerCase(), w = wanted.get(k) || { name: l, n: 0 }; w.n++; wanted.set(k, w); }));
  const fresh = [...wanted].filter(([k]) => !tags.has(k)).sort((a, b) => b[1].n - a[1].n);
  const room = Math.max(0, 20 - data.length);
  for (const [k, { name }] of fresh.slice(0, room)) {
    const { data: made, error: bad } = await sb.from("labels").insert({ board_id: id, name, colour: job.colours && job.colours.get(k) || COLOURS[tags.size % COLOURS.length] }).select().single();
    if (bad) throw bad;
    tags.set(k, made.id);
  }
  return { tags, left: Math.max(0, fresh.length - room) };
}
// Makes the columns that `todo`, the tickets not here yet, need, and gives each ticket its place.
// One with the same name is used again.
async function importColumns(id, list, todo) {
  const { data, error } = await columnsOn(id), fresh = job.columns === STARTERS;   // a new board, made just now
  if (error) throw error;
  for (const [name, col] of newColumns(todo)) {
    if (data.some(c => c.name.toLowerCase() === name)) continue;
    const { data: made, error: bad } = await sb.from("board_columns").insert({ board_id: id, ...col }).select().single();
    if (bad) throw bad;
    data.push(made);
  }
  list.forEach(t => {
    if (t.epic) { t.place = { status: t.over ? "done" : "todo" }; return; }
    const own = data.find(c => t.column === NEW ? c.name.toLowerCase() === columnName(t.status).toLowerCase() : c.id === t.column || (fresh && c.status === t.column));
    t.place = own ? { status: own.status, column_id: own.id } : { status: t.column };
  });
}
// A new board starts with the usual columns. Once its tickets are in, the ones none of them
// use are taken away, so it matches the file. There's always one finished column and one that
// isn't, and To do stays if anything is in the backlog, as that's where it goes next.
async function dropUnused(id) {
  const [{ data: all, error }, rows] = await Promise.all([columnsOn(id), allRows(() => sb.from("tickets").select("id,column_id").eq("board_id", id).order("id", { ascending: true }))]);
  if (error || rows.error) return;                       // spare columns do no harm
  const used = new Set(rows.data.map(t => t.column_id)), ended = c => c.status === "done";
  if (used.has(null)) used.add((all.find(c => c.name === STARTERS[0].name) || {}).id);
  let left = all;
  for (const { name } of [...STARTERS].reverse()) {
    const c = left.find(x => x.name === name);
    if (!c || used.has(c.id) || !left.some(x => x !== c && ended(x) === ended(c))) continue;
    if ((await sb.from("board_columns").delete().eq("id", c.id)).error) return;
    left = left.filter(x => x !== c);
  }
}
// Puts a new board's columns in the order of the Trello lists they came from.
async function orderLikeLists(id, list) {
  const { data, order, error } = await columnsOn(id);
  if (error) return;                                      // the order can be changed by hand
  const at = c => Math.min(MAX_IMPORT, ...list.filter(t => !t.moved && t.place && t.place.column_id === c.id).map(t => t.at));
  await sb.from("boards").update({ column_order: placesWith(data, order).slice(1).sort((a, b) => at(a) - at(b)).map(c => c.id) }).eq("id", id);
}
// Tickets are sent 100 at a time, or fewer if they have long checklists, as each step takes the database a moment.
function batches(list) {
  const out = []; let steps = Infinity;
  list.forEach(t => {
    const n = (t.steps || []).length;
    if (steps + n > 250 || out[out.length - 1].length === 100) { out.push([]); steps = 0; }
    out[out.length - 1].push(t); steps += n;
  });
  return out;
}
// Links tickets to their epic or parent once they're all in, and makes epics of any that came as
// ordinary tickets before there were any. Ones already in something are left where they are.
// Returns how many that were here already are now linked.
async function importLinks(id, list, here) {
  if (!list.some(t => t.under || t.epic)) return 0;
  const { data, error } = await allRows(() => sb.from("tickets").select("id,num,description,epic,parent_id").eq("board_id", id).order("num", { ascending: true }));
  if (error) throw error;
  const at = new Map(data.map(t => [(FROM[job.from].exec(t.description) || [])[1], t])), todo = t => t.key && at.has(t.key) && !at.get(t.key).parent_id && !at.get(t.key).epic;
  const epics = list.filter(t => t.epic && todo(t)).map(t => ({ ticket: at.get(t.key).id, epic: true, colour: t.colour }));
  const parts = list.filter(t => t.under && at.has(t.under) && todo(t)), count = { before: 0 };
  const send = async (items, old) => {
    for (let i = 0; i < items.length; i += 200) {
      const { data: n, error: bad } = await sb.rpc("link_tickets", { to_board: id, items: items.slice(i, i + 200) });
      if (bad) throw bad;
      if (old) count.before += n;
    }
  };
  const links = some => some.map(t => ({ ticket: at.get(t.key).id, parent: at.get(t.under).id }));
  say($("jmsg"), "Linking tickets…");
  await send(epics, true); await send(links(parts.filter(t => !here.has(t.key)))); await send(links(parts.filter(t => here.has(t.key))), true);
  return count.before;
}
// Adds the comments to their tickets, which are found by their key, so ones imported before
// get any they're missing. The database skips those already there. Returns how many were new.
const MOST_SAID = 2000;
async function importComments(id, list) {
  const said = list.filter(t => t.comments.length);
  if (!said.length || !$("jsaid").checked) return 0;
  const { data, error } = await allRows(() => sb.from("tickets").select("id,num,description").eq("board_id", id).order("num", { ascending: true }));
  if (error) throw error;
  const at = new Map(data.map(t => [(FROM[job.from].exec(t.description) || [])[1], t.id]));
  const items = said.filter(t => at.has(t.key)).flatMap(t => t.comments.flatMap(c => pieces(c.body).map((body, i) =>
    ({ ticket: at.get(t.key), id: i ? `${c.id}/${i + 1}` : c.id, by: c.by, at: new Date(Date.parse(c.at) + i).toISOString(), body }))));
  let added = 0;
  for (let i = 0; i < items.length; i += 200) {
    say($("jmsg"), `Adding comments: ${i} of ${items.length}…`);
    const { data: n, error: bad } = await sb.rpc("import_comments", { to_board: id, come_from: job.from, items: items.slice(i, i + 200) });
    if (bad) throw bad;
    added += n;
  }
  return added;
}
// A comment too long for one here is split at the end of a line or word.
function pieces(text) {
  const out = [];
  for (let rest = text.trim(); rest; ) {
    let end = rest.length;
    if (end > MOST_SAID) {
      const room = rest.slice(0, MOST_SAID), gap = Math.max(room.lastIndexOf("\n"), MOST_SAID / 2 > room.lastIndexOf("\n") ? room.lastIndexOf(" ") : -1);
      end = gap > 0 ? gap : MOST_SAID - (/[\uD800-\uDBFF]$/.test(room) ? 1 : 0);
    }
    out.push(rest.slice(0, end).trim()); rest = rest.slice(end).trim();
  }
  return out;
}
$("jform").onsubmit = async e => {
  e.preventDefault();
  if (!job || importing) return;
  const list = importList(), who = matched("jpeople"), name = $("jname").value.trim();
  if (!list.length) return;
  if (!$("jboard").value && !name) { $("jname").value = ""; $("jname").reportValidity(); return; }
  importing = true;
  const fields = [...$("jform").elements], were = fields.map(f => f.disabled);
  fields.forEach(f => { f.disabled = true; });
  let id = $("jboard").value, added = 0, had = 0, left = 0, invitees = 0, told = 0, linked = 0;
  list.filter(t => t.epic).forEach((t, i) => { t.colour = EPIC_COLOURS[i % EPIC_COLOURS.length]; });
  say($("jmsg"), "Getting ready…");
  const err = await attempt("import", async () => {
    if (!id) {
      const { data, error } = await sb.from("boards").insert({ name }).select().single();
      if (error) throw error;
      id = data.id; job.made = data;
    }
    const old = await allRows(() => sb.from("tickets").select("id,num,description").eq("board_id", id).order("num", { ascending: true }));
    if (old.error) throw old.error;
    const here = new Set(old.data.map(t => (FROM[job.from].exec(t.description) || [])[1]).filter(Boolean));
    const todo = list.filter(t => !t.key || !here.has(t.key)); had = list.length - todo.length;
    await importColumns(id, list, todo);
    const { tags, left: over } = await importLabels(id, todo); left = over;
    const names = [...new Set(todo.map(t => t.person))].filter(p => who[p] === EXPECT);
    if (names.length) {
      const { error } = await sb.rpc("expect_people", { names });
      if (error) throw error;
      invitees = names.length;
    }
    const near = new Set([...here, ...todo.map(t => t.key)].filter(Boolean));
    for (const some of batches(todo)) {
      say($("jmsg"), `Adding tickets: ${added} of ${todo.length}…`);
      const { error } = await sb.rpc("import_tickets", { to_board: id, items: some.map(t => importRow(t, who, tags, near)) });
      if (error) throw error;
      added += some.length;
    }
    if (job.made && id === job.made.id) { await dropUnused(id); if (job.from === "Trello") await orderLikeLists(id, list); }
    linked = await importLinks(id, list, here);
    told = await importComments(id, list);
  });
  importing = false; fields.forEach((f, i) => { f.disabled = were[i]; });
  if (err) {
    // The board may have been made already, so trying again uses it.
    if (job.made && id === job.made.id && !$("jboard").value) { $("jboard").add(new Option(job.made.name, id)); $("jboard").value = id; }
    paintImport();
    say($("jmsg"), whyNot(err).replace("That change wasn't saved", "The import didn't finish") + (added ? ` ${plural(added, "ticket")} ${added === 1 ? "was" : "were"} added. Importing again adds the rest${list.every(t => t.key) ? "" : `, except that tickets without a ${job.from === "Jira" ? "Jira key" : "link to Trello"} would be added twice`}.` : ""), true);
    return;
  }
  const got = [added && plural(added, "ticket"), told && plural(told, "comment")].filter(Boolean).join(" and ");
  carryNote = `${got ? `${got} imported from ${job.from}.` : linked ? "" : "Nothing new to import."}`
    + (linked ? ` ${plural(linked, "ticket")} already here ${linked === 1 ? "was" : "were"} linked up as epics and sub-tasks.` : "")
    + (had ? ` ${plural(had, "ticket")} ${had === 1 ? "was" : "were"} already on this board.` : "")
    + (left ? ` ${plural(left, "label")} didn't fit, as a board can have up to 20.` : "")
    + (invitees ? (access.is_owner ? ` Invite the people from ${job.from} in Account, under Team.` : ` The team's owner can invite the people from ${job.from}.`) : "");
  carryNote = carryNote.trim(); $("jdlg").close(); job = null;
  location.hash = "#/b/" + id;
};

// ------------------------------------------------------------ ticket dialog
// Boxes grow with what's in them, so nothing scrolls inside the ticket.
const fit = n => { const at = $("dlg").scrollTop; n.style.height = "auto"; n.style.height = n.scrollHeight + 2 + "px"; $("dlg").scrollTop = at; };
const fitAll = () => { if ($("dlg").open) fit($("title")); };
$("title").oninput = () => fit($("title"));
window.addEventListener("resize", fitAll);
$("title").onkeydown = e => { if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); $("form").requestSubmit($("save")); } };

// `into` is the column a new ticket goes in, if one was chosen, `due` the day, `under` the
// epic it's for, and `epic` makes it one itself.
let making = false;                    // the open window is for an epic
function openEditor(t, into, due, { under = "", epic = false } = {}) {
  editing = t ? t.id : null; making = t ? !!t.epic : epic;
  countKin();
  $("dlg").classList.toggle("fresh", !t);   // a new ticket is a plain form in one column
  const kind = making ? "epic" : "ticket";
  $("dlg").setAttribute("aria-label", t ? (making ? "Epic " : "Ticket ") + key(t) : "New " + kind);
  $("dhead").textContent = t ? (making ? "Epic " : "") + key(t) : "New " + kind; $("save").textContent = "Save " + kind;
  $("title").value = t ? t.title : ""; $("desc").value = t ? t.description || "" : "";
  const at = t ? placeOf(t) : making ? "epic-open" : into || (planning ? "backlog" : placeAt("").id);
  $("status").replaceChildren(...(making ? EPIC_PLACES : places()).map(p => new Option(p.name, p.id)));
  $("status").value = at;
  $("title").readOnly = !canWrite(); $("desc").contentEditable = canWrite(); $("desc").setAttribute("aria-readonly", !canWrite()); $("dbar").hidden = !canWrite();
  ["status", "assignee", "priority", "due", "starts", "tepic", "tcolour"].forEach(id => { $(id).disabled = !canWrite(); });
  $("priority").value = t ? priOf(t) : "Medium";
  listAssignees(t);
  $("due").value = (t ? t.due_date : due) || ""; $("starts").value = t && t.start_date || "";
  $("tcolour").value = t && COLOURS.includes(t.colour) ? t.colour : EPIC_COLOURS[tickets.filter(x => x.epic).length % COLOURS.length]; $("tcolour-row").hidden = !making;
  showAbove(t, under);
  $("tmailed").hidden = !t || !t.emailed_by; $("tmailed").textContent = t && t.emailed_by ? `Emailed by ${t.emailed_by}` : "";
  $("tlabels").open = false; showTicketLabels(t ? t.label_ids || [] : []);
  $("comments").hidden = !t; $("cform").hidden = !canWrite();
  $("clist").replaceChildren(); stopFixing(); $("cform").classList.remove("used"); say($("cmsg"), "");
  $("history").hidden = !t; $("history").open = false; $("hlist").replaceChildren(); say($("hmsg"), "");
  reacting = null; if (t) loadComments();
  $("follow").hidden = true; if (t) loadFollow();
  $("checklist").hidden = !t || !t.steps; showAddStep(false);
  steps = []; stepOpen = null; paintSteps(); $("stext").value = ""; say($("smsg"), "");
  if (t) loadSteps();
  $("parts").hidden = !t || !making && !partsOf(t).n; $("ptext").value = ""; showAddPart(false); paintParts(); say($("partmsg"), "");
  $("files").hidden = !t; $("fadd").hidden = !canWrite();
  $("flist").replaceChildren(); $("flist").dataset.shown = ""; say($("fmsg"), "");
  if (t) loadFiles();
  $("ticket-dots").hidden = !t;
  $("save").disabled = !canWrite();
  // The heading takes focus (autofocus in the HTML), so opening a ticket doesn't start
  // editing its title. A new ticket goes straight to the title.
  say($("tmsg"), "");
  $("dlg").showModal(); $("dlg").scrollTop = 0; fitAll();
  if (!t) $("title").focus();
  opened = formNow(); paintTicket();
}
// The dot and face beside the status and person, and Save, which stays away until
// something in the form has changed.
function paintTicket() {
  const who = members.find(p => p.user_id === $("assignee").value);
  $("sdot").className = flagTint(placeAt($("status").value));
  $("aface").replaceChildren(...(who ? [avatar(who)] : []));
  const epic = byId.get($("tepic").value); $("edot").className = epic ? flagTint(epic) : ""; $("edot").hidden = !epic;
  $("cdot").className = flagTint({ colour: $("tcolour").value });
  $("tfoot").hidden = !!editing && formNow() === opened && $("tmsg").hidden;
}
["input", "change"].forEach(what => $("dlg").addEventListener(what, paintTicket));
$("new").onclick = () => openEditor(null, "", "", { epic: grouped });
// What's in the form, to tell whether anything has been changed.
let opened = "";
const formNow = () => JSON.stringify([$("title").value, $("desc").value, $("status").value, $("priority").value, $("assignee").value, $("due").value, pickedLabels(), $("tepic").value, $("tcolour").value, $("starts").value]);   // part-off counts along these
const unsaved = () => $("dlg").open && (formNow() !== opened || commentWaiting() || !!typed("stext") || !!stepWords() || !!typed("ptext"));
function leaveTicket() {
  if (saving) return;                  // it closes by itself once it's saved
  if (unsaved()) { if (!$("sure").open) $("sure").showModal(); } else $("dlg").close();
}
$("cancel").onclick = $("tclose").onclick = leaveTicket;
$("sure-stay").onclick = () => $("sure").close();
$("sure-go").onclick = () => { $("sure").close(); $("dlg").close(); };
// Browsers let a second Escape close a dialog whatever the page says, so catch the
// key itself. An open menu closes first, and `cancel` is the phone's back gesture.
$("dlg").addEventListener("keydown", e => {
  if (e.key !== "Escape" || e.isComposing) return;
  e.preventDefault();
  // Safari would close the menu and try to close the ticket too.
  if ($("ticket-menu").matches(":popover-open")) $("ticket-menu").hidePopover(); else leaveTicket();
});
$("dlg").addEventListener("cancel", e => { if (e.target === $("dlg")) { e.preventDefault(); leaveTicket(); } });
$("search").oninput = $("filter").onchange = $("lfilter").onchange = $("pfilter").onchange = $("efilter").onchange = render;
dotMenu("ticket-menu", "ticket-dots", () => {
  const done = placeAt($("status").value).status === "done";
  const t = byId.get(editing), n = t ? partsOf(t).n : 0, kind = making ? "epic" : "ticket";
  $("list-add").hidden = !$("checklist").hidden || !canWrite();
  const col = t && !t.epic && statusOf(t) !== "backlog" && canWrite() ? inColumn(placeOf(t)) : [];
  $("to-top").hidden = col.length < 2 || col[0] === t; $("to-end").hidden = col.length < 2 || col[col.length - 1] === t;
  $("part-add").hidden = !$("parts").hidden || !canWrite() || isSub(t); $("part-off").hidden = !canWrite() || !isSub(t);
  $("copy-one").textContent = "Duplicate " + kind; $("archive-one").textContent = "Archive " + kind;
  $("archive-why").textContent = `Set the status to ${making ? "Finished" : "Done"} to archive it.`;
  $("copy-one").disabled = !canWrite() || unsaved(); $("copy-why").hidden = !canWrite() || !unsaved();
  $("archive-one").disabled = !done || !canWrite();
  $("archive-why").hidden = done;
  $("del").textContent = "Delete " + kind; $("del").disabled = !canWrite() && !access.is_owner;
  twoStep($("del"), `Confirm: delete ${kind}` + (n ? ` and keep its ${partWord(t, n)}` : ""), deleteTicket);
});
$("dlg").addEventListener("close", () => $("ticket-menu").hidePopover());
function deleteTicket() {
  const id = editing; $("dlg").close();
  tickets = tickets.filter(t => t.id !== id); tickets.forEach(t => { if (t.parent_id === id) t.parent_id = null; }); render();
  serial(id, async () => { const { error } = await sb.from("tickets").delete().eq("id", id); if (error) throw error; clearStrays(); });
}
// The database makes the copy, so its checklist comes too. Then the copy opens.
$("copy-one").onclick = async () => {
  const from = editing, boardId = board.id; $("ticket-menu").hidePopover();
  if (!from || saving) return;
  say($("tmsg"), "Duplicating…"); paintTicket();
  let made;
  const err = await attempt("new", async () => {
    const { data, error } = await sb.rpc("duplicate_ticket", { ticket: from }); if (error) throw error;
    const got = await ticketsOn(boardId).eq("id", data); if (got.error) throw got.error;
    made = got.data[0];
  });
  if (!board || board.id !== boardId) return;
  const still = $("dlg").open && editing === from;
  if (err || !made) { const why = whyNot(err); if (still) { say($("tmsg"), why.replace("That change wasn't saved", "The ticket wasn't duplicated"), true); paintTicket(); } else note(why, { bad: true }); return; }
  if (!tickets.some(t => t.id === made.id)) tickets.push(made);
  render(); tellSlack();
  if (!still) return;
  if (unsaved()) { say($("tmsg"), `${key(made)} is the copy. This is still ${$("dhead").textContent}.`); return paintTicket(); }
  $("dlg").close(); openEditor(made);
};
// Archiving saves the ticket first, so nothing just typed is lost.
let archiving = false;
$("archive-one").onclick = () => {
  $("ticket-menu").hidePopover();
  if (!$("form").reportValidity()) return;
  archiving = true; $("form").requestSubmit($("save"));
};
$("form").onsubmit = async e => {
  e.preventDefault();
  const archive = archiving; archiving = false;
  if (saving) return;
  const title = $("title").value.replace(/\s+/g, " ").trim();
  if (!title) { $("title").value = ""; $("title").reportValidity(); return; }
  if (!canWrite() || !board) return;
  saving = true; $("save").disabled = true; say($("tmsg"), "Saving…"); paintTicket();
  let problem = "";
  try { problem = await saveTicket(title, archive); }
  catch (err) { problem = whyNot(err); }
  saving = false; $("save").disabled = !canWrite();
  say($("tmsg"), problem, true);
  paintTicket();
};
// Saves what's in the form, then closes it. The form stays open with everything in
// it until the database has the change. Returns what went wrong, if anything.
let saving = false;
async function saveTicket(title, archive) {
  const id = editing, boardId = board.id;
  if (typed("desc").length > 4000) return "The description is too long. It can be up to 4,000 characters, and formatting uses a few.";
  if ($("starts").value && $("due").value && $("starts").value > $("due").value) return "The start date is after the due date. Change one of them.";
  // A comment that was typed but not added yet is saved too.
  if (id && commentWaiting() && !await addComment()) return "The ticket wasn't saved, because your comment couldn't be.";
  // So is a checklist step.
  if (id && (typed("stext") && !await addStep() || stepWords() && !await saveStep())) return "The ticket wasn't saved, because your checklist couldn't be.";
  // And a sub-task.
  if (id && typed("ptext") && !await addPart()) return making ? "The epic wasn't saved, because the new ticket couldn't be added." : "The ticket wasn't saved, because its new sub-task couldn't be added.";
  const at = placeAt($("status").value);
  const data = { title, description: $("desc").value.trim(), ...goingTo(at), priority: $("priority").value, start_date: $("starts").value || null, due_date: $("due").value || null, label_ids: pickedLabels(),
    ...(making ? { colour: $("tcolour").value } : { parent_id: $("tepic").value || null }) };
  const who = $("assignee").value, given = who && who !== KEEP && who !== session.user.id;
  if (who !== KEEP) Object.assign(data, who ? { assignee_id: who } : { assignee_id: null, assignee: "" });
  const here = () => board && board.id === boardId, close = () => { if ($("dlg").open && editing === id) $("dlg").close(); };
  if (!id) {
    const filled = Object.fromEntries(Object.entries(data).filter(([, v]) => v !== null));
    let row;
    const err = await attempt("new", async () => {
      const { data, error } = await sb.from("tickets").insert({ ...filled, ...(making && { epic: true }), board_id: boardId }).select().single();
      if (error) throw error;
      row = data;
    });
    if (err) return whyNot(err);
    close();
    if (here() && !tickets.some(t => t.id === row.id)) { tickets.push(row); render(); }
    if (given) sendEmails(); else tellSlack();
    return "";
  }
  const t = tickets.find(x => x.id === id), gone = "This ticket has been deleted, or you can't change it any more. Copy anything you want to keep.";
  if (!t) return gone;
  // Only send what changed, so a team-mate's edit to another field isn't undone.
  const changed = Object.fromEntries(Object.entries(data).filter(([k, v]) => k === "label_ids" ? v.join() !== (t.label_ids || []).join()
    : v !== (k === "status" ? statusOf(t) : t[k] || (v === null ? null : ""))));
  if (archive && at.status === "done") changed.archived = true;
  const finished = at.status === "done" && statusOf(t) !== "done";
  if (!Object.keys(changed).length) { close(); return ""; }
  let found = true;
  const err = await attempt(id, async () => {
    const { data, error } = await sb.from("tickets").update(changed).eq("id", id).select("id");
    if (error) throw error;
    found = data.length > 0;
  });
  if (err) return whyNot(err);
  if (!found) return gone;
  close();
  if (given && changed.assignee_id) sendEmails();
  else if (finished) sendSoon();
  else if (changed.assignee_id) tellSlack();
  if (!here()) return "";
  Object.assign(tickets.find(x => x.id === id) || t, changed, { status: at.status }, "column_id" in changed && justMoved());
  countKin();
  if (finished && stillOpen(t)) note(key(t) + " is finished" + stillOpen(t));
  if (changed.archived) {
    tuck(x => x.id === id); board.archived = (board.archived || 0) + 1;
    note(key(t) + " archived.", { undo: () => undoArchive(boardId, 1, ["id", id]) });
  }
  render();
  return "";
}

// --------------------------------------------------------------- following
// Being emailed about a ticket that isn't yours. Whoever it's for and whoever made it hear
// about it anyway, and nobody else can see a private board, so they aren't asked.
let following = false;
const canFollow = t => !!t && members.length > 1 && !!board && !board.private && t.assignee_id !== session.user.id && t.created_by !== session.user.id;
async function loadFollow() {
  const id = editing, t = tickets.find(x => x.id === id);
  if (!canFollow(t)) { $("follow").hidden = true; return; }
  const { data, error } = await sb.from("ticket_followers").select("ticket_id").eq("ticket_id", id).eq("user_id", session.user.id);
  if (!onTicket(id)) return;
  if (error) return offline(error);
  following = data.length > 0; paintFollow();
}
function paintFollow() {
  $("follow").hidden = false; $("follow").textContent = following ? "Following" : "Follow"; $("follow").setAttribute("aria-pressed", following);
  $("follow").title = following ? "Stop emails about this ticket" : "Get an email when someone comments on this or finishes it";
}
$("follow").onclick = async () => {
  const id = editing, want = !following, t = tickets.find(x => x.id === id), rows = sb.from("ticket_followers");
  $("follow").disabled = true;
  const { error } = want ? await rows.insert({ ticket_id: id }) : await rows.delete().eq("ticket_id", id).eq("user_id", session.user.id);
  $("follow").disabled = false;
  if (error && error.code !== "23505") return note(whyNot(error), { bad: true });   // that one means they already do
  if (onTicket(id)) { following = want; paintFollow(); $("follow").focus(); }
  const off = (myself() || {}).email_me === false;
  note(!want ? `You've stopped following ${key(t)}` : off ? `You're following ${key(t)}, but emails about tickets are turned off in your profile.` : `You'll get an email when someone comments on ${key(t)} or finishes it`);
};

// --------------------------------------------------------------- reactions
// The emojis are checked by the database too (comment_reactions): change both together.
const REACTIONS = [["👍", "Thumbs up"], ["❤️", "Heart"], ["🎉", "Party"], ["😂", "Laughing"], ["👀", "Looking"], ["✅", "Tick"]];
let reacting = null;                   // the comment whose choices are showing
function reactionsOn(c) {
  const box = el("div", "reacts"), all = c.comment_reactions || [], open = reacting === c.id;
  REACTIONS.forEach(([emoji, word]) => {
    const who = all.filter(r => r.emoji === emoji).map(r => r.user_id), on = who.includes(session.user.id);
    if (!who.length && !open) return;
    const names = who.map(id => (members.find(m => m.user_id === id) || { name: "Someone" }).name).join(", "), b = el("button", "react"), face = el("span", null, emoji);
    b.type = "button"; b.dataset.emoji = emoji; b.setAttribute("aria-pressed", on); b.disabled = !canWrite(); b.title = names ? `${word}: ${names}` : word;
    face.setAttribute("aria-hidden", "true"); b.append(face); if (who.length) { const n = el("span", null, String(who.length)); n.setAttribute("aria-hidden", "true"); b.append(n); }
    b.append(el("span", "sr", b.title)); b.onclick = () => react(c, emoji, !on); box.append(b);
  });
  if (canWrite()) {
    const more = el("button", "react choose", open ? "Close" : "React"); more.type = "button"; more.setAttribute("aria-expanded", open); more.append(el("span", "sr", open ? " reactions" : " to this comment"));
    more.onclick = () => {
      const other = !open && document.querySelector("#clist .choose[aria-expanded=true]"); if (other) other.click();
      reacting = open ? null : c.id;
      const now = reactionsOn(c); box.replaceWith(now); now.querySelector(open ? ".choose" : ".react").focus();
    };
    box.append(more);
  }
  return box;
}
async function react(c, emoji, on) {
  const id = editing, rows = sb.from("comment_reactions");
  reacting = null;
  const { error } = on ? await rows.insert({ comment_id: c.id, emoji }) : await rows.delete().eq("comment_id", c.id).eq("user_id", session.user.id).eq("emoji", emoji);
  if (!onTicket(id)) return;
  const bad = error && error.code !== "23505";   // that one means it's there already
  say($("cmsg"), bad ? "Your reaction wasn't saved. " + (offline(error) ? "Check your connection and try again." : "Please try again.") : "", true);
  $("clist").dataset.shown = "";                 // so it's drawn again even if nothing changed
  await loadComments();
  const li = $("clist").querySelector(`li[data-id="${c.id}"]`), to = li && (li.querySelector(`[data-emoji="${emoji}"]`) || li.querySelector(".choose"));
  if (to) to.focus();
}

// ----------------------------------------------------------------- comments
async function loadComments() {
  const id = editing;
  const { data, error } = await allRows(() => sb.from("ticket_comments").select("id,author_id,author_name,body,created_at,mentions,edited_at,source,comment_reactions(user_id,emoji,created_at)")
    .eq("ticket_id", id).order("created_at", { ascending: true }).order("id", { ascending: true }));
  if (editing !== id || !$("dlg").open) return;
  if (error) { offline(error); return say($("cmsg"), "The comments couldn't be loaded.", true); }
  data.forEach(c => (c.comment_reactions ||= []).sort((a, b) => a.created_at.localeCompare(b.created_at) || a.user_id.localeCompare(b.user_id)));
  const shown = JSON.stringify(data);
  if ($("clist").dataset.shown === id + shown && $("clist").children.length === data.length) return;
  $("clist").dataset.shown = id + shown;
  $("clist").replaceChildren(...data.map(c => {
    const p = members.find(m => m.user_id === c.author_id), name = p ? p.name : c.author_name || "Someone who left";
    const li = el("li"), said = el("div", "said"), top = el("div"); li.dataset.id = c.id;
    top.append(el("strong", "by", name), " ", el("span", "hint", ago(c.created_at) + (c.edited_at ? ", edited" : "") + (c.source ? ", from " + c.source : "")));
    if (fixing && fixing.id === c.id) li.className = "fixing";
    said.append(top, ...formatted(c.body, members.filter(m => (c.mentions || []).includes(m.user_id))), reactionsOn(c));
    li.append(avatar(p || { name, colour: "grey" }), said);
    if (c.author_id === session.user.id && canWrite()) {
      const b = el("button", "", "Edit"); b.type = "button"; b.append(el("span", "sr", " your comment"));
      b.onclick = () => fixComment(c); li.append(b);
    }
    if (c.author_id === session.user.id || access.is_owner) {
      const b = el("button", "danger", "Delete"); b.type = "button"; b.append(el("span", "sr", " comment by " + name));
      twoStep(b, "Confirm delete", async () => {
        const { error } = await sb.from("ticket_comments").delete().eq("id", c.id);
        if (!error && fixing && fixing.id === c.id) stopFixing();
        if (error) { offline(error); say($("cmsg"), "That comment couldn't be deleted. Please try again.", true); }
        await loadComments();
      });
      li.append(b);
    }
    return li;
  }));
}
// Editing one uses the same box, so mentions and formatting work the same. `fixing` is
// the comment being edited: its ID and its words before.
let fixing = null;
const commentWaiting = () => !!typed("ctext") && !(fixing && typed("ctext") === fixing.was);
function fixComment(c) {
  if (commentWaiting()) return say($("cmsg"), fixing ? "Save or cancel the comment you're editing first." : "Add or clear the comment you're writing first.", true);
  say($("cmsg"), ""); fixing = { id: c.id, was: c.body.trim() };
  mentioned.clear(); (c.mentions || []).forEach(m => mentioned.add(m));
  $("ctext").value = c.body; $("ctext").setAttribute("aria-label", "Edit your comment");
  $("cadd").textContent = "Save comment"; $("cstop").hidden = false;
  markFixing(); $("ctext").focus(); getSelection().selectAllChildren($("ctext")); getSelection().collapseToEnd();
  $("cform").scrollIntoView({ block: "nearest" });
}
function markFixing() { [...$("clist").children].forEach(li => li.classList.toggle("fixing", !!fixing && li.dataset.id === fixing.id)); }
function stopFixing() {
  fixing = null; $("ctext").value = ""; mentioned.clear(); closeWho(); $("ctext").setAttribute("aria-label", "Add a comment");
  $("cadd").textContent = "Add comment"; $("cstop").hidden = true; markFixing();
}
// The buttons under the box appear once it's used, then stay: if they went again, the
// window would move as someone clicked elsewhere, and the click would miss.
$("cform").addEventListener("focusin", () => $("cform").classList.add("used"));
$("cstop").onclick = () => { stopFixing(); say($("cmsg"), ""); };
// Returns whether it worked. If not, the words stay in the box.
async function addComment() {
  const body = typed("ctext"), id = editing, old = fixing;
  if (!id) return false;
  if (!body) { if (old) say($("cmsg"), "A comment can't be empty. To remove it, choose Delete.", true); return false; }
  if (old && body === old.was) { stopFixing(); return true; }
  if (body.length > 2000) { say($("cmsg"), "That comment is too long. It can be up to 2,000 characters, and formatting uses a few.", true); return false; }
  $("cadd").disabled = true; say($("cmsg"), "");
  const mentions = mentionedIn(body);
  const { data, error } = old ? await sb.from("ticket_comments").update({ body, mentions }).eq("id", old.id).select("id") : await sb.from("ticket_comments").insert({ ticket_id: id, body, mentions });
  $("cadd").disabled = false;
  if (old && !error && !data.length) { say($("cmsg"), "That comment has been deleted, or you can't change it any more. Copy anything you want to keep.", true); return false; }
  if (old && error) { say($("cmsg"), "Your comment wasn't saved. " + (offline(error) ? "Check your connection and try again." : "Please try again."), true); return false; }
  if (error) { say($("cmsg"), offline(error) ? "Your comment wasn't added. Check your connection and try again." : "Your comment wasn't added. Please try again.", true); return false; }
  stopFixing();
  sendEmails(); loadComments();
  return true;
}
$("cform").onsubmit = e => { e.preventDefault(); addComment(); };

// --------------------------------------------------------------- history
// Who moved the ticket, gave it to someone or changed its dates. Fetched when opened.
const longDay = d => fmtDate(d + "T12:00");
function whatHappened(h) {
  if (h.kind === "moved" && making) return h.became === "Finished" ? "finished it" : "opened it again";
  if (h.kind === "moved") return `moved it from ${shownName(h.was)} to ${shownName(h.became)}`;
  if (h.kind === "assigned") return !h.became ? `took ${h.was || "someone"} off it` : h.became === h.actor_name ? "took it" : `gave it to ${h.became}`;
  const date = h.kind === "start" ? "start date" : "due date";
  return !h.became ? `removed the ${date}, ${longDay(h.was)}` : h.was ? `changed the ${date} from ${longDay(h.was)} to ${longDay(h.became)}` : `set the ${date} to ${longDay(h.became)}`;
}
async function loadHistory() {
  const id = editing, t = tickets.find(x => x.id === id);
  if (!t || !$("history").open) return;
  const { data, error } = await allRows(() => sb.from("ticket_history").select("id,actor_id,actor_name,kind,was,became,created_at")
    .eq("ticket_id", id).order("created_at", { ascending: true }).order("id", { ascending: true }));
  if (editing !== id || !$("dlg").open) return;
  if (error) { offline(error); return say($("hmsg"), "The history couldn't be loaded.", true); }
  say($("hmsg"), "");
  const nameFor = (who, kept) => (members.find(m => m.user_id === who) || { name: kept || "Someone" }).name;
  const line = (who, did, at) => { const li = el("li"), when = el("span", "hint", ago(at)); when.title = new Date(at).toLocaleString("en-GB"); li.append(el("b", "", who), ` ${did} `, when); return li; };
  $("hlist").replaceChildren(...data.reverse().map(h => line(nameFor(h.actor_id, h.actor_name), whatHappened(h), h.created_at)), line(nameFor(t.created_by, mailedBy(t)), t.emailed_by ? "emailed it" : "added it", t.created_at));
}
$("history").addEventListener("toggle", loadHistory);

// Mentions: typing @ in a comment lists the team. The database drops anyone who isn't in
// the team, and emails the rest.
const mentioned = new Set();           // the people chosen from the list, to tell two with one name apart
let whoShut = null;                    // an @ whose list was closed, or that has its name: { block, at, text }
let whoAt = -1;                        // where the @ being typed is on its line
// Splits words around "@Name" for these people. Every second part is a name.
function splitNames(body, people) {
  const names = people.map(p => p.name).sort((a, b) => b.length - a.length).map(n => n.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
  if (!names.length) return [body];
  const parts = [], find = new RegExp("(^|[^\\p{L}\\p{N}])(@(?:" + names.join("|") + "))(?![\\p{L}\\p{N}])", "giu");
  let from = 0;
  for (const m of body.matchAll(find)) { const at = m.index + m[1].length; parts.push(body.slice(from, at), m[2]); from = at + m[2].length; }
  return [...parts, body.slice(from)];
}
function mentionedIn(body) {
  const said = new Set(splitNames(body, canSee()).filter((s, i) => i % 2).map(s => s.slice(1).toLowerCase()));
  return canSee().filter(m => said.has(m.name.toLowerCase())
    && (mentioned.has(m.user_id) || !members.some(o => mentioned.has(o.user_id) && o.name.toLowerCase() === m.name.toLowerCase()))).map(m => m.user_id);
}
function closeWho() { $("names").hidden = true; $("names").replaceChildren(); $("ctext").removeAttribute("aria-activedescendant"); }
function markWho(i) {
  const all = [...$("names").children], on = all[(i + all.length) % all.length];
  all.forEach(li => li.setAttribute("aria-selected", li === on));
  $("ctext").setAttribute("aria-activedescendant", on.id); on.scrollIntoView({ block: "nearest" });
}
function offerWho() {
  const c = caretIn($("ctext")), m = c && c.alone && c.before.match(/(?:^|[^\p{L}\p{N}])@([^@\n]{0,60})$/u);
  if (!m) return closeWho();
  const q = m[1].toLowerCase(); whoAt = c.before.length - m[1].length - 1;
  if (whoShut && whoShut.block === c.block && whoShut.at === whoAt && c.text.startsWith(whoShut.text, whoAt)) return closeWho();
  whoShut = null;
  const fits = canSee().filter(p => p.user_id !== session.user.id && (" " + p.name.toLowerCase()).includes(" " + q));
  if (!fits.length) return closeWho();
  $("names").replaceChildren(...fits.map((p, i) => {
    const li = el("li"); li.id = "names-" + i; li.setAttribute("role", "option"); li.append(avatar(p), el("span", null, p.name));
    li.onclick = () => pickWho(p); li.onmousemove = () => { if (li.getAttribute("aria-selected") !== "true") markWho(i); };
    return li;
  }));
  const opening = $("names").hidden;
  $("names").hidden = false; if (opening) $("names").scrollIntoView({ block: "nearest" });
  markWho(0);
}
function pickWho(p) {
  const box = $("ctext"), name = "@" + p.name;
  box.focus(); const c = caretIn(box); if (!c) return;
  if (box.value.length + name.length > 2000) { closeWho(); return say($("cmsg"), "There isn't room to add that.", true); }
  c.pick(whoAt); document.execCommand("insertText", false, name + " ");
  mentioned.add(p.user_id); whoShut = { block: caretIn(box).block, at: whoAt, text: name };
  closeWho();
}
$("names").onmousedown = e => e.preventDefault();   // keeps the keyboard in the comment
$("ctext").addEventListener("input", offerWho);
$("ctext").addEventListener("click", offerWho);
$("ctext").addEventListener("blur", closeWho);
$("ctext").addEventListener("keydown", e => {
  if ($("names").hidden || e.isComposing) return;
  const all = [...$("names").children], i = all.findIndex(li => li.getAttribute("aria-selected") === "true");
  if (e.key === "ArrowDown") markWho(i + 1);
  else if (e.key === "ArrowUp") markWho(i - 1);
  else if ((e.key === "Enter" || e.key === "Tab") && !e.shiftKey) all[i].click();
  else if (e.key === "Escape") { const c = caretIn($("ctext")); whoShut = { block: c.block, at: whoAt, text: c.before.slice(whoAt) }; closeWho(); }
  else return;
  e.preventDefault(); e.stopPropagation();
});

// -------------------------------------------------------------- formatting
// Descriptions and comments are stored as the words with a few marks in them: **bold**,
// _italic_, [words](https://address), and lines starting "- " or "1. ". Anything else is
// shown as it was typed. People never see the marks: the boxes show the formatting itself,
// and `value` below turns it into marks. Marks inside a word don't count, so file_names_like_this are safe.
const MARKS = {
  bold: ["**", /(?<![\p{L}\p{N}*])\*\*(?![\s*])(.+?)(?<![\s*])\*\*(?![\p{L}\p{N}*])/gu],
  italic: ["_", /(?<![\p{L}\p{N}_])_(?![\s_])(.+?)(?<![\s_])_(?![\p{L}\p{N}_])/gu],
};
// Only web addresses can be links, so a link can't run anything.
const WEB = /^(?:https?:\/\/|www\.)[^\s()]+(?:\([^\s()]*\)[^\s()]*)*$/u;
const LINK = /\[([^[\]\n]+)\]\(((?:https?:\/\/|www\.)[^\s()]+(?:\([^\s()]*\)[^\s()]*)*)\)/u;
// Whichever comes first: bold, italic, a link, or a bare address.
const INLINE = new RegExp([MARKS.bold[1].source, MARKS.italic[1].source, LINK.source, "(https?:\\/\\/\\S+|(?<![\\p{L}\\p{N}@/.])www\\.\\S+)"].join("|"), "gu");
// A bare address without the full stop or bracket that follows it, or "" if it isn't one.
function bareAddress(typed) {
  let s = typed;
  for (let was = ""; was !== s;) {
    was = s; s = s.replace(/[.,;:!?'"”’*>\]]+$/, "");
    if (s.endsWith(")") && s.split(")").length > s.split("(").length) s = s.slice(0, -1);
  }
  return webAddress(s) ? s : "";
}
const ITEM = /^( *)(?:([-*•])|(\d{1,3})[.)]) +(?=\S)/;
function inline(text, people) {
  const out = [], words = s => out.push(...splitNames(s, people).map((w, i) => i % 2 ? el("span", "at", w) : w).filter(w => w !== ""));
  let from = 0;
  for (const m of text.matchAll(INLINE)) {
    const [all, bold, italic, label, address, bare] = m, plainly = bare && bareAddress(bare), url = address || plainly;
    if (!bold && !italic && !url) continue;
    words(text.slice(from, m.index)); from = m.index + (plainly || all).length;
    const n = el(bold ? "b" : italic ? "em" : "a"); n.append(...plainly ? [plainly] : inline(bold || italic || label, people));
    if (url) { n.href = url.startsWith("www.") ? "https://" + url : url; n.title = n.href; n.target = "_blank"; n.rel = "noopener noreferrer"; }
    out.push(n);
  }
  words(text.slice(from));
  return out;
}
// The words as paragraphs and lists, built from text only.
function formatted(text, people = []) {
  const out = []; let lines = [], list = null;
  const flush = () => {
    const said = lines.join("\n").replace(/^\n+|\s+$/g, ""); lines = [];
    if (said) { const p = el("p"); p.append(...inline(said, people)); out.push(p); }
  };
  for (const line of text.split(/\r?\n/)) {
    const m = ITEM.exec(line);
    if (!m) { list = null; lines.push(line); continue; }
    const kind = m[2] ? "UL" : "OL";
    flush();
    if (!list || list.tagName !== kind) { list = el(kind.toLowerCase()); if (m[3]) list.start = Number(m[3]); out.push(list); }
    const li = el("li", m[1].length > 1 ? "in" : ""); li.append(...inline(line.slice(m[0].length), people)); list.append(li);
  }
  flush();
  return out;
}
// The same words without the marks, for searching and for the cards.
const plain = text => /[*_[]/.test(text || "") ? text.replace(INLINE, (all, bold, italic, label, url) =>
  bold || italic ? plain(bold || italic) : url ? `${plain(label)} (${url})` : all) : text || "";

// The boxes for descriptions and comments (.rich). Each works like a textarea to the rest
// of this file, through `value`, which is the text with its marks. The browser does the
// editing, with execCommand, so undo works. What it makes is only ever read by textOf(),
// which takes the words, bold, italic, links and lists, and leaves everything else.
const BLOCKS = /^(?:DIV|P|LI|H\d|BLOCKQUOTE|PRE|TR|SECTION|ARTICLE)$/;
// One line's characters, each { c, b, i, url }, as text with marks around the runs.
function marked(line, kinds = ["url", "b", "i"]) {
  if (!kinds.length) return line.map(x => x.c).join("");
  const [kind, ...rest] = kinds; let out = "";
  for (let i = 0, j; i < line.length; i = j) {
    for (j = i; j < line.length && line[j][kind] === line[i][kind];) j++;
    const on = line[i][kind], words = marked(line.slice(i, j), rest);
    // An address needs no link of its own, and this way its words can't say somewhere else.
    if (!on || !words.trim() || kind === "url" && WEB.test(line.slice(i, j).map(x => x.c).join("").trim())) { out += words; continue; }
    const [, before, said, after] = /^(\s*)([^]*?)(\s*)$/.exec(words), mark = kind === "b" ? "**" : "_";
    out += before + (kind === "url" ? `[${said.replace(/\[/g, "(").replace(/\]/g, ")")}](${on})` : mark + said + mark) + after;
  }
  return out;
}
function textOf(box) {
  const lines = []; let line = null, lead = "";
  const end = () => {
    if (!line) return;
    // Bold and italic cover whole words, as marks inside a word don't count.
    for (const k of ["b", "i"]) for (let i = 0, j; i < line.length; i = j + 1) {
      for (j = i; j < line.length && /[\p{L}\p{N}]/u.test(line[j].c);) j++;
      if (line.slice(i, j).some(x => x[k])) line.slice(i, j).forEach(x => { x[k] = true; });
    }
    const words = marked(line);
    if (!lead) lines.push(words); else if (words.trim()) lines.push(lead + words.trim());
    line = null; lead = "";
  };
  const walk = (node, how, deep) => node.childNodes.forEach(n => {
    if (n.nodeType === 3) return n.data.replace(/\u00a0/g, " ").split(/\r?\n/).forEach((s, i) => {
      if (i) { line = line || []; end(); }
      if (s) (line = line || []).push(...[...s].map(c => ({ c, ...how })));
    });
    if (n.nodeType !== 1) return;
    if (n.tagName === "BR") { line = line || []; return end(); }     // one at the end of a line adds nothing
    if (/^[UO]L$/.test(n.tagName)) {
      end(); let num = n.start || 1;
      return [...n.children].forEach(li => {
        end(); lead = "  ".repeat(deep + (li.className === "in" ? 1 : 0)) + (n.tagName === "OL" ? num + ". " : "- ");
        const had = lines.length; walk(li, how, deep + 1); end(); lead = "";
        if (lines.length > had) num++;
      });
    }
    const weight = n.style.fontWeight, slope = n.style.fontStyle, block = BLOCKS.test(n.tagName);
    const own = { ...how };
    if (/^(?:B|STRONG)$/.test(n.tagName) || weight) own.b = !weight || weight === "bold" || Number(weight) >= 600 || undefined;
    if (/^(?:I|EM)$/.test(n.tagName) || slope) own.i = !slope || slope === "italic" || undefined;
    if (n.tagName === "A") own.url = webAddress(n.getAttribute("href") || "") || undefined;
    if (block) end();
    walk(n, own, deep);
    if (block) end();
  });
  walk(box, {}, 0); end();
  return lines.join("\n");
}
// The text back as the lines and lists to edit.
function toEdit(text) {
  const out = []; let list = null;
  for (const line of text ? text.split(/\r?\n/) : []) {
    const m = ITEM.exec(line), kind = m && (m[2] ? "UL" : "OL");
    if (!m) { const d = el("div"); d.append(...line ? inline(line, []) : [el("br")]); out.push(d); list = null; continue; }
    if (!list || list.tagName !== kind) { list = el(kind.toLowerCase()); if (m[3]) list.start = Number(m[3]); out.push(list); }
    const li = el("li", m[1].length > 1 ? "in" : ""); li.append(...inline(line.slice(m[0].length), [])); list.append(li);
  }
  return out;
}
// A web address that's safe to link to, or "". Brackets would end the mark early.
function webAddress(typed) {
  const s = typed.trim().replace(/\(/g, "%28").replace(/\)/g, "%29"), full = /^[a-z][a-z\d+.-]*:(?!\d)/i.test(s) ? s : "https://" + s;
  try { const u = new URL(full); return /^https?:$/.test(u.protocol) && /\.|^localhost$/.test(u.hostname) && WEB.test(u.href) ? u.href : ""; }
  catch { return ""; }
}
// The line the cursor is on: its text, the part before the cursor, and pick(n), which
// selects from the nth character to the cursor.
function caretIn(box) {
  const sel = getSelection(); if (!sel.rangeCount) return null;
  const at = sel.getRangeAt(0); if (!box.contains(at.endContainer)) return null;
  const near = at.endContainer.nodeType === 1 ? at.endContainer : at.endContainer.parentElement;
  const holder = near.closest("li,div,p"), block = box.contains(holder) ? holder : box, line = document.createRange();
  line.selectNodeContents(block);
  if (block === box) {                // the first line can be straight in the box, with others after it
    let n = at.endContainer === box ? box.childNodes[Math.max(0, at.endOffset - 1)] : at.endContainer;
    while (n && n.parentNode !== box) n = n.parentNode;
    const edge = x => !x || /^(?:DIV|P|UL|OL|BR)$/.test(x.nodeName);
    if (n && !edge(n)) {
      let a = n, z = n; while (!edge(a.previousSibling)) a = a.previousSibling; while (!edge(z.nextSibling)) z = z.nextSibling;
      line.setStartBefore(a); line.setEndAfter(z);
    }
  }
  const clean = r => r.toString().replace(/\u00a0/g, " "), text = clean(line), upto = line.cloneRange(); upto.setEnd(at.endContainer, at.endOffset);
  return {
    block, text, before: clean(upto), alone: at.collapsed,
    pick(n) {
      const walk = document.createTreeWalker(block, NodeFilter.SHOW_TEXT); let t, left = n;
      while ((t = walk.nextNode())) {
        if (!line.intersectsNode(t)) continue;
        if (left <= t.length) return sel.setBaseAndExtent(t, left, at.endContainer, at.endOffset);
        left -= t.length;
      }
    },
  };
}
const inList = box => { const s = getSelection(), n = s.rangeCount && s.getRangeAt(0).startContainer; const li = n && (n.nodeType === 1 ? n : n.parentElement).closest("li"); return !!li && box.contains(li); };
function makeList(box, numbered, first = 1) {
  document.execCommand(numbered ? "insertOrderedList" : "insertUnorderedList");
  const n = getSelection().anchorNode, li = n && (n.nodeType === 1 ? n : n.parentElement).closest("li");
  if (numbered && first !== 1 && li && box.contains(li) && !li.previousElementSibling) li.parentElement.start = first;
}
const FORMATS = {
  bold: () => document.execCommand("bold"), italic: () => document.execCommand("italic"),
  bullets: box => makeList(box, false), numbers: box => makeList(box, true), link: box => askLink(box),
};
const ASKS = { bold: "bold", italic: "italic", bullets: "insertUnorderedList", numbers: "insertOrderedList" };
document.execCommand("defaultParagraphSeparator", false, "div"); document.execCommand("styleWithCSS", false, false);
[["dbar", "desc"], ["cbar", "ctext"]].forEach(([barId, id]) => {
  const box = $(id), bar = $(barId), max = Number(box.dataset.max);
  // What was put in is given back untouched until something is typed, so opening a ticket
  // never counts as a change.
  let raw = "", changed = false;
  const blank = () => box.classList.toggle("blank", !box.textContent && !box.querySelector("li,div+div,br+br"));
  Object.defineProperty(box, "value", {
    get: () => changed ? textOf(box) : raw,
    set(text) { raw = text; changed = false; box.replaceChildren(...toEdit(text)); blank(); },
  });
  box.value = "";
  box.addEventListener("input", () => { changed = true; blank(); });
  const paint = () => {
    const here = document.activeElement === box;
    bar.querySelectorAll("button").forEach(b => { const ask = ASKS[b.dataset.mark]; if (ask) b.setAttribute("aria-pressed", here && document.queryCommandState(ask)); });
  };
  // Firefox can leave the cursor between lines, where typing would start a new one.
  const tuck = () => {
    const s = getSelection(); if (!s.isCollapsed || s.anchorNode !== box) return;
    const before = box.childNodes[s.anchorOffset - 1], after = box.childNodes[s.anchorOffset], n = before || after;
    if (after && !/^(?:DIV|P|UL|OL)$/.test(after.nodeName)) return;      // a line of its own
    if (!n || !/^(?:DIV|P|UL|OL)$/.test(n.nodeName)) return;
    let to = n; while (/^(?:DIV|P|UL|OL|LI)$/.test(to.nodeName) && to.childNodes.length && !/^(?:BR|#text)$/.test((before ? to.lastChild : to.firstChild).nodeName)) to = before ? to.lastChild : to.firstChild;
    const end = before ? to.lastChild : to.firstChild;
    if (end && end.nodeName === "#text") s.collapse(end, before ? end.length : 0); else s.collapse(to, before && end && end.nodeName !== "BR" ? to.childNodes.length : 0);
  };
  document.addEventListener("selectionchange", () => { tuck(); paint(); }); box.addEventListener("input", paint);
  bar.onmousedown = e => e.preventDefault();      // keeps the keyboard, and what's selected, in the box
  bar.onclick = e => {
    const b = e.target.closest("button"); if (!b) return;
    if (document.activeElement !== box) { box.focus(); if (last && box.contains(last.startContainer)) { getSelection().removeAllRanges(); getSelection().addRange(last); } }
    FORMATS[b.dataset.mark](box); paint();
  };
  let last = null;                                // where the cursor was, for using the bar with the keyboard
  box.addEventListener("blur", () => { const s = getSelection(); last = s.rangeCount && box.contains(s.anchorNode) ? s.getRangeAt(0).cloneRange() : last; });
  const insert = text => {
    if (!getSelection().isCollapsed) document.execCommand("delete");
    const room = max - box.value.length;
    if (text.length > room) say($(id === "desc" ? "tmsg" : "cmsg"), "That was too long, so only part of it was added.", true);
    if (room > 0 && text) document.execCommand("insertText", false, text.replace(/\r\n?/g, "\n").slice(0, room));
  };
  box.addEventListener("beforeinput", e => {
    if (e.isComposing) return;
    // "- " or "1. " at the start of a line makes a list.
    if (e.inputType === "insertText" && e.data === " " && !inList(box)) {
      const c = caretIn(box), m = c && c.alone && /^(?:[-*•]|(\d{1,3})[.)])$/.exec(c.before);
      if (m) {
        e.preventDefault(); c.pick(0); document.execCommand("delete");
        return makeList(box, !!m[1], Number(m[1] || 1));
      }
    }
    if (/^insert(?:Text|Paragraph|LineBreak)$/.test(e.inputType) && getSelection().isCollapsed && box.value.length >= max) e.preventDefault();
  });
  box.addEventListener("paste", e => { e.preventDefault(); insert(e.clipboardData.getData("text/plain")); });
  box.addEventListener("dragstart", e => e.preventDefault());
  box.addEventListener("drop", e => { if (!e.dataTransfer.types.includes("Files")) { e.preventDefault(); box.focus(); insert(e.dataTransfer.getData("text/plain")); } });
  box.addEventListener("keydown", e => {
    if (e.defaultPrevented || e.isComposing || !box.isContentEditable) return;
    // Backspace at the start of an item takes off its bullet or number.
    if (e.key === "Backspace" && !e.metaKey && !e.ctrlKey && !e.altKey && inList(box)) {
      const c = caretIn(box);
      if (c.alone && !c.before) { e.preventDefault(); return FORMATS[c.block.closest("ol,ul").tagName === "OL" ? "numbers" : "bullets"](box); }
    }
    if (e.key === "Enter" && e.shiftKey) { e.preventDefault(); if (box.value.length < max) document.execCommand("insertParagraph"); return; }
    const does = (e.metaKey || e.ctrlKey) && !e.altKey && !e.shiftKey && { b: "bold", i: "italic", k: "link" }[e.key.toLowerCase()];
    if (does) { e.preventDefault(); FORMATS[does](box); paint(); }
    else if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "u") e.preventDefault();       // underlining isn't kept
  });
  // Links open from the box too. The Link button changes one.
  box.addEventListener("click", e => {
    const a = e.target.closest("a"); if (!a || !box.isContentEditable || !getSelection().isCollapsed) return;
    e.preventDefault(); const url = webAddress(a.getAttribute("href") || ""); if (url) window.open(url, "_blank", "noopener,noreferrer");
  });
});
$("dcap").onclick = () => $("desc").focus();

// Adding, changing or removing a link. `linking` is the box and what was selected in it.
let linking = null;
function askLink(box) {
  const sel = getSelection(); if (!sel.rangeCount || !box.contains(sel.anchorNode)) return;
  let at = sel.getRangeAt(0).cloneRange();
  const near = at.startContainer.nodeType === 1 ? at.startContainer : at.startContainer.parentElement, a = near.closest("a");
  if (a && box.contains(a)) { at = document.createRange(); at.selectNodeContents(a); }
  const said = at.toString().trim(), old = a && box.contains(a);
  linking = { box, at };
  $("wlink-title").textContent = old ? "Change link" : "Add a link"; $("wlink-ok").textContent = old ? "Save link" : "Add link";
  $("wlink-off").hidden = !old; $("wlink-said").hidden = !!said;
  $("wlink-words").value = ""; $("wlink-url").value = old ? a.getAttribute("href") : webAddress(/^(?:https?:\/\/|www\.)\S+$/.test(said) ? said : "");
  say($("wlink-msg"), ""); $("linkdlg").showModal(); $(said ? "wlink-url" : "wlink-words").focus();
}
// Closes the window and goes back to what was selected.
function leaveLink() {
  const { box, at } = linking; $("linkdlg").close(); box.focus();
  getSelection().removeAllRanges(); getSelection().addRange(at); return box;
}
$("wlink-cancel").onclick = () => leaveLink();
$("linkdlg").addEventListener("cancel", e => { e.preventDefault(); leaveLink(); });
$("wlink-off").onclick = () => { leaveLink(); document.execCommand("unlink"); };
$("wlink-form").onsubmit = e => {
  e.preventDefault();
  const url = webAddress($("wlink-url").value), words = $("wlink-words").value.trim() || $("wlink-url").value.trim();
  if (!url) { say($("wlink-msg"), "Enter a web address, such as https://example.com.", true); return $("wlink-url").focus(); }
  const { box, at } = linking;
  if (box.value.length + url.length + 4 + (at.collapsed ? words.length : 0) > Number(box.dataset.max)) return say($("wlink-msg"), "There isn't room to add that.", true);
  leaveLink();
  if (at.collapsed) { document.execCommand("insertText", false, words); const c = caretIn(box); c.pick(c.before.length - words.length); }
  document.execCommand("createLink", false, url);
  getSelection().collapseToEnd();
};

// --------------------------------------------------------------- checklist
// Steps are saved as soon as they're ticked, added or reworded, like comments. The
// database keeps the totals on the ticket (`steps` and `steps_done`), for the cards.
let steps = [], stepOpen = null;                 // stepOpen: the ID of the one being reworded
let stepWrites = 0, stepSaves = 0, stepAdding = null, stepsMoved = false;
const tidyStep = text => text.replace(/\s+/g, " ").trim();
// What has been typed over a step, if it's different.
function stepWords() {
  const box = stepOpen && $("slist").querySelector(".sedit input"), s = steps.find(x => x.id === stepOpen);
  return box && s && tidyStep(box.value) !== s.body ? tidyStep(box.value) : "";
}
async function loadSteps(quiet) {
  const id = editing, at = stepSaves;
  const { data, error } = await sb.from("ticket_steps").select("id,body,done").eq("ticket_id", id)
    .order("created_at", { ascending: true }).order("id", { ascending: true });
  // If one was changed meanwhile, this copy may be old. The list is loaded again once that's saved.
  if (!onTicket(id) || stepWrites || at !== stepSaves) return;
  if (error) { offline(error); if (!quiet) { $("checklist").hidden = false; say($("smsg"), "The checklist couldn't be loaded.", true); } return; }
  if (!data.some(s => s.id === stepOpen)) stepOpen = null;
  steps = data; paintSteps(); countSteps();
}
// Puts the totals on the ticket. The card is redrawn once the ticket closes.
function countSteps() {
  const t = tickets.find(x => x.id === editing), n = steps.length, done = steps.filter(s => s.done).length;
  if (!t || (t.steps || 0) === n && (t.steps_done || 0) === done) return;
  t.steps = n; t.steps_done = done; stepsMoved = true;
}
$("dlg").addEventListener("close", () => { if (stepsMoved && board) render(); stepsMoved = false; });
function paintSteps() {
  if (steps.length) $("checklist").hidden = false;
  const list = $("slist"), shown = JSON.stringify([editing, steps, stepOpen, canWrite()]);
  $("scount").textContent = steps.length ? `${steps.filter(s => s.done).length} of ${steps.length} done` : "";
  if (list.dataset.shown === shown) return;
  list.dataset.shown = shown;
  const on = document.activeElement, row = list.contains(on) && on.closest("li"), open = list.querySelector("li:has(.sedit)");
  // The one being reworded stays as it is, so nothing typed is lost.
  list.replaceChildren(...steps.map(s => s.id !== stepOpen ? stepRow(s) : open && open.dataset.id === s.id ? open : stepForm(s)));
  if (row) (on.isConnected ? on : stepButton(row.dataset.id, on.dataset.act) || (!$("sopen").hidden ? $("sopen") : !$("sform").hidden ? $("stext") : $("dhead"))).focus({ preventScroll: true });
}
const stepButton = (id, act) => $("slist").querySelector(`li[data-id="${id}"] [data-act="${act}"]`);
function stepRow(s) {
  const li = el("li"), hit = el("label", "check"), tick = el("input"), edit = el("button", null, "Edit");
  li.dataset.id = s.id; tick.type = "checkbox"; tick.checked = s.done; tick.disabled = !canWrite(); tick.dataset.act = "tick";
  tick.onchange = () => tickStep(s.id, tick.checked);
  hit.append(tick, el("span", null, s.body)); li.append(hit);
  if (canWrite()) {
    edit.type = "button"; edit.dataset.act = "edit"; edit.append(el("span", "sr", " step: " + s.body));
    edit.onclick = async () => {
      if (stepWords() && !await saveStep()) return;   // another one was being reworded
      stepOpen = s.id; paintSteps();
      const box = $("slist").querySelector(".sedit input"); if (box) box.focus();
    };
    li.append(edit);
  }
  return li;
}
function stepForm(s) {
  const li = el("li"), form = el("form", "sedit"), box = el("input"), save = el("button", null, "Save step"), back = el("button", null, "Cancel"), del = el("button", "danger", "Delete");
  li.dataset.id = s.id; box.value = s.body; box.maxLength = 200; box.required = true; box.autocomplete = "off"; box.setAttribute("aria-label", "Step");
  back.type = del.type = "button";
  form.onsubmit = e => { e.preventDefault(); if (!tidyStep(box.value)) { box.value = ""; box.reportValidity(); return; } if (stepWords()) saveStep(); else closeStep(); };
  back.onclick = closeStep;
  form.onkeydown = e => { if (e.key === "Escape" && !e.isComposing) { e.preventDefault(); e.stopPropagation(); closeStep(); } };
  twoStep(del, "Confirm delete", () => saveSteps(s.id, async () => {
    const { error } = await sb.from("ticket_steps").delete().eq("id", s.id);
    if (error) throw error;
  }));
  form.append(box, save, back, del); li.append(form);
  return li;
}
function closeStep() {
  const id = stepOpen; stepOpen = null; paintSteps();
  const edit = stepButton(id, "edit"); if (edit) edit.focus({ preventScroll: true });
}
// Saves one change and loads the list again. Returns whether it worked.
async function saveSteps(id, fn) {
  const ticket = editing;
  stepWrites++; say($("smsg"), "");
  const err = await attempt("step:" + id, fn);
  stepWrites--; stepSaves++;
  if (!onTicket(ticket)) { if (err) failed(err); return !err; }
  if (err) say($("smsg"), /up to 50 steps/.test(err.message || "") ? err.message : whyNot(err), true);
  if (!stepWrites) await loadSteps(!!err);
  return !err;
}
async function tickStep(id, done) {
  const mark = to => { const s = steps.find(x => x.id === id); if (s) s.done = to; paintSteps(); countSteps(); }, ticket = editing;
  mark(done);
  const ok = await saveSteps(id, async () => {
    const { error } = await sb.from("ticket_steps").update({ done }).eq("id", id);
    if (error) throw error;
  });
  if (!ok && onTicket(ticket)) mark(!done);
}
async function saveStep() {
  const id = stepOpen, body = stepWords();
  const ok = await saveSteps(id, async () => {
    const { error } = await sb.from("ticket_steps").update({ body }).eq("id", id);
    if (error) throw error;
    const s = steps.find(x => x.id === id); if (s) s.body = body;
  });
  if (ok && stepOpen === id && !stepWords()) closeStep();
  return ok;
}
// If it can't be added, the words stay in the box.
function addStep() {
  const body = tidyStep($("stext").value), ticket = editing;
  if (stepAdding) return stepAdding;
  if (!body || !ticket) return Promise.resolve(false);
  stepAdding = saveSteps("new", async () => {
    const { error } = await sb.from("ticket_steps").insert({ ticket_id: ticket, body });
    if (error) throw error;
    if (onTicket(ticket) && tidyStep($("stext").value) === body) $("stext").value = "";
  }).finally(() => { stepAdding = null; });
  return stepAdding;
}
// "Add a step" is a button until it's wanted. The box stays open to add several, and
// goes back to a button when it's left empty.
function showAddStep(open) { $("sform").hidden = !open; $("sopen").hidden = open || !canWrite(); }
$("sopen").onclick = () => { showAddStep(true); $("stext").focus(); };
// A ticket without a checklist doesn't show one until it's asked for here. Once shown it
// stays until the ticket is closed, so nothing moves while someone is clicking.
[["to-top", list => ({ before: list[0].id })], ["to-end", list => ({ after: list[list.length - 1].id })]].forEach(([id, spot]) => {
  $(id).onclick = () => {
    $("ticket-menu").hidePopover();
    const t = tickets.find(x => x.id === editing), to = t && placeAt(placeOf(t)); if (t) reorder([t.id], to, spot(inColumn(to.id)));
  };
});
$("list-add").onclick = () => { $("ticket-menu").hidePopover(); $("checklist").hidden = false; $("sopen").onclick(); };
$("sform").addEventListener("focusout", e => {
  if (document.hasFocus() && !$("sform").contains(e.relatedTarget) && !$("stext").value.trim() && !stepAdding) showAddStep(false);
});
$("sform").onkeydown = e => {
  if (e.key !== "Escape" || e.isComposing || $("stext").value.trim()) return;
  e.preventDefault(); e.stopPropagation(); showAddStep(false); $("sopen").focus();
};
$("sform").onsubmit = e => { e.preventDefault(); $("stext").focus(); addStep(); };

// ------------------------------------------------------ epics and sub-tasks
// Three levels, all of them tickets: an epic (`epic`), its tickets, and their sub-tasks.
// `parent_id` is the one above. The database keeps the levels right, and counts what belongs
// to each in `parts`, including anything archived, which isn't on the page.
const EPIC_COLOURS = ["purple", "blue", "green", "orange", "pink", "teal", "red", "grey"];   // what new ones get, in turn
let byId = new Map(), kin = new Map(), tucked = new Map();   // tickets by ID, those under each, and how many under each are archived
function countKin() {
  byId = new Map(tickets.map(t => [t.id, t])); kin = new Map();
  tickets.forEach(t => { if (t.parent_id) kin.set(t.parent_id, [...kin.get(t.parent_id) || [], t]); });
}
// Worked out when tickets arrive, so the totals stay right as they're changed here.
function countTucked() {
  countKin();
  tucked = new Map(tickets.filter(t => t.parts).map(t => [t.id, Math.max(0, t.parts - (kin.get(t.id) || []).length)]));
}
// Takes tickets that have just been archived off the page.
function tuck(gone) {
  tickets.filter(t => gone(t) && t.parent_id).forEach(t => tucked.set(t.parent_id, (tucked.get(t.parent_id) || 0) + 1));
  tickets = tickets.filter(t => !gone(t));
}
const kids = t => kin.get(t.id) || [];
const partsOf = t => { const away = tucked.get(t.id) || 0; return { n: kids(t).length + away, done: kids(t).filter(x => statusOf(x) === "done").length + away }; };
const isSub = t => !!t && !!t.parent_id && !t.epic && byId.has(t.parent_id) && !byId.get(t.parent_id).epic;
const epicOf = t => { const up = byId.get(t.parent_id); return !up ? null : up.epic ? up : epicOf(up); };
const partWord = (t, n) => plural(n, t.epic ? "ticket" : "sub-task");
const stillOpen = t => { const p = partsOf(t), left = p.n - p.done; return left ? `, but ${partWord(t, left)} ${left === 1 ? "is" : "are"} still open` : ""; };
function partsClip(t) {
  const p = partsOf(t), n = el("span", "clip parts"), words = `${p.done} of ${partWord(t, p.n)} done`, short = el("span", null, `${p.done}/${p.n}`);
  n.title = words; short.setAttribute("aria-hidden", "true"); n.append(short, el("span", "sr", words));
  return n;
}
function partLine(t) {
  if (!isSub(t)) return null;
  const up = byId.get(t.parent_id), line = el("p", "partof"); line.title = `Sub-task of ${key(up)} ${up.title}`;
  line.append(el("b", null, "Sub-task"), ` of ${key(up)} ${up.title}`);
  return line;
}
// A ticket's epic and labels. The epic has a picture where a label has a dot.
function tagsOf(t) {
  const box = labelTags(labelsOf(t)), epic = epicOf(t);
  if (epic) { const s = el("span", "label in-epic"); s.title = "Epic: " + epic.title; s.append(el("i", tint(epic)), el("span", "sr", "Epic: "), el("span", "ename", epic.title)); box.prepend(s); }
  return box;
}
// Hidden on a board with no epics.
function listEpics() {
  const list = tickets.filter(t => t.epic), box = $("efilter"), shown = JSON.stringify(list.map(t => [t.id, t.title])), pick = box.value;
  box.hidden = !list.length;
  if (box.dataset.shown === shown) return;   // leave it alone if it's open
  box.replaceChildren(new Option("All epics", ""), new Option("No epic", "none"), ...list.map(t => new Option(t.title, t.id)));
  box.value = list.length && [...box.options].some(o => o.value === pick) ? pick : ""; box.dataset.shown = shown;
}

// The Epics tab: each epic that matches, or has something in it that does. Finished ones go last.
function epicsWith(shown) {
  const on = new Set(shown.flatMap(t => t.epic ? [t.id] : epicOf(t) ? [epicOf(t).id] : []));
  return tickets.filter(t => on.has(t.id)).sort((a, b) => (statusOf(a) === "done") - (statusOf(b) === "done") || a.num - b.num);
}
function epicBox(t, shown, writable, filtered) {
  const box = el("section", "epic " + flagTint(t)), top = el("div", "etop"), title = el("button", "title", t.title), p = partsOf(t), person = personOf(t);
  box.dataset.id = t.id; title.type = "button"; title.dataset.act = "open"; title.onclick = () => openEditor(t);
  const name = el("h2"); name.append(el("i"), title); top.append(name, el("span", "key", key(t)), flag(t));
  // With a search or a filter, only the tickets that match, or have a sub-task that does.
  const hits = new Set(shown.map(x => x.id)), match = filtered ? kids(t).filter(x => hits.has(x.id) || kids(x).some(y => hits.has(y.id))) : [];
  const list = inTurn(match.length ? match : kids(t)), open = epicOpen.has(t.id);
  const facts = el("div", "efacts"), line = el("span", "hint", (statusOf(t) === "done" ? "Finished, " : "") + (p.n ? `${p.done} of ${partWord(t, p.n)} done` : statusOf(t) === "done" ? "no tickets" : "No tickets yet"));
  facts.append(line);
  if (datesText(t)) facts.append(dueLine(t));
  if (nameOf(t)) { const who = el("span", "person"); if (person) who.append(avatar(person)); who.append(el("span", null, nameOf(t))); facts.append(who); }
  const bar = el("div", "bar"), fill = el("span"); fill.style.width = (p.n ? p.done / p.n * 100 : 0) + "%"; bar.append(fill);   // the words above say the same
  const foot = el("div", "row"), more = el("button"), add = el("button", "icon", "Add a ticket");
  more.type = add.type = "button"; more.dataset.act = "more"; more.setAttribute("aria-expanded", open); more.hidden = !list.length;
  more.textContent = open ? "Hide tickets" : match.length && match.length < kids(t).length ? `Show ${plural(match.length, "matching ticket")}` : `Show ${plural(list.length, "ticket")}`;
  more.append(el("span", "sr", " in " + t.title));
  more.onclick = () => { if (open) epicOpen.delete(t.id); else epicOpen.add(t.id); render(); };
  add.dataset.act = "add"; add.disabled = !writable; add.append(el("span", "sr", " to " + t.title)); add.onclick = () => openEditor(null, placeAt("").id, "", { under: t.id });
  foot.append(more, add); box.append(top, facts, bar);
  if (open && list.length) { const ul = el("ul", "plist"); ul.append(...list.map(x => partRow(x, () => openEditor(x))), ...tuckedRow(t)); box.append(ul); }
  box.append(foot);
  return box;
}
// Unfinished first, in the order of the columns.
function inTurn(list) {
  const order = places().map(p => p.id); order.push(order.shift());   // the backlog last
  const at = t => (statusOf(t) === "done" ? 100 : 0) + order.indexOf(placeOf(t));
  return [...list].sort((a, b) => at(a) - at(b) || byPriority(a, b));
}
function partRow(t, go) {
  const li = el("li", flagTint(placeAt(placeOf(t)))), open = el("button", "title", t.title), person = personOf(t);
  li.dataset.id = t.id; open.type = "button"; open.dataset.act = "open"; open.onclick = go; li.classList.toggle("finished", statusOf(t) === "done");
  li.append(el("i"), el("span", "key", key(t)), open);
  if (partsOf(t).n) li.append(partsClip(t));
  li.append(el("span", "where", placeAt(placeOf(t)).name));
  if (person) { const face = avatar(person); face.title = person.name; li.append(face); }
  if (nameOf(t)) li.append(el("span", "sr", "for " + nameOf(t)));
  return li;
}
const tuckedRow = t => tucked.get(t.id) ? [el("li", "hint", `${plural(tucked.get(t.id), "archived " + (t.epic ? "ticket" : "sub-task"))}`)] : [];

// A card's sub-tasks, listed on it once it's opened. They only open from here: each is moved
// from its own card, so dragging one does nothing, rather than taking this card with it.
function subList(t) {
  const open = subsOpen.has(t.id), p = partsOf(t), more = el("button", "subopen", `${p.done} of ${partWord(t, p.n)} done`);
  more.type = "button"; more.dataset.act = "subs"; more.setAttribute("aria-expanded", open); more.append(el("span", "sr", " in " + t.title));
  more.onclick = () => { if (open) subsOpen.delete(t.id); else subsOpen.add(t.id); render(); };
  if (!open) return [more];
  const ul = el("ul", "plist"); ul.draggable = true; ul.ondragstart = e => { e.preventDefault(); e.stopPropagation(); };
  ul.append(...inTurn(kids(t)).map(x => {
    const place = placeAt(placeOf(x)), li = el("li", flagTint(place)), title = el("button", "title", x.title), who = nameOf(x);
    title.type = "button"; title.dataset.act = "sub-" + x.id; title.onclick = () => openEditor(x); li.classList.toggle("finished", statusOf(x) === "done");
    li.append(el("i"), title, el("span", "where", `${key(x)}, ${place.name}${who ? ", " + who : ""}`));
    return li;
  }), ...tuckedRow(t));
  return [more, ul];
}

// What a ticket belongs to. People pick its epic, and a sub-task says which ticket it's
// part of instead. One that's archived isn't on the page, so its name is fetched.
async function showAbove(t, under) {
  const at = t ? t.parent_id || "" : under, known = byId.get(at);
  const paint = up => {
    const sub = !!up && !up.epic;
    $("tpart-row").hidden = !sub; $("tepic-row").hidden = making || sub || (!up && !at && !tickets.some(x => x.epic));
    if (sub) { $("tpart").textContent = `${key(up)} ${up.title}`; $("tpart").disabled = !byId.has(up.id); $("tpart").onclick = () => goTicket(up); }
    const list = tickets.filter(x => x.epic && (statusOf(x) !== "done" || x.id === at));
    $("tepic").replaceChildren(new Option("None", ""), ...(at && !known ? [new Option(up ? up.title + (up.epic ? " (archived)" : "") : "…", at)] : sub ? [new Option("", at)] : []), ...list.map(x => new Option(x.title, x.id)));
    $("tepic").value = at;
  };
  paint(known);
  if (!at || known) return;
  const { data } = await sb.from("tickets").select("id,num,title,epic").eq("id", at);
  if (data && data[0] && onTicket(t.id) && $("tepic").value === at) paint(data[0]);
}
// Opens another ticket in the same window, unless something here would be lost.
function goTicket(t) {
  if (saving) return;
  if (unsaved()) { say($("tmsg"), "Save or cancel your changes before opening another ticket.", true); return paintTicket(); }
  $("dlg").close(); openEditor(byId.get(t.id) || t);
}
// The box in the ticket window: an epic's tickets, or a ticket's sub-tasks.
let partsMoved = false, partAdding = null;
$("dlg").addEventListener("close", () => { if (partsMoved && board) render(); partsMoved = false; });
function paintParts() {
  const t = byId.get(editing); if (!t) return $("plist").replaceChildren();
  const p = partsOf(t), word = t.epic ? "ticket" : "sub-task";
  $("parts-title").textContent = t.epic ? "Tickets" : "Sub-tasks"; $("popen").textContent = `Add a ${word}`;
  $("pcount").textContent = p.n ? `${p.done} of ${p.n} done` : "";
  $("ptext").placeholder = `A new ${word}, or one like ${key({ num: 12, board_id: t.board_id })}`; $("ptext-name").textContent = `Add a ${word}: its title, or the number of a ticket that's already here`;
  $("plist").replaceChildren(...inTurn(kids(t)).map(x => partRow(x, () => goTicket(x))), ...tuckedRow(t));
}
// The tickets that could go under this one: any an epic doesn't have yet, or for a ticket,
// those that aren't a sub-task and don't have any.
const canAdd = (up, t) => t.id !== up.id && !t.epic && t.parent_id !== up.id && !isSub(t) && (up.epic || !partsOf(t).n);
function showAddPart(open) {
  $("partform").hidden = !open; $("popen").hidden = open || !canWrite();
  const up = byId.get(editing);
  $("plinks").replaceChildren(...(open && up ? tickets.filter(t => canAdd(up, t) && statusOf(t) !== "done").slice(-500).map(t => new Option("", `${key(t)} ${t.title}`)) : []));
}
// Returns whether it worked. If not, the words stay in the box.
function addPart() {
  const text = $("ptext").value.replace(/\s+/g, " ").trim(), up = byId.get(editing), boardId = board && board.id;
  if (partAdding) return partAdding;
  if (!text || !up) return Promise.resolve(false);
  const code = codeOf(boardId), num = new RegExp(`^(?:tkt-?\\s?|${code}-)0*(\\d+)\\b|^${code}\\s?0*(\\d+)$`, "i").exec(text), was = num && tickets.find(t => t.num === Number(num[1] || num[2]));
  if (num && !(was && canAdd(up, was))) {
    say($("partmsg"), !was ? `${num[0].toUpperCase()} isn't on this board, or it's archived.` : was.parent_id === up.id ? `${key(was)} is already here.` : was.id === up.id ? "A ticket can't be part of itself."
      : was.epic ? `${key(was)} is an epic, so it can't be part of anything.` : isSub(was) ? `${key(was)} is already a sub-task of ${key(byId.get(was.parent_id))}.` : `${key(was)} has sub-tasks of its own, so it can't be one.`, true);
    return Promise.resolve(false);
  }
  say($("partmsg"), ""); $("padd").disabled = true;
  const into = !up.epic && statusOf(up) === "backlog" ? BACKLOG : bestFor(places(), "todo");
  partAdding = (async () => {
    let row = null;
    const err = await attempt(was ? was.id : "new", async () => {
      if (was) { const { data, error } = await sb.from("tickets").update({ parent_id: up.id }).eq("id", was.id).select("id"); if (error) throw error; if (!data.length) throw { code: "P0001", message: "That ticket isn't on this board any more." }; }
      else { const { data, error } = await sb.from("tickets").insert({ board_id: boardId, title: text.slice(0, 140), priority: "Medium", parent_id: up.id, ...goingTo(into) }).select().single(); if (error) throw error; row = data; }
    });
    $("padd").disabled = false;
    if (err) { if (onTicket(up.id)) say($("partmsg"), whyNot(err), true); else note(whyNot(err), { bad: true }); return false; }
    if (!board || board.id !== boardId) return true;
    if (was) was.parent_id = up.id; else if (!tickets.some(t => t.id === row.id)) tickets.push(row);
    if (row) tellSlack();
    countKin(); partsMoved = true;
    if (!onTicket(up.id)) { render(); return true; }
    if ($("ptext").value.replace(/\s+/g, " ").trim() === text) $("ptext").value = "";
    $("parts").hidden = false; paintParts(); showAddPart(!$("partform").hidden); paintTicket();
    return true;
  })().finally(() => { partAdding = null; });
  return partAdding;
}
$("popen").onclick = () => { showAddPart(true); $("ptext").focus(); };
$("part-add").onclick = () => { $("ticket-menu").hidePopover(); $("parts").hidden = false; $("popen").onclick(); };
$("partform").onsubmit = e => { e.preventDefault(); $("ptext").focus(); addPart(); };
$("partform").addEventListener("focusout", e => {
  if (document.hasFocus() && !$("partform").contains(e.relatedTarget) && !$("ptext").value.trim() && !partAdding) showAddPart(false);
});
$("partform").onkeydown = e => {
  if (e.key !== "Escape" || e.isComposing || $("ptext").value.trim()) return;
  e.preventDefault(); e.stopPropagation(); showAddPart(false); $("popen").focus();
};
// A sub-task becomes an ordinary ticket, in the same epic.
$("part-off").onclick = async () => {
  const t = byId.get(editing), epic = t && epicOf(t), to = epic ? epic.id : null;
  $("ticket-menu").hidePopover();
  if (!isSub(t)) return;
  const up = byId.get(t.parent_id);
  const err = await attempt(t.id, async () => { const { error } = await sb.from("tickets").update({ parent_id: to }).eq("id", t.id); if (error) throw error; });
  if (err) { if (onTicket(t.id)) { say($("tmsg"), whyNot(err), true); paintTicket(); } else note(whyNot(err), { bad: true }); return; }
  t.parent_id = to; countKin(); partsMoved = true;
  if (!onTicket(t.id)) return render();
  const was = JSON.parse(opened); showAbove(t); was[7] = $("tepic").value; opened = JSON.stringify(was);   // the rest of the form may have changes waiting
  note(`${key(t)} isn't part of ${key(up)} any more.`); paintTicket();
};

// -------------------------------------------------------------- attachments
// A row is added first, so the database can check the limits. The file then goes
// to private storage, and the row is marked ready for the team to see.
const MB = 1048576, MAX_FILE = 10 * MB;
const PICTURES = { png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp" };
const extOf = name => (/\.([^.]+)$/.exec(name) || ["", ""])[1].toLowerCase();
const fmtSize = n => {
  const [v, unit] = n >= 1024 * MB ? [n / MB / 1024, "GB"] : n >= MB ? [n / MB, "MB"] : [n / 1024, "KB"];
  return (unit === "KB" ? Math.max(1, Math.round(v)) : Math.round(v * 10) / 10) + " " + unit;
};
const addedBy = f => (members.find(m => m.user_id === f.uploaded_by) || { name: f.uploader_name || "Someone who left" }).name;
const store = () => sb.storage.from("attachments");
const pathOf = f => f.team_id + "/" + f.id;
const onTicket = id => $("dlg").open && editing === id;

// Covers: a small copy of one of the ticket's pictures, along the top of its card. The ticket
// only says which file (`cover`). The copies come after the board has been drawn, and are kept
// by file, as a file never changes.
const covers = new Map(), coversAsked = new Set();
function coverOf(t) {
  const box = el("div", "cover"); box.dataset.cover = t.cover;
  if (covers.has(t.cover)) fillCover(box);
  return box;
}
function fillCover(box) { const img = el("img"); img.alt = ""; img.draggable = false; img.src = covers.get(box.dataset.cover); box.replaceChildren(img); }
async function loadCovers() {
  const need = partNow() ? [] : [...new Set(tickets.map(t => t.cover).filter(id => id && !covers.has(id) && !coversAsked.has(id)))];
  need.forEach(id => coversAsked.add(id));
  for (let i = 0; i < need.length; i += 50) {
    const some = need.slice(i, i + 50), { data, error } = await sb.from("ticket_covers").select("attachment_id,picture").in("attachment_id", some);
    some.forEach(id => coversAsked.delete(id));
    if (error) { offline(error); continue; }   // the card is fine without it, and the next redraw asks again
    data.forEach(c => covers.set(c.attachment_id, c.picture));
    document.querySelectorAll("#board .cover:empty").forEach(box => { if (covers.has(box.dataset.cover)) fillCover(box); });
  }
}
async function changeCover(f, on, button) {
  const id = editing, problem = err => { if (onTicket(id)) say($("fmsg"), err && err.code === "P0001" ? err.message : `The cover wasn't changed. ${offline(err) ? "Check your connection and try again." : "Please try again."}`, true); };
  button.disabled = true; say($("fmsg"), on ? "Making the cover…" : "");
  let picture = null, err = null;
  try {
    if (on) {
      const got = await store().download(pathOf(f)); if (got.error) throw got.error;
      picture = await shrink(got.data, 480, 30000, 240).catch(() => shrink(got.data, 320, 30000, 160));
    }
    const { error } = await sb.rpc(...(on ? ["set_cover", { attachment: f.id, new_picture: picture }] : ["clear_cover", { ticket: id }]));
    err = error;
  } catch (e) { err = e; }
  button.disabled = false;
  if (err) return problem(err);
  const t = tickets.find(x => x.id === id);
  if (picture) covers.set(f.id, picture);
  if (t) { t.cover = on ? f.id : null; if (board) render(); }
  if (!onTicket(id)) return;
  say($("fmsg"), on ? `${f.name} is now along the top of this ticket's card.` : "");
  await loadFiles();
  const back = $("flist").querySelector(`[data-cover-of="${f.id}"]`); if (back) back.focus();
}

async function loadFiles() {
  const id = editing;
  const { data, error } = await sb.from("ticket_attachments").select("id,team_id,uploaded_by,uploader_name,name,size,created_at,preview")
    .eq("ticket_id", id).eq("ready", true).order("created_at", { ascending: true });
  if (!onTicket(id)) return;
  if (error) { offline(error); return say($("fmsg"), "The attachments couldn't be loaded.", true); }
  const shown = id + coverNow() + JSON.stringify(data);
  if ($("flist").dataset.shown === shown) return;
  $("flist").dataset.shown = shown;
  $("flist").replaceChildren(...data.map(fileRow));
}
const coverNow = () => (tickets.find(t => t.id === editing) || {}).cover || "";
function fileRow(f) {
  const li = el("li"), about = el("div", "said"), box = el("span", "thumb", (extOf(f.name) || "file").slice(0, 4));
  box.setAttribute("aria-hidden", "true");
  if (f.preview) { const img = el("img"); img.alt = ""; img.src = f.preview; box.replaceChildren(img); }
  about.append(el("strong", "by", f.name), el("div", "hint", `${fmtSize(f.size)}, added by ${addedBy(f)} ${ago(f.created_at)}`));
  const get = el("button", null, "Download"), acts = el("div", "acts"); get.type = "button"; get.append(el("span", "sr", " " + f.name));
  get.onclick = () => download(f, get);
  acts.append(get); li.append(box, about, acts);
  if (PICTURES[extOf(f.name)] && canWrite()) {
    const on = coverNow() === f.id, b = el("button", null, on ? "Remove cover" : "Make cover"); b.type = "button"; b.dataset.coverOf = f.id;
    b.append(el("span", "sr", (on ? ", " : " from ") + f.name)); b.onclick = () => changeCover(f, !on, b); acts.append(b);
  }
  if (f.uploaded_by === session.user.id || access.is_owner) {
    const b = el("button", "danger", "Delete"); b.type = "button"; b.append(el("span", "sr", " " + f.name));
    twoStep(b, "Confirm delete", async () => {
      const { error } = await sb.from("ticket_attachments").delete().eq("id", f.id);
      if (error) { offline(error); say($("fmsg"), "That file couldn't be deleted. Please try again.", true); }
      else { say($("fmsg"), ""); stale = true; clearStrays(); }
      await loadFiles();
    });
    acts.append(b);
  }
  return li;
}
async function download(f, button) {
  button.disabled = true;
  const { data, error } = await store().download(pathOf(f));
  button.disabled = false;
  if (error) { if ($("dlg").open) say($("fmsg"), offline(error) ? `${f.name} wasn't downloaded. Check your connection and try again.` : `${f.name} couldn't be downloaded. Please try again.`, true); return; }
  saveFile(data, f.name);
}
function saveFile(blob, name) {
  const a = el("a"); a.href = URL.createObjectURL(blob); a.download = name;
  document.body.append(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 10000);
}

// Files go one at a time, and carry on if the ticket is closed.
let sending = 0, fileQueue = Promise.resolve();
function addFiles(list) {
  const id = editing, files = [...list];
  if (!id || !canWrite() || !files.length) return;
  sending++;
  fileQueue = fileQueue.then(() => sendFiles(id, files)).catch(e => console.warn(e)).finally(() => { sending--; });
}
async function sendFiles(id, files) {
  const t = tickets.find(x => x.id === id), label = t ? key(t) : "the ticket", bad = [];
  for (const [i, file] of files.entries()) {
    if (!session) return;
    if (onTicket(id)) say($("fmsg"), files.length > 1 ? `Adding file ${i + 1} of ${files.length}…` : `Adding ${file.name}…`);
    const problem = await sendFile(id, file).catch(e => offline(e) ? "wasn't added. Check your connection and try again." : "wasn't added. Please try again.");
    if (problem) bad.push(file.name + " " + problem);
    else { stale = true; if (onTicket(id)) await loadFiles(); }
  }
  if (onTicket(id)) say($("fmsg"), bad.join(" "), true);
  else { if (bad.length) note(`On ${label}: ` + bad.join(" "), { bad: true }); refreshSoon(); }
}
// Returns what went wrong, or nothing if the file was added.
async function sendFile(id, file) {
  if (!file.size) return "is empty, so it wasn't added.";
  if (file.size > MAX_FILE) return "is bigger than 10 MB, so it wasn't added.";
  // Keep the ending when shortening, and drop characters that can disguise a name.
  const clean = file.name.replace(/[\u0000-\u001f\u007f-\u009f/\\\u202a-\u202e\u2066-\u2069]/g, "_").trim() || "file";
  const end = extOf(clean) && extOf(clean).length < 12 ? "." + extOf(clean) : "";
  const name = clean.length > 200 ? clean.slice(0, 200 - end.length) + end : clean;
  // Only pictures keep their type. A browser won't open anything else as a page.
  const type = PICTURES[extOf(name)] || "application/octet-stream";
  // A tiny copy to show in the list, so nobody downloads the whole picture for it.
  const preview = PICTURES[extOf(name)] ? await shrink(file, 88, 8000).catch(() => null) : null;
  const { data: row, error } = await sb.from("ticket_attachments").insert({ ticket_id: id, name, size: file.size, ...(preview && { preview }) }).select("id,team_id").single();
  if (error) {
    if (error.code === "P0001") return "wasn't added. " + error.message;
    if (error.code === "42501") return "wasn't added. Your team's plan doesn't allow it.";
    throw error;
  }
  const sent = await store().upload(pathOf(row), new Blob([file], { type }), { contentType: type });
  const done = sent.error ? sent : await sb.rpc("finish_attachment", { attachment: row.id });
  if (!done.error) return "";
  await sb.from("ticket_attachments").delete().eq("id", row.id);
  clearStrays();
  throw done.error;
}
$("fadd").onclick = () => $("fpick").click();
$("fpick").onchange = () => { addFiles($("fpick").files); $("fpick").value = ""; };
// Dropping a file anywhere else would make the browser leave the page to open it.
const hasFiles = e => !!e.dataTransfer && [...e.dataTransfer.types].includes("Files");
document.addEventListener("dragover", e => {
  if (!hasFiles(e)) return;
  e.preventDefault();
  const ok = $("dlg").open && editing && canWrite();
  e.dataTransfer.dropEffect = ok ? "copy" : "none"; $("files").classList.toggle("over", !!ok);
});
document.addEventListener("dragleave", e => { if (!e.relatedTarget) $("files").classList.remove("over"); });
document.addEventListener("drop", e => {
  if (!hasFiles(e)) return;
  e.preventDefault(); $("files").classList.remove("over");
  if ($("dlg").open) addFiles(e.dataTransfer.files);
});
window.addEventListener("beforeunload", e => { if (sending || saving || importing || unsaved()) e.preventDefault(); });

// Deletes stored files whose ticket or attachment has gone. If it can't, the next
// person in the team to open the site does it, so there's no message.
async function clearStrays() {
  try {
    const { data } = await sb.rpc("stray_files");
    if (data && data.length) await store().remove(data);
  } catch (_) {}
}
async function showStorage() {
  const { data, error } = await sb.rpc("my_storage");
  if (error) { offline(error); $("storage").textContent = "This couldn't be loaded."; return; }
  $("storage").textContent = `${data.used ? fmtSize(data.used) : "None"} of ${fmtSize(data.max)} used by attachments.`;
}

// The database has already queued any emails; this asks the server to send them.
// If it can't, nothing is lost for the person here, so there's no message.
function sendEmails() {
  clearTimeout(tellTimer);
  if (members.length > 1 || access.slack) sb.functions.invoke("notify", { method: "POST", body: { team: access.team_id } }).catch(() => {});
}

// The same, after a moment, so that several changes made together are one message in Slack.
let tellTimer = 0;
function sendSoon() { clearTimeout(tellTimer); tellTimer = setTimeout(sendEmails, 2000); }
// For changes that only go to Slack.
function tellSlack() { if (access.slack) sendSoon(); }
// Tells a team's owner that this person has joined. The page may be about to start again, so
// this waits for the answer, but not for long.
function sendJoined(team) {
  const asked = sb.functions.invoke("notify", { method: "POST", body: { team } }).catch(() => {});
  return Promise.race([asked, new Promise(done => setTimeout(done, 3000))]);
}

// ------------------------------------------------------------- live updates
// The database marks the team when anything in it changes. Supabase passes that
// on, and the page fetches what's new.
function goLive() {
  if (liveTeam === (access.team_id || null)) return;
  if (live) sb.removeChannel(live);
  let joined = false;
  live = null; liveTeam = access.team_id || null;
  if (!liveTeam) return;
  sb.realtime.setAuth(session.access_token);
  live = sb.channel("team-" + liveTeam).on("postgres_changes",
    { event: "UPDATE", schema: "public", table: "teams", filter: "id=eq." + liveTeam },
    refreshSoon).subscribe(status => {
      // Joining again after losing the connection, so something may have been missed.
      if (status === "SUBSCRIBED") { if (joined) refreshSoon(); joined = true; }
    });
}
function refreshSoon() { clearTimeout(refreshTimer); refreshTimer = setTimeout(refresh, 250); }
async function refresh() {
  if (!session || $("app").hidden) return;
  // Nobody is looking, so wait until they come back to the tab.
  if (document.hidden) { stale = true; return; }
  if ($("dlg").open && editing) { loadSteps(true); loadComments(); loadFiles(); loadHistory(); }
  // Wait while someone is dragging, saving or filling in a form.
  if (writing || dragId || dragCol || document.querySelector("dialog[open]")) { stale = true; return; }
  stale = false;
  const seq = navSeq, at = writes, was = JSON.stringify([access, members, invites, expected]);
  if (!await loadAccess()) return;
  if ((access.team_id || null) !== liveTeam) return enter();   // left, removed or joined another team
  const onAccount = !$("account").hidden;
  // People's pictures are large, so only fetch them again if someone has changed.
  if (onAccount || !access.people_at || access.people_at !== peopleAt) await loadPeople();
  const b = board, onMine = !$("mine").hidden, onHome = !$("home").hidden, onFind = !$("find").hidden;
  let news = null, mine = null;
  if (b) news = await catchUp(b.id);
  else if (onMine || onHome || onFind) {
    const [sums, rows] = await Promise.all([sb.rpc("my_boards"), onMine ? fetchMine() : onHome ? Promise.all([loadDoing(), loadBin()]) : null]);
    if (!sums.error) news = { sums: sums.data }; mine = rows;
  }
  if (seq !== navSeq || !session) return;
  // Something was saved meanwhile, so this copy may already be old.
  if (at !== writes || writing) { stale = true; if (!writing) refreshSoon(); return; }
  if (onAccount && was !== JSON.stringify([access, members, invites, expected])) renderTeam();
  if (onAccount && !document.querySelector("[data-panel=team]").hidden) await loadSlack(true);
  if (!news) return;
  const before = JSON.stringify([boards, tickets, labels, columns, columnOrder]);
  if (!onHome && boards.length !== news.sums.length) loadBin();     // one was deleted or put back
  boards = news.sums; boardsLoaded = true; renderSide();
  if (b) {
    const found = boards.find(x => x.id === b.id);
    if (!found) { carryNote = "That board has been deleted."; location.hash = "#/"; return; }
    board = found; tickets = news.list; seenAt = news.seen; loaded = true; columns = news.columns; columnOrder = news.order; setLabels(news.labels); countTucked();
    if (before !== JSON.stringify([boards, tickets, labels, columns, columnOrder])) { paintBoardName(); render(); }
  } else if (onMine) { if (mine && mineShown !== JSON.stringify([mine, boards.map(x => [x.name, x.code])])) renderMine(mine); }
  else if (onFind) await find(true);
  else renderHome();
}
document.querySelectorAll("dialog").forEach(d => d.addEventListener("close", () => { if (stale) refreshSoon(); }));

// ------------------------------------------------------------------- labels
// Each board has its own. A ticket keeps their IDs in label_ids, in the order the
// labels were made, and the database drops any that aren't this board's.
const MAX_LABELS = 5;
const labelsOf = t => (t.label_ids || []).map(id => labels.find(l => l.id === id)).filter(Boolean);
const colourName = c => c[0].toUpperCase() + c.slice(1);
function labelTags(list) {
  const box = el("div", "labels");
  list.forEach(l => { const s = el("span", "label"); s.append(el("i", tint(l)), l.name); box.append(s); });
  return box;
}
function setLabels(list) {
  labels = list;
  const pick = $("lfilter").value;
  $("lfilter").replaceChildren(new Option("All labels", ""), ...labels.map(l => new Option(l.name, l.id)));
  $("lfilter").value = labels.some(l => l.id === pick) ? pick : "";
  $("lfilter").hidden = !labels.length;
}
const pickedLabels = () => [...document.querySelectorAll("#tlabel-list input:checked")].map(i => i.value);
// The ticks in the ticket form. `chosen` is the ticket's labels, or what was ticked
// before the labels were changed.
function showTicketLabels(chosen) {
  const writable = canWrite();
  $("tlabel-list").replaceChildren(...labels.map(l => {
    const tag = el("label", "tag"), box = el("input");
    box.type = "checkbox"; box.value = l.id; box.checked = chosen.includes(l.id); box.disabled = !writable; box.onchange = capLabels;
    tag.append(box, el("i", tint(l)), l.name);
    return tag;
  }));
  $("tlabel-hint").textContent = labels.length ? "" : "This board has no labels yet.";
  $("tlabel-hint").hidden = !!labels.length;
  $("labels-edit").hidden = !writable;
  $("labels-edit").textContent = labels.length ? "Edit labels" : "Add labels";
  capLabels();
}
// Five at most: the rest can't be ticked until one is unticked.
function capLabels() {
  const chosen = labels.filter(l => pickedLabels().includes(l.id)), full = chosen.length >= MAX_LABELS;
  $("tlabel-now").replaceChildren(chosen.length ? labelTags(chosen) : "None");
  document.querySelectorAll("#tlabel-list input").forEach(i => { if (!i.checked) i.disabled = full || !canWrite(); });
  if (labels.length) { $("tlabel-hint").textContent = full ? `A ticket can have up to ${MAX_LABELS} labels.` : ""; $("tlabel-hint").hidden = !full; }
}
const labelError = err => err && err.code === "P0001" ? err.message : whyNot(err);
async function reloadLabels() {
  if (!board) return;
  const id = board.id, { data, error } = await labelsOn(id);
  if (error || !board || board.id !== id) return;
  setLabels(data);
  render();
}
function openLabels() {
  if (!board || !canWrite()) return;
  say($("lmsg"), ""); $("lname").value = ""; $("lcolour").value = COLOURS[labels.length % COLOURS.length];
  listLabels();
  $("ldlg").showModal();
  $("lname").focus();
}
function listLabels() {
  $("llist").replaceChildren(...labels.map(l => {
    const li = el("li"), name = el("input"), colour = el("select"), del = el("button", "danger", "Delete"), dot = el("i", tint(l));
    name.value = l.name; name.maxLength = 30; name.setAttribute("aria-label", "Label name");
    COLOURS.forEach(c => colour.add(new Option(colourName(c), c)));
    colour.value = l.colour; colour.setAttribute("aria-label", "Colour of " + l.name);
    const save = async () => {
      const changes = {}, typedName = name.value.replace(/\s+/g, " ").trim();
      if (!typedName) { name.value = l.name; return; }
      if (typedName !== l.name) changes.name = typedName;
      if (colour.value !== l.colour) changes.colour = colour.value;
      if (!Object.keys(changes).length) return;
      const err = await attempt("label:" + l.id, async () => { const { error } = await sb.from("labels").update(changes).eq("id", l.id); if (error) throw error; });
      if (err) { say($("lmsg"), labelError(err), true); name.value = l.name; colour.value = l.colour; return; }
      Object.assign(l, changes); dot.className = tint(l); say($("lmsg"), `Saved ${l.name}.`);
      await reloadLabels();
    };
    name.onchange = colour.onchange = save;
    name.onkeydown = e => { if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); name.blur(); } };
    const used = tickets.filter(t => (t.label_ids || []).includes(l.id)).length;
    del.type = "button"; del.append(el("span", "sr", " " + l.name));
    twoStep(del, used ? `Confirm: remove from ${plural(used, "ticket")}` : "Confirm: delete", async () => {
      const err = await attempt("label:" + l.id, async () => { const { error } = await sb.from("labels").delete().eq("id", l.id); if (error) throw error; });
      if (err) return say($("lmsg"), labelError(err), true);
      tickets.forEach(t => { if (t.label_ids) t.label_ids = t.label_ids.filter(x => x !== l.id); });
      say($("lmsg"), `Deleted ${l.name}.`);
      await reloadLabels(); listLabels();
    });
    li.append(dot, name, colour, del);
    return li;
  }));
  $("llist").hidden = !labels.length;
  $("ladd").disabled = labels.length >= 20;
}
COLOURS.forEach(c => { $("lcolour").add(new Option(colourName(c), c)); $("tcolour").add(new Option(colourName(c), c)); });
$("lform").onsubmit = async e => {
  e.preventDefault();
  const name = $("lname").value.replace(/\s+/g, " ").trim();
  if (!name) return say($("lmsg"), "Type a name for the label.", true);
  if (!board) return;
  $("ladd").disabled = true;
  const err = await attempt("labels", async () => { const { error } = await sb.from("labels").insert({ board_id: board.id, name, colour: $("lcolour").value }); if (error) throw error; });
  $("ladd").disabled = false;
  if (err) return say($("lmsg"), labelError(err), true);
  say($("lmsg"), `Added ${name}.`); $("lname").value = ""; $("lcolour").value = COLOURS[(labels.length + 1) % COLOURS.length];
  await reloadLabels(); listLabels(); $("lname").focus();
};
$("lclose").onclick = () => $("ldlg").close();
// Back in the ticket form, keep what was ticked, minus any label just deleted.
$("ldlg").addEventListener("close", () => { if ($("dlg").open) showTicketLabels(pickedLabels().filter(id => labels.some(l => l.id === id))); });
$("labels-edit").onclick = openLabels;
$("bcolumns").onclick = () => { $("bdlg").close(); openColumns(); };
$("blabels").onclick = () => { $("bdlg").close(); openLabels(); };

// ---------------------------------------------------------- tickets by email
// Each change is saved as it's made. The database makes the address, and only says it to
// people who can change the board.
let mailbox = null, mailFor = "";
const mailAddress = () => CFG.TICKETS_EMAIL.replace("@", `+${(board.code || "TKT").toLowerCase()}-${mailbox.key}@`);
async function openMail() {
  if (!board || !canWrite()) return;
  const id = mailFor = board.id;
  mailbox = null; paintMail(); say($("mail-msg"), "Loading…"); $("maildlg").showModal();
  const { data, error } = await sb.rpc("board_email", { board: id });
  if (mailFor !== id || !$("maildlg").open) return;
  if (error) { offline(error); return say($("mail-msg"), "This couldn't be loaded. Close it and try again.", true); }
  say($("mail-msg"), ""); mailbox = data; paintMail(); $("mail-on").focus();
}
function paintMail() {
  const m = mailbox || {};
  $("mail-on").disabled = !mailbox; $("mail-on").checked = !!m.on; $("mail-more").hidden = !m.on;
  twoStep($("mail-new"), "Confirm: stop the old address working", () => saveMail({ fresh: true }, "This board has a new address. The old one has stopped working."));
  $("mail-new").textContent = "Get a new address";
  if (!m.on || !board) return;
  $("mail-addr").value = mailAddress(); $("mail-any").checked = m.anyone;
  const team = board.private ? "Only you can send to it" : `Only people in ${access.team_name} can send to it`;
  $("mail-hint").textContent = m.anyone ? "Anyone who has this address can add tickets, including by mistake or as spam. Each ticket says who sent it. You can forward another address here, such as your support inbox."
    : `${team}, from the email address they log in with. Emails forwarded automatically from another inbox need this turned on.`;
  $("mail-no").hidden = !m.refused_at;
  if (m.refused_at) $("mail-no").textContent = `The last email turned away was ${ago(m.refused_at)}. ${m.refused_why}`;
}
async function saveMail(change, done) {
  const id = mailFor, want = { ...mailbox, ...change };
  const err = await attempt("mail:" + id, async () => {
    const { data, error } = await sb.rpc("set_board_email", { board: id, turn_on: want.on, let_anyone: want.anyone, fresh: !!change.fresh });
    if (error) throw error;
    if (mailFor === id) mailbox = data;
  });
  if (mailFor !== id) return;
  paintMail(); say($("mail-msg"), err ? whyNot(err) : done, !!err);
}
$("bemail").onclick = () => { $("bdlg").close(); openMail(); };
$("mail-on").onchange = () => saveMail({ on: $("mail-on").checked }, $("mail-on").checked ? "Saved. Emails to this address now become tickets." : "Saved. Emails to this board are now turned away.");
$("mail-any").onchange = () => saveMail({ anyone: $("mail-any").checked }, $("mail-any").checked ? "Saved. Anyone can now send to it." : "Saved. Only the team can send to it.");
$("mail-copy").onclick = async () => {
  try { await navigator.clipboard.writeText(mailAddress()); say($("mail-msg"), "Copied."); }
  catch (_) { $("mail-addr").select(); say($("mail-msg"), "Your browser didn't allow that. The address is selected, so you can copy it yourself.", true); }
};
$("mail-addr").onfocus = () => $("mail-addr").select();
$("mail-close").onclick = () => $("maildlg").close();

// ------------------------------------------------------------------ columns
// Every column works the same way: a colour, a name, and whether tickets in it are finished.
// Ones added here start as status "doing", and a finished one is "done".
async function reloadColumns() {
  if (!board) return;
  const id = board.id, news = await catchUp(id);
  if (!news || !board || board.id !== id) return;
  columns = news.columns; columnOrder = news.order; tickets = news.list; seenAt = news.seen; render();
}
const changeColumn = (id, fn) => attempt("column:" + id, async () => { const { error } = await fn(sb.from("board_columns")); if (error) throw error; });
const COLUMN_MOST = "A board can have up to " + MOST_COLUMNS + " columns.";
const nextColour = () => COLOURS.find(c => !columns.some(x => x.colour === c)) || COLOURS[columns.length % COLOURS.length];
function openColumns() {
  if (!board || !canWrite()) return;
  say($("colmsg"), ""); $("colname").value = "";
  listColumns(); $("colcolour").value = nextColour(); $("cdlg").showModal(); $("colname").focus();
}
function listColumns() {
  $("collist").replaceChildren(...placesWith(columns, columnOrder).slice(1).map((c, at, all) => {
    // Up is towards the left of the board. Moving the first or last one that way does nothing.
    const ends = el("span", "ends");
    [["↑", at - 1, "up"], ["↓", at + 1, "down"]].forEach(([arrow, to, way]) => {
      const b = el("button", "move", arrow); b.type = "button"; b.title = "Move " + way; b.dataset.move = c.id + way;
      b.setAttribute("aria-label", `Move ${shownName(c.name)} ${way}`); b.disabled = to < 0 || to >= all.length;
      b.onclick = async () => {
        moveColumn(c.id, to); listColumns();
        const again = [way, way === "up" ? "down" : "up"].map(w => $("collist").querySelector(`[data-move="${c.id + w}"]`)).find(x => x && !x.disabled);
        if (again) again.focus();
      };
      ends.append(b);
    });
    const li = el("li"), name = el("input"), colour = el("select"), end = el("label", "ended"), done = el("input"), del = el("button", "danger", "Delete"), dot = el("i", flagTint(c));
    name.value = shownName(c.name); name.maxLength = 30; name.setAttribute("aria-label", "Column name");
    COLOURS.forEach(k => colour.add(new Option(colourName(k), k)));
    colour.value = c.colour; colour.setAttribute("aria-label", "Colour of " + shownName(c.name));
    done.type = "checkbox"; done.checked = c.status === "done"; done.dataset.done = c.id; end.append(done, "Finished", el("span", "sr", ": " + shownName(c.name)));
    // A board needs one of each kind, so the last can't change or go. The database checks too.
    const only = all.filter(p => (p.status === "done") === done.checked).length < 2;
    done.disabled = del.disabled = only;
    end.title = del.title = !only ? "" : done.checked ? "A board needs at least one finished column" : "A board needs at least one column that isn't finished";
    name.onchange = colour.onchange = done.onchange = async () => {
      const typedName = name.value.replace(/\s+/g, " ").trim(), changes = {};
      if (!typedName) { name.value = shownName(c.name); return; }
      if (typedName !== shownName(c.name)) changes.name = typedName;
      if (colour.value !== c.colour) changes.colour = colour.value;
      if (done.checked !== (c.status === "done")) changes.status = done.checked ? "done" : "doing";
      if (!Object.keys(changes).length) return;
      const err = await changeColumn(c.id, t => t.update(changes).eq("id", c.id));
      if (err) { say($("colmsg"), labelError(err), true); name.value = shownName(c.name); colour.value = c.colour; done.checked = c.status === "done"; return; }
      Object.assign(c, changes); dot.className = flagTint(c); say($("colmsg"), `Saved ${shownName(c.name)}.`);
      await reloadColumns(); arm();
      if (changes.status) { listColumns(); const again = $("collist").querySelector(`[data-done="${c.id}"]`); if (again) again.focus(); }   // what can be ticked or deleted may differ
    };
    name.onkeydown = e => { if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); name.blur(); } };
    const arm = () => {                  // again after each change, as the question names the column
      const n = tickets.filter(t => placeOf(t) === c.id).length, to = bestFor(places().filter(p => p.id !== c.id), c.status);
      del.textContent = "Delete"; del.append(el("span", "sr", " " + shownName(c.name)));
      twoStep(del, n && to ? `Confirm: move ${plural(n, "ticket")} to ${to.name}` : "Confirm: delete", async () => {
        const err = await changeColumn(c.id, t => t.delete().eq("id", c.id));
        if (err) return say($("colmsg"), labelError(err), true);
        say($("colmsg"), `Deleted ${shownName(c.name)}.`);
        await reloadColumns(); listColumns();
      });
    };
    del.type = "button"; arm();
    li.append(dot, name, colour, end, del, ends);
    return li;
  }));
  const full = columns.length >= MOST_COLUMNS;
  $("coladd").disabled = full; $("coladd").title = full ? COLUMN_MOST : "";
}
COLOURS.forEach(c => $("colcolour").add(new Option(colourName(c), c)));
$("colform").onsubmit = async e => {
  e.preventDefault();
  const name = $("colname").value.replace(/\s+/g, " ").trim(), id = board && board.id;
  if (!name) return say($("colmsg"), "Type a name for the column.", true);
  if (!id) return;
  $("coladd").disabled = true;
  const err = await changeColumn("new", t => t.insert({ board_id: id, name, status: "doing", colour: $("colcolour").value }));
  $("coladd").disabled = false;
  if (err) return say($("colmsg"), labelError(err), true);
  say($("colmsg"), `Added ${name}.`); $("colname").value = "";
  await reloadColumns(); listColumns(); $("colcolour").value = nextColour(); $("colname").focus();
};
$("colclose").onclick = () => $("cdlg").close();

// ------------------------------------------------------- keyboard shortcuts
// One key each, so they only work when nobody is typing and no window or menu is open. People
// who use their voice or a switch can turn them off, on each device.
const keysOn = () => { try { return recall(localStorage, "shortcuts") !== "off"; } catch (_) { return true; } };
function openKeys() { $("keys-on").checked = keysOn(); $("kdlg").showModal(); }
function paintKeys() { $("new").title = keysOn() ? "Shortcut: N" : ""; $("search").title = keysOn() ? "Shortcut: /" : ""; }
$("keys-open").onclick = openKeys;
$("kclose").onclick = () => $("kdlg").close();
$("keys-on").onchange = () => { try { keep(localStorage, "shortcuts", $("keys-on").checked ? "" : "off"); } catch (_) {} paintKeys(); };
paintKeys();
document.addEventListener("keydown", e => {
  if (e.defaultPrevented || e.isComposing || e.repeat || e.ctrlKey || e.metaKey || e.altKey || !session || $("app").hidden || !keysOn()) return;
  const on = document.activeElement;
  if (on && (on.isContentEditable || on.matches("textarea,select,input:not([type=checkbox],[type=radio])"))) return;
  if (document.querySelector("dialog[open],.menu:popover-open")) return;
  const onBoard = !!board && !$("board-view").hidden, tab = onBoard && ["on-board", "in-backlog", "in-calendar", "in-epics"][Number(e.key) - 1];
  if (e.key === "?") openKeys();
  else if (e.key === "/") { const box = $(onBoard ? "search" : "find-words"); if (!onBoard && $("find").hidden) location.hash = "#/search"; else { box.focus(); box.select(); } }
  else if (e.key.toLowerCase() === "n" && onBoard && loaded && !$("new").disabled) $("new").click();
  else if (tab) location.hash = $(tab).getAttribute("href");
  else return;
  e.preventDefault();
});

// ------------------------------------------------------------------ account
async function every(table, order) {
  const { data, error } = await allRows(() => sb.from(table).select("*").order(order, { ascending: true }).order("id", { ascending: true }));
  if (error) throw error;
  return data;
}

async function everyReaction() {
  const { data, error } = await allRows(() => sb.from("comment_reactions").select("comment_id,user_id,emoji").order("comment_id", { ascending: true }).order("user_id", { ascending: true }).order("emoji", { ascending: true }));
  if (error) throw error;
  return data;
}

$("export").onclick = async () => {
  let b, t, c, f, l, s, o, r;
  try { [b, t, c, f, l, s, o, r] = await Promise.all([every("boards", "created_at"), every("tickets", "num"), every("ticket_comments", "created_at"), every("ticket_attachments", "created_at"), every("labels", "created_at"), every("ticket_steps", "created_at"), every("board_columns", "created_at"), everyReaction()]); }
  catch (error) { return note(offline(error) ? "Your tickets couldn't be downloaded. Check your connection and try again." : "Your tickets couldn't be downloaded" + OUR_SIDE, { bad: true }); }
  const out = { exported_at: new Date().toISOString(), boards: b.map(x => ({
    name: x.name, code: x.code, created_at: x.created_at, labels: l.filter(m => m.board_id === x.id).map(m => ({ name: m.name, colour: m.colour })),
    columns: placesWith(o.filter(m => m.board_id === x.id), x.column_order || []).map(p => p.name),
    tickets: t.filter(k => k.board_id === x.id).map(k => ({
      number: key(k, x.code), ...(k.epic && { epic: true }), part_of: k.parent_id && t.some(m => m.id === k.parent_id) ? key(t.find(m => m.id === k.parent_id), x.code) : null, title: k.title, description: k.description, ...(k.emailed_by && { emailed_by: k.emailed_by }), status: k.status, column: k.epic ? null : (o.find(m => m.id === k.column_id) || BACKLOG).name,
      labels: (k.label_ids || []).map(id => (l.find(m => m.id === id) || {}).name).filter(Boolean),
      priority: k.priority, assignee: nameOf(k), start_date: k.start_date, due_date: k.due_date, archived: k.archived, created_at: k.created_at,
      checklist: s.filter(m => m.ticket_id === k.id).map(m => ({ step: m.body, done: m.done })),
      comments: c.filter(m => m.ticket_id === k.id).map(m => ({ by: (members.find(p => p.user_id === m.author_id) || { name: m.author_name }).name, body: m.body, created_at: m.created_at,
        reactions: r.filter(x => x.comment_id === m.id).map(x => ({ by: (members.find(p => p.user_id === x.user_id) || { name: "" }).name, emoji: x.emoji })) })),
      attachments: f.filter(m => m.ticket_id === k.id && m.ready).map(m => ({ name: m.name, size: m.size, by: addedBy(m), created_at: m.created_at, ...(m.id === k.cover && { cover: true }) })) })) })) };
  saveFile(new Blob([JSON.stringify(out, null, 2)], { type: "application/json" }), "kanbarn-export.json");
};

async function callFunction(name, body) {
  const { data, error } = await sb.functions.invoke(name, { method: "POST", body: { ...body, team: access.team_id } });
  if (error) {
    let msg = "";
    try { msg = (await error.context.json()).error; } catch (_) {}
    throw new Error(msg || "Couldn't reach the server. Please try again.");
  }
  return data;
}

const isLive = () => ["active", "trialing", "past_due"].includes(access.status);
const chosenPlan = () => { const r = document.querySelector("input[name=plan]:checked"); return r && plans.find(p => p.id === r.value); };
function describePlan() {
  const p = chosenPlan(), now = plans.find(x => x.id === access.plan);
  $("pay-go").disabled = !p;
  $("pay-go").textContent = isLive() ? "Change plan" : "Continue to payment";
  $("pay-terms").textContent = !p ? ""
    : !isLive() ? `${money(p.price_pence)} for the whole team, charged today and again every year.`
    : now && p.price_pence > now.price_pence ? `${money(p.price_pence)} a year. Today you pay the difference for the rest of this year, using the card we have.`
    : `${money(p.price_pence)} a year from your next renewal. The smaller team size applies straight away.`;
}
async function choosePlan() {
  if (!plans.length) {
    const { data, error } = await sb.from("plans").select("id,seats,boards,price_pence,storage_mb").order("price_pence", { ascending: true });
    if (error) return note(offline(error) ? "The plans couldn't be loaded. Check your connection and try again." : "The plans couldn't be loaded" + OUR_SIDE, { bad: true });
    plans = data.filter(p => p.price_pence > 0);
  }
  await loadPeople();
  const used = usedSeats();
  $("plans").replaceChildren(...plans.map(p => {
    const label = el("label"), pick = el("input"), current = isLive() && p.id === access.plan;
    pick.type = "radio"; pick.name = "plan"; pick.value = p.id; pick.onchange = describePlan;
    pick.disabled = current || p.seats < used;
    label.append(pick, el("span", null, `Up to ${p.seats} accounts, ${fmtSize(p.storage_mb * MB)} of files` + (current ? " (your plan)" : p.seats < used ? " (too small for your team)" : "")), el("span", null, money(p.price_pence) + " a year"));
    return label;
  }));
  const first = $("plans").querySelector("input:enabled");
  if (first && !isLive()) first.checked = true;
  say($("pay-msg"), ""); describePlan(); $("pay").showModal();
}
$("subscribe").onclick = $("account-plan").onclick = choosePlan;
$("pay-go").onclick = async () => {
  const plan = chosenPlan();
  if (!plan) return;
  $("pay-go").disabled = true; say($("pay-msg"), isLive() ? "Changing your plan…" : "Taking you to our payment page…");
  try {
    const { url } = await callFunction("create-checkout", { plan: plan.id });
    if (url) { location.href = url; return; }
    $("pay").close(); await waitForSubscription(plan.id);
  }
  catch (err) { say($("pay-msg"), err.message, true); $("pay-go").disabled = false; }
};
$("manage").onclick = async () => {
  try { const { url } = await callFunction("billing-portal"); location.href = url; }
  catch (err) { note(err.message, { bad: true }); }
};

// After paying, Stripe tells our server in the background. Wait for it briefly.
async function waitForSubscription(plan) {
  note(plan ? "Changing your plan…" : "Thanks. Confirming your payment…", { stay: true });
  for (let i = 0; i < 15; i++) {
    await loadAccess();
    if (plan ? access.plan === plan : access.status === "active" || access.status === "trialing") {
      await showRoute(); note(plan ? "Your plan has changed." : "Your team's plan is ready. Thank you!"); return;
    }
    await new Promise(r => setTimeout(r, 2000));
  }
  note("Your payment is still being confirmed. Reload this page in a minute.", { stay: true });
}

$("delete-account").onclick = $("setup-delete").onclick = async () => {
  say($("gone-msg"), "");
  if (access.team_id) await loadPeople();
  const others = access.is_owner && members.length > 1, owned = myTeams().filter(t => t.is_owner).map(t => t.name);
  $("gone-text").textContent = others ? "You own this team, so remove the other people from it first, or make someone else the owner on the Team tab. Deleting your account then deletes the team with all its boards and tickets."
    : owned.length > 1 ? `This permanently deletes your login and the teams you own (${owned.join(", ")}), with all their boards and tickets. Active subscriptions are cancelled straight away. This cannot be undone.`
    : access.is_owner || owned.length ? `This permanently deletes your login, ${owned.length && myTeams().length > 1 ? "your team " + owned[0] : "your team"} and all its boards and tickets. An active subscription is cancelled straight away. This cannot be undone.`
    : access.team_id ? "This permanently deletes your login. Boards, tickets and comments you made stay with your team, and any private boards pass to its owner. This cannot be undone."
    : "This permanently deletes your login. This cannot be undone.";
  $("gone-go").disabled = !!others; $("gone").showModal();
};
$("gone-go").onclick = async () => {
  $("gone-go").disabled = true; say($("gone-msg"), "Deleting…");
  try {
    await callFunction("delete-account");
    $("gone").close();
    await sb.auth.signOut();
    history.replaceState(null, "", "#/login"); showSignedOut();
    setMode("in"); say($("auth-msg"), "Your account has been deleted.");
  } catch (err) { say($("gone-msg"), err.message, true); $("gone-go").disabled = false; }
};

// Refresh when the person comes back to the tab.
document.addEventListener("visibilitychange", async () => {
  if (document.visibilityState !== "visible" || !session || ($("app").hidden && $("setup").hidden)) return;
  // Fetch what changed while they were away, or everything if it never loaded.
  const ready = $("setup").hidden && (board ? loaded : boardsLoaded || !$("account").hidden);
  if (ready || document.querySelector("dialog[open]")) await refresh(); else await enter();
});

start();
})();
