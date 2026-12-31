// Sends emails through Resend, for the notify, remind and contact functions.
const key = Deno.env.get("RESEND_API_KEY");
const from = Deno.env.get("NOTIFY_FROM"); // e.g. Kanbarn <tickets@example.com>

export const canEmail = !!key && !!from;
export type Message = { to: string; subject: string; text: string; html: string; reply_to?: string };

// Sends each thing in the list, as `write` words it. Returns how many went, and the ones
// that didn't, so the caller can put them back for next time.
export async function sendAll<T>(list: T[], write: (item: T) => Message): Promise<{ sent: number; unsent: T[] }> {
  let sent = 0;
  const unsent: T[] = [];
  for (let i = 0; i < list.length; i += 100) { // Resend takes up to 100 at a time
    const batch = list.slice(i, i + 100);
    const res = await fetch("https://api.resend.com/emails/batch", {
      method: "POST",
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify(batch.map((item) => {
        const m = write(item);
        return { from, to: [m.to], subject: m.subject.replace(/\s+/g, " ").slice(0, 200), text: m.text, html: m.html, ...(m.reply_to ? { reply_to: m.reply_to } : {}) };
      })),
    }).catch((e) => { console.error("email", e); return null; });
    if (res?.ok) { sent += batch.length; continue; }
    if (res) console.error("email: Resend said", res.status, await res.text());
    unsent.push(...batch);
  }
  return { sent, unsent };
}
