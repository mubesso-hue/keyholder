// RevenueCat → Keyholder. Pure mapping, no I/O, so it runs under Deno (the
// edge functions) and Node (the unit tests in revenuecat_test.ts).
//
// The rules for what an event does to an entitlement live in SQL
// (apply_billing_event, migration 0014). This file only reads RevenueCat's
// JSON and names the arguments.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The app sets RevenueCat's app user id to the Supabase auth user id. Anything
 * else (RevenueCat's anonymous ids) is not a Keyholder user. */
export function firstUserId(...candidates: unknown[]): string | null {
  for (const c of candidates.flat()) {
    if (typeof c === "string" && UUID.test(c)) return c.toLowerCase();
  }
  return null;
}

function isoFromMs(ms: unknown): string | null {
  return typeof ms === "number" && Number.isFinite(ms) ? new Date(ms).toISOString() : null;
}

function text(v: unknown): string | null {
  return typeof v === "string" && v.length > 0 ? v : null;
}

export type BillingEventArgs = {
  p_event_id: string;
  p_type: string;
  p_user_id: string | null;
  p_event_at: string;
  p_product_id: string | null;
  p_expires_at: string | null;
  p_period_type: string | null;
  p_environment: string | null;
  p_original_transaction_id: string | null;
  p_cancel_reason: string | null;
  p_transferred_from: string | null;
  p_payload: Record<string, unknown>;
};

/** Arguments for apply_billing_event, or null when the body is not an event. */
export function eventArgs(body: unknown, entitlementId: string): BillingEventArgs | null {
  const event = (body as { event?: Record<string, unknown> } | null)?.event;
  if (!event || typeof event !== "object") return null;

  const id = text(event.id);
  let type = text(event.type);
  const at = isoFromMs(event.event_timestamp_ms);
  if (!id || !type || !at) return null;

  // An event for a product that does not unlock Keyholder+ changes nothing.
  // It is still recorded, under a type the database ignores.
  const entitlements = Array.isArray(event.entitlement_ids) ? event.entitlement_ids : [];
  if (entitlements.length > 0 && !entitlements.includes(entitlementId)) type = `OTHER_ENTITLEMENT:${type}`;

  const transfer = type === "TRANSFER";
  const user = transfer
    ? firstUserId(event.transferred_to)
    : firstUserId(event.app_user_id, event.original_app_user_id, event.aliases);

  // During a billing issue, access runs to the end of the store's grace period.
  const expires = type === "BILLING_ISSUE"
    ? isoFromMs(event.grace_period_expiration_at_ms) ?? isoFromMs(event.expiration_at_ms)
    : isoFromMs(event.expiration_at_ms);

  // Subscriber attributes can hold personal data; nothing here needs them.
  const { subscriber_attributes: _dropped, ...payload } = event;

  return {
    p_event_id: id,
    p_type: type,
    p_user_id: user,
    p_event_at: at,
    p_product_id: text(event.product_id),
    p_expires_at: expires,
    p_period_type: text(event.period_type),
    p_environment: text(event.environment),
    p_original_transaction_id: text(event.original_transaction_id),
    p_cancel_reason: text(event.cancel_reason),
    p_transferred_from: transfer ? firstUserId(event.transferred_from) : null,
    p_payload: payload,
  };
}

export type SnapshotArgs = {
  p_user_id: string;
  p_status: "none" | "trialing" | "active" | "lifetime" | "expired" | "billing_issue";
  p_as_of: string;
  p_product_id: string | null;
  p_expires_at: string | null;
  p_will_renew: boolean | null;
  p_environment: string | null;
  p_original_transaction_id: string | null;
};

type Subscription = {
  expires_date?: string | null;
  period_type?: string | null;
  unsubscribe_detected_at?: string | null;
  billing_issues_detected_at?: string | null;
  is_sandbox?: boolean | null;
};

/** Arguments for apply_billing_snapshot from GET /v1/subscribers/{id}. */
export function snapshotArgs(userId: string, body: unknown, entitlementId: string, now = new Date()): SnapshotArgs {
  const root = (body ?? {}) as { request_date?: string; subscriber?: Record<string, unknown> };
  const subscriber = (root.subscriber ?? {}) as {
    entitlements?: Record<string, { expires_date?: string | null; grace_period_expires_date?: string | null; product_identifier?: string }>;
    subscriptions?: Record<string, Subscription>;
    non_subscriptions?: Record<string, { is_sandbox?: boolean | null }[]>;
  };
  const asOfDate = root.request_date && !Number.isNaN(Date.parse(root.request_date)) ? new Date(root.request_date) : now;
  const base = { p_user_id: userId, p_as_of: asOfDate.toISOString(), p_original_transaction_id: null };

  const ent = subscriber.entitlements?.[entitlementId];
  if (!ent) {
    return { ...base, p_status: "none", p_product_id: null, p_expires_at: null, p_will_renew: null, p_environment: null };
  }
  const product = ent.product_identifier ?? null;
  const env = (sandbox: boolean | null | undefined) => (sandbox == null ? null : sandbox ? "SANDBOX" : "PRODUCTION");

  // No end date: the lifetime purchase.
  if (!ent.expires_date) {
    const bought = product ? subscriber.non_subscriptions?.[product]?.[0] : undefined;
    return { ...base, p_status: "lifetime", p_product_id: product, p_expires_at: null, p_will_renew: null, p_environment: env(bought?.is_sandbox) };
  }

  const sub: Subscription = (product ? subscriber.subscriptions?.[product] : undefined) ?? {};
  const ends = [ent.expires_date, ent.grace_period_expires_date]
    .filter((d): d is string => !!d && !Number.isNaN(Date.parse(d)))
    .map((d) => new Date(d))
    .sort((a, b) => b.getTime() - a.getTime())[0];
  const live = !!ends && ends.getTime() > asOfDate.getTime();
  const status = !live ? "expired" : sub.billing_issues_detected_at ? "billing_issue" : sub.period_type === "trial" ? "trialing" : "active";

  return {
    ...base,
    p_status: status,
    p_product_id: product,
    p_expires_at: ends ? ends.toISOString() : null,
    p_will_renew: live && !sub.unsubscribe_detected_at && !sub.billing_issues_detected_at,
    p_environment: env(sub.is_sandbox),
  };
}

/** Compares two secrets without leaking where they differ. */
export function sameSecret(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

/** RevenueCat sends the Authorization value exactly as typed in its dashboard.
 * Accept the bare secret or "Bearer <secret>". */
export function authorized(header: string | null, secret: string): boolean {
  if (!secret || !header) return false;
  const given = header.replace(/^Bearer\s+/i, "");
  return sameSecret(given, secret);
}
