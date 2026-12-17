import assert from "node:assert/strict";
import { createHandler } from "./handler.ts";

const edgeUrl = "https://edge.invalid/functions/v1/fraud-scan";
const config = {
  scanSecret: "0123456789abcdef".repeat(4),
  serviceRoleKey: "test-service-role-key",
  supabaseUrl: "https://database.invalid/",
};
const bearer = `Bearer ${config.scanSecret}`;
const unavailable = { error: "unavailable" };

function post(authorization = bearer, body: string | null = "{}") {
  return new Request(edgeUrl, {
    method: "POST",
    headers: { authorization },
    body,
  });
}

function recordRpc(count = 0) {
  const calls: Request[] = [];
  const fetchRpc: typeof fetch = (url, init) => {
    calls.push(new Request(url, init));
    return Promise.resolve(Response.json(count));
  };
  return { calls, fetchRpc };
}

async function expectJson(response: Response, status: number, body: unknown) {
  assert.equal(response.status, status);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.match(
    response.headers.get("content-type") ?? "",
    /^application\/json\b/,
  );
  assert.equal(response.headers.get("access-control-allow-origin"), null);
  assert.deepEqual(await response.json(), body);
}

Deno.test("POST sends only a server-authenticated, no-argument public RPC", async () => {
  const { calls, fetchRpc } = recordRpc(12);
  const req = new Request(`${edgeUrl}?window_days=900&threshold=1`, {
    method: "POST",
    headers: {
      authorization: bearer,
      apikey: "caller-key",
      "content-profile": "caller-schema",
      cookie: "private=caller-data",
      prefer: "tx=rollback",
    },
    body: JSON.stringify({
      user_id: "caller-data",
      window_days: 900,
      threshold: 1,
    }),
  });
  await expectJson(await createHandler(config, fetchRpc)(req), 200, {
    flags_created: 12,
  });
  assert.equal(req.bodyUsed, false);
  assert.equal(calls.length, 1);
  const [rpc] = calls;
  assert.equal(
    rpc.url,
    "https://database.invalid/rest/v1/rpc/scan_fraud_signals",
  );
  assert.equal(rpc.method, "POST");
  assert.equal(rpc.redirect, "error");
  assert.deepEqual(Object.fromEntries(rpc.headers), {
    accept: "application/json",
    apikey: config.serviceRoleKey,
    authorization: `Bearer ${config.serviceRoleKey}`,
    "content-profile": "public",
    "content-type": "application/json",
  });
  assert.equal(await rpc.text(), "{}");
});

Deno.test("zero is a success; cron's {}, absent and non-JSON bodies remain unread", async () => {
  const { calls, fetchRpc } = recordRpc();
  const handle = createHandler(config, fetchRpc);
  for (const body of ["{}", null, "not JSON"]) {
    const req = post(bearer, body);
    await expectJson(await handle(req), 200, { flags_created: 0 });
    assert.equal(req.bodyUsed, false);
  }
  assert.equal(calls.length, 3);
});

Deno.test("non-POST methods, including browser preflight, never call PostgREST", async () => {
  const { calls, fetchRpc } = recordRpc();
  const handle = createHandler(config, fetchRpc);
  for (const method of ["GET", "HEAD", "PUT", "PATCH", "DELETE", "OPTIONS"]) {
    const response = await handle(
      new Request(edgeUrl, { method, headers: { authorization: bearer } }),
    );
    assert.equal(response.headers.get("allow"), "POST");
    await expectJson(response, 405, { error: "method_not_allowed" });
  }
  assert.equal(calls.length, 0);
});

Deno.test("only the dedicated bearer is accepted, not caller keys, JWTs or secret parameters", async () => {
  const { calls, fetchRpc } = recordRpc();
  const handle = createHandler(config, fetchRpc);
  const { scanSecret } = config;
  for (
    const authorization of [
      null,
      "",
      `Basic ${scanSecret}`,
      `Bearer ${config.serviceRoleKey}`,
      "Bearer test.user.jwt",
      `Bearer ${scanSecret.toUpperCase()}`,
      `Bearer ${scanSecret.slice(1)}`,
      `${bearer}0`,
      `Bearer f${scanSecret.slice(1)}`,
      `Bearer ${scanSecret.slice(0, -1)}0`,
      `${bearer}, ${bearer}`,
    ]
  ) {
    const req = new Request(`${edgeUrl}?secret=${scanSecret}`, {
      method: "POST",
      headers: {
        apikey: scanSecret,
        ...(authorization === null ? {} : { authorization }),
      },
      body: JSON.stringify({ secret: scanSecret }),
    });
    const response = await handle(req);
    assert.equal(response.headers.get("www-authenticate"), "Bearer");
    await expectJson(response, 401, { error: "unauthorized" });
    assert.equal(req.bodyUsed, false);
  }
  assert.equal(calls.length, 0);
});

