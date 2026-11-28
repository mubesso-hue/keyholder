// Checking that something really came from Apple.
//
// StoreKit transactions and App Store Server Notifications are JWS strings
// signed with a certificate chain that ends at Apple's Root CA G3. This file
// verifies that chain and the signature, with nothing but the fingerprint of
// the root pinned here, so no secret is needed.

import * as x509 from "npm:@peculiar/x509@1.12.3";

// SHA-256 of "Apple Root CA - G3" (https://www.apple.com/certificateauthority/).
export const APPLE_ROOT_G3_SHA256 = "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179";

// Apple's marker extensions: the intermediate is a Worldwide Developer
// Relations CA, and the leaf is allowed to sign App Store receipts.
const OID_WWDR_INTERMEDIATE = "1.2.840.113635.100.6.2.1";
const OID_APP_STORE_SIGNING = "1.2.840.113635.100.6.11.1";

const ES256 = { name: "ECDSA", namedCurve: "P-256" } as const;

function b64urlToBytes(text: string): Uint8Array<ArrayBuffer> {
  const b64 = text.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(text.length / 4) * 4, "=");
  const raw = atob(b64);
  const bytes = new Uint8Array(new ArrayBuffer(raw.length));
  for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
  return bytes;
}

function hex(bytes: ArrayBuffer): string {
  return [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export class AppleVerificationError extends Error {}

export type VerifyOptions = {
  /** For tests only: accept a different root. */
  rootFingerprint?: string;
  /** For tests only: skip the Apple marker extensions. */
  skipMarkers?: boolean;
  now?: Date;
};

/** Verifies an Apple-signed JWS and returns its payload. Throws if anything is off. */
export async function verifyAppleJWS<T = Record<string, unknown>>(jws: string, options: VerifyOptions = {}): Promise<T> {
  const fail = (why: string): never => {
    throw new AppleVerificationError(why);
  };
  const parts = typeof jws === "string" ? jws.split(".") : [];
  if (parts.length !== 3) fail("not a JWS");

  let header: { alg?: string; x5c?: string[] };
  try {
    header = JSON.parse(new TextDecoder().decode(b64urlToBytes(parts[0])));
  } catch {
    return fail("unreadable header");
  }
  if (header.alg !== "ES256") fail("unexpected algorithm");
  if (!Array.isArray(header.x5c) || header.x5c.length !== 3) fail("unexpected certificate chain");

  let chain: x509.X509Certificate[];
  try {
    chain = header.x5c!.map((c) => new x509.X509Certificate(c));
  } catch {
    return fail("unreadable certificate");
  }
  const [leaf, intermediate, root] = chain;
  const now = options.now ?? new Date();

  const fingerprint = hex(await crypto.subtle.digest("SHA-256", root.rawData));
  if (fingerprint !== (options.rootFingerprint ?? APPLE_ROOT_G3_SHA256)) fail("chain does not end at Apple's root");

  // Each certificate is signed by the next one and is within its dates.
  for (const [cert, issuer] of [[leaf, intermediate], [intermediate, root], [root, root]] as const) {
    const ok = await cert.verify({ publicKey: await issuer.publicKey.export(), date: now });
    if (!ok) fail("certificate chain does not verify");
  }
  if (!options.skipMarkers) {
    if (!intermediate.getExtension(OID_WWDR_INTERMEDIATE)) fail("intermediate is not an Apple WWDR CA");
    if (!leaf.getExtension(OID_APP_STORE_SIGNING)) fail("leaf may not sign App Store data");
  }

  const key = await leaf.publicKey.export(ES256, ["verify"]);
  const signed = new TextEncoder().encode(parts[0] + "." + parts[1]);
  const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, b64urlToBytes(parts[2]), signed);
  if (!ok) fail("signature does not verify");

  try {
    return JSON.parse(new TextDecoder().decode(b64urlToBytes(parts[1]))) as T;
  } catch {
    return fail("unreadable payload");
  }
}

// The parts of Apple's payloads this app reads.
export type TransactionInfo = {
  bundleId?: string;
  productId?: string;
  originalTransactionId?: string;
  appAccountToken?: string;
  expiresDate?: number;
  revocationDate?: number;
  offerDiscountType?: string;
  offerType?: number;
  environment?: string;
  type?: string;
};

export type RenewalInfo = {
  autoRenewStatus?: number;
  gracePeriodExpiresDate?: number;
  originalTransactionId?: string;
};

export type SubscriptionRow = {
  p_user: string | null;
  p_product_id: string;
  p_original_transaction_id: string;
  p_status: "trial" | "active" | "grace" | "expired" | "revoked";
  p_expires_at: string | null;
  p_auto_renew: boolean;
  p_environment: string;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** The bundle id purchases must be for. */
export function expectedBundleId(): string {
  return Deno.env.get("APP_BUNDLE_ID") ?? Deno.env.get("APNS_BUNDLE_ID") ?? "";
}

/** Only this app's two subscriptions count. */
export function isKnownProduct(productId: string | undefined, bundleId: string): boolean {
  const listed = (Deno.env.get("SUBSCRIPTION_PRODUCT_IDS") ?? "").split(",").map((s) => s.trim()).filter(Boolean);
  const known = listed.length > 0 ? listed : [`${bundleId}.plus.monthly`, `${bundleId}.plus.yearly`];
  return !!productId && known.includes(productId);
}

/** Turns a verified transaction (and renewal info, if any) into the row to store. */
export function subscriptionRow(tx: TransactionInfo, renewal: RenewalInfo | null, now = Date.now()): SubscriptionRow {
  const token = (tx.appAccountToken ?? "").toLowerCase();
  const grace = renewal?.gracePeriodExpiresDate ?? 0;
  const expires = Math.max(tx.expiresDate ?? 0, grace);
  let status: SubscriptionRow["p_status"];
  if (tx.revocationDate) status = "revoked";
  else if (expires <= now) status = "expired";
  else if (grace > now && (tx.expiresDate ?? 0) <= now) status = "grace";
  else if (tx.offerDiscountType === "FREE_TRIAL") status = "trial";
  else status = "active";
  return {
    p_user: UUID.test(token) ? token : null,
    p_product_id: tx.productId ?? "",
    p_original_transaction_id: tx.originalTransactionId ?? "",
    p_status: status,
    p_expires_at: expires > 0 ? new Date(expires).toISOString() : null,
    p_auto_renew: renewal ? renewal.autoRenewStatus === 1 : status !== "expired" && status !== "revoked",
    p_environment: tx.environment ?? "Production",
  };
}

export const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
