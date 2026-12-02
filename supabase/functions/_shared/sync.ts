// Reads one user's current state from RevenueCat and writes it to `entitlements`.
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { snapshotArgs } from "./revenuecat.ts";

export const entitlementId = () => Deno.env.get("REVENUECAT_ENTITLEMENT_ID") ?? "plus";

export async function syncUser(supabase: SupabaseClient, userId: string): Promise<{ ok: boolean; status?: string; error?: string }> {
  const key = Deno.env.get("REVENUECAT_API_KEY");
  if (!key) return { ok: false, error: "REVENUECAT_API_KEY is not set" };

  const res = await fetch(`https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(userId)}`, {
    headers: { authorization: `Bearer ${key}`, accept: "application/json" },
  });
  if (!res.ok) return { ok: false, error: `RevenueCat answered ${res.status}` };

  const args = snapshotArgs(userId, await res.json(), entitlementId());
  const { error } = await supabase.rpc("apply_billing_snapshot", args);
  if (error) return { ok: false, error: error.message };
  return { ok: true, status: args.p_status };
}
