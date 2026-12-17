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
          AbortSignal.timeout(20_000),
          ...(init?.signal ? [init.signal] : []),
        ]),
      }),
  },
};

const serviceClient = () => createClient(url, service, options);
const userClient = (token: string) =>
  createClient(url, anon, {
    ...options,
    global: {
      ...options.global,
      headers: { Authorization: `Bearer ${token}` },
    },
  });

Deno.serve(createHandler(
  {
    supabaseUrl: url,
    serviceRoleKey: service,
    detectionSecret: Deno.env.get("SECURITY_DETECT_SECRET") ?? "",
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
    async isAdmin(token) {
      const { data, error } = await userClient(token).rpc(
        "security_admin_status",
      );
      if (error) throw new Error("admin check unavailable");
      return data === true;
    },
    async runAsService() {
      const { data, error } = await serviceClient().rpc(
        "security_run_detection",
        { p_correlation_id: null },
      );
      if (error) throw new Error("detection unavailable");
      return data;
    },
    async runAsAdmin(token) {
      const { data, error } = await userClient(token).rpc(
        "security_run_detection_admin",
      );
      if (error) throw new Error("detection unavailable");
      return data;
    },
  },
));
