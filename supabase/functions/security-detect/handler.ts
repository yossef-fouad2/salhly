import { timingSafeEqual } from "node:crypto";

export interface Config {
  supabaseUrl: string;
  serviceRoleKey: string;
  detectionSecret: string;
}

export interface Dependencies {
  user(token: string): Promise<string | null>;
  isAdmin(token: string): Promise<boolean>;
  runAsService(): Promise<unknown>;
  runAsAdmin(token: string): Promise<unknown>;
}

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};

function json(status: number, body: unknown) {
  return Response.json(body, { status, headers: CORS });
}

export function createHandler(
  config: Config,
  deps: Dependencies,
  timeoutMs = 20_000,
) {
  const secret = /^[0-9a-f]{64}$/i.test(config.detectionSecret) &&
      config.detectionSecret !== config.serviceRoleKey
    ? new TextEncoder().encode(config.detectionSecret.toLowerCase())
    : null;
  const ready = Boolean(config.supabaseUrl && config.serviceRoleKey);

  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS });
    }
    if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
    if (!ready) return json(503, { error: "unavailable" });
    const token = req.headers.get("authorization")?.match(
      /^Bearer ([^\s]+)$/i,
    )?.[1];
    if (!token) return json(401, { error: "unauthorized" });

    const bounded = <T>(value: Promise<T>) =>
      new Promise<T>((resolve, reject) => {
        const timer = setTimeout(
          () => reject(new Error("timeout")),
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
        const result = await bounded(deps.runAsService());
        return json(200, { trusted: true, result });
      }
      const userId = await bounded(deps.user(token));
      if (!userId) return json(401, { error: "unauthorized" });
      if (!await bounded(deps.isAdmin(token))) {
        return json(403, { error: "forbidden" });
      }
      const result = await bounded(deps.runAsAdmin(token));
      return json(200, { trusted: false, result });
    } catch {
      return json(503, { error: "unavailable" });
    }
  };
}
