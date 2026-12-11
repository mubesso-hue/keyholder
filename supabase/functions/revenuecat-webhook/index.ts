// revenuecat-webhook: RevenueCat tells us about every purchase, renewal,
// cancellation, expiry, refund and transfer.
//
// POST { api_version: "1.0", event: {...} }
//   Authorization: the value set on the webhook in RevenueCat's dashboard
//
//   REVENUECAT_WEBHOOK_SECRET   that value (with or without "Bearer ")
//   REVENUECAT_API_KEY          optional: after each event, the customer is
//                               read back from RevenueCat's REST API, which
//                               RevenueCat recommends over trusting one event
//
// RevenueCat counts only a 200 as delivered and retries anything else (a few
// times, over hours), with the same event id; apply_billing_event applies an
// id once. TEST events, sent from the dashboard, are only logged.

import { createClient } from "npm:@supabase/supabase-js@2";
import { json } from "../_shared/apple.ts";
import { authorized, eventArgs, type RevenueCatEvent } from "../_shared/revenuecat.ts";
import { syncUser } from "../_shared/sync.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  const secret = Deno.env.get("REVENUECAT_WEBHOOK_SECRET");
  if (!secret) {
    console.error("REVENUECAT_WEBHOOK_SECRET is not set; refusing webhook");
    return json({ error: "not configured" }, 503);
  }
  if (!(await authorized(req.headers.get("authorization"), secret))) return json({ error: "unauthorized" }, 401);

  let body: { event?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "invalid json" }, 400);
  }
  if (!body?.event || typeof body.event !== "object") return json({ error: "event required" }, 400);
  const args = eventArgs(body.event as RevenueCatEvent);
  if (!args) return json({ error: "event id and type required" }, 400);

  if (args.p_type === "TEST") {
    console.log("RevenueCat test event", args.p_event_id, args.p_environment ?? "");
    return json({ ok: true, test: true });
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );

  const { data, error } = await supabase.rpc("apply_billing_event", args);
  if (error) {
    console.error("apply_billing_event failed:", args.p_type, args.p_event_id, error.message);
    return json({ error: "could not record" }, 500);
  }
  const result = data as { applied?: boolean; note?: string | null } | null;
  console.log("RevenueCat", args.p_type, args.p_event_id, result?.applied ? "applied" : result?.note ?? "");

  // Read the accounts involved back from RevenueCat. A failure here doesn't
  // fail the delivery: the event itself is recorded.
  const apiKey = Deno.env.get("REVENUECAT_API_KEY");
  if (apiKey && result?.note !== "duplicate" && result?.note !== "unknown account") {
    const users = [args.p_user_id, ...(args.p_transferred_from ?? [])].filter((u): u is string => !!u);
    for (const user of new Set(users)) {
      try {
        await syncUser(supabase, user, apiKey);
      } catch (e) {
        console.error("sync after", args.p_type, "failed:", e instanceof Error ? e.message : e);
      }
    }
  }

  return json({ ok: true, ...result });
});
