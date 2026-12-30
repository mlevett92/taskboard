// Starts a Stripe Checkout page for a team plan, or moves a team that already
// pays to a different plan. Only the team's owner can do this.
import { admin, closeCheckouts, corsHeaders, getUser, json, liveSubscriptions, LIVE_STATUSES, ownedTeam, siteUrl, stripe } from "../_shared/shared.ts";

async function count(table: string, teamId: string, pendingOnly = false): Promise<number> {
  let q = admin.from(table).select("*", { count: "exact", head: true }).eq("team_id", teamId);
  if (pendingOnly) q = q.gt("expires_at", new Date().toISOString());
  const { count, error } = await q;
  if (error) throw error;
  return count ?? 0;
}

const ALREADY = "Your team already has a plan. It can take a minute to show here, so reload the page shortly.";

// One Stripe customer per team, even if two tabs ask at once: only the first is
// recorded, and the other tab uses that one.
async function newCustomer(team: { id: string; name: string }, email?: string): Promise<string> {
  const { error: rowError } = await admin.from("subscriptions")
    .upsert({ team_id: team.id, status: "incomplete" }, { onConflict: "team_id", ignoreDuplicates: true });
  if (rowError) throw rowError;
  const created = await stripe.customers.create({ email, name: team.name, metadata: { team_id: team.id } });
  const { data: won, error } = await admin.from("subscriptions").update({ stripe_customer_id: created.id })
    .eq("team_id", team.id).is("stripe_customer_id", null).select("stripe_customer_id");
  if (error) throw error;
  if (won.length) return created.id;
  await stripe.customers.del(created.id);
  const { data: row, error: readError } = await admin.from("subscriptions")
    .select("stripe_customer_id").eq("team_id", team.id).single();
  if (readError) throw readError;
  return row.stripe_customer_id;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const user = await getUser(req);
    if (!user) return json({ error: "Please sign in again." }, 401);
    if (!siteUrl) return json({ error: "The site address isn't configured yet." }, 500);
    const body = await req.json().catch(() => ({}));
    const team = await ownedTeam(user.id, body?.team);
    if (!team) return json({ error: "Only the team owner can choose a plan." }, 403);

    const { data: state, error: stateError } = await admin.from("teams").select("suspended_at,free_plan").eq("id", team.id).single();
    if (stateError) throw stateError;
    if (state.suspended_at) return json({ error: "Your team is suspended, so you can't choose a plan." }, 403);
    if (state.free_plan) return json({ error: "Your team's plan is free, so there's nothing to pay." }, 409);

    const { data: plan, error: planError } = await admin.from("plans")
      .select("id,seats,price_pence,stripe_price_id").eq("id", String(body?.plan ?? "")).maybeSingle();
    if (planError) throw planError;
    if (!plan || plan.price_pence === 0) return json({ error: "Choose a plan." }, 400);
    if (!plan.stripe_price_id) return json({ error: "That plan isn't available yet." }, 500);

    const used = await count("team_members", team.id) + await count("team_invites", team.id, true);
    if (used > plan.seats) {
      return json({ error: `Your team has ${used} people, counting invitations. That plan is for up to ${plan.seats}.` }, 409);
    }

    const { data: row, error: rowError } = await admin.from("subscriptions")
      .select("stripe_customer_id,stripe_subscription_id,status,plan").eq("team_id", team.id).maybeSingle();
    if (rowError) throw rowError;

    if (row?.stripe_subscription_id && LIVE_STATUSES.includes(row.status)) {
      if (row.plan === plan.id) return json({ error: "Your team is already on that plan." }, 409);
      const sub = await stripe.subscriptions.retrieve(row.stripe_subscription_id);
      const item = sub.items.data[0];
      const bigger = plan.price_pence > (item.price.unit_amount ?? 0);
      // A bigger plan charges the difference for the rest of the year now, and
      // only takes effect if that payment works. A smaller one costs less from
      // the next renewal. The webhook then records the new plan.
      const updated = await stripe.subscriptions.update(sub.id, {
        items: [{ id: item.id, price: plan.stripe_price_id }],
        ...(bigger
          ? { proration_behavior: "always_invoice", payment_behavior: "pending_if_incomplete" }
          : { proration_behavior: "none" }),
      });
      if (updated.pending_update) {
        return json({ error: "That payment didn't go through. Open Account, then the Plan tab, and choose Manage subscription to check your card." }, 402);
      }
      return json({ changed: true });
    }

    const customer = row?.stripe_customer_id ?? await newCustomer(team, user.email);
    if ((await liveSubscriptions(customer, team.id)).length) return json({ error: ALREADY }, 409);

    const session = await stripe.checkout.sessions.create({
      mode: "subscription",
      customer,
      client_reference_id: team.id,
      line_items: [{ price: plan.stripe_price_id, quantity: 1 }],
      subscription_data: { metadata: { team_id: team.id } },
      success_url: `${siteUrl}/?checkout=success`,
      cancel_url: `${siteUrl}/?checkout=cancelled`,
    });
    // Only one payment page can be open, so a team can't pay twice from two tabs. The
    // order matters: close the others first, then check none of them was just paid.
    if (await closeCheckouts(customer, true) !== session.id) {
      return json({ error: "A payment page was opened in another tab at the same time. Use that one, or try again." }, 409);
    }
    if ((await liveSubscriptions(customer, team.id)).length) {
      await closeCheckouts(customer);
      return json({ error: ALREADY }, 409);
    }
    return json({ url: session.url });
  } catch (e) {
    console.error("create-checkout", e);
    return json({ error: "We couldn't start the payment. Please try again." }, 500);
  }
});
