// send-push: delivers rows from the `notifications` outbox to APNs.
//
// Triggered by a pg_net call from the database (see migrations/0002_push_webhook.sql)
// with body { record: { id } }. The function never trusts the payload beyond the id:
// it loads the row with the service role and only sends rows that are still unsent.
// So the worst an outsider can do is deliver a notification that was going to be
// delivered anyway. Once app_settings.push_webhook_secret is set (migration 0015),
// the database sends it as `x-webhook-secret` and every other caller is refused.
// The function reads the same row, so the value lives in one place and is never
// copied by hand; PUSH_WEBHOOK_SECRET, when set, is used instead of the row.
//
// Required function secrets:
//   APNS_TEAM_ID        Apple developer team id
//   APNS_KEY_ID         id of the .p8 APNs auth key
//   APNS_PRIVATE_KEY    contents of the .p8 file (PEM, newlines allowed)
//   APNS_BUNDLE_ID      the app's bundle id (apns-topic)
//   APNS_ENV            "sandbox" for development builds, "production" for TestFlight/App Store
// Optional:
//   PUSH_WEBHOOK_SECRET overrides app_settings.push_webhook_secret
//
// A second kind of call, { probe: { device_id } }, comes from cron_tick for a
// locked phone that has been quiet (migration 0017): a silent push whose only
// purpose is Apple's answer. 410 Unregistered means Keyholder was deleted from
// that phone; any push that gets that answer is reported to device_gone.
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are injected automatically.
//
// Notifications are written in English. Each device row carries the language
// its app shows (devices.lang, migration 0020); a French device gets the
// French from _shared/push_i18n.ts.

import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import { importPKCS8, SignJWT } from "npm:jose@5";
import { localizePush, type PushLang, pushLang } from "../_shared/push_i18n.ts";

type NotificationRow = {
  id: number;
  user_id: string;
  title: string;
  body: string;
  category: string;
  data: Record<string, unknown>;
  sent_at: string | null;
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

// The secret the database sends as x-webhook-secret: PUSH_WEBHOOK_SECRET if
// set, else app_settings.push_webhook_secret, re-read at most once a minute.
// Null while neither is set (every caller is accepted). A failed read throws,
// so the caller is refused rather than let through.
let cachedSecret: { value: string | null; at: number } | null = null;

async function webhookSecret(supabase: SupabaseClient): Promise<string | null> {
  const fromEnv = Deno.env.get("PUSH_WEBHOOK_SECRET");
  if (fromEnv) return fromEnv;
  if (cachedSecret && Date.now() - cachedSecret.at < 60_000) return cachedSecret.value;
  const { data, error } = await supabase
    .from("app_settings").select("value").eq("key", "push_webhook_secret").maybeSingle();
  if (error) throw new Error(`app_settings: ${error.message}`);
  const value = typeof data?.value === "string" && data.value !== "" ? data.value : null;
  cachedSecret = { value, at: Date.now() };
  return value;
}

function sameSecret(given: string | null, expected: string): boolean {
  if (given === null || given.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < expected.length; i++) diff |= given.charCodeAt(i) ^ expected.charCodeAt(i);
  return diff === 0;
}

// APNs tokens are valid for up to an hour; reuse one for 50 minutes.
let cachedJwt: { token: string; issuedAt: number } | null = null;

async function apnsJwt(): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedJwt && now - cachedJwt.issuedAt < 50 * 60) return cachedJwt.token;

  const pem = (Deno.env.get("APNS_PRIVATE_KEY") ?? "").replace(/\\n/g, "\n");
  const key = await importPKCS8(pem, "ES256");
  const token = await new SignJWT({ iss: Deno.env.get("APNS_TEAM_ID")! })
    .setProtectedHeader({ alg: "ES256", kid: Deno.env.get("APNS_KEY_ID")! })
    .setIssuedAt(now)
    .sign(key);
  cachedJwt = { token, issuedAt: now };
  return token;
}

function apnsConfigured(): boolean {
  return ["APNS_TEAM_ID", "APNS_KEY_ID", "APNS_PRIVATE_KEY", "APNS_BUNDLE_ID"].every((k) => !!Deno.env.get(k));
}

