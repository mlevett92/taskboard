// Deletes the signed-in person's login. A member's boards and tickets stay with
// the team. An owner's team goes with them, so they must remove everyone else
// first, and the team's attachments and Stripe subscription are ended too. Stripe keeps its own
// payment records, as the law requires for invoices.
import { admin, closeCheckouts, corsHeaders, getUser, json, liveSubscriptions, LIVE_STATUSES, ownedTeam, stripe } from "../_shared/shared.ts";

async function deleteFiles(teamId: string) {
  const bucket = admin.storage.from("attachments");
  for (;;) {
    const { data, error } = await bucket.list(teamId, { limit: 500 });
    if (error) throw error;
    if (!data.length) return;
    const { data: gone, error: removeError } = await bucket.remove(data.map((f) => `${teamId}/${f.name}`));
    if (removeError) throw removeError;
    if (!gone.length) throw new Error("The team's files couldn't be deleted.");
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const user = await getUser(req);
    if (!user) return json({ error: "Please sign in again." }, 401);

    const team = await ownedTeam(user.id);
    if (team) {
      const { count, error: countError } = await admin.from("team_members")
        .select("*", { count: "exact", head: true }).eq("team_id", team.id);
      if (countError) throw countError;
      if ((count ?? 0) > 1) return json({ error: "Remove the other people from your team first, or make someone else the owner." }, 409);

      const { data: row, error: rowError } = await admin.from("subscriptions")
        .select("stripe_customer_id,stripe_subscription_id,status").eq("team_id", team.id).maybeSingle();
      if (rowError) throw rowError;
      // Close any payment page left open, so nobody can pay for a team that's gone.
      // Then end everything Stripe says is live, in case our record is behind.
      const ending = new Set<string>();
      if (row?.stripe_customer_id) {
        await closeCheckouts(row.stripe_customer_id);
        for (const s of await liveSubscriptions(row.stripe_customer_id, team.id)) ending.add(s.id);
      }
      if (row?.stripe_subscription_id && LIVE_STATUSES.includes(row.status)) ending.add(row.stripe_subscription_id);
      for (const id of ending) {
        try { await stripe.subscriptions.cancel(id); }
        catch (e) { if ((await stripe.subscriptions.retrieve(id)).status !== "canceled") throw e; }
      }
    }

    // The team's files go before the team, so none can be left behind. A member's
    // files stay with their team, but the login has to stop owning them first.
    if (team) await deleteFiles(team.id);
    const { error: releaseError } = await admin.rpc("release_files", { person: user.id });
    if (releaseError) console.error("release_files", releaseError);

    const { error } = await admin.auth.admin.deleteUser(user.id); // an owned team is removed with it
    if (error) throw error;
    return json({ ok: true });
  } catch (e) {
    console.error("delete-account", e);
    return json({ error: "We couldn't delete the account. Please try again or contact support." }, 500);
  }
});
