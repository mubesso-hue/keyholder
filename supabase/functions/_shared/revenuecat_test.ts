// Run with: node --test supabase/functions/_shared/revenuecat_test.ts  (Node 22.18+)
import { test } from "node:test";
import assert from "node:assert/strict";
import { authorized, eventArgs, firstUserId, snapshotArgs } from "./revenuecat.ts";

const USER = "11111111-1111-1111-1111-111111111111";
const OTHER = "22222222-2222-2222-2222-222222222222";
const T = Date.UTC(2026, 11, 1, 12, 0, 0);

const event = (over: Record<string, unknown> = {}) => ({
  api_version: "1.0",
  event: {
    id: "evt-1", type: "INITIAL_PURCHASE", app_user_id: USER, original_app_user_id: USER, aliases: [USER],
    product_id: "keyholder.plus.annual.a", entitlement_ids: ["plus"], period_type: "TRIAL",
    event_timestamp_ms: T, expiration_at_ms: T + 7 * 86400e3, environment: "SANDBOX",
    original_transaction_id: "1000000", subscriber_attributes: { $email: { value: "someone@example.com" } },
    ...over,
  },
});

test("a trial start maps to the SQL arguments", () => {
  const a = eventArgs(event(), "plus")!;
  assert.equal(a.p_event_id, "evt-1");
  assert.equal(a.p_type, "INITIAL_PURCHASE");
  assert.equal(a.p_user_id, USER);
  assert.equal(a.p_period_type, "TRIAL");
  assert.equal(a.p_event_at, new Date(T).toISOString());
  assert.equal(a.p_expires_at, new Date(T + 7 * 86400e3).toISOString());
  assert.equal(a.p_environment, "SANDBOX");
  assert.equal(a.p_transferred_from, null);
});

test("subscriber attributes are not stored", () => {
  assert.equal("subscriber_attributes" in eventArgs(event(), "plus")!.p_payload, false);
});

test("anonymous ids are never a user; a real id among the aliases is", () => {
  assert.equal(eventArgs(event({ app_user_id: "$RCAnonymousID:abc", original_app_user_id: "$RCAnonymousID:abc", aliases: [] }), "plus")!.p_user_id, null);
  assert.equal(eventArgs(event({ app_user_id: "$RCAnonymousID:abc", aliases: ["$RCAnonymousID:abc", USER.toUpperCase()] }), "plus")!.p_user_id, USER);
  assert.equal(firstUserId(null, undefined, 7, ["x"]), null);
});

test("a billing issue uses the grace period end", () => {
  const a = eventArgs(event({ type: "BILLING_ISSUE", grace_period_expiration_at_ms: T + 3 * 86400e3, expiration_at_ms: T }), "plus")!;
  assert.equal(a.p_expires_at, new Date(T + 3 * 86400e3).toISOString());
  const b = eventArgs(event({ type: "BILLING_ISSUE", grace_period_expiration_at_ms: null, expiration_at_ms: T }), "plus")!;
  assert.equal(b.p_expires_at, new Date(T).toISOString());
});

test("a transfer names both users", () => {
  const a = eventArgs({ event: { id: "evt-2", type: "TRANSFER", event_timestamp_ms: T, transferred_from: [OTHER], transferred_to: ["$RCAnonymousID:x", USER] } }, "plus")!;
  assert.equal(a.p_user_id, USER);
  assert.equal(a.p_transferred_from, OTHER);
});

test("another entitlement's events are recorded under a type the database ignores", () => {
  assert.equal(eventArgs(event({ entitlement_ids: ["something_else"] }), "plus")!.p_type, "OTHER_ENTITLEMENT:INITIAL_PURCHASE");
  assert.equal(eventArgs(event({ entitlement_ids: null, type: "NON_RENEWING_PURCHASE" }), "plus")!.p_type, "NON_RENEWING_PURCHASE");
});

test("bodies that are not events are rejected", () => {
  assert.equal(eventArgs({}, "plus"), null);
  assert.equal(eventArgs(null, "plus"), null);
  assert.equal(eventArgs({ event: { id: "x", type: "RENEWAL" } }, "plus"), null);
});

test("the secret must match, bare or as a Bearer token", () => {
  assert.equal(authorized("s3cret", "s3cret"), true);
  assert.equal(authorized("Bearer s3cret", "s3cret"), true);
  assert.equal(authorized("s3cre", "s3cret"), false);
  assert.equal(authorized("s3cret!", "s3cret"), false);
  assert.equal(authorized(null, "s3cret"), false);
  assert.equal(authorized("", ""), false);
  assert.equal(authorized("anything", ""), false);
});

const subscriber = (entitlement: unknown, subscriptions = {}, non_subscriptions = {}) => ({
  request_date: new Date(T).toISOString(),
  subscriber: { entitlements: entitlement ? { plus: entitlement } : {}, subscriptions, non_subscriptions },
});
const day = (n: number) => new Date(T + n * 86400e3).toISOString();

test("snapshot: nothing bought", () => {
  const s = snapshotArgs(USER, subscriber(null), "plus");
  assert.equal(s.p_status, "none");
  assert.equal(s.p_as_of, new Date(T).toISOString());
});

test("snapshot: trial, then cancelled trial", () => {
  const ent = { expires_date: day(7), product_identifier: "annual" };
  const s = snapshotArgs(USER, subscriber(ent, { annual: { period_type: "trial", is_sandbox: true } }), "plus");
  assert.deepEqual([s.p_status, s.p_will_renew, s.p_environment, s.p_expires_at], ["trialing", true, "SANDBOX", day(7)]);
  const c = snapshotArgs(USER, subscriber(ent, { annual: { period_type: "trial", unsubscribe_detected_at: day(1) } }), "plus");
  assert.deepEqual([c.p_status, c.p_will_renew], ["trialing", false]);
});

test("snapshot: active, expired, billing issue in grace", () => {
  const sub = { annual: { period_type: "normal", is_sandbox: false } };
  assert.equal(snapshotArgs(USER, subscriber({ expires_date: day(30), product_identifier: "annual" }, sub), "plus").p_status, "active");
  const gone = snapshotArgs(USER, subscriber({ expires_date: day(-1), product_identifier: "annual" }, sub), "plus");
  assert.deepEqual([gone.p_status, gone.p_will_renew, gone.p_environment], ["expired", false, "PRODUCTION"]);
  const grace = snapshotArgs(USER, subscriber(
    { expires_date: day(-1), grace_period_expires_date: day(2), product_identifier: "annual" },
    { annual: { period_type: "normal", billing_issues_detected_at: day(-1) } }), "plus");
  assert.deepEqual([grace.p_status, grace.p_expires_at], ["billing_issue", day(2)]);
});

test("snapshot: lifetime has no end", () => {
  const s = snapshotArgs(USER, subscriber({ expires_date: null, product_identifier: "life" }, {}, { life: [{ is_sandbox: true }] }), "plus");
  assert.deepEqual([s.p_status, s.p_expires_at, s.p_will_renew, s.p_environment], ["lifetime", null, null, "SANDBOX"]);
});