const PRODUCTION = "https://api.push.apple.com";
const SANDBOX = "https://api.sandbox.push.apple.com";

// APNS_ENV picks which server to try first. Development builds (installed
// from Xcode) only accept sandbox; TestFlight and App Store builds only accept
// production. A token sent to the wrong one comes back BadDeviceToken, so we
// retry on the other server. Both kinds of build get pushes from one backend.
function apnsHosts(): [string, string] {
  return Deno.env.get("APNS_ENV") === "production" ? [PRODUCTION, SANDBOX] : [SANDBOX, PRODUCTION];
}

function apnsHost(): string {
  return apnsHosts()[0];
}

// Categories whose target device must act (drop or restore shields), so the
// push also wakes the app in the background.
const WAKES_APP = new Set(["UNLOCK_DECIDED", "BLOCK_ENDED", "KEY_ENDED", "APP_CHANGE_DECIDED", "ALLOWANCE_CHANGED", "CREDIT_GIVEN",
  // Keyholder Plus ended or came back during a lock (0023): the end of the wait is scheduled or cancelled on the phone.
  "PLUS_ENDED", "PLUS_RENEWED",
  // Someone new holds the key (0028): their name is on the shield of a blocked app.
  "KEY_SWITCHED"]);

// About time given or refused: the phone's notification helper runs first, even
// when Keyholder was swiped away, and notes it for the page over a locked app.
const HEARD_FIRST = new Set(["CREDIT_GIVEN", "UNLOCK_DECIDED"]);

type SendResult = { ok: boolean; status: number; reason?: string; host?: string };
type PushKind = "alert" | "background";

// Apple keeps a push for a phone that is off or offline until it comes back,
// up to this long. (0 meant: deliver now or never.)
const KEEP_SECONDS = 24 * 60 * 60;

async function postToApns(host: string, token: string, body: string, kind: PushKind = "alert"): Promise<SendResult> {
  const res = await fetch(`${host}/3/device/${token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${await apnsJwt()}`,
      "apns-topic": Deno.env.get("APNS_BUNDLE_ID")!,
      "apns-push-type": kind,
      // Background pushes must go at priority 5.
      "apns-priority": kind === "alert" ? "10" : "5",
      "apns-expiration": String(Math.floor(Date.now() / 1000) + KEEP_SECONDS),
      "content-type": "application/json",
    },
    body,
  });
  if (res.ok) return { ok: true, status: res.status, host };
  let reason: string | undefined;
  try {
    reason = (await res.json())?.reason;
  } catch { /* no body */ }
  return { ok: false, status: res.status, reason, host };
}

async function sendToDevice(token: string, n: NotificationRow, lang: PushLang): Promise<SendResult> {
  const aps: Record<string, unknown> = {
    alert: localizePush({ title: n.title, body: n.body }, lang),
    sound: "default",
    category: n.category,
    "thread-id": n.category,
  };
  if (WAKES_APP.has(n.category)) aps["content-available"] = 1;
  if (HEARD_FIRST.has(n.category)) aps["mutable-content"] = 1;
  const body = JSON.stringify({ aps, category: n.category, data: n.data ?? {}, notification_id: n.id });

  return await sendWithFallback(token, body, "alert");
}

async function sendWithFallback(token: string, body: string, kind: PushKind): Promise<SendResult> {
  const [first, second] = apnsHosts();
  const r = await postToApns(first, token, body, kind);
  if (r.ok || r.reason !== "BadDeviceToken") return r;
  return await postToApns(second, token, body, kind);
}

// Apple says the app is no longer on that phone.
function appRemoved(r: SendResult): boolean {
  return !r.ok && (r.status === 410 || r.reason === "Unregistered");
}

// A token neither server accepts: forget it, but it says nothing about the app.
function tokenUnusable(r: SendResult): boolean {
  return !r.ok && r.reason === "BadDeviceToken";
}

// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, "public", any>;

async function handleDeadToken(supabase: Admin, deviceId: string, r: SendResult) {
  if (appRemoved(r)) {
    const { error } = await supabase.rpc("device_gone", { p_device_id: deviceId });
    if (error) console.error("device_gone failed:", error.message);
  } else if (tokenUnusable(r)) {
    await supabase.from("devices").update({ apns_token: null }).eq("id", deviceId);
  }
}

