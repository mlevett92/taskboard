// Stripe calls this whenever a subscription changes. It is the only thing that
// records a plan or payment status. Deploy with --no-verify-jwt (Stripe has no
// Supabase login); the Stripe signature below is what proves the call is real.
import Stripe from "npm:stripe@17.4.0";
import { admin, liveSubscriptions, LIVE_STATUSES, oldestFirst, stripe } from "../_shared/shared.ts";

const secret = Deno.env.get("STRIPE_WEBHOOK_SECRET") ?? "";

// A safety net. create-checkout should stop a team paying twice, but if it ever happens
// the second payment is refunded and its subscription ended. Refund first: if that
// fails, Stripe calls again and finds the subscription still there to deal with.
async function undoDuplicate(extra: Stripe.Subscription, kept: Stripe.Subscription) {
  console.error(`Subscription ${extra.id} duplicates ${kept.id}`);
  // Only ever refund something new. An old one needs a person to look at it.
  if (Date.now() / 1000 - extra.created > 7 * 24 * 60 * 60) return;
  const id = typeof extra.latest_invoice === "string" ? extra.latest_invoice : extra.latest_invoice?.id;
  const invoice = id ? await stripe.invoices.retrieve(id) : null;
  const payment = typeof invoice?.payment_intent === "string" ? invoice.payment_intent : invoice?.payment_intent?.id;
  if (invoice?.amount_paid) {
    if (!payment) throw new Error(`No payment found to refund on ${invoice.id}`);
    try {
      await stripe.refunds.create({ payment_intent: payment, reason: "duplicate" }, { idempotencyKey: `duplicate-${extra.id}` });
    } catch (e) {
      if ((e as Stripe.errors.StripeError).code !== "charge_already_refunded") throw e;
    }
  }
  try { await stripe.subscriptions.cancel(extra.id); }
  catch (e) { if ((await stripe.subscriptions.retrieve(extra.id)).status !== "canceled") throw e; }
}

async function sync(subscriptionId: string, fallbackTeamId?: string | null) {
  // Always read the latest copy from Stripe, so out-of-order events can't leave stale data.
  let sub: Stripe.Subscription = await stripe.subscriptions.retrieve(subscriptionId);
  let customer = typeof sub.customer === "string" ? sub.customer : sub.customer.id;

  let teamId: string | null | undefined = sub.metadata?.team_id ?? fallbackTeamId;
  if (!teamId) {
    const { data } = await admin.from("subscriptions").select("team_id").eq("stripe_customer_id", customer).maybeSingle();
    teamId = data?.team_id;
  }
  // The team is gone when its owner deletes their account, so there's nothing to record.
  const { data: team, error: teamError } = teamId
    ? await admin.from("teams").select("id").eq("id", teamId).maybeSingle()
    : { data: null, error: null };
  if (teamError) throw teamError;
  if (!team) { console.warn("No team found for subscription", sub.id); return; }

  // A late event about an old, ended subscription mustn't overwrite the current one.
  const { data: current, error: currentError } = await admin.from("subscriptions")
    .select("stripe_subscription_id,status").eq("team_id", team.id).maybeSingle();
  if (currentError) throw currentError;

  // Everything the team is paying for. There should only be one: keep the oldest.
  const live = await liveSubscriptions(customer, team.id);
  const known = current?.stripe_subscription_id;
  if (known && known !== sub.id && LIVE_STATUSES.includes(current.status) && !live.some((s) => s.id === known)) {
    const other = await stripe.subscriptions.retrieve(known);
    if (LIVE_STATUSES.includes(other.status) && other.metadata?.team_id === team.id) live.push(other);
  }
  if (live.length) {
    const [kept, ...extras] = live.sort(oldestFirst);
    for (const extra of extras) await undoDuplicate(extra, kept);
    sub = kept;
    customer = typeof sub.customer === "string" ? sub.customer : sub.customer.id;
  }
  if (current?.stripe_subscription_id && current.stripe_subscription_id !== sub.id
      && LIVE_STATUSES.includes(current.status) && !LIVE_STATUSES.includes(sub.status)) return;

  const priceId = sub.items.data[0]?.price.id;
  const { data: plan, error: planError } = await admin.from("plans").select("id").eq("stripe_price_id", priceId).maybeSingle();
  if (planError) throw planError;
  if (!plan) throw new Error(`Price ${priceId} isn't in the plans table`);

  // Newer Stripe API versions keep the period end on the item instead of the subscription.
  // deno-lint-ignore no-explicit-any
  const anySub = sub as any;
  const end: number | undefined = anySub.current_period_end ?? anySub.items?.data?.[0]?.current_period_end;

  const { error } = await admin.from("subscriptions").upsert({
    team_id: team.id,
    plan: plan.id,
    stripe_customer_id: customer,
    stripe_subscription_id: sub.id,
    status: sub.status,
    current_period_end: end ? new Date(end * 1000).toISOString() : null,
    cancel_at_period_end: sub.cancel_at_period_end,
    updated_at: new Date().toISOString(),
  }, { onConflict: "team_id" });
  if (error) throw error;
}

Deno.serve(async (req) => {
  const signature = req.headers.get("stripe-signature");
  const body = await req.text();
  let event: Stripe.Event;
  try {
    event = await stripe.webhooks.constructEventAsync(
      body, signature ?? "", secret, undefined, Stripe.createSubtleCryptoProvider(),
    );
  } catch (_) {
    return new Response("Bad signature", { status: 400 });
  }

  try {
    switch (event.type) {
      case "checkout.session.completed": {
        const s = event.data.object as Stripe.Checkout.Session;
        if (s.mode === "subscription" && s.subscription) {
          await sync(typeof s.subscription === "string" ? s.subscription : s.subscription.id, s.client_reference_id);
        }
        break;
      }
      case "customer.subscription.created":
      case "customer.subscription.updated":
      case "customer.subscription.deleted":
        await sync((event.data.object as Stripe.Subscription).id);
        break;
    }
  } catch (e) {
    console.error("stripe-webhook", event.type, e);
    return new Response("Error", { status: 500 }); // Stripe will retry
  }
  return new Response("ok");
});
