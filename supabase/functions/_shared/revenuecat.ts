// RevenueCat → Keyholder: what a webhook event or a REST customer means for
// the `plus` entitlement, as arguments for apply_billing_event and
// apply_billing_snapshot (supabase/migrations/0018_revenuecat.sql).
// Pure functions, tested in revenuecat_test.ts.
//
// RevenueCat adds fields and event types without changing api_version, so
// everything here is optional and unknown types pass through as they are
// (the database records them and changes nothing).

export const ENTITLEMENT = "plus";

/** The `event` object of a webhook body (`{ api_version, event }`). */
export type RevenueCatEvent = {
  id?: string;
  type?: string;
  app_user_id?: string | null;
  original_app_user_id?: string | null;
  aliases?: string[] | null;
  transferred_from?: string[] | null;
  transferred_to?: string[] | null;
  event_timestamp_ms?: number | null;
  purchased_at_ms?: number | null;
  expiration_at_ms?: number | null;
  grace_period_expiration_at_ms?: number | null;
  product_id?: string | null;
  new_product_id?: string | null;
  period_type?: string | null;
  store?: string | null;
  environment?: string | null;
  cancel_reason?: string | null;
  expiration_reason?: string | null;
  entitlement_ids?: string[] | null;
  entitlement_id?: string | null;
  subscriber_attributes?: unknown;
  [key: string]: unknown;
};

/** Named arguments of apply_billing_event. */
export type EventArgs = {
  p_event_id: string;
  p_type: string;
  p_user_id: string | null;
  p_event_at: string;
  p_product_id: string | null;
  p_expires_at: string | null;
  p_grace_expires_at: string | null;
  p_period_type: string | null;
  p_store: string | null;
  p_environment: string | null;
  p_reason: string | null;
  p_entitled: boolean | null;
  p_transferred_from: string[] | null;
  p_payload: Record<string, unknown>;
};

/** GET /v1/subscribers/{app_user_id}, the parts used here. */
export type SubscriberResponse = {
  request_date?: string;
  request_date_ms?: number;
  subscriber?: {
    management_url?: string | null;
    entitlements?: Record<string, {
      expires_date?: string | null;
      product_identifier?: string | null;
      purchase_date?: string | null;
    }>;
    subscriptions?: Record<string, {
      expires_date?: string | null;
      period_type?: string | null;
      store?: string | null;
      is_sandbox?: boolean | null;
      unsubscribe_detected_at?: string | null;
      billing_issues_detected_at?: string | null;
      refunded_at?: string | null;
    }>;
    non_subscriptions?: Record<string, Array<{ store?: string | null; is_sandbox?: boolean | null }>>;
  };
};

