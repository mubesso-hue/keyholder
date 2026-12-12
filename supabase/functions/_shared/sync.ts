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

/**
 * Deletes the customer and their purchase history from RevenueCat, for
 * delete-account. Apple's own records, and any subscription still running,
 * are not touched: a later restore with the same Apple Account brings the
 * purchases back to whatever Keyholder account restores them.
 * True when RevenueCat no longer has the customer (deleted now, or never had it).
 */
export async function deleteSubscriber(
  userId: string,
  apiKey: string,
  fetcher: typeof fetch = fetch,
): Promise<boolean> {
  const res = await fetcher(`${API}/subscribers/${encodeURIComponent(userId)}`, {
    method: "DELETE",
    headers: { authorization: `Bearer ${apiKey}`, accept: "application/json" },
    signal: AbortSignal.timeout(15_000),
  });
  await res.body?.cancel();
  if (res.ok || res.status === 404) return true;
  throw new Error(`RevenueCat answered ${res.status}`);
}

/** Reads the customer and applies it. Returns apply_billing_snapshot's answer. */
export async function syncUser(supabase: SupabaseClient, userId: string, apiKey: string): Promise<unknown> {
  const body = await fetchSubscriber(userId, apiKey);
  const { data, error } = await supabase.rpc("apply_billing_snapshot", snapshotArgs(userId, body));
  if (error) throw new Error(`apply_billing_snapshot failed: ${error.message}`);
  return data;
}
