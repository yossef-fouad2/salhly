-- SecureGuard detection window catch-up.
--
-- The first evaluator only scanned the aligned window that contained "now". An
-- event created in the last seconds of a window was therefore missed whenever
-- the next detection run happened after the boundary: the following runs only
-- looked at the newer window. Low-volume rules (R04/R05/R06) could silently
-- never alert.
--
-- Each cycle now evaluates the current aligned window and the immediately
-- preceding one. Each window keeps its own `window_start`, so the existing
-- unique (rule_id, dedupe_key, window_start) constraint still prevents
-- duplicate alerts, and late events are caught by the next scheduled run.
--
-- Operational limit: the scheduler must run at least once per rule window
-- (R01/R03/R04/R05: 300s, R02/R06: 600s). A longer outage can still skip a
-- window, which is documented rather than hidden.
begin;
set local search_path = '';

create or replace function salahly_private.security_evaluate_rules(p_correlation_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  rule record;
  grp record;
  evaluated integer := 0;
  created integer := 0;
  affected integer;
  window_begin timestamptz;
  base_score integer;
  step_score integer;
  risk integer;
  computed_severity text;
  explanation text;
  alert_title text;
begin
  perform pg_catalog.pg_advisory_xact_lock(7623541);
  for rule in select * from public.detection_rules where enabled order by id loop
    evaluated := evaluated + 1;
    -- Current window plus the previous one, so events that arrived just before
    -- a boundary are still evaluated on the next cycle.
    for window_offset in 0..1 loop
      window_begin := pg_catalog.to_timestamp(
        pg_catalog.floor(extract(epoch from pg_catalog.clock_timestamp()) / rule.time_window_seconds)
        * rule.time_window_seconds
      ) - pg_catalog.make_interval(secs => window_offset * rule.time_window_seconds);
      for grp in
        select
          coalesce(event.actor_id::text, 'global') as dedupe_key,
          pg_catalog.count(*)::integer as event_count,
          (pg_catalog.array_agg(event.id order by event.created_at desc, event.id desc))[1] as latest_event_id
        from public.security_events as event
        where event.event_type = rule.event_type
          and event.created_at >= window_begin
          and event.created_at < window_begin + pg_catalog.make_interval(secs => rule.time_window_seconds)
          and event.trust_level in ('trusted', 'platform')
        group by coalesce(event.actor_id::text, 'global')
        having pg_catalog.count(*) >= rule.threshold
      loop
        base_score := coalesce((rule.configuration ->> 'base_risk_score')::integer, 40);
        step_score := coalesce((rule.configuration ->> 'score_per_excess')::integer, 5);
        risk := least(100, greatest(0, base_score + greatest(0, grp.event_count - rule.threshold) * step_score));
        computed_severity := case
          when risk >= 75 then 'CRITICAL'
          when risk >= 50 then 'HIGH'
          when risk >= 25 then 'MEDIUM'
          else 'LOW' end;
        explanation := pg_catalog.format(
          'Base %s + (%s excess events x %s per event) = %s/100. Severity band: %s.',
          base_score, greatest(0, grp.event_count - rule.threshold), step_score, risk, computed_severity
        );
        alert_title := coalesce(rule.configuration ->> 'title', rule.rule_name);
        insert into public.security_alerts (
          event_id, rule_id, alert_type, severity, risk_score, title, description,
          status, dedupe_key, window_start, score_explanation, created_at
        ) values (
          grp.latest_event_id, rule.id, rule.alert_type, computed_severity, risk,
          pg_catalog.left(alert_title, 160),
          pg_catalog.left(pg_catalog.format(
            '%s matched %s trusted events in a %s-second window for %s. This is a detection signal, not proof of compromise.',
            rule.rule_name, grp.event_count, rule.time_window_seconds, grp.dedupe_key
          ), 1000),
          'NEW', grp.dedupe_key, window_begin, pg_catalog.left(explanation, 500),
          pg_catalog.clock_timestamp()
        )
        on conflict (rule_id, dedupe_key, window_start) do nothing;
        get diagnostics affected = row_count;
        created := created + affected;
      end loop;
    end loop;
  end loop;
  return pg_catalog.jsonb_build_object(
    'evaluated_rules', evaluated,
    'alerts_created', created,
    'correlation_id', p_correlation_id
  );
end;
$function$;
alter function salahly_private.security_evaluate_rules(uuid) owner to postgres;
revoke all privileges on function salahly_private.security_evaluate_rules(uuid)
  from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';
commit;
