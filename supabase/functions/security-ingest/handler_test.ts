import assert from "node:assert/strict";
import { createHandler } from "./handler.ts";

const secret = "0123456789abcdef".repeat(4);
const eventId = "11111111-1111-4111-8111-111111111111";
const config = {
  supabaseUrl: "https://database.invalid",
  anonKey: "test-anon-key",
  serviceRoleKey: "test-service-role-key",
  ingestSecret: secret,
};
const post = (body: unknown, authorization?: string) =>
  new Request("https://edge.invalid/functions/v1/security-ingest", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(authorization ? { authorization } : {}),
    },
    body: JSON.stringify(body),
  });

function deps(options: {
  userId?: string | null;
  serviceResult?: unknown;
  userResult?: unknown;
  serviceError?: boolean;
  userError?: boolean;
} = {}) {
  const calls: Array<{ mode: string; name: string; params: unknown }> = [];
  return {
    calls,
    value: {
      async user() {
        return options.userId === undefined ? eventId : options.userId;
      },
      async rpcAsService(name: string, params: Record<string, unknown>) {
        calls.push({ mode: "service", name, params });
        if (options.serviceError) throw new Error("down");
        return options.serviceResult === undefined ? eventId : options.serviceResult;
      },
      async rpcAsUser(
        name: string,
        params: Record<string, unknown>,
      ) {
        calls.push({ mode: "user", name, params });
        if (options.userError) throw new Error("down");
        return options.userResult === undefined ? eventId : options.userResult;
      },
    },
  };
}

async function expectJson(response: Response, status: number, body: unknown) {
  assert.equal(response.status, status);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), body);
}

Deno.test("OPTIONS and non-POST are safe", async () => {
  const handler = createHandler(config, deps().value);
  assert.equal(
    (await handler(new Request("https://edge.invalid", { method: "OPTIONS" })))
      .status,
    204,
  );
  assert.equal(
    (await handler(new Request("https://edge.invalid", { method: "GET" })))
      .status,
    405,
  );
});

Deno.test("trusted secret records a verified event with trusted source", async () => {
  const fake = deps();
  const handler = createHandler(config, fake.value);
  const response = await handler(post({
    event_type: "AI_INPUT_FLAGGED",
    actor_id: "22222222-2222-4222-8222-222222222222",
    target_type: "ai_diagnosis",
    source: "edge.ai",
    severity: "HIGH",
    outcome: "FAILURE",
    description: "Instruction-injection-like pattern detected",
    metadata: { pattern_ids: ["ignore_instructions"] },
  }, `Bearer ${secret}`));
  await expectJson(response, 200, { event_id: eventId, verified: true });
  assert.equal(fake.calls.length, 1);
  assert.equal(fake.calls[0].mode, "service");
  assert.equal(fake.calls[0].name, "security_record_event");
  assert.equal(
    (fake.calls[0].params as Record<string, unknown>).p_trust_level,
    "trusted",
  );
  assert.equal(
    (fake.calls[0].params as Record<string, unknown>).p_source,
    "edge.ai",
  );
});

Deno.test("trusted caller cannot impersonate platform, client or database sources", async () => {
  const fake = deps();
  const handler = createHandler(config, fake.value);
  for (const source of ["client", "auth.audit", "database", "bootstrap"]) {
    await expectJson(
      await handler(post({
        event_type: "ACCESS_DENIED",
        source,
      }, `Bearer ${secret}`)),
      400,
      { error: "invalid_source" },
    );
  }
  assert.equal(fake.calls.length, 0);
});

Deno.test("credential-like metadata is rejected before the database", async () => {
  const fake = deps();
  const handler = createHandler(config, fake.value);
  for (const metadata of [
    { password: "hunter2" },
    { nested: { access_token: "eyJhbGciOiJIUzI1NiJ9.payload.signature" } },
    { note: "Bearer abcdefghijklmnop" },
  ]) {
    await expectJson(
      await handler(post({
        event_type: "ACCESS_DENIED",
        metadata,
      }, `Bearer ${secret}`)),
      400,
      { error: "credential_in_metadata" },
    );
  }
  assert.equal(fake.calls.length, 0);
});

