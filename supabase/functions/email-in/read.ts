// Takes an email apart, for email-in. Everything in it was written by a stranger.
import PostalMime from "npm:postal-mime@4.3.1";

export type File = { name: string; type: string; data: Uint8Array<ArrayBuffer> };
export type Email = { from: string; name: string; verified: boolean; automatic: boolean; subject: string; words: string; id: string; files: File[] };

// The headers as they arrived, first to last, with long ones joined back into one line.
function headers(raw: Uint8Array): [string, string][] {
  const text = new TextDecoder("latin1").decode(raw.subarray(0, 262144)), end = text.search(/\r?\n\r?\n/);
  return (end < 0 ? text : text.slice(0, end)).replace(/\r?\n[ \t]+/g, " ").split(/\r?\n/)
    .map((l): [string, string] => [l.slice(0, l.indexOf(":")).trim().toLowerCase(), l.slice(l.indexOf(":") + 1).trim()]);
}

// Whether the address it says it's from was proved (DMARC). Cloudflare puts its answer first.
// Any further down came with the email, so could be made up. Anything unusual counts as a no:
// a second answer could have been slipped in through the sender's own address.
export function proved(list: [string, string][], from: string): boolean {
  const all = (name: string) => list.filter(([n]) => n === name).map(([, v]) => v);
  const said = all("authentication-results")[0] ?? "", domain = from.split("@")[1];
  if (all("from").length !== 1 || !domain || !/^mx\.cloudflare\.net\s*;/i.test(said)) return false;
  if ((said.match(/(?<![\w.])dmarc\s*=/gi) ?? []).length !== 1 || !/;\s*dmarc=pass(?=[\s;(]|$)/i.test(said)) return false;
  const about = /\bheader\.from=([^\s;]+)/i.exec(said.slice(said.search(/dmarc=pass/i)))?.[1];
  return !about || about.toLowerCase().replace(/^.*@/, "") === domain;
}

const ENTITIES: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", rsquo: "’", lsquo: "‘", rdquo: "”", ldquo: "“", ndash: "–", mdash: "—", hellip: "…", pound: "£", euro: "€", copy: "©" };
// The words of an email that only came as a web page. The result is only ever shown as text.
export function wordsOf(html: string): string {
  return html.replace(/<!--[\s\S]*?(?:-->|$)/g, "").replace(/<(style|script|head|title)\b[\s\S]*?(?:<\/\1\s*>|$)/gi, "")
    .replace(/\s+/g, " ").replace(/<li\b[^>]*>/gi, "\n- ").replace(/<br\b[^>]*>|<\/(?:p|div|tr|h[1-6]|ul|ol|table|blockquote)\s*>/gi, "\n").replace(/<[^>]*>/g, "")
    .replace(/&(?:#(\d{1,7})|#x([0-9a-f]{1,6})|([a-z]+));/gi, (all, n, x, word) => {
      const code = n ? Number(n) : x ? parseInt(x, 16) : 0;
      return word ? ENTITIES[word.toLowerCase()] ?? all : code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : "";
    });
}
const tidy = (text: string) => text.replace(/\r\n?/g, "\n").replace(/\u0000/g, "").replace(/[ \t\u00a0]+$/gm, "").replace(/\n{3,}/g, "\n\n").trim();

// The same rules as sendFile() in app.js: no characters that can disguise a name, and only
// pictures keep their type, so a browser never opens anything else as a page.
const PICTURES: Record<string, string> = { png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp" };
const extOf = (name: string) => (/\.([^.]+)$/.exec(name)?.[1] ?? "").toLowerCase();
function nameFor(given: string, type: string): string {
  // deno-lint-ignore no-control-regex
  const clean = given.replace(/[\u0000-\u001f\u007f-\u009f/\\\u202a-\u202e\u2066-\u2069]/g, "_").trim();
  const made = Object.entries(PICTURES).find(([, t]) => t === type)?.[0];
  const name = clean || (made ? `picture.${made}` : type === "message/rfc822" ? "email.eml" : "file");
  const end = extOf(name) && extOf(name).length < 12 ? "." + extOf(name) : "";
  return [...name].length > 200 ? [...name].slice(0, 200 - end.length).join("") + end : name;
}
// Small pictures inside the words are nearly always logos from a signature.
const LOGO = 20 * 1024;

export async function read(raw: Uint8Array<ArrayBuffer>): Promise<Email> {
  const mail = await PostalMime.parse(raw, { attachmentEncoding: "arraybuffer" }), list = headers(raw);
  const from = mail.from && "address" in mail.from ? (mail.from.address ?? "").trim().toLowerCase() : "";
  const has = (name: string, what: RegExp) => list.some(([n, v]) => n === name && what.test(v));
  const files: File[] = [];
  for (const a of mail.attachments) {
    const data = typeof a.content === "string" ? new TextEncoder().encode(a.content) : new Uint8Array(a.content as ArrayBuffer);
    const inside = a.disposition === "inline" || a.related === true;
    if (!data.length || (inside && a.mimeType.startsWith("image/") && data.length < LOGO)) continue;
    const name = nameFor(a.filename ?? "", a.mimeType);
    files.push({ name, type: PICTURES[extOf(name)] ?? "application/octet-stream", data });
  }
  // One without an ID still has to be recognised if it's delivered again.
  const print = async () => [...new Uint8Array(await crypto.subtle.digest("SHA-256", raw))].map((b) => b.toString(16).padStart(2, "0")).join("");
  return {
    from, name: (mail.from?.name ?? "").replace(/\u0000/g, ""), verified: proved(list, from),
    // "I'm away" replies and the like. Ones only sent by a computer, such as forms, still count.
    automatic: has("auto-submitted", /^auto-(?:replied|notified)/i) || has("x-autoreply", /^yes/i) || has("precedence", /^auto_reply/i) || has("content-type", /^multipart\/report/i),
    subject: (mail.subject ?? "").replace(/\u0000/g, "").replace(/^(?:\s*(?:re|fwd?)\s*:)+\s*/i, ""),
    words: tidy(mail.text?.trim() ? mail.text : wordsOf(mail.html ?? "")), id: mail.messageId?.trim() || await print(), files,
  };
}
