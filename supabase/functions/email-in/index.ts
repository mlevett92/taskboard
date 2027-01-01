// Turns an email into a ticket. Cloudflare receives it and cloudflare/email-worker.js passes it
// here, with a secret only those two know (EMAIL_IN_SECRET). Deploy it with --no-verify-jwt, as
// Cloudflare has no login. email_ticket() in schema.sql decides who can send and has the limits.
// Never log an email's address, subject or words.
import { admin, json } from "../_shared/shared.ts";
import { sendSlack } from "../_shared/slack.ts";
import { type File, read } from "./read.ts";

const secret = Deno.env.get("EMAIL_IN_SECRET");
const MAX = 20 * 1024 * 1024, MAX_FILE = 10 * 1024 * 1024;

// Compares them in the same time however much is right, so it can't be guessed a bit at a time.
async function same(a: string, b: string): Promise<boolean> {
  const [x, y] = await Promise.all([a, b].map(async (s) => new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))));
  return x.reduce((d, v, i) => d | (v ^ y[i]), 0) === 0;
}

type Made = { refused?: string; again?: boolean; ticket: string; team: string; files: { n: number; id: string; path: string }[]; missed: string[] };

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Not found" }, 404);
  try {
    if (!secret) return json({ error: "Emails to boards aren't set up yet." }, 503);
    if (!await same(req.headers.get("x-email-secret") ?? "", secret)) return json({ error: "Not allowed" }, 403);
    // board+bp-3f9c0a1b2c3d@example.com: only the part after the last dash counts.
    const key = /\+(?:[a-z0-9]+-)?([0-9a-f]{12})@/i.exec(req.headers.get("x-email-to") ?? "")?.[1].toLowerCase();
    if (!key) return json({ refused: "There's no board at this address." });
    const raw = new Uint8Array(await req.arrayBuffer());
    if (raw.length > MAX) return json({ refused: "This email is too big. Kanbarn takes up to 20 MB, including files." });

    const mail = await read(raw);
    if (mail.automatic) return json({ ok: true });   // never answered, so two computers can't go round in circles

    // Files too big to store are left out now. The rest are given a place by the database.
    const fits = mail.files.filter((f) => f.data.length <= MAX_FILE), missed = mail.files.filter((f) => f.data.length > MAX_FILE).map((f) => f.name);
    const { data, error } = await admin.rpc("email_ticket", {
      to_key: key, sender: mail.from, sender_name: mail.name, verified: mail.verified, subject: mail.subject, words: mail.words, message: mail.id,
      files: fits.map((f) => ({ name: f.name, size: f.data.length })),
    });
    if (error) throw error;
    const made = data as Made;
    if (made.refused) return json({ refused: made.refused });
    if (made.again) return json({ ok: true });

    // The ticket is safe by now, so from here a problem is only logged: sending the email again
    // wouldn't help. One file at a time, to use less memory.
    missed.push(...made.missed);
    for (const place of made.files) {
      const file: File = fits[place.n];
      const { error } = await admin.storage.from("attachments").upload(place.path, new Blob([file.data], { type: file.type }), { contentType: file.type })
        .catch((e) => ({ error: e }));
      if (error) { console.error("email-in: a file wasn't stored,", error.name); missed.push(file.name); }
    }
    if (mail.files.length) {
      const { error } = await admin.rpc("finish_email_files", { ticket: made.ticket, missed });
      if (error) console.error("email-in: files", error.code);
    }
    await sendSlack([made.team]).catch(() => console.error("email-in: Slack wasn't told"));
    return json({ ok: true });
  } catch (e) {
    console.error("email-in", (e as Error).name, (e as { code?: string }).code ?? "");
    return json({ error: "That email couldn't be added." }, 500);
  }
});
