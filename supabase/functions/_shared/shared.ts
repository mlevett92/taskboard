import Stripe from "npm:stripe@17.4.0";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

// SUPABASE_URL and the keys below are provided by Supabase automatically.
// STRIPE_SECRET_KEY, STRIPE_WEBHOOK_SECRET and SITE_URL are set by you (see README).

// Stripe refuses to start with an empty key. The placeholder lets invitations and
// account deletion work before payments are set up.
export const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY") || "not-set", {
  httpClient: Stripe.createFetchHttpClient(),
});

// Supabase's new keys come as a list of names and keys. The old ones (`anon` and
// `service_role`) are being retired in early 2027, and are only used if there are no new ones.
function apiKey(list: string, old: string): string {
  try {
    const keys = JSON.parse(Deno.env.get(list) || "{}");
    const key = keys.default ?? Object.values(keys)[0];
    if (typeof key === "string" && key) return key;
  } catch { /* use the old one */ }
  return Deno.env.get(old)!;
}
const secretKey = apiKey("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
const publicKey = apiKey("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");

// The library also sends the key as if it were someone's sign-in. The new keys aren't
// sign-ins, and Supabase asks for them in the `apikey` header only.
function keyOnce(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  const headers = new Headers(init?.headers);
  if (/^Bearer sb_/.test(headers.get("Authorization") ?? "")) headers.delete("Authorization");
  return fetch(input, { ...init, headers });
}

// Full access to the database. Server code only, never sent to the browser.
export const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  secretKey,
  { global: { fetch: keyOnce }, auth: { persistSession: false } },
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
// `team` is the one they have open: see my_team() in schema.sql.
export function callerClient(req: Request, team?: unknown) {
  const header = req.headers.get("Authorization");
  if (!header) return null;
  return createClient(
    Deno.env.get("SUPABASE_URL")!,
    publicKey,
    { global: { fetch: keyOnce, headers: { Authorization: header, ...(team ? { "x-team": String(team) } : {}) } }, auth: { persistSession: false } },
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

// Every team this person owns, oldest first.
export async function ownedTeams(userId: string): Promise<{ id: string; name: string }[]> {
  const { data, error } = await admin.from("teams").select("id,name").eq("owner_id", userId)
    .order("created_at", { ascending: true }).order("id", { ascending: true });
  if (error) throw error;
  return data;
}
// The one they have open, or null if they don't own it. Only owners deal with payments. The
// website always says which. Without that, it's only clear if they own just one.
export async function ownedTeam(userId: string, team: unknown): Promise<{ id: string; name: string } | null> {
  const teams = await ownedTeams(userId);
  return (team ? teams.find((t) => t.id === team) : teams.length === 1 ? teams[0] : null) ?? null;
}
// How many people are in a team.
export async function teamSize(teamId: string): Promise<number> {
  const { count, error } = await admin.from("team_members").select("*", { count: "exact", head: true }).eq("team_id", teamId);
  if (error) throw error;
  return count ?? 0;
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

// A ticket's number with its board's code in front, such as BP-12. The same as key() in app.js.
export const ticketKey = (code: string | undefined, num: number) => `${code || "TKT"}-${num}`;
