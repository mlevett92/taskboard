// Deletes the signed-in person's login. A member's boards and tickets stay with
// their team. Teams they own go with them, so they must remove everyone else
// first, and those teams' attachments and Stripe subscription are ended too. Stripe keeps its own
// payment records, as the law requires for invoices.
import { deletePerson } from "../_shared/accounts.ts";
import { corsHeaders, getUser, json, ownedTeams, teamSize } from "../_shared/shared.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const user = await getUser(req);
    if (!user) return json({ error: "Please sign in again." }, 401);

    const teams = await ownedTeams(user.id);
    for (const team of teams) {   // check them all before deleting anything
      if (await teamSize(team.id) > 1) return json({ error: `Remove the other people from ${team.name} first, or make someone else its owner.` }, 409);
    }
    await deletePerson(user.id, teams.map((t) => t.id));
    return json({ ok: true });
  } catch (e) {
    console.error("delete-account", e);
    return json({ error: "We couldn't delete the account. Please try again or contact support." }, 500);
  }
});
