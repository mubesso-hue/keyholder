// billing-sync: the signed-in user asks the server to re-read their plan.
//
// The app calls this right after a purchase or a restore, and when the store
// says the user has a plan but the server does not yet. It reads the caller's
// state from RevenueCat and writes it with apply_billing_snapshot, so a
// purchase unlocks at once instead of waiting for the webhook.
//
// The user id comes from the verified JWT, never from the request body: a
// caller can only ever refresh their own row, and only to what RevenueCat says.
//
// Required function secrets:
//   REVENUECAT_API_KEY         RevenueCat secret API key (Project settings › API keys)
// Optional:
//   REVENUECAT_ENTITLEMENT_ID  the entitlement that unlocks locking (default "plus")
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are injected automatically.

import { createClient } from "npm:@supabase/supabase-js@2";
import { syncUser } from "../_shared/sync.ts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "unauthorized" }, 401);

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );

  const { data: auth, error: authError } = await supabase.auth.getUser(token);
  if (authError || !auth?.user) return json({ error: "unauthorized" }, 401);

  const result = await syncUser(supabase, auth.user.id).catch((e) => ({ ok: false, error: String(e) }));
  if (!result.ok) {
    console.error("billing-sync failed", result.error);
    return json({ error: "could not refresh the plan" }, 502);
  }
  return json({ ok: true, status: "status" in result ? result.status : undefined });
});
