-- Run on a test project after 202611270001_fraud_detection.sql. All fixtures roll back.
begin;
set local search_path = '';

do $access$
declare api_role text; bad_end timestamptz;
begin
  if not (select relrowsecurity and relforcerowsecurity from pg_catalog.pg_class
    where oid = 'salahly_private.fraud_flags'::regclass) then raise exception 'FAIL: flags require RLS'; end if;
  foreach api_role in array array['anon', 'authenticated', 'service_role'] loop
    if pg_catalog.has_table_privilege(api_role, 'salahly_private.fraud_flags', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
      or pg_catalog.has_any_column_privilege(api_role, 'salahly_private.fraud_flags', 'SELECT,INSERT,UPDATE,REFERENCES')
      or pg_catalog.has_function_privilege(api_role, 'public.scan_fraud_signals(timestamptz)', 'EXECUTE')
        <> (api_role = 'service_role') then raise exception 'FAIL: unexpected grants for %', api_role; end if;
    execute pg_catalog.format('set local role %I', api_role);
    begin
      perform 1 from salahly_private.fraud_flags;
      raise exception 'FAIL: % could read private flags', api_role;
    exception when insufficient_privilege then null; end;
    if api_role <> 'service_role' then
      begin
        perform public.scan_fraud_signals();
        raise exception 'FAIL: % could trigger a scan', api_role;
      exception when insufficient_privilege then null; end;
    end if;
    set local role postgres;
  end loop;
  raise notice 'PASS: private flags and service-role-only scan';
  foreach bad_end in array array[null, 'infinity'::timestamptz, pg_catalog.clock_timestamp() + interval '1 hour'] loop
    begin
      perform public.scan_fraud_signals(bad_end);
      raise exception 'FAIL: accepted invalid scan end';
    exception when invalid_parameter_value then null; end;
  end loop;
  raise notice 'PASS: invalid or future scan ends rejected';
end;
$access$;

create function pg_temp.fraud_test_user(p_role text, p_category uuid default null)
returns uuid language plpgsql as $function$
declare id uuid := gen_random_uuid(); document text; verification jsonb;
begin
  insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    values (id, 'authenticated', 'authenticated', id || '@example.invalid', '{}',
      jsonb_build_object('full_name', 'Synthetic fraud test', 'role', p_role), now(), now());
  if p_role = 'provider' then
    perform set_config('request.jwt.claim.sub', id::text, true);
    perform public.save_provider_onboarding(id, 'Synthetic provider for rollback-only screening tests.',
      array[p_category], array['Cairo'], '[{"weekday":1,"start_minute":480,"end_minute":1080}]');
    document := id || '/' || replace(gen_random_uuid()::text, '-', '') || '.jpg';
    insert into storage.objects(bucket_id, name, owner_id, metadata)
      values ('provider-verification', document, id::text, '{"mimetype":"image/jpeg","size":1}');
    verification := public.submit_provider_verification(id, document, true);
    perform public.review_provider_verification((verification #>> '{verification,id}')::uuid, 'verified', null, 'rollback test');
  end if;
  return id;
end;
$function$;

do $request_rules$
declare
  burst uuid := pg_temp.fraud_test_user('customer'); slow uuid := pg_temp.fraud_test_user('customer');
  prior uuid := pg_temp.fraud_test_user('customer'); tied uuid := pg_temp.fraud_test_user('customer');
  start_at timestamptz := '2020-08-12 00:00:00+00'; added integer; original jsonb;
begin
  -- Historical requests as postgres allow exact boundary tests without sleeps or disabled triggers.
  insert into public.service_requests(id, customer_id, category_id, category_name_en, category_name_ar, category_icon_key,
    title, description, city, address, consented_at, created_at)
  select gen_random_uuid(), owner_id, c.id, c.name_en, c.name_ar, c.icon_key,
    'Test repair', 'Synthetic request only', 'Cairo', 'Test address', start_at + delta, start_at + delta
  from (values (burst, array[-540,-420,-300,-180,60]), (slow, array[60,180,300,540,661]),
    (prior, array[-600,-590,-580,-570,-560,660]), (tied, array[86400,86400,86400,86400,86400,86401])) actors(owner_id, offsets)
  cross join lateral (select unnest(offsets) * interval '1 second' as delta) times
  cross join public.service_categories c where c.slug = 'plumbing';

  set local role service_role;
  added := public.scan_fraud_signals(start_at + interval '24 hours');
  set local role postgres;
  if added <> 2 or not exists (select 1 from salahly_private.fraud_flags where rule_code = 'request_burst'
    and customer_id = burst and provider_id is null and event_at = start_at + interval '1 minute'
    and evidence = '{"last_5_span_seconds":600}'::jsonb)
    or not exists (select 1 from salahly_private.fraud_flags where rule_code = 'request_burst' and customer_id = tied
      and event_id = (select id from public.service_requests where customer_id = tied and created_at = start_at + interval '24 hours'
        order by id desc limit 1) and evidence = '{"last_5_span_seconds":0}'::jsonb)
    or exists (select 1 from salahly_private.fraud_flags where customer_id in (slow, prior)) then
    raise exception 'FAIL: request threshold, window, tie ordering, or customer isolation';
  end if;
  raise notice 'PASS: exact threshold, cross-boundary history, ties, out-of-window and unrelated requests';

  update salahly_private.fraud_flags f set dismissed_at = clock_timestamp() where f.customer_id = burst
    returning to_jsonb(f) into strict original;
  if public.scan_fraud_signals(start_at + interval '24 hours') <> 0 then raise exception 'FAIL: duplicate scan'; end if;
  if (select to_jsonb(f) from salahly_private.fraud_flags f where f.customer_id = burst) is distinct from original
    or public.scan_fraud_signals(start_at + interval '24 hours 1 second') <> 1 then
    raise exception 'FAIL: dismissal changed or overlapping scan missed a new event';
  end if;
  raise notice 'PASS: repeat scans preserve evidence and dismissal; overlapping scans capture new events';
end;
$request_rules$;

-- Exercise the real verified-provider, booking, completion and review writers. The
-- detector never receives a customer-supplied rating, provider ID or duration.
create function pg_temp.fraud_test_rating(customer uuid, provider uuid, category uuid, minutes integer, stars integer)
returns uuid language plpgsql as $function$
declare req uuid := gen_random_uuid(); quote jsonb; job uuid;
begin
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', customer::text, true);
  perform public.submit_service_request(req, category, 'Test repair', 'Synthetic issue for screening', 'Cairo', 'Test address', null, '[]', true);
  perform public.publish_request_listing(req, 'Synthetic public summary', 'Cairo', true);
  perform set_config('request.jwt.claim.sub', provider::text, true);
  quote := public.save_provider_quote(req, 12500, 'EGP', minutes, '', 0);
  perform set_config('request.jwt.claim.sub', customer::text, true);
  job := (public.accept_provider_quote((quote ->> 'id')::uuid, 1, true) ->> 'id')::uuid;
  perform set_config('request.jwt.claim.sub', provider::text, true);
  perform public.transition_service_job(job, 'selected', 'in_progress');
  perform public.transition_service_job(job, 'in_progress', 'awaiting_confirmation');
  perform set_config('request.jwt.claim.sub', customer::text, true);
  perform public.transition_service_job(job, 'awaiting_confirmation', 'completed');
  if stars is not null then
    perform public.submit_service_job_review(job, stars);
    perform public.submit_service_job_review(job, stars);
  end if;
  set local role postgres;
  return job;
end;
$function$;

do $review_rules$
declare
  category uuid := (select id from public.service_categories where slug = 'plumbing');
  a uuid := pg_temp.fraud_test_user('customer'); b uuid := pg_temp.fraud_test_user('customer');
  p uuid := pg_temp.fraud_test_user('provider', category); q uuid := pg_temp.fraud_test_user('provider', category);
  third_high uuid; third_low uuid; unrated uuid; review_count integer;
begin
  perform pg_temp.fraud_test_rating(a, p, category, 59, 5);
  perform pg_temp.fraud_test_rating(a, p, category, 60, 1);
  perform pg_temp.fraud_test_rating(a, p, category, 60, 3);
  perform pg_temp.fraud_test_rating(b, p, category, 59, 5);
  perform pg_temp.fraud_test_rating(a, q, category, 59, 5);
  perform pg_temp.fraud_test_rating(a, p, category, 59, 5);
  third_high := pg_temp.fraud_test_rating(a, p, category, 60, 5);
  perform pg_temp.fraud_test_rating(a, p, category, 60, 1);
  third_low := pg_temp.fraud_test_rating(a, p, category, 60, 1);
  unrated := pg_temp.fraud_test_rating(a, p, category, 60, null);
  select count(*) into review_count from public.service_job_reviews where customer_id in (a,b);

  set local role service_role;
  perform public.scan_fraud_signals();
  if public.scan_fraud_signals() <> 0 then raise exception 'FAIL: default scan duplicated flags'; end if;
  set local role postgres;
  if (select count(*) from salahly_private.fraud_flags where rule_code = 'repeated_extreme_reviews' and customer_id in (a,b)) <> 2
    or not exists (select 1 from salahly_private.fraud_flags where rule_code = 'repeated_extreme_reviews' and customer_id = a
      and provider_id = p and event_id = third_high and evidence->>'rating' = '5')
    or not exists (select 1 from salahly_private.fraud_flags where rule_code = 'repeated_extreme_reviews' and customer_id = a
      and provider_id = p and event_id = third_low and evidence->>'rating' = '1') then
    raise exception 'FAIL: review grouping, rating direction, or idempotent review retries';
  end if;
  if (select count(*) from salahly_private.fraud_flags where rule_code = 'rapid_five_star_job' and customer_id in (a,b)) <> 1
    or not exists (select 1 from salahly_private.fraud_flags where rule_code = 'rapid_five_star_job' and event_id = third_high
      and evidence->>'quoted_minutes' = '60' and (evidence->>'acceptance_to_completion_seconds')::numeric between 0 and 300)
    or exists (select 1 from salahly_private.fraud_flags where event_id = unrated) then
    raise exception 'FAIL: rapid completion must have both a long quote and a five-star review';
  end if;
  if review_count <> 9 or (select count(*) from public.service_job_reviews where customer_id in (a,b)) <> review_count
    or exists (select 1 from public.service_jobs where customer_id in (a,b) and status <> 'completed') then
    raise exception 'FAIL: screening changed marketplace data';
  end if;
  raise notice 'PASS: distinct-job reviews, correct participants/direction, overlapping rules and no automatic penalties';
  raise notice 'PASS: all Salahly fraud detection checks passed';
end;
$review_rules$;
rollback;
