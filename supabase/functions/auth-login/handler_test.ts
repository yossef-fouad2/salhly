import assert from "node:assert/strict";
import { createHandler } from "./handler.ts";

const userId = "11111111-1111-4111-8111-111111111111";
const config = {
  supabaseUrl: "https://database.invalid",
  anonKey: "test-anon-key",
  serviceRoleKey: "test-service-role-key",
};

const post = (body: unknown) =>
  new Request("https://edge.invalid/functions/v1/auth-login", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });

const sessionBody = {
  access_token: "access-token-value",
  refresh_token: "refresh-token-value",
  token_type: "bearer",
  expires_in: 3600,
  user: { id: userId, email: "user@example.test" },
};

function deps(
  result: { status: number; body: unknown },
  options: { recordError?: boolean } = {},
) {
  const recorded: Array<Record<string, unknown>> = [];
  return {
    recorded,
    value: {
      async signIn() {
        return result;
      },
      async record(params: Record<string, unknown>) {
        recorded.push(params);
        if (options.recordError) throw new Error("down");
        return "22222222-2222-4222-8222-222222222222";
      },
    },
  };
}

Deno.test("auth-login rejects non-POST requests", async () => {
  const handler = createHandler(config, deps({ status: 200, body: {} }).value);
  const response = await handler(
    new Request("https://edge.invalid/functions/v1/auth-login"),
  );
  assert.equal(response.status, 405);
});

Deno.test("auth-login rejects extra fields and bad emails", async () => {
  const spy = deps({ status: 200, body: sessionBody });
  const handler = createHandler(config, spy.value);
  for (
    const body of [
      { email: "user@example.test", password: "x", role: "admin" },
      { email: "not-an-email", password: "x" },
      { email: "user@example.test", password: "" },
      { email: "user@example.test" },
    ]
  ) {
    const response = await handler(post(body));
    assert.equal(response.status, 400);
  }
  assert.equal(spy.recorded.length, 0);
});

Deno.test("auth-login rejects oversized bodies", async () => {
  const handler = createHandler(config, deps({ status: 200, body: {} }).value);
  const response = await handler(post("x".repeat(5000)));
  assert.equal(response.status, 413);
});

Deno.test("auth-login passes a successful session through and logs success", async () => {
  const spy = deps({ status: 200, body: sessionBody });
  const handler = createHandler(config, spy.value);
  const response = await handler(
    post({ email: " User@Example.Test ", password: "correct-password" }),
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), sessionBody);
  assert.equal(spy.recorded.length, 1);
  const event = spy.recorded[0];
  assert.equal(event.p_event_type, "AUTH_LOGIN_SUCCESS");
  assert.equal(event.p_actor_id, userId);
  assert.equal(event.p_outcome, "SUCCESS");
  assert.equal(event.p_trust_level, "trusted");
  assert.equal(event.p_source, "edge.auth");
  assert.equal(JSON.stringify(event).includes("correct-password"), false);
  assert.equal(JSON.stringify(event).includes("@example.test"), false);
});

Deno.test("auth-login logs a trusted failure without storing credentials", async () => {
  const spy = deps({
    status: 400,
    body: { code: 400, error_code: "invalid_credentials" },
  });
  const handler = createHandler(config, spy.value);
  const response = await handler(
    post({ email: "user@example.test", password: "wrong-password" }),
  );
  assert.equal(response.status, 400);
  assert.equal(spy.recorded.length, 1);
  const event = spy.recorded[0];
  assert.equal(event.p_event_type, "AUTH_LOGIN_FAILURE");
  assert.equal(event.p_actor_id, null);
  assert.equal(event.p_outcome, "FAILURE");
  assert.equal(event.p_trust_level, "trusted");
  assert.match(String((event.p_metadata as Record<string, unknown>).subject_hash), /^[0-9a-f]{16}$/);
  const serialized = JSON.stringify(event);
  assert.equal(serialized.includes("wrong-password"), false);
  assert.equal(serialized.includes("@example.test"), false);
});

Deno.test("auth-login forwards GoTrue rate limits without logging", async () => {
  const spy = deps({ status: 429, body: { error: "too_many_requests" } });
  const handler = createHandler(config, spy.value);
  const response = await handler(
    post({ email: "user@example.test", password: "password" }),
  );
  assert.equal(response.status, 429);
  assert.equal(spy.recorded.length, 0);
});

Deno.test("auth-login does not log failures when the upstream is down", async () => {
  const spy = deps({ status: 503, body: { error: "unavailable" } });
  const handler = createHandler(config, spy.value);
  const response = await handler(
    post({ email: "user@example.test", password: "password" }),
  );
  assert.equal(response.status, 502);
  assert.equal(spy.recorded.length, 0);
});

Deno.test("auth-login returns the session even if telemetry fails", async () => {
  const spy = deps({ status: 200, body: sessionBody }, { recordError: true });
  const handler = createHandler(config, spy.value);
  const response = await handler(
    post({ email: "user@example.test", password: "password" }),
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), sessionBody);
});

Deno.test("auth-login returns 503 when configuration is missing", async () => {
  const handler = createHandler(
    { supabaseUrl: "", anonKey: "", serviceRoleKey: "" },
    deps({ status: 200, body: {} }).value,
  );
  const response = await handler(
    post({ email: "user@example.test", password: "password" }),
  );
  assert.equal(response.status, 503);
});
