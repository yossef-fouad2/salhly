import { createClient } from "npm:@supabase/supabase-js@2.108.0";
import { createHandler } from "./handler.ts";

const url = Deno.env.get("SUPABASE_URL") ?? "";
const anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const options = {
  auth: { persistSession: false, autoRefreshToken: false },
  global: {
    fetch: (input: RequestInfo | URL, init?: RequestInit) =>
      fetch(input, {
        ...init,
        signal: AbortSignal.any([
          AbortSignal.timeout(8000),
          ...(init?.signal ? [init.signal] : []),
        ]),
      }),
  },
};

const serviceClient = () => createClient(url, service, options);

Deno.serve(createHandler(
  { supabaseUrl: url, anonKey: anon, serviceRoleKey: service },
  {
    async signIn(email, password) {
      const response = await fetch(
        `${url}/auth/v1/token?grant_type=password`,
        {
          method: "POST",
          headers: {
            apikey: anon,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ email, password }),
        },
      );
      const text = await response.text();
      let body: unknown = null;
      try {
        body = text ? JSON.parse(text) : null;
      } catch {
        body = { error: "invalid_upstream_response" };
      }
      return { status: response.status, body };
    },
    async record(params) {
      const { data, error } = await serviceClient().rpc(
        "security_record_event",
        params,
      );
      if (error) throw new Error("rpc unavailable");
      return data;
    },
  },
));
