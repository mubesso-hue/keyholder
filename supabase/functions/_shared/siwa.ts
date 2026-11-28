// Sign in with Apple, server side: only what account deletion needs.
//
// Apple asks apps to revoke a person's Sign in with Apple token when they
// delete their account. That takes a refresh token, which Apple hands out in
// exchange for the one-time code the app receives at sign-in.
//
// Function secrets (optional; without them these calls do nothing):
//   APPLE_TEAM_ID            developer team id   (falls back to APNS_TEAM_ID)
//   APPLE_SIWA_KEY_ID        id of a .p8 key with "Sign in with Apple" enabled
//   APPLE_SIWA_PRIVATE_KEY   contents of that .p8
//   APP_BUNDLE_ID            the app's bundle id (falls back to APNS_BUNDLE_ID)

import { importPKCS8, SignJWT } from "npm:jose@5";

function settings() {
  const teamId = Deno.env.get("APPLE_TEAM_ID") ?? Deno.env.get("APNS_TEAM_ID");
  const keyId = Deno.env.get("APPLE_SIWA_KEY_ID");
  const pem = Deno.env.get("APPLE_SIWA_PRIVATE_KEY");
  const clientId = Deno.env.get("APP_BUNDLE_ID") ?? Deno.env.get("APNS_BUNDLE_ID");
  if (!teamId || !keyId || !pem || !clientId) return null;
  return { teamId, keyId, pem: pem.replace(/\\n/g, "\n"), clientId };
}

export function siwaConfigured(): boolean {
  return settings() !== null;
}

async function clientSecret(): Promise<{ clientId: string; secret: string } | null> {
  const s = settings();
  if (!s) return null;
  const now = Math.floor(Date.now() / 1000);
  const key = await importPKCS8(s.pem, "ES256");
  const secret = await new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: s.keyId })
    .setIssuer(s.teamId)
    .setSubject(s.clientId)
    .setAudience("https://appleid.apple.com")
    .setIssuedAt(now)
    .setExpirationTime(now + 300)
    .sign(key);
  return { clientId: s.clientId, secret };
}

/** Exchanges the sign-in code for a refresh token. Null if not configured or refused. */
export async function exchangeCode(code: string): Promise<string | null> {
  const c = await clientSecret();
  if (!c) return null;
  const res = await fetch("https://appleid.apple.com/auth/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: c.clientId,
      client_secret: c.secret,
      code,
      grant_type: "authorization_code",
    }),
  });
  if (!res.ok) {
    console.error("apple token exchange refused:", res.status);
    return null;
  }
  const data = await res.json() as { refresh_token?: string };
  return data.refresh_token ?? null;
}

/** Revokes a refresh token. True when Apple accepted it. */
export async function revokeToken(refreshToken: string): Promise<boolean> {
  const c = await clientSecret();
  if (!c) return false;
  const res = await fetch("https://appleid.apple.com/auth/revoke", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: c.clientId,
      client_secret: c.secret,
      token: refreshToken,
      token_type_hint: "refresh_token",
    }),
  });
  if (!res.ok) console.error("apple token revoke refused:", res.status);
  return res.ok;
}