Deno.test("missing or invalid server configuration fails closed before fetch", async () => {
  const { calls, fetchRpc } = recordRpc();
  for (
    const override of [
      { scanSecret: "" },
      { scanSecret: "a".repeat(63) },
      { scanSecret: "a".repeat(65) },
      { scanSecret: "g".repeat(64) },
      { scanSecret: config.scanSecret.toUpperCase() },
      { serviceRoleKey: "" },
      { serviceRoleKey: " " },
      { serviceRoleKey: config.scanSecret },
      { supabaseUrl: "" },
      { supabaseUrl: "not a URL" },
      { supabaseUrl: "file:///rpc" },
      { supabaseUrl: "https://user:password@database.invalid" },
    ]
  ) {
    const invalid = { ...config, ...override };
    const response = await createHandler(invalid, fetchRpc)(
      post(`Bearer ${invalid.scanSecret}`),
    );
    await expectJson(response, 503, unavailable);
  }
  assert.equal(calls.length, 0);
});

Deno.test("malformed, negative, fractional, unsafe and non-scalar counts fail closed", async () => {
  for (
    const raw of [
      "",
      "null",
      "true",
      '"4"',
      "[4]",
      '{"flags_created":4}',
      "-1",
      "1.5",
      "01",
      "1.00000000000000001",
      "9007199254740993",
      "0 1",
      "private non-JSON detail",
    ]
  ) {
    const handle = createHandler(
      config,
      () => Promise.resolve(new Response(raw)),
    );
    await expectJson(await handle(post()), 503, unavailable);
  }
});

Deno.test("chunked replies are size-bounded even if the excess is JSON whitespace", async () => {
  const body = new ReadableStream<Uint8Array>({
    start(controller) {
      const encoder = new TextEncoder();
      controller.enqueue(encoder.encode(" ".repeat(40)));
      controller.enqueue(encoder.encode(" ".repeat(40) + "2"));
      controller.close();
    },
  });
  const handle = createHandler(
    config,
    () => Promise.resolve(new Response(body)),
  );
  await expectJson(await handle(post()), 503, unavailable);
});

Deno.test("transport and HTTP failures expose no upstream or caller detail in responses or logs", async () => {
  const detail =
    `private detail: ${config.serviceRoleKey} ${config.scanSecret}`;
  const logs: unknown[][] = [];
  const capture = (...args: unknown[]) => logs.push(args);
  const { log, info, warn, error, debug } = console;
  try {
    Object.assign(console, {
      log: capture,
      info: capture,
      warn: capture,
      error: capture,
      debug: capture,
    });
    for (
      const fetchRpc of [
        () => Promise.reject(new Error(detail)),
        () => Promise.resolve(new Response(null, { status: 204 })),
        () => Promise.resolve(new Response("12", { status: 206 })),
        () =>
          Promise.resolve(
            new Response(detail, {
              status: 403,
              headers: { "x-private": detail },
            }),
          ),
        () => Promise.resolve(new Response(detail, { status: 503 })),
      ]
    ) {
      const req = post(bearer, "private caller data");
      const response = await createHandler(config, fetchRpc)(req);
      assert.equal(response.headers.get("x-private"), null);
      await expectJson(response, 503, unavailable);
      assert.equal(req.bodyUsed, false);
    }
  } finally {
    Object.assign(console, { log, info, warn, error, debug });
  }
  assert.deepEqual(logs, []);
});

Deno.test("the deadline covers both stalled fetches and stalled response bodies", async () => {
  for (const phase of ["headers", "body"]) {
    const signals: AbortSignal[] = [];
    const handle = createHandler(config, (_url, init) => {
      const signal = init?.signal;
      assert.ok(signal);
      signals.push(signal);
      if (phase === "headers") {
        return new Promise<Response>((_, reject) => {
          signal.addEventListener("abort", () => reject(signal.reason), {
            once: true,
          });
        });
      }
      return Promise.resolve(new Response(new ReadableStream<Uint8Array>()));
    }, 10);
    await expectJson(await handle(post()), 503, unavailable);
    assert.equal(signals.length, 1);
    assert.ok(signals[0].aborted);
  }
});
