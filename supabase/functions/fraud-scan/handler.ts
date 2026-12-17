import { timingSafeEqual } from "node:crypto";

interface Config {
  scanSecret: string;
  supabaseUrl: string;
  serviceRoleKey: string;
}

function json(
  status: number,
  body: { flags_created: number } | { error: string },
  headers: Record<string, string> = {},
) {
  return Response.json(body, {
    status,
    headers: { "Cache-Control": "no-store", ...headers },
  });
}

const unavailable = () => json(503, { error: "unavailable" });

async function readCount(
  body: ReadableStream<Uint8Array>,
  signal: AbortSignal,
) {
  // PostgREST emits a bare ASCII integer. Cap the body even without Content-Length.
  let raw = "";
  await body.pipeTo(
    new WritableStream<Uint8Array>({
      write(chunk) {
        if (raw.length + chunk.byteLength > 64) {
          throw new Error("Invalid count");
        }
        raw += String.fromCharCode(...chunk);
      },
    }),
    { signal },
  );
  if (!/^[\t\n\r ]*(?:0|[1-9][0-9]*)[\t\n\r ]*$/.test(raw)) return null;
  const count = Number(raw);
  return Number.isSafeInteger(count) ? count : null;
}

export function createHandler(
  { scanSecret, supabaseUrl, serviceRoleKey }: Config,
  fetchRpc: typeof fetch = fetch,
  timeoutMs = 8_000,
) {
  const encoder = new TextEncoder();
  const expected = /^[0-9a-f]{64}$/.test(scanSecret) &&
      scanSecret !== serviceRoleKey
    ? encoder.encode(scanSecret)
    : null;
  const base = URL.canParse(supabaseUrl) ? new URL(supabaseUrl) : null;
  const rpcUrl = base && ["https:", "http:"].includes(base.protocol) &&
      !base.username && !base.password && !base.search && !base.hash
    ? base.origin + base.pathname.replace(/\/+$/, "") +
      "/rest/v1/rpc/scan_fraud_signals"
    : null;

  return async (req: Request): Promise<Response> => {
    if (req.method !== "POST") {
      return json(405, { error: "method_not_allowed" }, { Allow: "POST" });
    }
    if (!expected || !rpcUrl || !serviceRoleKey || /\s/.test(serviceRoleKey)) {
      return unavailable();
    }
    const token = req.headers.get("authorization")?.match(
      /^Bearer ([0-9a-f]{64})$/i,
    )?.[1];
    if (!token || !timingSafeEqual(expected, encoder.encode(token))) {
      return json(401, { error: "unauthorized" }, {
        "WWW-Authenticate": "Bearer",
      });
    }

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const rpc = await fetchRpc(rpcUrl, {
        method: "POST",
        headers: {
          apikey: serviceRoleKey,
          Authorization: `Bearer ${serviceRoleKey}`,
          Accept: "application/json",
          "Content-Type": "application/json",
          "Content-Profile": "public",
        },
        body: "{}",
        redirect: "error",
        signal: controller.signal,
      });
      if (rpc.status !== 200 || !rpc.body) {
        controller.abort();
        return unavailable();
      }
      const count = await readCount(rpc.body, controller.signal);
      return count === null
        ? unavailable()
        : json(200, { flags_created: count });
    } catch {
      return unavailable();
    } finally {
      clearTimeout(timer);
    }
  };
}
