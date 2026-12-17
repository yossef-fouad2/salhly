import { timingSafeEqual } from "node:crypto";

export interface Config {
  supabaseUrl: string;
  anonKey: string;
  serviceRoleKey: string;
  ingestSecret: string;
  timeoutMs?: number;
}

export interface Dependencies {
  user(token: string): Promise<string | null>;
  rpcAsService(name: string, params: Record<string, unknown>): Promise<unknown>;
  rpcAsUser(
    name: string,
    params: Record<string, unknown>,
    token: string,
  ): Promise<unknown>;
}

const MAX_BODY = 24 * 1024;
const TRUSTED_KEYS = [
  "event_type",
  "actor_id",
  "target_type",
  "target_id",
  "source",
  "severity",
  "outcome",
  "description",
  "metadata",
  "correlation_id",
  "source_event_id",
  "trust_level",
] as const;
const CLIENT_KEYS = [
  "event_type",
  "target_type",
  "target_id",
  "description",
  "metadata",
  "correlation_id",
] as const;
const FORBIDDEN_KEY =
  /(password|passwd|secret|token|jwt|authorization|cookie|api[_-]?key|apikey|email|phone|address|prompt|content|message|body|description)/i;
const SECRET_VALUE =
  /(bearer\s+[a-z0-9._~+/-]+=*|eyJ[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|sb_secret_[a-z0-9]+|(password|passwd|secret|api[_-]?key|access[_-]?token|refresh[_-]?token)\s*[=:])/i;
const UUID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const SOURCE = /^edge\.[a-z][a-z0-9._-]{0,60}$/;
const EVENT_TYPE = /^[A-Z][A-Z0-9_]{2,63}$/;
const TARGET_TYPE = /^[a-z][a-z0-9._-]{0,79}$/;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};

class Failure extends Error {
  constructor(public status: number, public code: string) {
    super(code);
  }
}

function fail(status: number, code: string): never {
  throw new Failure(status, code);
}

function json(status: number, body: unknown) {
  return Response.json(body, { status, headers: CORS });
}

function record(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function exactKeys(value: Record<string, unknown>, keys: readonly string[]) {
  return Object.keys(value).every((key) => keys.includes(key));
}

function text(value: unknown, max: number): value is string {
  return typeof value === "string" && value.length > 0 && value.length <= max;
}

function optionalText(value: unknown, max: number): boolean {
  return value === null || value === undefined ||
    (typeof value === "string" && value.length <= max);
}

function optionalUuid(value: unknown): boolean {
  return value === null || value === undefined ||
    (typeof value === "string" && UUID.test(value));
}

function containsCredential(value: unknown, depth = 0): boolean {
  if (depth > 2) return true;
  if (typeof value === "string") return SECRET_VALUE.test(value);
  if (Array.isArray(value)) {
    return value.length > 10 ||
      value.some((item) => containsCredential(item, depth + 1));
  }
  if (record(value)) {
    const entries = Object.entries(value);
    if (entries.length > 20) return true;
    return entries.some(([key, item]) =>
      FORBIDDEN_KEY.test(key) || containsCredential(item, depth + 1)
    );
  }
  return false;
}

async function boundedBody(req: Request): Promise<string> {
  if (!req.body) return "";
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > MAX_BODY) fail(413, "payload_too_large");
      chunks.push(value);
    }
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } finally {
    reader.cancel().catch(() => {});
  }
}

function trustedParams(body: Record<string, unknown>) {
  if (!exactKeys(body, TRUSTED_KEYS)) fail(400, "invalid_schema");
  if (!text(body.event_type, 64) || !EVENT_TYPE.test(body.event_type)) {
    fail(400, "invalid_event_type");
  }
  const source = body.source ?? "edge.ingest";
  if (typeof source !== "string" || !SOURCE.test(source)) {
    fail(400, "invalid_source");
  }
  if (body.trust_level !== undefined && body.trust_level !== "trusted") {
    fail(400, "invalid_trust");
  }
  if (body.actor_id !== undefined && body.actor_id !== null &&
    (typeof body.actor_id !== "string" || !UUID.test(body.actor_id))) {
    fail(400, "invalid_actor");
  }
  if (body.target_type !== undefined && body.target_type !== null &&
    (typeof body.target_type !== "string" ||
      !TARGET_TYPE.test(body.target_type))) {
    fail(400, "invalid_target");
  }
  if (!optionalText(body.target_id, 200) ||
    !optionalText(body.description, 500) ||
    !optionalUuid(body.correlation_id) ||
    !optionalText(body.source_event_id, 200)) {
    fail(400, "invalid_field");
  }
  if (body.severity !== undefined && ![
    "LOW",
    "MEDIUM",
    "HIGH",
    "CRITICAL",
  ].includes(String(body.severity))) fail(400, "invalid_severity");
  if (body.outcome !== undefined &&
    !["SUCCESS", "FAILURE", "DENIED", "UNKNOWN"].includes(String(body.outcome))) {
    fail(400, "invalid_outcome");
  }
  if (body.metadata !== undefined && body.metadata !== null &&
    !record(body.metadata)) fail(400, "invalid_metadata");
  if (containsCredential(body.metadata ?? {})) {
    fail(400, "credential_in_metadata");
  }
  return {
    p_event_type: body.event_type,
    p_actor_id: body.actor_id ?? null,
    p_target_type: body.target_type ?? null,
    p_target_id: body.target_id ?? null,
    p_source: source,
    p_severity: body.severity ?? null,
    p_outcome: body.outcome ?? "UNKNOWN",
    p_description: body.description ?? null,
    p_metadata: body.metadata ?? {},
    p_correlation_id: body.correlation_id ?? null,
    p_source_event_id: body.source_event_id ?? null,
    p_trust_level: "trusted",
  };
}

