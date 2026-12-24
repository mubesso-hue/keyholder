// deno test supabase/functions/_shared/revenuecat_test.ts
//
// Webhook events and REST customers in the shapes RevenueCat documents, and
// what they become for the database.

import { accountIds, authorized, eventArgs, msToISO, type RevenueCatEvent, snapshotArgs } from "./revenuecat.ts";

const ANN = "7d1c3f0e-2b4a-4c55-9e1f-0a1b2c3d4e5f";
const BEN = "8e2d4a1f-3c5b-4d66-8f20-1b2c3d4e5f60";
const T = Date.UTC(2026, 11, 1, 12, 0, 0);

function equal(a: unknown, b: unknown, what: string) {
  const x = JSON.stringify(a);
  const y = JSON.stringify(b);
  if (x !== y) throw new Error(`${what}: ${x} is not ${y}`);
}

function event(fields: Partial<RevenueCatEvent>): RevenueCatEvent {
  return {
    id: "EV-1",
    type: "INITIAL_PURCHASE",
    app_user_id: ANN,
    original_app_user_id: ANN,
    aliases: [ANN],
    event_timestamp_ms: T,
    purchased_at_ms: T - 1000,
    expiration_at_ms: T + 7 * 86_400_000,
    product_id: "keyholder.plus.monthly.a",
    period_type: "TRIAL",
    store: "APP_STORE",
    environment: "SANDBOX",
    entitlement_ids: ["plus"],
    transaction_id: "2000000001",
    original_transaction_id: "2000000001",
    subscriber_attributes: { $email: { value: "ann@example.com", updated_at_ms: T } },
    ...fields,
  };
}

Deno.test("a trial purchase maps field by field", () => {
  const args = eventArgs(event({}))!;
  equal(args.p_event_id, "EV-1", "id");
  equal(args.p_type, "INITIAL_PURCHASE", "type");
  equal(args.p_user_id, ANN, "user");
  equal(args.p_event_at, "2026-12-01T12:00:00.000Z", "event time");
  equal(args.p_expires_at, "2026-12-08T12:00:00.000Z", "expiry");
  equal(args.p_period_type, "TRIAL", "period");
  equal(args.p_store, "APP_STORE", "store");
  equal(args.p_environment, "SANDBOX", "environment");
  equal(args.p_entitled, true, "entitled");
  equal(args.p_transferred_from, null, "not a transfer");
  equal(args.p_grace_expires_at, null, "no grace");
});

Deno.test("subscriber attributes never reach the database", () => {
  const args = eventArgs(event({}))!;
  equal("subscriber_attributes" in args.p_payload, false, "attributes dropped");
  equal(args.p_payload.transaction_id, "2000000001", "the rest is kept");
});

Deno.test("the account comes from app_user_id, then the original id, then aliases", () => {
  equal(eventArgs(event({ app_user_id: "$RCAnonymousID:abc", original_app_user_id: BEN }))!.p_user_id, BEN, "original id");
  equal(
    eventArgs(event({ app_user_id: "$RCAnonymousID:abc", original_app_user_id: "$RCAnonymousID:abc", aliases: ["x", ANN] }))!
      .p_user_id,
    ANN,
    "alias",
  );
  equal(eventArgs(event({ app_user_id: "someone", original_app_user_id: null, aliases: null }))!.p_user_id, null, "none");
});

Deno.test("ids keep their spelling and are not repeated", () => {
  equal(accountIds([ANN.toUpperCase(), ANN, 5, null, "$RCAnonymousID:1", BEN]), [ANN.toUpperCase(), BEN], "ids");
});

Deno.test("a transfer names where the purchases went and where from", () => {
  const args = eventArgs(event({
    type: "TRANSFER",
    app_user_id: undefined,
    original_app_user_id: undefined,
    aliases: undefined,
    transferred_from: ["$RCAnonymousID:old", ANN],
    transferred_to: ["$RCAnonymousID:new", BEN],
    product_id: undefined,
  }))!;
  equal(args.p_user_id, BEN, "to");
  equal(args.p_transferred_from, [ANN], "from");
});

Deno.test("a refund keeps its reason", () => {
  const args = eventArgs(event({ type: "CANCELLATION", cancel_reason: "CUSTOMER_SUPPORT" }))!;
  equal(args.p_reason, "CUSTOMER_SUPPORT", "cancel reason");
  equal(eventArgs(event({ type: "EXPIRATION", expiration_reason: "UNSUBSCRIBE" }))!.p_reason, "UNSUBSCRIBE", "expiry");
});

Deno.test("a billing issue carries the end of the grace period", () => {
  const args = eventArgs(event({ type: "BILLING_ISSUE", grace_period_expiration_at_ms: T + 16 * 86_400_000 }))!;
  equal(args.p_grace_expires_at, "2026-12-17T12:00:00.000Z", "grace");
});

