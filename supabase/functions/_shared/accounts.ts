// Deleting an account, whether its owner asks (delete-account) or a site admin does
// (admin-account), or just one team (delete-team). Owned teams go with their owner: their
// boards, tickets and files.
import { admin, closeCheckouts, liveSubscriptions, LIVE_STATUSES, stripe } from "./shared.ts";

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

// Stops a team paying, at once. Closes any payment page left open, so nobody can pay for
// a team that's gone, then ends everything Stripe says is live, in case our record is behind.
export async function endPayments(teamId: string) {
  const { data: row, error } = await admin.from("subscriptions")
    .select("stripe_customer_id,stripe_subscription_id,status").eq("team_id", teamId).maybeSingle();
  if (error) throw error;
  const ending = new Set<string>();
  if (row?.stripe_customer_id) {
    await closeCheckouts(row.stripe_customer_id);
    for (const s of await liveSubscriptions(row.stripe_customer_id, teamId)) ending.add(s.id);
  }
  if (row?.stripe_subscription_id && LIVE_STATUSES.includes(row.status)) ending.add(row.stripe_subscription_id);
  for (const id of ending) {
    try { await stripe.subscriptions.cancel(id); }
    catch (e) { if ((await stripe.subscriptions.retrieve(id)).status !== "canceled") throw e; }
  }
}

// Ends a team's payments and clears its files, which go before the team so none can be left behind.
async function emptyTeam(teamId: string) {
  await endPayments(teamId);
  await deleteFiles(teamId);
}
export async function deleteTeam(teamId: string) {
  await emptyTeam(teamId);
  const { error } = await admin.from("teams").delete().eq("id", teamId);
  if (error) throw error;
}

export async function deletePerson(userId: string, teamIds: string[]) {
  for (const id of teamIds) await emptyTeam(id);
  // A member's files stay with their team, but the login has to stop owning them first.
  const { error: releaseError } = await admin.rpc("release_files", { person: userId });
  if (releaseError) console.error("release_files", releaseError);
  const { error } = await admin.auth.admin.deleteUser(userId); // the teams they own are removed with it
  if (error) throw error;
}
