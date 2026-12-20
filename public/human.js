// Cloudflare Turnstile: checks a person is there before signing in, signing up or
// resetting a password, so bots can't. Off until config.js has TURNSTILE_SITE_KEY.
// Supabase checks the result, so leaving this out of a request gains nothing.
(() => {
"use strict";
const key = (window.APP_CONFIG || {}).TURNSTILE_SITE_KEY;
// Cloudflare asks for this file to be loaded from its own address, never copied.
const SRC = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
let loading = null, shown = null;

function load() {
  return loading = loading || new Promise((done, fail) => {
    const s = document.createElement("script");
    s.src = SRC; s.async = true;
    s.onload = () => window.turnstile ? done() : s.onerror();
    s.onerror = () => { loading = null; s.remove(); fail(new Error("The check that you're a person couldn't load. Check your connection, turn off any ad blocker for this site, and try again.")); };
    document.head.append(s);
  });
}
// Gives a fresh token, as each one works once. Most people see nothing. `asked` runs if
// Cloudflare wants them to tick a box, which appears in `box`.
async function token(box, asked) {
  if (!key) return undefined;
  await load();
  return new Promise((done, fail) => {
    const failed = () => { clearTimeout(slow); fail(new Error("We couldn't check that you're a person. Please try again.")); return true; };
    const slow = setTimeout(failed, 30000);
    if (shown !== null) window.turnstile.remove(shown);
    box.classList.remove("on");
    shown = window.turnstile.render(box, {
      sitekey: key, appearance: "interaction-only", size: "flexible", retry: "never", "refresh-expired": "never", "response-field": false,
      "before-interactive-callback": () => { clearTimeout(slow); box.classList.add("on"); if (asked) asked(); },
      "after-interactive-callback": () => box.classList.remove("on"),
      callback: t => { clearTimeout(slow); box.classList.remove("on"); done(t); },
      "error-callback": failed, "timeout-callback": failed, "expired-callback": failed, "unsupported-callback": failed,
    });
  });
}
window.Human = { ready() { if (key) load().catch(() => {}); }, token };   // ready() fetches the script early
})();