Deno.test("whether the event is about plus", () => {
  equal(eventArgs(event({ entitlement_ids: ["other"] }))!.p_entitled, false, "another entitlement");
  equal(eventArgs(event({ entitlement_ids: null, entitlement_id: "plus" }))!.p_entitled, true, "the old single field");
  equal(eventArgs(event({ entitlement_ids: undefined, entitlement_id: undefined }))!.p_entitled, null, "unsaid");
});

Deno.test("a lifetime purchase has no expiry", () => {
  const args = eventArgs(event({
    type: "NON_RENEWING_PURCHASE",
    product_id: "keyholder.lifetime.a",
    expiration_at_ms: null,
    period_type: "NORMAL",
  }))!;
  equal(args.p_expires_at, null, "no expiry");
  equal(args.p_product_id, "keyholder.lifetime.a", "product");
});

Deno.test("odd events: lowercase type, no timestamp, no id", () => {
  const args = eventArgs(event({ type: "renewal", event_timestamp_ms: undefined }))!;
  equal(args.p_type, "RENEWAL", "type uppercased");
  equal(args.p_event_at, new Date(T - 1000).toISOString(), "falls back to the purchase time");
  equal(eventArgs(event({ event_timestamp_ms: undefined, purchased_at_ms: undefined }), "plus", T)!.p_event_at,
    new Date(T).toISOString(), "then to now");
  equal(eventArgs(event({ id: undefined })), null, "no id");
  equal(eventArgs(event({ type: "" })), null, "no type");
  equal(eventArgs(event({ type: "SOMETHING_NEW" }))!.p_type, "SOMETHING_NEW", "unknown types pass through");
  equal(msToISO("1764590400000"), "2025-12-01T12:00:00.000Z", "digits");
  equal(msToISO("soon"), null, "not a time");
});

const ASOF = "2026-12-01T12:00:00Z";

Deno.test("a REST customer in a free week", () => {
  const args = snapshotArgs(ANN, {
    request_date: ASOF,
    request_date_ms: Date.parse(ASOF),
    subscriber: {
      management_url: "https://apps.apple.com/account/subscriptions",
      entitlements: {
        plus: { expires_date: "2026-12-08T12:00:00Z", product_identifier: "keyholder.plus.annual.a", purchase_date: ASOF },
      },
      subscriptions: {
        "keyholder.plus.annual.a": {
          expires_date: "2026-12-08T12:00:00Z",
          period_type: "trial",
          store: "app_store",
          is_sandbox: true,
          unsubscribe_detected_at: null,
          billing_issues_detected_at: null,
        },
      },
    },
  });
  equal(args, {
    p_user_id: ANN,
    p_as_of: "2026-12-01T12:00:00.000Z",
    p_management_url: "https://apps.apple.com/account/subscriptions",
    p_status: "trial",
    p_source: "subscription",
    p_product_id: "keyholder.plus.annual.a",
    p_expires_at: "2026-12-08T12:00:00.000Z",
    p_will_renew: true,
    p_store: "app_store",
    p_environment: "sandbox",
    p_period_type: "trial",
  }, "snapshot");
});

Deno.test("a REST customer who cancelled, or has a payment problem", () => {
  const monthly = (fields: Record<string, string>) =>
    snapshotArgs(ANN, {
      request_date: ASOF,
      subscriber: {
        entitlements: { plus: { expires_date: "2027-01-01T12:00:00Z", product_identifier: "keyholder.plus.monthly.a" } },
        subscriptions: {
          "keyholder.plus.monthly.a": { period_type: "normal", store: "app_store", is_sandbox: false, ...fields },
        },
      },
    });
  const cancelled = monthly({ unsubscribe_detected_at: ASOF });
  equal([cancelled.p_status, cancelled.p_will_renew, cancelled.p_environment], ["active", false, "production"], "cancelled");
  const issue = monthly({ billing_issues_detected_at: ASOF });
  equal([issue.p_status, issue.p_will_renew], ["billing_issue", false], "billing issue");
});

Deno.test("a REST customer with lifetime, a promotion, or nothing", () => {
  const lifetime = snapshotArgs(ANN, {
    request_date: ASOF,
    subscriber: {
      entitlements: { plus: { expires_date: null, product_identifier: "keyholder.lifetime.a" } },
      non_subscriptions: { "keyholder.lifetime.a": [{ store: "app_store", is_sandbox: false }] },
    },
  });
  equal([lifetime.p_status, lifetime.p_source, lifetime.p_expires_at, lifetime.p_will_renew], ["active", "lifetime", null, false], "lifetime");

  const promo = snapshotArgs(ANN, {
    request_date: ASOF,
    subscriber: {
      entitlements: { plus: { expires_date: "2027-01-01T00:00:00Z", product_identifier: "rc_promo_plus_monthly" } },
      subscriptions: { rc_promo_plus_monthly: { period_type: "normal", store: "promotional", is_sandbox: false } },
    },
  });
  equal([promo.p_status, promo.p_source, promo.p_will_renew], ["active", "promotional", false], "promotional");

  const none = snapshotArgs(ANN, { request_date: ASOF, subscriber: { entitlements: {} } });
  equal([none.p_status, none.p_source, none.p_product_id], ["none", null, null], "nothing");
});