function clientParams(body: Record<string, unknown>) {
  if (!exactKeys(body, CLIENT_KEYS)) fail(400, "invalid_schema");
  if (!text(body.event_type, 64) || !EVENT_TYPE.test(body.event_type)) {
    fail(400, "invalid_event_type");
  }
  if (body.target_type !== undefined && body.target_type !== null &&
    (typeof body.target_type !== "string" ||
      !TARGET_TYPE.test(body.target_type))) {
    fail(400, "invalid_target");
  }
  if (!optionalText(body.target_id, 200) ||
    !optionalText(body.description, 500) ||
    !optionalText(body.correlation_id, 64)) {
    fail(400, "invalid_field");
  }
  if (body.metadata !== undefined && body.metadata !== null &&
    !record(body.metadata)) fail(400, "invalid_metadata");
  if (containsCredential(body.metadata ?? {})) {
    fail(400, "credential_in_metadata");
  }
  return {
    p_event_type: body.event_type,
    p_target_type: body.target_type ?? null,
    p_target_id: body.target_id ?? null,
    p_description: body.description ?? null,
    p_metadata: body.metadata ?? {},
    p_correlation_id: body.correlation_id ?? null,
  };
}

export function createHandler(
  config: Config,
  deps: Dependencies,
  timeoutMs = 8_000,
) {
  const secret = /^[0-9a-f]{64}$/i.test(config.ingestSecret) &&
      config.ingestSecret !== config.serviceRoleKey
    ? new TextEncoder().encode(config.ingestSecret.toLowerCase())
    : null;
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
    const token = req.headers.get("authorization")?.match(
      /^Bearer ([^\s]+)$/i,
    )?.[1];
    if (!token) return json(401, { error: "unauthorized" });

    let body: unknown;
    try {
      body = JSON.parse(await boundedBody(req));
    } catch (error) {
      return error instanceof Failure
        ? json(error.status, { error: error.code })
        : json(400, { error: "invalid_json" });
    }
    if (!record(body)) return json(400, { error: "invalid_schema" });

    const bounded = <T>(value: Promise<T>) =>
      new Promise<T>((resolve, reject) => {
        const timer = setTimeout(
          () => reject(new Failure(503, "timeout")),
          timeoutMs,
        );
        value.then(
          (result) => {
            clearTimeout(timer);
            resolve(result);
          },
          (error) => {
            clearTimeout(timer);
            reject(error);
          },
        );
      });
    try {
      const trusted = secret != null && token.length === 64 &&
        timingSafeEqual(secret, new TextEncoder().encode(token.toLowerCase()));
      if (trusted) {
        const result = await bounded(deps.rpcAsService(
          "security_record_event",
          trustedParams(body),
        ));
        if (typeof result !== "string" || !UUID.test(result)) {
          return json(503, { error: "unavailable" });
        }
        return json(200, { event_id: result, verified: true });
      }

      const userId = await bounded(deps.user(token));
      if (!userId) return json(401, { error: "unauthorized" });
      const result = await bounded(deps.rpcAsUser(
        "security_report_client_event",
        clientParams(body),
        token,
      ));
      if (result === null) {
        return json(202, { accepted: false, reason: "telemetry_limited" });
      }
      if (typeof result !== "string" || !UUID.test(result)) {
        return json(503, { error: "unavailable" });
      }
      return json(200, { event_id: result, verified: false });
    } catch (error) {
      if (error instanceof Failure) {
        return json(error.status, { error: error.code });
      }
      return json(503, { error: "unavailable" });
    }
  };
}
