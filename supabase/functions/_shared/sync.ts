// Reads a customer from RevenueCat's REST API and records their `plus`
// entitlement. Used by billing-sync (after a purchase or restore in the app)
// and by revenuecat-webhook (after each event, when the key is set).
//
//   REVENUECAT_API_KEY   a secret API key (v1) of the RevenueCat project
//
// GET /v1/subscribers/{id} creates the customer if RevenueCat doesn't know
// it, so it is only called for Keyholder accounts.

import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { snapshotArgs, type SubscriberResponse } from "./revenuecat.ts";

const API = "https://api.revenuecat.com/v1";

export async function fetchSubscriber(
  userId: string,
  apiKey: string,
  fetcher: typeof fetch = fetch,
): Promise<SubscriberResponse> {
  const res = await fetcher(`${API}/subscribers/${encodeURIComponent(userId)}`, {
    headers: { authorization: `Bearer ${apiKey}`, accept: "application/json" },
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) {
    await res.body?.cancel();
    throw new Error(`RevenueCat answered ${res.status}`);
  }
  return await res.json() as SubscriberResponse;
}

/** Reads the customer and applies it. Returns apply_billing_snapshot's answer. */
export async function syncUser(supabase: SupabaseClient, userId: string, apiKey: string): Promise<unknown> {
  const body = await fetchSubscriber(userId, apiKey);
  const { data, error } = await supabase.rpc("apply_billing_snapshot", snapshotArgs(userId, body));
  if (error) throw new Error(`apply_billing_snapshot failed: ${error.message}`);
  return data;
}
