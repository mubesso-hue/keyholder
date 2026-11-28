// deno test supabase/functions/_shared/apple_test.ts
//
// Builds a three-certificate chain the way Apple's is shaped (root →
// intermediate → leaf, ES256) and checks that verifyAppleJWS accepts exactly
// what it should.

import * as x509 from "npm:@peculiar/x509@1.12.3";
import { APPLE_ROOT_G3_SHA256, subscriptionRow, verifyAppleJWS } from "./apple.ts";

const alg = { name: "ECDSA", namedCurve: "P-256", hash: "SHA-256" } as const;

function b64url(bytes: Uint8Array | ArrayBuffer): string {
  const u = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  return btoa(String.fromCharCode(...u)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function makeChain(notAfter = new Date(Date.now() + 86_400_000)) {
  const keys = async () => await crypto.subtle.generateKey(alg, true, ["sign", "verify"]) as CryptoKeyPair;
  const [rootKeys, midKeys, leafKeys] = [await keys(), await keys(), await keys()];
  const notBefore = new Date(Date.now() - 86_400_000);
  const root = await x509.X509CertificateGenerator.createSelfSigned({
    serialNumber: "01", name: "CN=Test Root", notBefore, notAfter, signingAlgorithm: alg, keys: rootKeys,
  });
  const mid = await x509.X509CertificateGenerator.create({
    serialNumber: "02", subject: "CN=Test Intermediate", issuer: root.subject, notBefore, notAfter,
    signingAlgorithm: alg, publicKey: midKeys.publicKey, signingKey: rootKeys.privateKey,
  });
  const leaf = await x509.X509CertificateGenerator.create({
    serialNumber: "03", subject: "CN=Test Leaf", issuer: mid.subject, notBefore, notAfter,
    signingAlgorithm: alg, publicKey: leafKeys.publicKey, signingKey: midKeys.privateKey,
  });
  const fingerprint = [...new Uint8Array(await crypto.subtle.digest("SHA-256", root.rawData))]
    .map((b) => b.toString(16).padStart(2, "0")).join("");
  return { root, mid, leaf, leafKeys, fingerprint };
}

async function sign(payload: unknown, chain: x509.X509Certificate[], key: CryptoKey): Promise<string> {
  const header = { alg: "ES256", x5c: chain.map((c) => c.toString("base64")) };
  const enc = new TextEncoder();
  const head = b64url(enc.encode(JSON.stringify(header)));
  const body = b64url(enc.encode(JSON.stringify(payload)));
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, enc.encode(head + "." + body));
  return `${head}.${body}.${b64url(sig)}`;
}

async function rejects(run: () => Promise<unknown>, containing: string) {
  try {
    await run();
  } catch (e) {
    if (!(e instanceof Error) || !e.message.includes(containing)) throw new Error(`wrong error: ${e}`);
    return;
  }
  throw new Error(`expected a refusal containing "${containing}"`);
}

function equal(a: unknown, b: unknown, what: string) {
  if (a !== b) throw new Error(`${what}: ${a} is not ${b}`);
}

Deno.test("a properly signed payload is accepted", async () => {
  const c = await makeChain();
  const jws = await sign({ productId: "p" }, [c.leaf, c.mid, c.root], c.leafKeys.privateKey);
  const out = await verifyAppleJWS<{ productId: string }>(jws, { rootFingerprint: c.fingerprint, skipMarkers: true });
  equal(out.productId, "p", "payload");
});

Deno.test("the same chain is refused against Apple's real root", async () => {
  const c = await makeChain();
  const jws = await sign({}, [c.leaf, c.mid, c.root], c.leafKeys.privateKey);
  equal(APPLE_ROOT_G3_SHA256.length, 64, "pinned fingerprint length");
  await rejects(() => verifyAppleJWS(jws, { skipMarkers: true }), "Apple's root");
});

Deno.test("a chain without Apple's marker extensions is refused", async () => {
  const c = await makeChain();
  const jws = await sign({}, [c.leaf, c.mid, c.root], c.leafKeys.privateKey);
  await rejects(() => verifyAppleJWS(jws, { rootFingerprint: c.fingerprint }), "WWDR");
});

Deno.test("a changed payload is refused", async () => {
  const c = await makeChain();
  const jws = await sign({ productId: "p" }, [c.leaf, c.mid, c.root], c.leafKeys.privateKey);
  const parts = jws.split(".");
  parts[1] = b64url(new TextEncoder().encode(JSON.stringify({ productId: "other" })));
  await rejects(() => verifyAppleJWS(parts.join("."), { rootFingerprint: c.fingerprint, skipMarkers: true }), "signature");
});

Deno.test("a leaf from someone else's chain is refused", async () => {
  const c = await makeChain();
  const other = await makeChain();
  const jws = await sign({}, [other.leaf, c.mid, c.root], other.leafKeys.privateKey);
  await rejects(() => verifyAppleJWS(jws, { rootFingerprint: c.fingerprint, skipMarkers: true }), "chain does not verify");
});

Deno.test("an expired chain is refused", async () => {
  const c = await makeChain(new Date(Date.now() - 1000));
  const jws = await sign({}, [c.leaf, c.mid, c.root], c.leafKeys.privateKey);
  await rejects(() => verifyAppleJWS(jws, { rootFingerprint: c.fingerprint, skipMarkers: true }), "chain does not verify");
});

Deno.test("unsigned and odd inputs are refused", async () => {
  await rejects(() => verifyAppleJWS("abc"), "not a JWS");
  const head = b64url(new TextEncoder().encode(JSON.stringify({ alg: "none" })));
  await rejects(() => verifyAppleJWS(`${head}.e30.`), "algorithm");
});

Deno.test("transactions become the right subscription state", () => {
  const now = 1_000_000;
  const user = "a4444444-4444-4444-4444-444444444444";
  const base = { productId: "p", originalTransactionId: "t", appAccountToken: user.toUpperCase() };
  equal(subscriptionRow({ ...base, expiresDate: now + 5, offerDiscountType: "FREE_TRIAL" }, null, now).p_status, "trial", "free week");
  equal(subscriptionRow({ ...base, expiresDate: now + 5 }, null, now).p_status, "active", "paid");
  equal(subscriptionRow({ ...base, expiresDate: now - 5 }, null, now).p_status, "expired", "lapsed");
  equal(subscriptionRow({ ...base, expiresDate: now + 5, revocationDate: now }, null, now).p_status, "revoked", "refunded");
  const grace = subscriptionRow({ ...base, expiresDate: now - 5 }, { gracePeriodExpiresDate: now + 50, autoRenewStatus: 1 }, now);
  equal(grace.p_status, "grace", "billing retry");
  equal(grace.p_user, user, "account token is lowercased");
  equal(subscriptionRow({ ...base, appAccountToken: "nonsense", expiresDate: now + 5 }, null, now).p_user, null, "bad token");
  equal(subscriptionRow({ ...base, expiresDate: now + 5 }, { autoRenewStatus: 0 }, now).p_auto_renew, false, "cancelled");
});
