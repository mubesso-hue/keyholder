// billing-sync: the app calls this after a purchase or a restore, and when
// RevenueCat's SDK reports a change, so the server doesn't wait for the
// webhook. It reads the signed-in person's customer from RevenueCat's REST
// API (the app's word is never taken) and records their `plus` entitlement.
//
// POST {}   (user JWT required)
//   → { applied, note?, access }   access is me_snapshot's `access`
//
//   REVENUECAT_API_KEY   a secret API key (v1) of the RevenueCat project

import { createClient } from "npm:@supabase/supabase-js@2";
import { json } from "../_shared/apple.ts";
import { syncUser } from "../_shared/sync.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );
  const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: auth, error: authError } = await supabase.auth.getUser(token);
  if (authError || !auth.user) return json({ error: "unauthorized" }, 401);

  const apiKey = Deno.env.get("REVENUECAT_API_KEY");
  if (!apiKey) {
    console.error("REVENUECAT_API_KEY is not set");
    return json({ error: "billing is not set up" }, 503);
  }

  try {
    // The app logs in to RevenueCat with this same id (lowercase, as Supabase writes it).
    return json(await syncUser(supabase, auth.user.id, apiKey));
  } catch (e) {
    console.error("billing-sync failed:", e instanceof Error ? e.message : e);
    return json({ error: "could not reach RevenueCat" }, 502);
  }
});
