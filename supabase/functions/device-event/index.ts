// device-event: entry point for the iOS extensions, which have no user JWT.
// They authenticate with the per-device secret issued by register_device().
//
// POST { secret: string, type: "heartbeat" | "request_unlock" | "revoked" | "break_glass_done" | "credit_used" | "status" | "use_time", payload?: object }
//
// Deploy with JWT verification off (see supabase/config.toml); the device
// secret is the credential here.

import { createClient } from "npm:@supabase/supabase-js@2";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });

const ALLOWED = new Set(["heartbeat", "request_unlock", "revoked", "break_glass_done", "credit_used", "status", "use_time"]);

// A phone sends a handful of events an hour. Anything far beyond that from one
// secret or one address is refused. Per function instance, so it is a brake on
// guessing and loops, not an exact quota.
const WINDOW_MS = 60_000;
const LIMIT = 60;
const seen = new Map<string, { count: number; start: number }>();

function overLimit(key: string): boolean {
  const now = Date.now();
  if (seen.size > 5000) seen.clear();
  const entry = seen.get(key);
  if (!entry || now - entry.start > WINDOW_MS) {
    seen.set(key, { count: 1, start: now });
    return false;
  }
  entry.count += 1;
  return entry.count > LIMIT;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);
  const address = req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ?? "unknown";
  if (overLimit("ip:" + address)) return json({ error: "too many requests" }, 429);

  let body: { secret?: unknown; type?: unknown; payload?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "invalid json" }, 400);
  }

  const secret = typeof body.secret === "string" ? body.secret : "";
  const type = typeof body.type === "string" ? body.type : "";
  const payload = body.payload && typeof body.payload === "object" ? body.payload : {};

  if (!secret || !ALLOWED.has(type)) return json({ error: "secret and a known type are required" }, 400);
  if (overLimit("device:" + secret)) return json({ error: "too many requests" }, 429);

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );

  const { data, error } = await supabase.rpc("device_event", {
    p_secret: secret,
    p_type: type,
    p_payload: payload,
  });

  if (error) {
    // The reason stays in the logs. The caller learns only whether the device
    // was recognised; "not due" is spelled out because the monitor extension
    // acts on it (it keeps the block on).
    console.error("device_event failed:", type, error.message);
    if (error.message.includes("unknown device")) return json({ error: "unauthorized" }, 401);
    if (error.message.includes("not due")) return json({ error: "not due" }, 409);
    return json({ error: "refused" }, 400);
  }
  return json(data);
});
