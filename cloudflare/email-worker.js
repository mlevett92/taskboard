// Receives emails sent to boards and passes them to the email-in function in Supabase. It runs
// as its own Cloudflare Worker, separate from the website: paste it in by hand (see "Tickets by
// email" in README.md). It needs two settings there: FUNCTION_URL, the address of email-in, and
// EMAIL_IN_SECRET, the same secret as in Supabase.
const MAX = 20 * 1024 * 1024;

export default {
  async email(message, env) {
    // A refusal tells the sender's own email service, which lets them know. Nothing is sent from here.
    if (message.rawSize > MAX) return message.setReject("This email is too big. Kanbarn takes up to 20 MB, including files.");
    const res = await fetch(env.FUNCTION_URL, {
      method: "POST",
      headers: { "Content-Type": "message/rfc822", "x-email-secret": env.EMAIL_IN_SECRET, "x-email-to": message.to },
      body: await new Response(message.raw).arrayBuffer(),
    });
    // An error here makes Cloudflare ask the sender's service to try again later.
    if (!res.ok) throw new Error(`email-in said ${res.status}`);
    const { refused } = await res.json();
    if (refused) message.setReject(refused);
  },
};
