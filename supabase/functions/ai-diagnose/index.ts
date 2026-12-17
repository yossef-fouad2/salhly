import { createClient } from "npm:@supabase/supabase-js@2.108.0";
import { createHandler } from "./handler.ts";

const url = Deno.env.get("SUPABASE_URL") ?? "";
const anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
// Bound Auth/PostgREST failures as well as provider requests. Never log bodies/tokens.
const boundedFetch: typeof fetch = (input, init) =>
  fetch(input, {
    ...init,
    signal: AbortSignal.any([
      AbortSignal.timeout(8000),
      ...(init?.signal ? [init.signal] : []),
    ]),
  });
const options = {
  auth: { persistSession: false, autoRefreshToken: false },
  global: { fetch: boundedFetch },
};
Deno.serve(createHandler({
  apiKey: Deno.env.get("GEMINI_API_KEY") ?? "",
  model: Deno.env.get("GEMINI_MODEL") ?? "",
  ready: Boolean(url && anon && service),
}, {
  async user(token) {
    const client = createClient(url, anon, options);
    const { data, error } = await client.auth.getUser(token);
    if (error) {
      if (!error.status || error.status >= 500 || error.status === 429) {
        throw new Error("auth unavailable");
      }
      return null;
    }
    return data.user?.id ?? null;
  },
  async role(id) {
    const { data, error } = await createClient(url, service, options).from(
      "profiles",
    ).select("role").eq("id", id).maybeSingle();
    if (error) throw new Error("profile unavailable");
    return data?.role ?? null;
  },
  async quota(id) {
    const { data, error } = await createClient(url, service, options).rpc(
      "consume_ai_assistance_quota",
      { p_user_id: id },
    );
    if (error || typeof data !== "boolean") {
      throw new Error("quota unavailable");
    }
    return data;
  },
  async categories() {
    const { data, error } = await createClient(url, service, options).from(
      "service_categories",
    ).select("slug").eq("is_active", true).order("slug");
    if (error || !data) throw new Error("catalog unavailable");
    return data.map((item) => item.slug as string);
  },
  async security({ actorId, patternIds, locale }) {
    const { error } = await createClient(url, service, options).rpc(
      "security_record_event",
      {
        p_event_type: "AI_INPUT_FLAGGED",
        p_actor_id: actorId,
        p_target_type: "ai_diagnosis",
        p_target_id: null,
        p_source: "edge.ai",
        p_severity: "HIGH",
        p_outcome: "FAILURE",
        p_description:
          "Instruction-injection-like pattern detected in AI input",
        p_metadata: { pattern_ids: patternIds, locale },
        p_correlation_id: null,
        p_source_event_id: null,
        p_trust_level: "trusted",
      },
    );
    if (error) throw new Error("security telemetry unavailable");
  },
  async containment(actorId, signal) {
    const { data, error } = await createClient(url, service, options).rpc(
      "security_check_ai_request",
      { p_actor_id: actorId, p_signal: signal },
    );
    if (error || !Number.isInteger(data) || data < 0 || data > 300) {
      throw new Error("security containment unavailable");
    }
    return data;
  },
  fetch,
}));
