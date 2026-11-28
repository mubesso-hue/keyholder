// appstore-notifications: App Store Server Notifications, version 2.
//
// Apple calls this when a subscription renews, fails to renew, expires, is
// refunded and so on, whether or not the app is open. Set its URL in App
// Store Connect (App Information → App Store Server Notifications), for both
// Production and Sandbox:
//   https://<project>.supabase.co/functions/v1/appstore-notifications
//
// POST { signedPayload: string }. No JWT: the credential is Apple's signature.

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

type Notification = {
  notificationType?: string;
  subtype?: string;
  data?: {
    bundleId?: string;
    environment?: string;
    signedTransactionInfo?: string;
    signedRenewalInfo?: string;
  };
};

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  let body: { signedPayload?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "invalid json" }, 400);
  }
  if (typeof body.signedPayload !== "string") return json({ error: "signedPayload required" }, 400);

  let note: Notification;
  let tx: TransactionInfo | null = null;
  let renewal: RenewalInfo | null = null;
  try {
    note = await verifyAppleJWS<Notification>(body.signedPayload);
    if (note.data?.signedTransactionInfo) tx = await verifyAppleJWS<TransactionInfo>(note.data.signedTransactionInfo);
    if (note.data?.signedRenewalInfo) renewal = await verifyAppleJWS<RenewalInfo>(note.data.signedRenewalInfo);
  } catch (e) {
    if (e instanceof AppleVerificationError) {
      console.error("notification refused:", e.message);
      return json({ error: "not from Apple" }, 400);
    }
    throw e;
  }

  // From here on Apple gets a 200 unless storing fails, so it doesn't retry
  // things this app has no use for (test pings, other products).
  const bundleId = expectedBundleId();
  if (!tx || !bundleId || tx.bundleId !== bundleId || !isKnownProduct(tx.productId, bundleId) || !tx.originalTransactionId) {
    return json({ ok: true, ignored: note.notificationType ?? "unknown" });
  }

  const row = subscriptionRow(tx, renewal);
  // Apple's word on these is final, whatever the dates in the transaction say.
  if (note.notificationType === "REFUND" || note.notificationType === "REVOKE") row.p_status = "revoked";
  if (note.notificationType === "EXPIRED" || note.notificationType === "GRACE_PERIOD_EXPIRED") row.p_status = "expired";

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );
  const { error } = await supabase.rpc("record_subscription", row);
  if (error) {
    console.error("record_subscription failed:", note.notificationType, error.message);
    // A purchase tied to another account is not going to fix itself.
    if (error.message.includes("another account")) return json({ ok: true, ignored: "other account" });
    return json({ error: "could not record" }, 500);
  }
  return json({ ok: true });
});
