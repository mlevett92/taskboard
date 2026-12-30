// Opens Stripe's page where people update their card, see invoices and cancel.
import { admin, corsHeaders, getUser, json, ownedTeam, siteUrl, stripe } from "../_shared/shared.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const user = await getUser(req);
    if (!user) return json({ error: "Please sign in again." }, 401);
    const body = await req.json().catch(() => ({}));
    const team = await ownedTeam(user.id, body?.team);
    if (!team) return json({ error: "Only the team owner can manage the subscription." }, 403);

    const { data: row } = await admin.from("subscriptions")
      .select("stripe_customer_id").eq("team_id", team.id).maybeSingle();
    if (!row?.stripe_customer_id) return json({ error: "There's no subscription to manage yet." }, 404);

    // The team may have a new owner, so make sure receipts and reminders go to them.
    await stripe.customers.update(row.stripe_customer_id, { email: user.email });
    const session = await stripe.billingPortal.sessions.create({
      customer: row.stripe_customer_id,
      return_url: siteUrl || undefined,
    });
    return json({ url: session.url });
  } catch (e) {
    console.error("billing-portal", e);
    return json({ error: "We couldn't open the billing page. Please try again." }, 500);
  }
});
