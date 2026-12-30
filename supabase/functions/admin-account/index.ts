// What site admins can do to an account that needs Stripe or the service role key:
// deleting it, and changing the plan of a team that's paying. The database does the rest.
import { deletePerson, endPayments } from "../_shared/accounts.ts";
import { admin, callerClient, corsHeaders, getUser, json, liveSubscriptions, ownedTeams, stripe } from "../_shared/shared.ts";

// The library puts an account's ID straight into an address, so check it's only an ID first.
const isId = (x: unknown): x is string => typeof x === "string" && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(x);

// "a***@acme.example", so the record of a deletion doesn't keep the address.
const mask = (email: string) => email.replace(/^([^@]?)[^@]*/, "$1***");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const user = await getUser(req);
    const caller = callerClient(req);
    if (!user || !caller) return json({ error: "Please sign in again." }, 401);
    // The database decides: on the list of admins, and past the second sign-in step.
    const { data: who, error: whoError } = await caller.rpc("my_admin");
    if (whoError) throw whoError;
    if (who?.verified !== true) return json({ error: "Only site admins can do that." }, 403);

    const body = await req.json().catch(() => ({}));
    const why = String(body?.why ?? "").trim().slice(0, 300);
    if (!why) return json({ error: "Give a reason, so there's a record of why." }, 400);
    const note = async (what: string, about: string) => {
      const { error } = await admin.rpc("note_admin", { by_admin: user.id, what, about_what: about, why });
      if (error) console.error("note_admin", what, about, error);
    };

    if (body.action === "delete") {
      const person = isId(body.person) ? (await admin.auth.admin.getUserById(body.person)).data?.user : null;
      if (!person) return json({ error: "That account has already been deleted." }, 404);
      const { data: boss, error: bossError } = await admin.from("site_admins").select("user_id").eq("user_id", person.id).maybeSingle();
      if (bossError) throw bossError;
      if (boss) return json({ error: "Site admins can't be deleted here." }, 409);
      if (String(body.email ?? "").trim().toLowerCase() !== (person.email ?? "").toLowerCase()) {
        return json({ error: "That isn't the account's email address." }, 400);
      }
      const teams = await ownedTeams(person.id);
      await deletePerson(person.id, teams.map((t) => t.id));
      await note("Deleted an account", mask(person.email ?? "") + (teams.length ? `, with ${teams.length === 1 ? "the team" : "the teams"} ${teams.map((t) => t.name).join(", ")}` : ""));
      return json({ ok: true });
    }

    const { data: team, error: teamError } = await admin.from("teams").select("id,name,free_plan").eq("id", String(body.team ?? "")).maybeSingle();
    if (teamError) throw teamError;
    if (!team) return json({ error: "That team has been deleted." }, 404);

    if (body.action === "free") {
      // Give the plan first, so the team is never without one. If stopping the payments
      // then fails, doing this again picks up from there.
      if (team.free_plan !== body.plan) {
        const { error } = await admin.rpc("set_free_plan", { by_admin: user.id, team: team.id, new_plan: String(body.plan ?? ""), why });
        if (error?.code === "P0001") return json({ error: error.message }, 400);
        if (error) throw error;
      }
      try { await endPayments(team.id); }
      catch (e) {
        console.error("admin-account free", e);
        return json({ error: "The team is now free for life, but its Stripe plan couldn't be cancelled. Try again, or cancel it in Stripe." }, 502);
      }
      return json({ ok: true });
    }

    if (body.action === "downgrade") {
      const { data: row, error: rowError } = await admin.from("subscriptions").select("stripe_customer_id").eq("team_id", team.id).maybeSingle();
      if (rowError) throw rowError;
      const [sub] = row?.stripe_customer_id ? await liveSubscriptions(row.stripe_customer_id, team.id) : [];
      if (!sub) return json({ error: "This team isn't paying any more. Reload the page." }, 409);
      if (body.plan === "free") {
        // They keep what they've paid for until the year is up.
        await stripe.subscriptions.update(sub.id, { cancel_at_period_end: true });
        await note("Downgraded a team", `${team.name}, to the free plan when its year ends`);
        return json({ ok: true });
      }
      const { data: plan, error: planError } = await admin.from("plans").select("seats,price_pence,stripe_price_id").eq("id", String(body.plan ?? "")).maybeSingle();
      if (planError) throw planError;
      const item = sub.items.data[0];
      if (!plan?.stripe_price_id || plan.price_pence >= (item.price.unit_amount ?? 0)) return json({ error: "Choose a smaller plan." }, 400);
      const { count, error: countError } = await admin.from("team_members").select("*", { count: "exact", head: true }).eq("team_id", team.id);
      if (countError) throw countError;
      if ((count ?? 0) > plan.seats) return json({ error: `That plan is too small. The team has ${count} people.` }, 409);
      await stripe.subscriptions.update(sub.id, { items: [{ id: item.id, price: plan.stripe_price_id }], proration_behavior: "none" });
      await note("Downgraded a team", `${team.name}, to up to ${plan.seats} people`);
      return json({ ok: true });
    }
    return json({ error: "Unknown action." }, 400);
  } catch (e) {
    console.error("admin-account", e);
    return json({ error: "That didn't work. Check the team in Stripe and Supabase before trying again." }, 500);
  }
});
