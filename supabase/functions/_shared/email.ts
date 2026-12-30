// How every email looks, close to the website. The notify function uses it for ticket
// emails, and supabase/emails/build.ts for the login emails, which Supabase sends itself.
// It's built from tables with the styles written on each part, as many email programs
// ignore anything newer. The logo is a PNG because most of them can't show an SVG.

// Anything people typed must go through this, so it can't add links or change the look.
export const esc = (text: string) =>
  text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

// A comment without its formatting marks (see MARKS in public/app.js, and change both
// together). Links stay as words and an address, so a comment can't disguise where one goes.
const FORMAT = /(?<![\p{L}\p{N}*])\*\*(?![\s*])(.+?)(?<![\s*])\*\*(?![\p{L}\p{N}*])|(?<![\p{L}\p{N}_])_(?![\s_])(.+?)(?<![\s_])_(?![\p{L}\p{N}_])|\[([^[\]\n]+)\]\(((?:https?:\/\/|www\.)[^\s()]+(?:\([^\s()]*\)[^\s()]*)*)\)|https?:\/\/\S+/gu;
export const plain = (text: string): string =>
  text.replace(FORMAT, (all, bold, italic, label, url) => bold || italic ? plain(bold || italic) : url ? `${plain(label)} (${url})` : all);

const FONT = "font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif";
export const para = (html: string) => `<p style="margin:0 0 16px;${FONT};font-size:16px;line-height:24px;color:#1c2530">${html}</p>`;
// A ticket, with what was said about it if there's anything.
export const ticketBox = (title: string, said = "") =>
  `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:0 0 20px"><tr>
<td style="border:1px solid #d5dbe2;border-left:4px solid #1e6b34;border-radius:6px;padding:14px 16px;${FONT};font-size:16px;line-height:24px;color:#1c2530;word-break:break-word"><strong>${esc(title)}</strong>${said ? `<br><span style="color:#55616f">${esc(said).replace(/\r?\n/g, "<br>")}</span>` : ""}</td>
</tr></table>`;

// `preview` is the line an inbox shows beside the subject. `body` and `foot` are HTML.
export type Email = { site: string; preview: string; title: string; body: string; button: string; url: string; foot: string };
export const layout = (e: Email) => `<!DOCTYPE html>
<html lang="en-GB">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<meta name="color-scheme" content="light">
<meta name="supported-color-schemes" content="light">
<title>${esc(e.title)}</title>
</head>
<body style="margin:0;padding:0;background:#f5f6f8">
<div style="display:none;max-height:0;overflow:hidden">${esc(e.preview)}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#f5f6f8"><tr><td align="center" style="padding:32px 16px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:520px">
<tr><td bgcolor="#e4f2e7" style="background:#e4f2e7;border:1px solid #d5dbe2;border-bottom:0;border-radius:10px 10px 0 0;padding:18px 28px"><img src="${e.site}/icons/email-logo.png" width="118" height="34" alt="Kanbarn" style="display:block;border:0;${FONT};font-size:21px;font-weight:600;color:#14472a"></td></tr>
<tr><td bgcolor="#ffffff" style="background:#ffffff;border:1px solid #d5dbe2;border-top:0;border-radius:0 0 10px 10px;padding:28px 28px 12px">
<h1 style="margin:0 0 14px;${FONT};font-size:22px;line-height:28px;font-weight:600;color:#14472a">${esc(e.title)}</h1>
${e.body}
<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:24px 0"><tr><td bgcolor="#1e6b34" style="background:#1e6b34;border-radius:6px"><a href="${esc(e.url)}" style="display:inline-block;padding:12px 22px;${FONT};font-size:16px;line-height:20px;font-weight:600;color:#ffffff;text-decoration:none">${esc(e.button)}</a></td></tr></table>
<p style="margin:0 0 16px;${FONT};font-size:14px;line-height:21px;color:#55616f">${e.foot}</p>
</td></tr>
<tr><td align="center" style="padding:18px 16px 0;${FONT};font-size:13px;line-height:20px;color:#55616f">Kanbarn, a simple kanban board for small teams</td></tr>
</table>
</td></tr></table>
</body>
</html>
`;
