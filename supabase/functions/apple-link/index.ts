// apple-link: called once after Sign in with Apple, with the one-time
// authorization code. Stores the refresh token Apple gives for it, so that
// delete-account can revoke it later. Does nothing until the Sign in with
// Apple key is set (see _shared/siwa.ts).
//
// POST { authorizationCode: string }   (user JWT required)

import { createClient } from "npm:@supabase/supabase-js@2";
import { json } from "../_shared/apple.ts";
import { exchangeCode, siwaConfigured } from "../_shared/siwa.ts";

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

  if (!siwaConfigured()) return json({ ok: true, stored: false });

  let body: { authorizationCode?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "invalid json" }, 400);
  }
  if (typeof body.authorizationCode !== "string" || body.authorizationCode.length > 2048) {
    return json({ error: "authorizationCode required" }, 400);
  }

  const refreshToken = await exchangeCode(body.authorizationCode);
  if (!refreshToken) return json({ ok: true, stored: false });

  const { error } = await supabase.from("apple_tokens").upsert({
    user_id: auth.user.id,
    refresh_token: refreshToken,
    updated_at: new Date().toISOString(),
  });
  if (error) {
    console.error("storing apple token failed:", error.message);
    return json({ ok: true, stored: false });
  }
  return json({ ok: true, stored: true });
});
