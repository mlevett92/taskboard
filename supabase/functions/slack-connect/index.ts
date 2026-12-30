// Connects a team to a Slack channel, for its owner. "start" gives the address of Slack's
// page, where they choose a channel. Slack sends them back to the website with a code,
// and "finish" swaps it for the address to post to. "test" posts a message there.
import { admin, corsHeaders, getUser, json, ownedTeam, siteUrl } from "../_shared/shared.ts";
import { layout, post, SLACK_URL } from "../_shared/slack.ts";

const id = Deno.env.get("SLACK_CLIENT_ID"), secret = Deno.env.get("SLACK_CLIENT_SECRET");
const back = `${siteUrl}/`; // must be one of the Slack app's redirect addresses

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const user = await getUser(req);
    if (!user) return json({ error: "Please sign in again." }, 401);
    if (!id || !secret || !siteUrl) return json({ error: "Slack isn't set up on this site yet." }, 503);
    const body = await req.json().catch(() => ({}));

    if (body?.action === "finish") {
      // The database knows which team this is for, so the website isn't asked.
      const { data: team, error } = await admin.rpc("use_slack_code", { person: user.id, given: String(body.state ?? "") });
      if (error) throw error;
      if (!team) return json({ error: "That took too long, or was started by someone else. Please try connecting Slack again." }, 400);
      const res = await fetch("https://slack.com/api/oauth.v2.access", {
        method: "POST",
        headers: { Authorization: `Basic ${btoa(`${id}:${secret}`)}`, "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ code: String(body.code ?? ""), redirect_uri: back }),
        signal: AbortSignal.timeout(10_000),
      });
      const got = await res.json().catch(() => null), hook = got?.incoming_webhook;
      // Only the reason is logged: the reply holds secrets. Its access token isn't kept.
      if (!got?.ok || !SLACK_URL.test(hook?.url ?? "")) {
        console.error("slack-connect: Slack said", res.status, got?.error ?? "nothing useful");
        return json({ error: "Slack didn't finish connecting. Please try again." }, 502);
      }
      const settings = /^https:\/\/[a-z0-9.-]+\.slack\.com\//.test(hook.configuration_url ?? "") ? hook.configuration_url : null;
      const { error: saveError } = await admin.rpc("save_slack", {
        team, new_url: hook.url, new_channel: String(hook.channel ?? ""), new_workspace: String(got.team?.name ?? ""), new_settings: settings,
      });
      if (saveError) throw saveError;
      return json({ team, channel: String(hook.channel ?? "") });
    }

    const team = body?.team ? await ownedTeam(user.id, body.team) : null;
    if (!team) return json({ error: "Only the team owner can do that." }, 403);
    const { data: state, error: stateError } = await admin.from("teams").select("suspended_at").eq("id", team.id).single();
    if (stateError) throw stateError;
    if (state.suspended_at) return json({ error: "This team is suspended, so nothing in it can be changed." }, 403);

    if (body.action === "start") {
      const { data: code, error } = await admin.rpc("new_slack_code", { person: user.id, team: team.id });
      if (error) throw error;
      return json({ url: `https://slack.com/oauth/v2/authorize?${new URLSearchParams({ client_id: id, scope: "incoming-webhook", redirect_uri: back, state: code })}` });
    }
    if (body.action === "test") {
      const { data: url, error } = await admin.rpc("test_slack", { team: team.id });
      if (error?.code === "P0001") return json({ error: error.message }, 400); // written for people in schema.sql
      if (error) throw error;
      const out = await post(url, layout([[{ type: "text", text: "This is a test message from Kanbarn. Updates from " }, { type: "text", text: team.name, style: { bold: true } }, { type: "text", text: " will appear here." }]]));
      if (out.did === "sent") return json({ ok: true });
      if (out.did === "stop") {
        const { error } = await admin.rpc("stop_slack", { team: team.id, old_url: url, why: out.why });
        if (error) throw error;
        return json({ stopped: true });
      }
      return json({ error: out.did === "wait" ? "Slack is busy or can't be reached. Try again in a few minutes." : "Slack didn't accept the message. Please try again later." }, 502);
    }
    return json({ error: "That isn't something this can do." }, 400);
  } catch (e) {
    console.error("slack-connect", e);
    return json({ error: "We couldn't reach Slack. Please try again." }, 500);
  }
});
