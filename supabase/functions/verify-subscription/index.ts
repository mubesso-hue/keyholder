// verify-subscription: the app sends what StoreKit gave it after a purchase,
// a renewal or a restore; this checks Apple's signature and records the
// subscription for the signed-in account.
//
// POST { signedTransaction: string, signedRenewalInfo?: string }   (user JWT required)
//
// The purchase must have been made for this account: the app sets the
// transaction's appAccountToken to the user id when buying, and a transaction
// carrying someone else's is refused. Sandbox purchases are accepted too:
// TestFlight and App Review both buy in the sandbox.

import { createClient } from "npm:@supabase/supabase-js@2";
import {
  AppleVerificationError,
  expectedBundleId,
  isKnownProduct,
  json,
  type RenewalInfo,
  subscriptionRow,
  type TransactionInfo,
  verifyAppleJWS,
} from "../_shared/apple.ts";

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
  const userId = auth.user.id.toLowerCase();

  let body: { signedTransaction?: unknown; signedRenewalInfo?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "invalid json" }, 400);
  }
  if (typeof body.signedTransaction !== "string") return json({ error: "signedTransaction required" }, 400);

  let tx: TransactionInfo;
  let renewal: RenewalInfo | null = null;
  try {
    tx = await verifyAppleJWS<TransactionInfo>(body.signedTransaction);
    if (typeof body.signedRenewalInfo === "string") {
      renewal = await verifyAppleJWS<RenewalInfo>(body.signedRenewalInfo);
      if (renewal.originalTransactionId !== tx.originalTransactionId) renewal = null;
    }
  } catch (e) {
    if (e instanceof AppleVerificationError) {
      console.error("transaction refused:", e.message);
      return json({ error: "not a valid App Store transaction" }, 400);
    }
    throw e;
  }

  const bundleId = expectedBundleId();
  if (!bundleId || tx.bundleId !== bundleId) return json({ error: "transaction is for another app" }, 400);
  if (!isKnownProduct(tx.productId, bundleId)) return json({ error: "unknown product" }, 400);
  if (!tx.originalTransactionId) return json({ error: "incomplete transaction" }, 400);

  const row = subscriptionRow(tx, renewal);
  // Bought outside the app (resubscribed in Settings, an offer code): no
  // account on it, so it goes to the caller. record_subscription still
  // refuses if that subscription already belongs to someone else.
  if (row.p_user === null) row.p_user = userId;
  if (row.p_user !== userId) {
    // Bought under another Keyholder account on the same Apple ID.
    return json({ error: "this purchase belongs to another account" }, 409);
  }

  const { data, error } = await supabase.rpc("record_subscription", row);
  if (error) {
    console.error("record_subscription failed:", error.message);
    const other = error.message.includes("another account");
    return json({ error: other ? "this purchase belongs to another account" : "could not record" }, other ? 409 : 500);
  }
  return json(data);
});
