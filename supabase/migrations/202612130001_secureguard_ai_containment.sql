begin;

create or replace function public.security_check_ai_request(
  p_actor_id uuid, p_signal text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  bucket_name constant text := 'ai_request_containment';
  current_time_value timestamptz;
  state salahly_private.security_rate_windows%rowtype;
begin
  if p_actor_id is null or (p_signal is not null and
    p_signal not in ('invalid_request', 'instruction_pattern')) then
    raise exception using errcode = '22023', message = 'Invalid AI security signal';
  end if;

  -- Serialize decisions for this account across Edge Function instances.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(bucket_name || ':' || p_actor_id::text, 0)
  );
  current_time_value := pg_catalog.clock_timestamp();
  select * into state from salahly_private.security_rate_windows
    where actor_id = p_actor_id and bucket = bucket_name;

  if state.hit_count >= 3 and state.last_hit_at + interval '5 minutes' > current_time_value then
    return ceil(extract(epoch from state.last_hit_at + interval '5 minutes' - current_time_value))::integer;
  end if;
  if p_signal is null then return 0; end if;

  if not found or state.hit_count >= 3 or state.window_started_at + interval '5 minutes' <= current_time_value then
    state.window_started_at := current_time_value;
    state.hit_count := 0;
  end if;
  state.hit_count := state.hit_count + 1;

  insert into salahly_private.security_rate_windows
    (actor_id, bucket, window_started_at, window_seconds, hit_count, last_hit_at)
  values (p_actor_id, bucket_name, state.window_started_at, 300, state.hit_count, current_time_value)
  on conflict (actor_id, bucket) do update set
    window_started_at = excluded.window_started_at,
    hit_count = excluded.hit_count,
    last_hit_at = excluded.last_hit_at;

  if state.hit_count < 3 then return 0; end if;
  perform public.security_record_event(
    'SUSPICIOUS_REQUEST', p_actor_id, 'ai_diagnosis', null, 'edge.ai', 'MEDIUM', 'DENIED',
    'AI diagnosis temporarily rate limited after repeated suspicious requests',
    pg_catalog.jsonb_build_object('signal', p_signal, 'attempt_count', state.hit_count,
      'action', 'temporary_rate_limit', 'duration_seconds', 300),
    null, null, 'trusted'
  );
  return 300;
end;
$function$;

alter function public.security_check_ai_request(uuid, text) owner to postgres;
revoke all on function public.security_check_ai_request(uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.security_check_ai_request(uuid, text) to service_role;

commit;
