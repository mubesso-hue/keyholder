// revenuecat-webhook: RevenueCat → `entitlements`.
//
// RevenueCat POSTs { api_version, event } for every purchase, trial start,
// renewal, cancellation, expiration, billing issue, lifetime purchase and
// account transfer. This function checks the shared secret and hands the
// event to apply_billing_event (SQL), which is idempotent and tolerates
// events arriving late or out of order.
//
// It answers 200 for anything it has recorded, including duplicates and
// events it ignores, so RevenueCat stops retrying. It answers 5xx only when
// the database call failed, so RevenueCat retries.
//
// Deploy with JWT verification off (see supabase/config.toml); the
// Authorization header carries the shared secret instead.
//
// Required function secrets:
//   REVENUECAT_WEBHOOK_SECRET  the Authorization header value set in RevenueCat › Integrations › Webhooks
// Optional:
//   REVENUECAT_ENTITLEMENT_ID  the entitlement that unlocks locking (default "plus")
//   REVENUECAT_API_KEY         secret API key; lets a transfer re-read the receiving user's state
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are injected automatically.

import { createClient } from "npm:@supabase/supabase-js@2";
import { authorized, eventArgs } from "../_shared/revenuecat.ts";
import { entitlementId, syncUser } from "../_shared/sync.ts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  // Fail closed: with no secret configured, nobody is authorized.
  const secret = Deno.env.get("REVENUECAT_WEBHOOK_SECRET") ?? "";
  if (!secret) return json({ error: "webhook secret is not configured" }, 503);
  if (!authorized(req.headers.get("authorization"), secret)) return json({ error: "unauthorized" }, 401);

  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return json({ error: "invalid json" }, 400);
  }

  const args = eventArgs(body, entitlementId());
  if (!args) return json({ error: "not a RevenueCat event" }, 400);

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );

  const { data, error } = await supabase.rpc("apply_billing_event", args);
  if (error) {
    console.error("apply_billing_event failed", args.p_event_id, error.message);
    return json({ error: "could not record event" }, 500);
  }

  // A transfer event names the users but not what was bought. The database
  // moves the row it has; re-reading from RevenueCat covers a purchase the
  // database never saw. Best effort: the transfer itself is already recorded.
  if (args.p_type === "TRANSFER" && args.p_user_id && Deno.env.get("REVENUECAT_API_KEY")) {
    const synced = await syncUser(supabase, args.p_user_id).catch((e) => ({ ok: false, error: String(e) }));
    if (!synced.ok) console.error("sync after transfer failed", args.p_event_id, synced.error);
  }

  return json(data);
});
