// Invites someone to the caller's team and emails them a link.
// The database decides whether the invitation is allowed (owner only, room on
// the plan); this only adds the email, which needs the service role key.
import { admin, callerClient, corsHeaders, getUser, json, ownedTeam, siteUrl } from "../_shared/shared.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const user = await getUser(req);
    const body = await req.json().catch(() => ({}));
    const caller = callerClient(req, body?.team);
    if (!user || !caller) return json({ error: "Please sign in again." }, 401);

    const email = String(body?.email ?? "").trim().toLowerCase();
    const { error } = await caller.rpc("add_invite", { invite_email: email });
    if (error) {
      // P0001 is a message written for people in schema.sql.
      if (error.code === "P0001") return json({ error: error.message }, 400);
      throw error;
    }

    const team = await ownedTeam(user.id, body?.team);
    // The name goes in an email to someone who may not know the sender, so leave it
    // out if it looks like a web address.
    const name = /:\/\/|www\.|[a-z0-9]\.[a-z]{2,}/i.test(team?.name ?? "") ? "a team" : team?.name;
    const back = siteUrl ? `${siteUrl}/` : undefined;
    // New people get a link to set a password. People who already have a login get
    // a sign-in link instead. Both then see the invitation.
    let sent = await admin.auth.admin.inviteUserByEmail(email, { redirectTo: back, data: { invited_to: name } });
    if (sent.error && (sent.error.code === "email_exists" || /already/i.test(sent.error.message))) {
      // deno-lint-ignore no-explicit-any
      sent = await admin.auth.signInWithOtp({ email, options: { shouldCreateUser: false, emailRedirectTo: back } }) as any;
    }
    if (sent.error) console.error("invite-member email", sent.error);
    // The invitation is saved either way: the person will see it when they sign in.
    return json({ ok: true, emailed: !sent.error });
  } catch (e) {
    console.error("invite-member", e);
    return json({ error: "We couldn't send the invitation. Please try again." }, 500);
  }
});
