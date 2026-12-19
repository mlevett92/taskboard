import Stripe from "npm:stripe@17.4.0";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

// SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase automatically.
// STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET and SITE_URL are set by you (see README).

// Stripe refuses to start with an empty key. The placeholder lets invitations and
// account deletion work before payments are set up.
export const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY") || "not-set", {
  httpClient: Stripe.createFetchHttpClient(),
});

// Full access to the database. Server code only, never sent to the browser.
export const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);

// Your site's address with no trailing slash, e.g. https://tickets.example.com
export const siteUrl = (Deno.env.get("SITE_URL") ?? "").replace(/\/$/, "");

export const corsHeaders = {
  "Access-Control-Allow-Origin": siteUrl || "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

// A database connection with the caller's own permissions, so the database rules apply.
export function callerClient(req: Request) {
  const header = req.headers.get("Authorization");
  if (!header) return null;
  return createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY")!,
    { global: { headers: { Authorization: header } }, auth: { persistSession: false } },
  );
}

// Works out who is calling from their sign-in token.
export async function getUser(req: Request) {
  const token = req.headers.get("Authorization")?.replace(/^Bearer /i, "");
  const client = callerClient(req);
  if (!client || !token) return null;
  const { data, error } = await client.auth.getUser(token);
  if (error) return null;
  // A sign-in can outlast a ban by up to an hour, so check here too.
  const { data: ban, error: banError } = await admin.from("banned_people").select("user_id").eq("user_id", data.user.id).maybeSingle();
  if (banError) throw banError;
  return ban ? null : data.user;
}

// The team this person owns, or null. Only owners deal with payments.
export async function ownedTeam(userId: string): Promise<{ id: string; name: string } | null> {
  const { data, error } = await admin.from("teams").select("id,name").eq("owner_id", userId).maybeSingle();
  if (error) throw error;
  return data;
}

export const LIVE_STATUSES = ["active", "trialing", "past_due"];

// What a team is paying for, according to Stripe, oldest first. Our own record can be
// a few seconds behind, so ask Stripe before taking money. Only counts subscriptions
// made by create-checkout, which puts the team on them.
export async function liveSubscriptions(customer: string, teamId: string) {
  const live: Stripe.Subscription[] = [];
  for await (const s of stripe.subscriptions.list({ customer, status: "all", limit: 100 })) {
    if (LIVE_STATUSES.includes(s.status) && s.metadata?.team_id === teamId) live.push(s);
  }
  return live.sort(oldestFirst);
}
export const oldestFirst = (a: { created: number; id: string }, b: { created: number; id: string }) =>
  a.created - b.created || (a.id < b.id ? -1 : 1);

// Closes a customer's open payment pages so they can't be paid. With keepNewest, one
// stays open. Returns the ID of the page left open.
export async function closeCheckouts(customer: string, keepNewest = false): Promise<string | undefined> {
  const open: Stripe.Checkout.Session[] = [];
  for await (const s of stripe.checkout.sessions.list({ customer, status: "open", limit: 100 })) open.push(s);
  const keep = keepNewest ? open.sort(oldestFirst).pop() : undefined;
  for (const s of open) {
    try { await stripe.checkout.sessions.expire(s.id); }
    catch (e) {
      // It may have just been paid, or closed by another tab. Anything else is a real problem.
      if ((await stripe.checkout.sessions.retrieve(s.id)).status === "open") throw e;
    }
  }
  return keep?.id;
}
