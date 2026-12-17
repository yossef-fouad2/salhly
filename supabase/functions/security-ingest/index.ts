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
  {
    supabaseUrl: url,
    anonKey: anon,
    serviceRoleKey: service,
    ingestSecret: Deno.env.get("SECURITY_INGEST_SECRET") ?? "",
  },
  {
    async user(token) {
      const { data, error } = await createClient(url, anon, options).auth
        .getUser(token);
      if (error) {
        if (!error.status || error.status >= 500 || error.status === 429) {
          throw new Error("auth unavailable");
        }
        return null;
      }
      return data.user?.id ?? null;
    },
    async rpcAsService(name, params) {
      const { data, error } = await serviceClient().rpc(name, params);
      if (error) throw new Error("rpc unavailable");
      return data;
    },
    async rpcAsUser(name, params, token) {
      const client = createClient(url, anon, {
        ...options,
        global: {
          ...options.global,
          headers: { Authorization: `Bearer ${token}` },
        },
      });
      const { data, error } = await client.rpc(name, params);
      if (error) throw new Error("rpc unavailable");
      return data;
    },
  },
));