/** Named arguments of apply_billing_snapshot. */
export type SnapshotArgs = {
  p_user_id: string;
  p_as_of: string;
  p_status: "trial" | "active" | "billing_issue" | "expired" | "refunded" | "none";
  p_source: "subscription" | "lifetime" | "promotional" | null;
  p_product_id: string | null;
  p_expires_at: string | null;
  p_will_renew: boolean;
  p_store: string | null;
  p_environment: string | null;
  p_period_type: string | null;
  p_management_url: string | null;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Keyholder accounts among RevenueCat app user ids. The app logs in to
 * RevenueCat with the Supabase user id, lowercased; anything else (anonymous
 * `$RCAnonymousID:` ids, ids from other apps) is not an account here. Ids
 * keep their spelling: RevenueCat's are case-sensitive, and the REST read
 * must ask for the same one.
 */
export function accountIds(ids: unknown[]): string[] {
  const out: string[] = [];
  for (const id of ids) {
    if (typeof id !== "string" || !UUID.test(id)) continue;
    if (!out.some((seen) => seen.toLowerCase() === id.toLowerCase())) out.push(id);
  }
  return out;
}

function text(value: unknown): string | null {
  return typeof value === "string" && value !== "" ? value : null;
}

function list(value: unknown): unknown[] {
  return Array.isArray(value) ? value : [];
}

/** Milliseconds since 1970 (a number, or digits) as an ISO time. */
export function msToISO(value: unknown): string | null {
  const ms = typeof value === "number" ? value : typeof value === "string" && /^\d+$/.test(value) ? Number(value) : NaN;
  return Number.isFinite(ms) ? new Date(ms).toISOString() : null;
}

/** Whether the event is about our entitlement; null when it doesn't say. */
function entitled(event: RevenueCatEvent, entitlement: string): boolean | null {
  if (Array.isArray(event.entitlement_ids)) return event.entitlement_ids.includes(entitlement);
  if (typeof event.entitlement_id === "string") return event.entitlement_id === entitlement;
  return null;
}

/** Arguments for apply_billing_event, or null without an id and a type. */
export function eventArgs(event: RevenueCatEvent, entitlement = ENTITLEMENT, now = Date.now()): EventArgs | null {
  const id = text(event.id);
  const type = text(event.type)?.toUpperCase();
  if (!id || !type) return null;

  const transfer = type === "TRANSFER";
  const user = transfer
    ? accountIds(list(event.transferred_to))[0]
    : accountIds([event.app_user_id, event.original_app_user_id, ...list(event.aliases)])[0];

  // Subscriber attributes can hold an email or a phone number; nothing here needs them.
  const { subscriber_attributes: _, ...payload } = event;

  return {
    p_event_id: id,
    p_type: type,
    p_user_id: user ?? null,
    p_event_at: msToISO(event.event_timestamp_ms) ?? msToISO(event.purchased_at_ms) ?? new Date(now).toISOString(),
    p_product_id: text(event.product_id),
    p_expires_at: msToISO(event.expiration_at_ms),
    p_grace_expires_at: msToISO(event.grace_period_expiration_at_ms),
    p_period_type: text(event.period_type),
    p_store: text(event.store),
    p_environment: text(event.environment),
    p_reason: text(event.cancel_reason) ?? text(event.expiration_reason),
    p_entitled: entitled(event, entitlement),
    p_transferred_from: transfer ? accountIds(list(event.transferred_from)) : null,
    p_payload: payload,
  };
}

function isoOrNull(value: unknown): string | null {
  const t = typeof value === "string" ? Date.parse(value) : NaN;
  return Number.isFinite(t) ? new Date(t).toISOString() : null;
}

/** Every product that gives `plus`, for telling a real purchase from a test one. */
const PLUS_PRODUCT = /^keyholder\.(plus|lifetime)\./;

/** A renewal can be reported a little after the period ends (0027 allows the same). */
const RENEWAL_WAIT_MS = 3 * 3_600_000;

/**
 * A live purchase made with real money, for a customer whose entitlement
 * comes from a free one in Apple's sandbox (TestFlight). RevenueCat reports
 * whichever lasts longest, so a test lifetime would hide a real subscription.
 */
function realPurchase(
  subscriber: NonNullable<SubscriberResponse["subscriber"]>,
  asOf: string,
): { productId: string; expiresAt: string | null } | null {
  for (const [id, bought] of Object.entries(subscriber.non_subscriptions ?? {})) {
    if (PLUS_PRODUCT.test(id) && bought.some((b) => b.is_sandbox === false)) return { productId: id, expiresAt: null };
  }
  const live = Object.entries(subscriber.subscriptions ?? {})
    .map(([id, sub]) => ({ productId: id, sub, expiresAt: isoOrNull(sub.expires_date) }))
    .filter(({ productId, sub, expiresAt }) =>
      PLUS_PRODUCT.test(productId) && sub.is_sandbox === false && !text(sub.refunded_at) &&
      expiresAt !== null && Date.parse(expiresAt) > Date.parse(asOf) - RENEWAL_WAIT_MS)
    .sort((a, b) => Date.parse(b.expiresAt!) - Date.parse(a.expiresAt!))[0];
  return live ? { productId: live.productId, expiresAt: live.expiresAt } : null;
}

/** Arguments for apply_billing_snapshot from a REST v1 customer. */
export function snapshotArgs(
  userId: string,
  body: SubscriberResponse,
  entitlement = ENTITLEMENT,
  now = Date.now(),
): SnapshotArgs {
  const asOf = msToISO(body.request_date_ms) ?? isoOrNull(body.request_date) ?? new Date(now).toISOString();
  const subscriber = body.subscriber ?? {};
  const managementUrl = text(subscriber.management_url);
  const base = { p_user_id: userId, p_as_of: asOf, p_management_url: managementUrl };

  const ent = subscriber.entitlements?.[entitlement];
  if (!ent) {
    return {
      ...base, p_status: "none", p_source: null, p_product_id: null, p_expires_at: null, p_will_renew: false,
      p_store: null, p_environment: null, p_period_type: null,
    };
  }

  let productId = text(ent.product_identifier);
  let expiresAt = isoOrNull(ent.expires_date);
  const isTest = productId !== null && (subscriber.subscriptions?.[productId]?.is_sandbox ??
    subscriber.non_subscriptions?.[productId]?.at(-1)?.is_sandbox) === true;
  const real = isTest ? realPurchase(subscriber, asOf) : null;
  if (real) ({ productId, expiresAt } = real);

  const sub = productId ? subscriber.subscriptions?.[productId] : undefined;
  const oneTime = productId ? subscriber.non_subscriptions?.[productId] : undefined;
  const lastOneTime = Array.isArray(oneTime) && oneTime.length > 0 ? oneTime[oneTime.length - 1] : undefined;

  const store = text(sub?.store) ?? text(lastOneTime?.store);
  const sandbox = sub?.is_sandbox ?? lastOneTime?.is_sandbox;
  const source: SnapshotArgs["p_source"] = store?.toLowerCase() === "promotional"
    ? "promotional"
    : sub
    ? "subscription"
    : lastOneTime || expiresAt === null
    ? "lifetime"
    : "subscription";

  // RevenueCat's entitlement expiry already includes a grace period.
  const billingIssue = !!text(sub?.billing_issues_detected_at);
  const renewing = source === "subscription" && !!sub && !billingIssue && !text(sub.unsubscribe_detected_at) &&
    !text(sub.refunded_at);
  // Just past its end with nothing saying it stopped: the renewal is on its way.
  const live = expiresAt === null ||
    Date.parse(expiresAt) > Date.parse(asOf) - (renewing ? RENEWAL_WAIT_MS : 0);
  const status: SnapshotArgs["p_status"] = !live
    ? (text(sub?.refunded_at) ? "refunded" : "expired")
    : billingIssue
    ? "billing_issue"
    : text(sub?.period_type)?.toLowerCase() === "trial"
    ? "trial"
    : "active";

  return {
    ...base,
    p_status: status,
    p_source: source,
    p_product_id: productId,
    p_expires_at: expiresAt,
    p_will_renew: live && renewing,
    p_store: store,
    p_environment: typeof sandbox === "boolean" ? (sandbox ? "sandbox" : "production") : null,
    p_period_type: text(sub?.period_type),
  };
}

async function sha256(value: string): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value)));
}

function sameBytes(a: Uint8Array, b: Uint8Array): boolean {
  let diff = a.length ^ b.length;
  for (let i = 0; i < Math.min(a.length, b.length); i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

/**
 * Whether the Authorization header carries the webhook secret. RevenueCat
 * sends the value set in its dashboard unchanged; it may be the bare secret
 * or "Bearer <secret>". Compared as SHA-256 digests in constant time, so
 * neither the content nor the length leaks through timing.
 */
export async function authorized(header: string | null, secret: string | undefined): Promise<boolean> {
  if (!secret || !header) return false;
  const value = header.trim();
  const bare = value.replace(/^Bearer\s+/i, "");
  const [whole, stripped, expected] = await Promise.all([sha256(value), sha256(bare), sha256(secret.trim())]);
  const a = sameBytes(whole, expected);
  const b = sameBytes(stripped, expected);
  return a || b;
}
