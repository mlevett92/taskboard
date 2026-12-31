// Runs before the page is drawn. The homepage is in index.html ready to read, for visitors
// and search engines, so this hides it from anyone who's about to see something else: people
// who are logged in, and links into the app. show() in app.js takes "opening" off again.
(() => {
"use strict";
let known = false;
try { known = Object.keys(localStorage).some(k => /^sb-.+-auth-token$/.test(k)); } catch { /* storage is blocked */ }
if (known || !/^(#\/?)?$/.test(location.hash)) document.documentElement.classList.add("opening");
})();
