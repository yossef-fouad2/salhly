begin;

do $test$
declare
  actor uuid := pg_catalog.gen_random_uuid();
  peer uuid := pg_catalog.gen_random_uuid();
  events integer;
begin
  if has_function_privilege('anon', 'public.security_check_ai_request(uuid,text)', 'execute')
    or has_function_privilege('authenticated', 'public.security_check_ai_request(uuid,text)', 'execute')
    or not has_function_privilege('service_role', 'public.security_check_ai_request(uuid,text)', 'execute') then
    raise exception 'Unexpected AI containment RPC permissions';
  end if;

  if public.security_check_ai_request(actor) <> 0
    or public.security_check_ai_request(actor, 'invalid_request') <> 0 then
    raise exception 'Initial requests must not start a cooldown';
  end if;
  if public.security_check_ai_request(actor, 'instruction_pattern') <> 0 then
    raise exception 'Second signal must not start a cooldown';
  end if;
  if public.security_check_ai_request(actor, 'invalid_request') <> 300 then
    raise exception 'Third signal must start a five-minute cooldown';
  end if;
  if public.security_check_ai_request(actor) not between 1 and 300
    or public.security_check_ai_request(actor, 'invalid_request') not between 1 and 300
    or public.security_check_ai_request(peer) <> 0 then
    raise exception 'Cooldown must apply only to the affected account';
  end if;

  select count(*) into events from public.security_events
    where actor_id = actor and event_type = 'SUSPICIOUS_REQUEST'
      and source = 'edge.ai' and trust_level = 'trusted'
      and metadata = '{"signal":"invalid_request","attempt_count":3,"action":"temporary_rate_limit","duration_seconds":300}'::jsonb;
  if events <> 1 then raise exception 'Expected one trusted containment event'; end if;

  perform public.security_run_detection(null);
  if not exists (
    select 1 from public.security_alerts a join public.security_events e on a.event_id = e.id
      where a.rule_id = 'R05' and e.actor_id = actor and e.source = 'edge.ai'
  ) then raise exception 'Expected an R05 alert'; end if;

  update salahly_private.security_rate_windows set last_hit_at = clock_timestamp() - interval '5 minutes'
    where actor_id = actor and bucket = 'ai_request_containment';
  if public.security_check_ai_request(actor) <> 0
    or public.security_check_ai_request(actor, 'invalid_request') <> 0 then
    raise exception 'Expired cooldown must not block or carry over prior signals';
  end if;
  raise notice 'PASS: AI containment checks passed';
end;
$test$;

rollback;
