// Tells the site's admins when something breaks. Sends what went wrong, which part of
// the site it was and the browser, never what people typed. The database cleans the
// text again (clean_report in schema.sql).
(() => {
"use strict";
let send = null, page = () => "unknown";
const sent = new Set();

function browser() {
  const ua = navigator.userAgent;
  const b = ua.match(/(Edg|OPR|Firefox|FxiOS|CriOS|Chrome)\/(\d+)/) || ua.match(/(Version)\/(\d+).*Safari/) || [];
  const name = { Edg: "Edge", OPR: "Opera", FxiOS: "Firefox", CriOS: "Chrome", Version: "Safari" }[b[1]] || b[1] || "Unknown";
  const on = (ua.match(/iPhone|iPad|Android|Windows|Macintosh|CrOS|Linux/) || ["unknown"])[0];
  return `${name} ${b[2] || ""} on ${on === "Macintosh" ? "Mac" : on}`.replace(/ +/g, " ");
}
// Each problem is sent once per visit, and never more than 10 in all.
function report(what, place) {
  const mark = what + place;
  if (!send || !what || sent.has(mark) || sent.size >= 10) return;
  sent.add(mark);
  send({ what: String(what).slice(0, 1000), place, page: page(), browser: browser() });
}
// "app.js:10:5" from a script of ours, or "" for anything else, such as a browser extension.
const ours = text => { const m = String(text || "").split(location.origin + "/").slice(1).join("\n").match(/^([\w./-]+\.js)[^\s:]*:(\d+):(\d+)/); return m ? m.slice(1).join(":") : ""; };
const noConnection = e => !navigator.onLine || /failed to fetch|networkerror|load failed|aborted/i.test((e && e.message) || "");

addEventListener("error", e => {
  const place = ours(`${e.filename}:${e.lineno}:${e.colno}`);
  if (place) report(e.message, place);
});
addEventListener("unhandledrejection", e => {
  const why = e.reason, place = ours(why && why.stack);
  if (place && !noConnection(why)) report(`${why.name || "Error"}: ${why.message}`, place);
});

// What the Supabase library uses to make requests. Passes everything through, and
// reports replies that mean something is broken rather than refused on purpose.
async function watchedFetch(input, init) {
  const reply = await fetch(input, init);
  if (!reply.ok) check(reply.clone(), new URL(typeof input === "string" ? input : input.url || input), (init && init.method) || "GET").catch(() => {});
  return reply;
}
async function check(reply, url, method) {
  const [, part, , ...rest] = url.pathname.split("/");
  if (/report_error$/.test(url.pathname) || reply.status === 401) return;
  if (part === "auth" && reply.status < 500) return;                                  // wrong password and so on
  if (part === "functions" && (reply.status < 500 || reply.status === 503)) return;   // 503: not set up yet
  const said = await reply.json().catch(() => ({}));
  if (said.code === "P0001") return;                                                  // written for the person to read
  // Leave out IDs: only the table, function or kind of request.
  const what = part === "storage" ? "files" : part === "functions" ? url.pathname.split("/").pop() : rest.filter(x => !/[0-9a-f]{8}-/.test(x)).slice(0, 2).join("/");
  report(`${reply.status} ${said.code || ""} ${said.message || said.error || ""}`.replace(/ +/g, " ").trim(), `${part}: ${method} ${what}`);
}

window.Reports = { fetch: watchedFetch, start(sendThem, whichPage) { send = sendThem; page = whichPage; } };
})();
