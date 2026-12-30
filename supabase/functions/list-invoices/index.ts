// Lists the team's invoices from Stripe, newest first, for its owner.
import { admin, corsHeaders, getUser, json, ownedTeam, stripe } from "../_shared/shared.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const user = await getUser(req);
    if (!user) return json({ error: "Please sign in again." }, 401);
    const body = await req.json().catch(() => ({}));
    const team = await ownedTeam(user.id, body?.team);
    if (!team) return json({ error: "Only the team owner can see invoices." }, 403);

    const { data: row, error } = await admin.from("subscriptions")
      .select("stripe_customer_id").eq("team_id", team.id).maybeSingle();
    if (error) throw error;
    if (!row?.stripe_customer_id) return json({ invoices: [] });

    const { data } = await stripe.invoices.list({ customer: row.stripe_customer_id, limit: 100 });
    return json({
      invoices: data.filter((i) => i.status !== "draft").map((i) => ({
        number: i.number,
        date: new Date(i.created * 1000).toISOString(),
        total: i.total, // in pence
        currency: i.currency,
        status: i.status,
        view_url: i.hosted_invoice_url,
        pdf_url: i.invoice_pdf,
      })),
    });
  } catch (e) {
    console.error("list-invoices", e);
    return json({ error: "Your invoices couldn't be loaded. Please try again." }, 500);
  }
});