function extractProbe(payload: unknown): string | null {
  if (!payload || typeof payload !== "object") return null;
  const probe = (payload as Record<string, unknown>).probe;
  if (!probe || typeof probe !== "object") return null;
  const id = (probe as Record<string, unknown>).device_id;
  return typeof id === "string" && /^[0-9a-f-]{36}$/i.test(id) ? id : null;
}

function extractId(payload: unknown): number | null {
  if (!payload || typeof payload !== "object") return null;
  const p = payload as Record<string, unknown>;
  const record = p.record && typeof p.record === "object" ? (p.record as Record<string, unknown>) : null;
  const raw = record?.id ?? p.id;
  const id = typeof raw === "number" ? raw : typeof raw === "string" ? Number(raw) : NaN;
  return Number.isFinite(id) ? id : null;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );

  let expected: string | null;
  try {
    expected = await webhookSecret(supabase);
  } catch (e) {
    console.error("could not read the webhook secret:", e instanceof Error ? e.message : String(e));
    return json({ error: "unavailable" }, 503);
  }
  if (expected && !sameSecret(req.headers.get("x-webhook-secret"), expected)) {
    return json({ error: "unauthorized" }, 401);
  }

  let payload: unknown;
  try {
    payload = await req.json();
  } catch {
    return json({ error: "invalid json" }, 400);
  }

  // Health check: { "check": "apns" } says whether push is set up and the key
  // signs a token. It reports a yes or no only: which secrets exist and why
  // signing failed are for the function logs, not for whoever asks.
  if (payload && typeof payload === "object" && (payload as Record<string, unknown>).check === "apns") {
    let ok = false;
    if (apnsConfigured()) {
      try {
        cachedJwt = null;
        await apnsJwt();
        ok = true;
      } catch (e) {
        console.error("apns key does not sign:", e instanceof Error ? e.message : String(e));
      }
    } else {
      console.error("apns secrets missing");
    }
    return json({ ok });
  }

  // Silent probe of one device: only Apple's answer matters.
  const probeId = extractProbe(payload);
  if (probeId !== null) {
    if (!apnsConfigured()) return json({ skipped: "apns not configured" });
    const { data: d, error: probeError } = await supabase
      .from("devices").select("id, apns_token").eq("id", probeId).maybeSingle();
    if (probeError) return json({ error: probeError.message }, 500);
    if (!d?.apns_token) return json({ skipped: "no token" });
    const body = JSON.stringify({ aps: { "content-available": 1 }, category: "PROBE" });
    const r = await sendWithFallback(d.apns_token as string, body, "background");
    await handleDeadToken(supabase, d.id as string, r);
    return json({ probed: d.id, ok: r.ok, status: r.status, reason: r.reason, removed: appRemoved(r) });
  }

  const id = extractId(payload);
  if (id === null) return json({ error: "notification id required" }, 400);

  const { data: n, error: loadError } = await supabase
    .from("notifications")
    .select("id, user_id, title, body, category, data, sent_at")
    .eq("id", id)
    .maybeSingle();
  if (loadError) return json({ error: loadError.message }, 500);
  if (!n) return json({ skipped: "not found" }, 404);
  if (n.sent_at) return json({ skipped: "already sent" });

  if (!apnsConfigured()) {
    // Leave sent_at null so the row is retried once APNs secrets exist.
    return json({ skipped: "apns not configured", id });
  }

  const { data: devices, error } = await supabase
    .from("devices")
    .select("id, apns_token, lang")
    .eq("user_id", n.user_id)
    .not("apns_token", "is", null);
  if (error) return json({ error: error.message }, 500);

  const results: Array<{ device: string; ok: boolean; status: number; reason?: string }> = [];
  for (const d of devices ?? []) {
    const r = await sendToDevice(d.apns_token as string, n as NotificationRow, pushLang(d.lang));
    results.push({ device: d.id, ...r });
    // Token is dead: forget it so we stop retrying; a deleted app may end a lock.
    await handleDeadToken(supabase, d.id as string, r);
  }

  await supabase.from("notifications").update({ sent_at: new Date().toISOString() }).eq("id", n.id);
  return json({ delivered: results.filter((r) => r.ok).length, results });
});
