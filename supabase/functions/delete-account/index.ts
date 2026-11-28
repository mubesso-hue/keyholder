// delete-account: deletes the signed-in account and everything stored for it.
//
// POST {}   (user JWT required)
//
// Order matters:
//   1. prepare_account_deletion refuses while the person is locked, and
//      releases and tells the people whose key they hold.
//   2. The Sign in with Apple token is revoked, if one was stored.
//   3. The auth user is deleted; every table hangs off it and goes with it.
// An App Store subscription is not ours to cancel: the app points the person
// to Apple's subscription page before calling this.

import { createClient } from "npm:@supabase/supabase-js@2";
import { json } from "../_shared/apple.ts";
import { revokeToken } from "../_shared/siwa.ts";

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
  const userId = auth.user.id;

  const { error: prepareError } = await supabase.rpc("prepare_account_deletion", { p_user: userId });
  if (prepareError) {
    if (prepareError.message.includes("while locked")) {
      return json({ error: "cannot delete your account while locked" }, 409);
    }
    console.error("prepare_account_deletion failed:", prepareError.message);
    return json({ error: "could not delete the account" }, 500);
  }

  const { data: apple } = await supabase.from("apple_tokens").select("refresh_token").eq("user_id", userId).maybeSingle();
  if (apple?.refresh_token) {
    try {
      await revokeToken(apple.refresh_token);
    } catch (e) {
      // Deletion goes ahead: the person can also remove the app under
      // Settings → Apple Account → Sign in with Apple.
      console.error("apple revoke failed:", e instanceof Error ? e.message : String(e));
    }
  }

  const { error: deleteError } = await supabase.auth.admin.deleteUser(userId);
  if (deleteError) {
    console.error("deleteUser failed:", deleteError.message);
    return json({ error: "could not delete the account" }, 500);
  }
  return json({ ok: true });
});
