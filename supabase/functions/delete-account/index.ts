// delete-account: deletes the signed-in account and everything stored for it.
//
// POST {}   (user JWT required)
// POST { due: { user_id } }   (from the database, migration 0019)
//
// The second form is cron_tick's: someone asked to delete their account while
// locked, and their lock is now over. It carries x-webhook-secret when
// PUSH_WEBHOOK_SECRET is set (the same secret send-push checks), and it only
// works for an account that asked to be deleted and is no longer locked, so
// at worst a caller does a little early what cron would do anyway.
//
// Order matters:
//   1. prepare_account_deletion refuses while the person is locked, and
//      releases and tells the people whose key they hold.
//   2. The Sign in with Apple token is revoked, if one was stored.
//   3. The auth user is deleted; every table hangs off it and goes with it.
// An App Store subscription is not ours to cancel: the app points the person
// to Apple's subscription page before calling this.

import { createClient } from "npm:@supabase/supabase-js@2";
import { revokeToken } from "../_shared/siwa.ts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

function extractDue(payload: unknown): string | null {
  if (!payload || typeof payload !== "object") return null;
  const due = (payload as Record<string, unknown>).due;
  if (!due || typeof due !== "object") return null;
  const id = (due as Record<string, unknown>).user_id;
  return typeof id === "string" && /^[0-9a-f-]{36}$/i.test(id) ? id : null;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );
  let payload: unknown = null;
  try {
    payload = await req.json();
  } catch { /* an empty body is fine */ }
  const dueId = extractDue(payload);

  let userId: string;
  if (dueId !== null) {
    const expected = Deno.env.get("PUSH_WEBHOOK_SECRET");
    if (expected && req.headers.get("x-webhook-secret") !== expected) {
      return json({ error: "unauthorized" }, 401);
    }
    const { data: p, error } = await supabase
      .from("profiles").select("id, deletion_requested_at").eq("id", dueId).maybeSingle();
    if (error) return json({ error: "could not check the account" }, 500);
    if (!p) return json({ skipped: "already gone" });
    if (!p.deletion_requested_at) return json({ skipped: "not asked for" }, 409);
    userId = p.id as string;
  } else {
    const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: auth, error: authError } = await supabase.auth.getUser(token);
    if (authError || !auth.user) return json({ error: "unauthorized" }, 401);
    userId = auth.user.id;
  }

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
