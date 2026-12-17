export interface Config {
  supabaseUrl: string;
  anonKey: string;
  serviceRoleKey: string;
}

export interface SignInResult {
  status: number;
  body: unknown;
}

export interface Dependencies {
  signIn(email: string, password: string): Promise<SignInResult>;
  record(params: Record<string, unknown>): Promise<unknown>;
}

const MAX_BODY = 4 * 1024;
const KEYS = ["email", "password"] as const;
const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const UUID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};

function json(status: number, body: unknown) {
  return Response.json(body, { status, headers: CORS });
}

function record(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

async function subjectHash(email: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(email),
  );
  return [...new Uint8Array(digest)]
    .slice(0, 8)
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function baseEvent(eventType: string, outcome: string, severity: string) {
  return {
    p_event_type: eventType,
    p_target_type: "auth_session",
    p_target_id: null,
    p_source: "edge.auth",
    p_severity: severity,
    p_outcome: outcome,
    p_correlation_id: null,
    p_source_event_id: null,
    p_trust_level: "trusted",
  };
}

export function createHandler(config: Config, deps: Dependencies) {
  const ready = Boolean(config.supabaseUrl && config.anonKey &&
    config.serviceRoleKey);

  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS });
    }
    if (req.method !== "POST") {
      return json(405, { error: "method_not_allowed" });
    }
    if (!ready) return json(503, { error: "unavailable" });

    const raw = await req.text();
    if (raw.length > MAX_BODY) return json(413, { error: "payload_too_large" });

    let body: unknown;
    try {
      body = JSON.parse(raw);
    } catch {
      return json(400, { error: "invalid_json" });
    }
    if (!record(body) || Object.keys(body).some((key) => !KEYS.includes(
      key as typeof KEYS[number],
    ))) {
      return json(400, { error: "invalid_schema" });
    }
    const email = typeof body.email === "string" ? body.email.trim() : "";
    const password = typeof body.password === "string" ? body.password : "";
    if (email.length === 0 || email.length > 320 || !EMAIL.test(email)) {
      return json(400, { error: "invalid_email" });
    }
    if (password.length === 0 || password.length > 1024) {
      return json(400, { error: "invalid_password" });
    }
    const normalized = email.toLowerCase();

    let result: SignInResult;
    try {
      result = await deps.signIn(normalized, password);
    } catch {
      return json(502, { error: "auth_unavailable" });
    }

    if (result.status === 200) {
      const payload = record(result.body) ? result.body : {};
      const user = record(payload.user) ? payload.user : {};
      const actor = typeof user.id === "string" && UUID.test(user.id)
        ? user.id
        : null;
      try {
        await deps.record({
          ...baseEvent("AUTH_LOGIN_SUCCESS", "SUCCESS", "LOW"),
          p_actor_id: actor,
          p_description: "Password sign-in succeeded",
          p_metadata: { method: "password" },
        });
      } catch {
        // Telemetry must never block a successful sign-in.
      }
      return json(200, result.body);
    }

    if (result.status === 400 || result.status === 401) {
      try {
        await deps.record({
          ...baseEvent("AUTH_LOGIN_FAILURE", "FAILURE", "MEDIUM"),
          p_actor_id: null,
          p_description: "Password sign-in failed",
          p_metadata: {
            method: "password",
            subject_hash: await subjectHash(normalized),
          },
        });
      } catch {
        // Telemetry must never change the sign-in response.
      }
      return json(result.status, result.body);
    }

    if (result.status === 429) {
      return json(429, { error: "rate_limited" });
    }
    return json(502, { error: "auth_unavailable" });
  };
}