Deno.test("trusted schema rejects unknown keys and invalid UUIDs", async () => {
  const fake = deps();
  const handler = createHandler(config, fake.value);
  await expectJson(
    await handler(post({ event_type: "ACCESS_DENIED", role: "admin" }, `Bearer ${secret}`)),
    400,
    { error: "invalid_schema" },
  );
  await expectJson(
    await handler(post({
      event_type: "ACCESS_DENIED",
      correlation_id: "not-a-uuid",
    }, `Bearer ${secret}`)),
    400,
    { error: "invalid_field" },
  );
  assert.equal(fake.calls.length, 0);
});

Deno.test("authenticated client telemetry uses the user JWT and is never verified", async () => {
  const fake = deps({ userId: "user-1" });
  const handler = createHandler(config, fake.value);
  const response = await handler(post({
    event_type: "AUTH_LOGIN_FAILURE",
    description: "Client observed a failed sign-in",
    metadata: { attempt: 1 },
  }, "Bearer user-jwt"));
  await expectJson(response, 200, { event_id: eventId, verified: false });
  assert.equal(fake.calls.length, 1);
  assert.equal(fake.calls[0].mode, "user");
  assert.equal(fake.calls[0].name, "security_report_client_event");
  assert.equal(
    Object.hasOwn(fake.calls[0].params as Record<string, unknown>, "p_actor_id"),
    false,
  );
});

Deno.test("client telemetry schema cannot forge actor, severity or source", async () => {
  const fake = deps({ userId: "user-1" });
  const handler = createHandler(config, fake.value);
  for (const extra of [
    { actor_id: "22222222-2222-4222-8222-222222222222" },
    { severity: "CRITICAL" },
    { source: "auth.audit" },
    { trust_level: "trusted" },
  ]) {
    await expectJson(
      await handler(post({
        event_type: "AUTH_LOGIN_FAILURE",
        ...extra,
      }, "Bearer user-jwt")),
      400,
      { error: "invalid_schema" },
    );
  }
  assert.equal(fake.calls.length, 0);
});

Deno.test("invalid and missing credentials are rejected", async () => {
  const fake = deps({ userId: null });
  const handler = createHandler(config, fake.value);
  await expectJson(await handler(post({ event_type: "ACCESS_DENIED" })), 401, {
    error: "unauthorized",
  });
  await expectJson(
    await handler(post({ event_type: "ACCESS_DENIED" }, "Bearer user-jwt")),
    401,
    { error: "unauthorized" },
  );
  assert.equal(fake.calls.length, 0);
});

Deno.test("client telemetry rate limiting returns an accepted=false marker", async () => {
  const fake = deps({ userId: "user-1", userResult: null });
  const handler = createHandler(config, fake.value);
  await expectJson(
    await handler(post({ event_type: "AUTH_LOGIN_FAILURE" }, "Bearer user-jwt")),
    202,
    { accepted: false, reason: "telemetry_limited" },
  );
});

Deno.test("RPC failures and oversized bodies fail closed without detail", async () => {
  const fake = deps({ serviceError: true });
  const handler = createHandler(config, fake.value);
  await expectJson(
    await handler(post({ event_type: "ACCESS_DENIED" }, `Bearer ${secret}`)),
    503,
    { error: "unavailable" },
  );
  const oversized = new Request(
    "https://edge.invalid/functions/v1/security-ingest",
    {
      method: "POST",
      headers: { authorization: `Bearer ${secret}` },
      body: JSON.stringify({ event_type: "ACCESS_DENIED", description: "x".repeat(25_000) }),
    },
  );
  await expectJson(await handler(oversized), 413, {
    error: "payload_too_large",
  });
});
