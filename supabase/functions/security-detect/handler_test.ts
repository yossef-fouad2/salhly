import assert from "node:assert/strict";
import { createHandler } from "./handler.ts";

const secret = "fedcba9876543210".repeat(4);
const config = {
  supabaseUrl: "https://database.invalid",
  serviceRoleKey: "test-service-role-key",
  detectionSecret: secret,
};
const post = (authorization?: string, body: string = "{}") =>
  new Request("https://edge.invalid/functions/v1/security-detect", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(authorization ? { authorization } : {}),
    },
    body,
  });

async function expectJson(response: Response, status: number, body: unknown) {
  assert.equal(response.status, status);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(await response.json(), body);
}

Deno.test("OPTIONS and non-POST are safe", async () => {
  const handler = createHandler(config, {
    user: async () => "u",
    isAdmin: async () => true,
    runAsService: async () => ({}),
    runAsAdmin: async () => ({}),
  });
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

Deno.test("scheduler secret runs the service-role path", async () => {
  const calls: string[] = [];
  const handler = createHandler(config, {
    user: async () => "u",
    isAdmin: async () => false,
    runAsService: async () => {
      calls.push("service");
      return { alerts_created: 2 };
    },
    runAsAdmin: async () => {
      calls.push("admin");
      return {};
    },
  });
  await expectJson(await handler(post(`Bearer ${secret}`)), 200, {
    trusted: true,
    result: { alerts_created: 2 },
  });
  assert.deepEqual(calls, ["service"]);
});

Deno.test("an authenticated administrator runs the audited admin path", async () => {
  const calls: string[] = [];
  const handler = createHandler(config, {
    user: async (token) => {
      calls.push(`user:${token}`);
      return "admin-1";
    },
    isAdmin: async (token) => {
      calls.push(`admin:${token}`);
      return true;
    },
    runAsService: async () => {
      calls.push("service");
      return {};
    },
    runAsAdmin: async (token) => {
      calls.push(`run:${token}`);
      return { started: true, alerts_created: 1 };
    },
  });
  await expectJson(await handler(post("Bearer admin-jwt")), 200, {
    trusted: false,
    result: { started: true, alerts_created: 1 },
  });
  assert.deepEqual(calls, [
    "user:admin-jwt",
    "admin:admin-jwt",
    "run:admin-jwt",
  ]);
});

Deno.test("invalid, unauthenticated and non-admin callers are rejected", async () => {
  let runs = 0;
  const handler = createHandler(config, {
    user: async () => null,
    isAdmin: async () => {
      throw new Error("must not be called");
    },
    runAsService: async () => {
      runs++;
      return {};
    },
    runAsAdmin: async () => {
      runs++;
      return {};
    },
  });
  await expectJson(await handler(post()), 401, { error: "unauthorized" });
  await expectJson(await handler(post("Bearer nope")), 401, {
    error: "unauthorized",
  });
  assert.equal(runs, 0);

  const nonAdmin = createHandler(config, {
    user: async () => "customer-1",
    isAdmin: async () => false,
    runAsService: async () => {
      runs++;
      return {};
    },
    runAsAdmin: async () => {
      runs++;
      return {};
    },
  });
  await expectJson(await nonAdmin(post("Bearer customer-jwt")), 403, {
    error: "forbidden",
  });
  assert.equal(runs, 0);
});

Deno.test("dependency failures are reported without internal detail", async () => {
  const handler = createHandler(config, {
    user: async () => "admin-1",
    isAdmin: async () => true,
    runAsService: async () => {
      throw new Error("database detail");
    },
    runAsAdmin: async () => {
      throw new Error("database detail");
    },
  });
  await expectJson(await handler(post("Bearer admin-jwt")), 503, {
    error: "unavailable",
  });
  await expectJson(await handler(post(`Bearer ${secret}`)), 503, {
    error: "unavailable",
  });
});
