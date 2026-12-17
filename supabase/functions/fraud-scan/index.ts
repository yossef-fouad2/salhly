import { createHandler } from "./handler.ts";

Deno.serve(createHandler({
  scanSecret: Deno.env.get("FRAUD_SCAN_SECRET") ?? "",
  supabaseUrl: Deno.env.get("SUPABASE_URL") ?? "",
  serviceRoleKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
}));