Deno.test("a REST customer whose plan ran out, or was refunded", () => {
  const ended = snapshotArgs(ANN, {
    request_date: ASOF,
    subscriber: {
      entitlements: { plus: { expires_date: "2026-11-01T12:00:00Z", product_identifier: "keyholder.plus.monthly.a" } },
      subscriptions: { "keyholder.plus.monthly.a": { period_type: "normal", store: "app_store" } },
    },
  });
  equal([ended.p_status, ended.p_will_renew], ["expired", false], "expired");
  const refunded = snapshotArgs(ANN, {
    request_date: ASOF,
    subscriber: {
      entitlements: { plus: { expires_date: "2026-11-20T12:00:00Z", product_identifier: "keyholder.plus.monthly.a" } },
      subscriptions: { "keyholder.plus.monthly.a": { store: "app_store", refunded_at: "2026-11-20T12:00:00Z" } },
    },
  });
  equal(refunded.p_status, "refunded", "refunded");
});

Deno.test("a renewal that is a little late still counts, unless something says it stopped", () => {
  const at = (expires: string, fields: Record<string, string> = {}) => {
    const s = snapshotArgs(ANN, {
      request_date: ASOF,
      subscriber: {
        entitlements: { plus: { expires_date: expires, product_identifier: "keyholder.plus.monthly.a" } },
        subscriptions: {
          "keyholder.plus.monthly.a": {
            expires_date: expires, period_type: "normal", store: "app_store", is_sandbox: false, ...fields,
          },
        },
      },
    });
    return [s.p_status, s.p_will_renew];
  };
  const late = "2026-12-01T11:58:00Z";
  equal(at(late), ["active", true], "two minutes late");
  equal(at("2026-12-01T08:59:00Z"), ["expired", false], "more than three hours");
  equal(at(late, { unsubscribe_detected_at: ASOF }), ["expired", false], "cancelled");
  equal(at(late, { billing_issues_detected_at: ASOF }), ["expired", false], "payment problem");
  equal(at(late, { refunded_at: late }), ["refunded", false], "refunded");
});

Deno.test("a real purchase wins over a free test one", () => {
  const testLifetime = { "keyholder.lifetime.a": [{ store: "app_store", is_sandbox: true }] };
  const plus = { plus: { expires_date: null, product_identifier: "keyholder.lifetime.a" } };
  const both = snapshotArgs(ANN, {
    request_date: ASOF,
    subscriber: {
      entitlements: plus,
      non_subscriptions: testLifetime,
      subscriptions: {
        "keyholder.plus.monthly.a": {
          expires_date: "2026-12-20T12:00:00Z", period_type: "normal", store: "app_store", is_sandbox: false,
        },
      },
    },
  });
  equal([both.p_product_id, both.p_source, both.p_environment, both.p_expires_at],
    ["keyholder.plus.monthly.a", "subscription", "production", "2026-12-20T12:00:00.000Z"], "the paid month");
  const only = snapshotArgs(ANN, { request_date: ASOF, subscriber: { entitlements: plus, non_subscriptions: testLifetime } });
  equal([only.p_product_id, only.p_source, only.p_environment], ["keyholder.lifetime.a", "lifetime", "sandbox"], "only a test one");
});

Deno.test("the webhook secret, with or without Bearer, and nothing else", async () => {
  equal(await authorized("s3cret-value", "s3cret-value"), true, "bare");
  equal(await authorized("Bearer s3cret-value", "s3cret-value"), true, "bearer");
  equal(await authorized("bearer s3cret-value", "Bearer s3cret-value"), false, "header lacks the configured prefix's case");
  equal(await authorized("Bearer s3cret-value", "Bearer s3cret-value"), true, "secret stored with its prefix");
  equal(await authorized("s3cret-valuE", "s3cret-value"), false, "one letter off");
  equal(await authorized("s3cret", "s3cret-value"), false, "a prefix of it");
  equal(await authorized(null, "s3cret-value"), false, "no header");
  equal(await authorized("", "s3cret-value"), false, "empty header");
  equal(await authorized("anything", undefined), false, "no secret set");
  equal(await authorized("anything", ""), false, "empty secret");
});
