// Deletes one of the caller's teams, with its boards, tickets and files, and ends its Stripe
// subscription. Their login and other teams stay. Only its owner can, once everyone else has
// been removed. It's separate from delete-account so that neither can be mistaken for the other.
import { deleteTeam } from "../_shared/accounts.ts";
import { admin, corsHeaders, getUser, json, ownedTeam, teamSize } from "../_shared/shared.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const user = await getUser(req);
    if (!user) return json({ error: "Please sign in again." }, 401);
    const body = await req.json().catch(() => ({}));
    const team = body?.team ? await ownedTeam(user.id, body.team) : null;
    if (!team) return json({ error: "Only the team owner can delete it." }, 403);

    const { data: state, error: stateError } = await admin.from("teams").select("suspended_at").eq("id", team.id).single();
    if (stateError) throw stateError;
    if (state.suspended_at) return json({ error: "This team is suspended, so it can't be deleted." }, 403);
    if (await teamSize(team.id) > 1) return json({ error: "Remove the other people from the team first, or make someone else the owner." }, 409);
    await deleteTeam(team.id);
    return json({ ok: true });
  } catch (e) {
    console.error("delete-team", e);
    return json({ error: "We couldn't delete the team. Please try again or contact support." }, 500);
  }
});
