// Deletes the signed-in person's login. A member's boards and tickets stay with
// the team. An owner's team goes with them, so they must remove everyone else
// first, and the team's attachments and Stripe subscription are ended too. Stripe keeps its own
// payment records, as the law requires for invoices.
import { deletePerson } from "../_shared/accounts.ts";
import { admin, corsHeaders, getUser, json, ownedTeam } from "../_shared/shared.ts";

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
    }
    await deletePerson(user.id, team?.id);
    return json({ ok: true });
  } catch (e) {
    console.error("delete-account", e);
    return json({ error: "We couldn't delete the account. Please try again or contact support." }, 500);
  }
});
