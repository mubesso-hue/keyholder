// deno test supabase/functions/_shared/sync_test.ts
//
// The RevenueCat REST calls, against a fake fetch.

import { deleteSubscriber, fetchSubscriber } from "./sync.ts";

const ANN = "7d1c3f0e-2b4a-4c55-9e1f-0a1b2c3d4e5f";

function equal(a: unknown, b: unknown, what: string) {
  if (JSON.stringify(a) !== JSON.stringify(b)) {
    throw new Error(`${what}\n  got:  ${JSON.stringify(a)}\n  want: ${JSON.stringify(b)}`);
  }
}

function fake(status: number, body: unknown = {}) {
  const calls: Array<{ url: string; method: string; auth: string | null }> = [];
  const fetcher = ((input: string | URL | Request, init?: RequestInit) => {
    const headers = new Headers(init?.headers);
    calls.push({ url: String(input), method: init?.method ?? "GET", auth: headers.get("authorization") });
    return Promise.resolve(new Response(JSON.stringify(body), { status }));
  }) as typeof fetch;
  return { calls, fetcher };
}

async function rejects(p: Promise<unknown>, what: string) {
  try {
    await p;
  } catch {
    return;
  }
  throw new Error(`${what}: expected an error`);
}

Deno.test("deleteSubscriber deletes the customer with the secret key", async () => {
  const f = fake(200, { app_user_id: ANN });
  equal(await deleteSubscriber(ANN, "sk_test", f.fetcher), true, "deleted");
  equal(f.calls, [{ url: `https://api.revenuecat.com/v1/subscribers/${ANN}`, method: "DELETE", auth: "Bearer sk_test" }], "call");
});

Deno.test("deleteSubscriber: a customer RevenueCat never had is fine", async () => {
  equal(await deleteSubscriber(ANN, "sk_test", fake(404).fetcher), true, "404");
});

Deno.test("deleteSubscriber: other answers are errors", async () => {
  await rejects(deleteSubscriber(ANN, "sk_test", fake(401).fetcher), "401");
  await rejects(deleteSubscriber(ANN, "sk_test", fake(500).fetcher), "500");
});

Deno.test("fetchSubscriber reads with GET", async () => {
  const f = fake(200, { subscriber: { entitlements: {} } });
  equal(await fetchSubscriber(ANN, "sk_test", f.fetcher), { subscriber: { entitlements: {} } }, "body");
  equal(f.calls[0].method, "GET", "method");
  await rejects(fetchSubscriber(ANN, "sk_test", fake(500).fetcher), "500");
});
