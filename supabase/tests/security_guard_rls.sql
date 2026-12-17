-- SecureGuard rollback suite. Runs against the disposable local PostgreSQL
-- cluster created by run_local.mjs, never against a hosted project.
begin;
set local search_path = public, pg_temp;

create or replace function pg_temp.sg_assert(p_condition boolean, p_message text)
returns void language plpgsql as $function$
begin
  if p_condition is not true then
    raise exception 'FAIL: %', p_message;
  end if;
  raise notice 'PASS: %', p_message;
end;
$function$;

create or replace function pg_temp.sg_expect_error(p_sql text, p_state text)
returns void language plpgsql as $function$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlstate = p_state then
      raise notice 'PASS: expected SQLSTATE %', p_state;
      return;
    end if;
    raise;
  end;
  raise exception 'FAIL: expected SQLSTATE %, statement succeeded', p_state;
end;
$function$;

create or replace function pg_temp.sg_as(p_user uuid)
returns void language plpgsql as $function$
begin
  perform pg_catalog.set_config('request.jwt.claim.sub', p_user::text, true);
  perform pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
end;
$function$;

create or replace function pg_temp.sg_reset()
returns void language plpgsql as $function$
begin
  reset role;
  perform pg_catalog.set_config('request.jwt.claim.sub', '', true);
  perform pg_catalog.set_config('request.jwt.claim.role', '', true);
end;
$function$;

do $fixtures$
declare
  admin_id uuid := pg_catalog.gen_random_uuid();
  customer_a uuid := pg_catalog.gen_random_uuid();
  customer_b uuid := pg_catalog.gen_random_uuid();
  burst_customer uuid := pg_catalog.gen_random_uuid();
  provider_id uuid := pg_catalog.gen_random_uuid();
  category_id uuid;
  request_b uuid := pg_catalog.gen_random_uuid();
  i integer;
begin
  insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values
    (admin_id, 'authenticated', 'authenticated', 'sg-admin@example.invalid',
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{"full_name":"SecureGuard Admin","role":"customer"}'::jsonb, now(), now()),
    (customer_a, 'authenticated', 'authenticated', 'sg-a@example.invalid',
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{"full_name":"SecureGuard Customer A","role":"customer"}'::jsonb, now(), now()),
    (customer_b, 'authenticated', 'authenticated', 'sg-b@example.invalid',
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{"full_name":"SecureGuard Customer B","role":"customer"}'::jsonb, now(), now()),
    (burst_customer, 'authenticated', 'authenticated', 'sg-burst@example.invalid',
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{"full_name":"SecureGuard Burst Customer","role":"customer"}'::jsonb, now(), now()),
    (provider_id, 'authenticated', 'authenticated', 'sg-provider@example.invalid',
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{"full_name":"SecureGuard Provider","role":"provider"}'::jsonb, now(), now());

  insert into public.security_admins (user_id) values (admin_id) on conflict do nothing;

  select id into category_id from public.service_categories where slug = 'plumbing';
  insert into public.service_requests
    (id, customer_id, category_id, category_name_en, category_name_ar,
     category_icon_key, title, description, city, address, status,
     consented_at, created_at)
  values
    (request_b, customer_b, category_id, 'Plumbing', 'Plumbing', 'plumbing',
     'Synthetic leak under the sink', 'A controlled fixture for BOLA monitoring.',
     'Cairo', '12 SecureGuard Street', 'open', now(), now());

  -- Five trusted request creations cross the configured burst counter.
  for i in 1..5 loop
    insert into public.service_requests
      (id, customer_id, category_id, category_name_en, category_name_ar,
       category_icon_key, title, description, city, address, status,
       consented_at, created_at)
    values
      (pg_catalog.gen_random_uuid(), burst_customer, category_id, 'Plumbing', 'Plumbing', 'plumbing',
       'Synthetic burst request ' || i, 'A controlled fixture for resource abuse monitoring.',
       'Cairo', '13 SecureGuard Street', 'open', now(), now());
  end loop;

  perform pg_catalog.set_config('sg.admin', admin_id::text, true);
  perform pg_catalog.set_config('sg.customer_a', customer_a::text, true);
  perform pg_catalog.set_config('sg.customer_b', customer_b::text, true);
  perform pg_catalog.set_config('sg.burst_customer', burst_customer::text, true);
  perform pg_catalog.set_config('sg.request_b', request_b::text, true);
end;
$fixtures$;

-- ---------------------------------------------------------------------------
-- Client write protection and RLS.
-- ---------------------------------------------------------------------------
do $write_protection$
declare
  customer_a uuid := pg_catalog.current_setting('sg.customer_a')::uuid;
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
begin
  perform pg_temp.sg_as(customer_a);
  perform pg_temp.sg_expect_error(
    $sql$insert into public.security_events(event_type, source, severity, outcome, description)
      values ('ACCESS_DENIED','client','MEDIUM','DENIED','forged')$sql$,
    '42501'
  );
  perform pg_temp.sg_expect_error(
    $sql$insert into public.security_alerts(event_id, rule_id, alert_type, severity, risk_score, title, description, dedupe_key, window_start, score_explanation)
      select id,'R01','BRUTE_FORCE','CRITICAL',99,'forged','forged','forged',now(),'forged' from public.security_events limit 1$sql$,
    '42501'
  );
  perform pg_temp.sg_expect_error(
    $sql$insert into public.detection_rules(id,rule_name,alert_type,description,event_type,threshold,time_window_seconds,severity)
      values('R99','forged','forged','forged','ACCESS_DENIED',1,60,'LOW')$sql$,
    '42501'
  );
  perform pg_temp.sg_expect_error(
    $sql$insert into public.incident_history(alert_id,administrator_id,action,previous_status,new_status)
      select id, auth.uid(), 'RESOLVED', 'NEW', 'RESOLVED' from public.security_alerts limit 1$sql$,
    '42501'
  );
  perform pg_temp.sg_expect_error(
    $sql$update public.security_alerts set status = 'FALSE_POSITIVE'$sql$,
    '42501'
  );
  perform pg_temp.sg_expect_error(
    $sql$delete from public.security_events$sql$,
    '42501'
  );
  perform pg_temp.sg_assert(
    (select count(*) from public.security_events) = 0
      and (select count(*) from public.security_alerts) = 0
      and (select count(*) from public.detection_rules) = 0
      and (select count(*) from public.incident_history) = 0,
    'non-administrators cannot read security evidence, alerts, rules, or history'
  );
  perform pg_temp.sg_assert(public.security_is_admin() is false, 'customer is not a security administrator');

  perform pg_temp.sg_as(admin_id);
  perform pg_temp.sg_assert(
    (select count(*) from public.detection_rules) = 6,
    'administrator can read the seeded detection rules through RLS'
  );
  perform pg_temp.sg_expect_error(
    $sql$update public.detection_rules set threshold = 1 where id = 'R01'$sql$,
    '42501'
  );
  perform pg_temp.sg_expect_error(
    $sql$update public.security_alerts set risk_score = 100$sql$,
    '42501'
  );
  perform pg_temp.sg_expect_error(
    $sql$delete from public.incident_history$sql$,
    '42501'
  );
  perform pg_temp.sg_expect_error(
    $sql$select public.security_record_event('ACCESS_DENIED',null::uuid,null,null,'client','LOW','DENIED','forged','{}'::jsonb,null,null,'trusted')$sql$,
    '42501'
  );
  perform pg_temp.sg_reset();
end;
$write_protection$;

-- ---------------------------------------------------------------------------
-- Unverified client telemetry is stored, tagged, bounded and sanitized.
-- ---------------------------------------------------------------------------
do $client_telemetry$
declare
  customer_a uuid := pg_catalog.current_setting('sg.customer_a')::uuid;
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
  event_id uuid;
  saved_metadata jsonb;
begin
  perform pg_temp.sg_as(customer_a);
  event_id := public.security_report_client_event(
    'AUTH_LOGIN_FAILURE', 'auth_session', null, 'Client observed a failed sign-in',
    '{"attempt":1,"password":"hunter2","access_token":"eyJhbGciOiJIUzI1NiJ9.payload.signature","email":"a@example.invalid"}'::jsonb,
    null
  );
  perform pg_temp.sg_assert(event_id is not null, 'client telemetry was accepted for an allowlisted event type');
  perform pg_temp.sg_reset();

  select metadata into saved_metadata from public.security_events where id = event_id;
  perform pg_temp.sg_assert(
    saved_metadata = '{"attempt":1}'::jsonb,
    'client telemetry strips credentials and personal identifiers from metadata'
  );
  perform pg_temp.sg_assert(
    (select trust_level = 'unverified' and source = 'client' and severity = 'LOW'
      from public.security_events where id = event_id),
    'client telemetry is forced to unverified/low source classification'
  );

  perform pg_temp.sg_as(customer_a);
  perform pg_temp.sg_expect_error(
    $sql$select public.security_report_client_event('ROLE_CHANGE_SUCCESS', null, null, 'forged', '{}'::jsonb, null)$sql$,
    '22023'
  );
  perform pg_temp.sg_reset();

  perform pg_temp.sg_as(admin_id);
  perform pg_temp.sg_assert(
    (select count(*) from public.security_events where id = event_id) = 1,
    'administrator can inspect unverified client telemetry separately'
  );
  perform pg_temp.sg_reset();
end;
$client_telemetry$;

-- ---------------------------------------------------------------------------
-- Auth audit ingestion, brute-force detection and idempotency.
-- ---------------------------------------------------------------------------
do $auth_bruteforce$
declare
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
  attacker uuid := pg_catalog.current_setting('sg.customer_a')::uuid;
  i integer;
  result jsonb;
  first_alert_id uuid;
begin
  -- GoTrue-shaped audit table. The migration reads it dynamically when present.
  create table auth.audit_log_entries (
    id uuid primary key,
    payload jsonb not null,
    created_at timestamptz,
    ip_address text
  );
  for i in 1..5 loop
    insert into auth.audit_log_entries(id, payload, created_at)
    values (
      pg_catalog.gen_random_uuid(),
      pg_catalog.jsonb_build_object('action', 'login_failed', 'actor_id', attacker::text, 'provider', 'email'),
      pg_catalog.clock_timestamp()
    );
  end loop;

  perform pg_temp.sg_as(admin_id);
  result := public.security_run_detection_admin();
  perform pg_temp.sg_reset();

  perform pg_temp.sg_assert(
    (result ->> 'started')::boolean and (result ->> 'auth_audit_processed')::integer = 5,
    'auth audit ingestion processed five platform events'
  );
  perform pg_temp.sg_assert(
    (select count(*) from public.security_events
      where event_type = 'AUTH_LOGIN_FAILURE' and trust_level = 'platform'
        and source = 'auth.audit' and actor_id = attacker) = 5,
    'platform auth failures are stored without credentials or email addresses'
  );
  select id into first_alert_id from public.security_alerts where rule_id = 'R01';
  perform pg_temp.sg_assert(first_alert_id is not null, 'R01 created a brute-force alert');
  perform pg_temp.sg_assert(
    (select risk_score = 60 and severity = 'HIGH' and status = 'NEW'
      from public.security_alerts where id = first_alert_id),
    'R01 risk score and severity band are transparent and deterministic'
  );
  perform pg_temp.sg_assert(
    (select score_explanation like 'Base 60 + (0 excess events x 8 per event) = 60/100.%'
      from public.security_alerts where id = first_alert_id),
    'R01 stores an explainable risk-score calculation'
  );

  perform pg_temp.sg_as(admin_id);
  perform public.security_run_detection_admin();
  perform pg_temp.sg_reset();
  perform pg_temp.sg_assert(
    (select count(*) from public.security_alerts where rule_id = 'R01') = 1,
    're-running detection in the same window does not duplicate the alert'
  );
end;
$auth_bruteforce$;

-- ---------------------------------------------------------------------------
-- BOLA/IDOR and repeated permission abuse.
-- ---------------------------------------------------------------------------
do $bola$
declare
  customer_a uuid := pg_catalog.current_setting('sg.customer_a')::uuid;
  customer_b uuid := pg_catalog.current_setting('sg.customer_b')::uuid;
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
  request_b uuid := pg_catalog.current_setting('sg.request_b')::uuid;
  result jsonb;
  i integer;
begin
  perform pg_temp.sg_as(customer_a);
  for i in 1..5 loop
    perform pg_temp.sg_assert(
      public.get_service_request(request_b) is null,
      'customer A receives NULL for customer B service request ' || i
    );
  end loop;
  perform pg_temp.sg_reset();

  perform pg_temp.sg_assert(
    (select count(*) from public.security_events
      where event_type = 'UNAUTHORIZED_RESOURCE_ACCESS' and actor_id = customer_a
        and target_id = request_b::text and trust_level = 'trusted') = 5,
    'verified non-owner reads are recorded without exposing request content'
  );

  perform pg_temp.sg_as(customer_b);
  perform pg_temp.sg_assert(
    public.get_service_request(request_b) is not null,
    'the legitimate owner still reads the request normally'
  );
  perform pg_temp.sg_reset();

  perform pg_temp.sg_as(admin_id);
  result := public.security_run_detection_admin();
  perform pg_temp.sg_reset();

  perform pg_temp.sg_assert(
    (select count(*) from public.security_alerts where rule_id = 'R02') = 1,
    'R02 generated a BOLA/IDOR alert at the configured threshold'
  );
  perform pg_temp.sg_assert(
    (select risk_score = 85 and severity = 'CRITICAL' from public.security_alerts where rule_id = 'R02'),
    'R02 risk score increases transparently with excess events'
  );
  perform pg_temp.sg_assert(
    (select count(*) from public.security_alerts where rule_id = 'R03') = 1,
    'R03 generated a repeated-permission-abuse alert at five denials'
  );
  perform pg_temp.sg_assert(
    (select risk_score = 45 from public.security_alerts where rule_id = 'R03'),
    'R03 uses its configured base score for the threshold-crossing event'
  );
end;
$bola$;

-- ---------------------------------------------------------------------------
-- Privilege escalation and rule-change authorization.
-- ---------------------------------------------------------------------------
do $privilege_escalation$
declare
  customer_a uuid := pg_catalog.current_setting('sg.customer_a')::uuid;
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
  result jsonb;
begin
  perform pg_temp.sg_as(customer_a);
  result := public.security_grant_admin(customer_a, 'synthetic escalation attempt');
  perform pg_temp.sg_assert((result ->> 'granted')::boolean is false, 'customer cannot grant administrator access');
  result := public.security_update_detection_rule('R01', false, null, null, null, null);
  perform pg_temp.sg_assert((result ->> 'updated')::boolean is false, 'customer cannot change detection rules');
  perform pg_temp.sg_reset();

  perform pg_temp.sg_assert(
    (select count(*) from public.security_events where event_type = 'ROLE_CHANGE_ATTEMPT' and actor_id = customer_a) = 2,
    'verified privilege-escalation attempts are recorded as trusted events'
  );
  perform pg_temp.sg_assert(
    not exists (select 1 from public.security_admins where user_id = customer_a),
    'the denied grant did not create an administrator'
  );

  perform pg_temp.sg_as(admin_id);
  perform public.security_run_detection_admin();
  perform pg_temp.sg_assert(
    (select count(*) from public.security_alerts where rule_id = 'R04') = 1,
    'R04 generated a critical privilege-escalation alert'
  );
  perform pg_temp.sg_assert(
    (select risk_score = 92 and severity = 'CRITICAL' from public.security_alerts where rule_id = 'R04'),
    'R04 risk score reflects two attempts with a critical base score'
  );

  result := public.security_update_detection_rule(
    'R01', true, 6, 300, 'HIGH', '{"base_risk_score":62,"score_per_excess":9,"title":"Tuned authentication failures"}'::jsonb
  );
  perform pg_temp.sg_assert(
    (result ->> 'updated')::boolean and (result #>> '{rule,threshold}')::integer = 6,
    'administrator can tune supported rule settings'
  );
  perform pg_temp.sg_reset();
  perform pg_temp.sg_assert(
    exists (select 1 from public.security_events where event_type = 'SECURITY_CONFIG_CHANGE' and actor_id = admin_id),
    'administrator rule changes are recorded as trusted security events'
  );
end;
$privilege_escalation$;

-- ---------------------------------------------------------------------------
-- Resource abuse and suspicious AI input rules.
-- ---------------------------------------------------------------------------
do $resource_and_ai$
declare
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
  burst_customer uuid := pg_catalog.current_setting('sg.burst_customer')::uuid;
  result jsonb;
begin
  perform pg_temp.sg_assert(
    (select count(*) from public.security_events
      where event_type = 'SUSPICIOUS_REQUEST' and trust_level = 'trusted' and actor_id = burst_customer) >= 1,
    'trusted request burst counter produced a suspicious-request event'
  );

  perform pg_temp.sg_reset();
  set local role service_role;
  perform public.security_record_event(
    'AI_INPUT_FLAGGED', burst_customer, 'ai_diagnosis', null, 'edge.ai', 'HIGH', 'FAILURE',
    'Instruction-injection-like pattern detected in AI input',
    '{"pattern_ids":["ignore_instructions"],"description":"redacted"}'::jsonb,
    null, null, 'trusted'
  );
  reset role;

  perform pg_temp.sg_as(admin_id);
  result := public.security_run_detection_admin();
  perform pg_temp.sg_reset();

  perform pg_temp.sg_assert(
    (select count(*) from public.security_alerts where rule_id = 'R05') = 1,
    'R05 generated an abusive-volume alert from trusted counters'
  );
  perform pg_temp.sg_assert(
    (select count(*) from public.security_alerts where rule_id = 'R06') = 1,
    'R06 generated an AI-input alert from the trusted edge event'
  );
end;
$resource_and_ai$;

-- ---------------------------------------------------------------------------
-- Alert management, history and non-admin denial evidence.
-- ---------------------------------------------------------------------------
do $incident_management$
declare
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
  customer_a uuid := pg_catalog.current_setting('sg.customer_a')::uuid;
  target_alert_id uuid;
  result jsonb;
begin
  select id into target_alert_id from public.security_alerts where rule_id = 'R04' order by created_at limit 1;

  perform pg_temp.sg_as(customer_a);
  result := public.security_update_alert_status(target_alert_id, 'ACKNOWLEDGED', 'not allowed');
  perform pg_temp.sg_assert((result ->> 'updated')::boolean is false, 'customer cannot update an alert');
  result := public.security_add_incident_note(target_alert_id, 'not allowed');
  perform pg_temp.sg_assert((result ->> 'saved')::boolean is false, 'customer cannot add an incident note');
  perform pg_temp.sg_reset();
  perform pg_temp.sg_assert(
    (select count(*) from public.security_events where event_type = 'ACCESS_DENIED' and actor_id = customer_a) = 2,
    'non-admin alert actions are recorded as verified denial events'
  );

  perform pg_temp.sg_as(admin_id);
  result := public.security_update_alert_status(target_alert_id, 'ACKNOWLEDGED', 'Synthetic acknowledgement');
  perform pg_temp.sg_assert((result ->> 'updated')::boolean, 'administrator can acknowledge an alert');
  result := public.security_update_alert_status(target_alert_id, 'NEW', null);
  perform pg_temp.sg_assert((result ->> 'updated')::boolean is false, 'invalid status transition is rejected');
  result := public.security_update_alert_status(target_alert_id, 'INVESTIGATING', 'Synthetic investigation');
  perform pg_temp.sg_assert((result ->> 'updated')::boolean, 'administrator can move an alert to investigation');
  result := public.security_update_alert_status(target_alert_id, 'RESOLVED', 'Synthetic resolution');
  perform pg_temp.sg_assert((result ->> 'updated')::boolean, 'administrator can resolve an alert');
  result := public.security_add_incident_note(target_alert_id, 'Synthetic evidence note');
  perform pg_temp.sg_assert((result ->> 'saved')::boolean, 'administrator can add an investigation note');
  perform pg_temp.sg_assert(
    (select status = 'RESOLVED' and resolved_at is not null from public.security_alerts where id = target_alert_id),
    'resolved alerts store a trusted resolution timestamp'
  );
  perform pg_temp.sg_assert(
    (select count(*) from public.incident_history where alert_id = target_alert_id) = 4,
    'every status change and note is preserved in incident history'
  );
  perform pg_temp.sg_assert(
    public.security_alert_detail(target_alert_id) #>> '{alert,status}' = 'RESOLVED',
    'administrator alert detail returns evidence, rule, history and status'
  );
  perform pg_temp.sg_reset();

  perform pg_temp.sg_as(customer_a);
  perform pg_temp.sg_expect_error(
    pg_catalog.format('select public.security_alert_detail(%L)', target_alert_id),
    '42501'
  );
  perform pg_temp.sg_reset();
end;
$incident_management$;

-- ---------------------------------------------------------------------------
-- Reports, test evidence and dashboard read APIs.
-- ---------------------------------------------------------------------------
do $reports_and_tests$
declare
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
  customer_a uuid := pg_catalog.current_setting('sg.customer_a')::uuid;
  overview jsonb;
  report jsonb;
  test_id uuid;
begin
  set local role service_role;
  test_id := public.security_record_test_result(
    'T01', 'local', true, 'Synthetic local brute-force scenario passed',
    '{"alerts_created":1,"auth_events":5}'::jsonb
  );
  perform public.security_record_test_result(
    'T02', 'local', true, 'Verified BOLA/IDOR denial and detection',
    '{"alerts_created":2}'::jsonb
  );
  perform public.security_record_test_result(
    'T03', 'local', true, 'Verified privilege-escalation denial and detection',
    '{"alerts_created":1}'::jsonb
  );
  perform public.security_record_test_result(
    'T04', 'local', true, 'Verified trusted resource-abuse counter and detection',
    '{"alerts_created":1}'::jsonb
  );
  perform public.security_record_test_result(
    'T05', 'local', true, 'Verified AI-input event classification and detection',
    '{"alerts_created":1}'::jsonb
  );
  perform public.security_record_test_result(
    'T06', 'local', true, 'Verified non-admin security-data denial',
    '{"rls_checks":6}'::jsonb
  );
  reset role;
  perform pg_temp.sg_assert(test_id is not null, 'service role can record controlled test evidence');

  perform pg_temp.sg_as(customer_a);
  perform pg_temp.sg_expect_error('select public.security_overview()', '42501');
  perform pg_temp.sg_expect_error('select public.security_report()', '42501');
  perform pg_temp.sg_expect_error('select public.security_list_detection_rules()', '42501');
  perform pg_temp.sg_expect_error('select public.security_list_test_results()', '42501');
  perform pg_temp.sg_reset();

  perform pg_temp.sg_as(admin_id);
  overview := public.security_overview();
  report := public.security_report();
  perform pg_temp.sg_assert(
    (overview ->> 'total_events')::integer > 0
      and (overview ->> 'total_alerts')::integer > 0
      and pg_catalog.jsonb_array_length(overview -> 'daily_activity') = 14,
    'overview returns real stored counts and fourteen days of activity'
  );
  perform pg_temp.sg_assert(
    (report ->> 'total_events')::integer = (overview ->> 'total_events')::integer
      and (report ->> 'total_alerts')::integer = (overview ->> 'total_alerts')::integer,
    'report totals agree with overview totals'
  );
  perform pg_temp.sg_assert(
    (report -> 'test_scenarios' -> 0 ->> 'scenario_code') = 'T01'
      and (report -> 'test_scenarios' -> 0 ->> 'environment') = 'local',
    'report includes explicitly labelled controlled test evidence'
  );
  perform pg_temp.sg_assert(
    pg_catalog.jsonb_array_length(public.security_list_test_results()) = 6,
    'administrator can list controlled test results'
  );
  perform pg_temp.sg_assert(
    pg_catalog.jsonb_array_length(public.security_list_events(10) -> 'items') > 0
      and pg_catalog.jsonb_array_length(public.security_list_alerts(10) -> 'items') > 0,
    'event and alert list APIs return paged JSON for the dashboard'
  );
  perform pg_temp.sg_reset();
end;
$reports_and_tests$;

-- ---------------------------------------------------------------------------
-- Dashboard pagination, filtering and idempotent trusted ingestion.
-- ---------------------------------------------------------------------------
do $pagination_and_filters$
declare
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
  page_one jsonb;
  page_two jsonb;
  page_one_ids uuid[];
  page_two_ids uuid[];
  filtered jsonb;
  item jsonb;
  severity_ok boolean := true;
  type_count integer := 0;
  dedupe_first uuid;
  dedupe_second uuid;
begin
  perform pg_temp.sg_as(admin_id);
  page_one := public.security_list_events(2);
  page_two := public.security_list_events(
    2, (page_one ->> 'next_before')::timestamptz, (page_one ->> 'next_before_id')::uuid
  );
  select pg_catalog.array_agg((entry ->> 'id')::uuid) into page_one_ids
    from pg_catalog.jsonb_array_elements(page_one -> 'items') as entry;
  select pg_catalog.array_agg((entry ->> 'id')::uuid) into page_two_ids
    from pg_catalog.jsonb_array_elements(page_two -> 'items') as entry;
  perform pg_temp.sg_assert(
    (page_one ->> 'has_more')::boolean
      and pg_catalog.array_length(page_one_ids, 1) = 2
      and pg_catalog.array_length(page_two_ids, 1) = 2,
    'event keyset pagination returns two ordered pages of the requested size'
  );
  perform pg_temp.sg_assert(
    not (page_one_ids && page_two_ids),
    'event keyset pagination returns no duplicate rows across pages'
  );

  filtered := public.security_list_events(100, null, null, 'AUTH_LOGIN_FAILURE');
  for item in select * from pg_catalog.jsonb_array_elements(filtered -> 'items') loop
    type_count := type_count + 1;
    severity_ok := severity_ok and item ->> 'event_type' = 'AUTH_LOGIN_FAILURE';
  end loop;
  perform pg_temp.sg_assert(
    type_count = 6 and severity_ok,
    'event listing filters by event type and returns only matching rows'
  );

  filtered := public.security_list_events(100, null, null, null, 'HIGH');
  severity_ok := true;
  type_count := 0;
  for item in select * from pg_catalog.jsonb_array_elements(filtered -> 'items') loop
    type_count := type_count + 1;
    severity_ok := severity_ok and item ->> 'severity' = 'HIGH';
  end loop;
  perform pg_temp.sg_assert(
    type_count > 0 and severity_ok,
    'event listing filters by severity and returns only matching rows'
  );

  perform pg_temp.sg_assert(
    (select pg_catalog.jsonb_array_length(public.security_list_alerts(2) -> 'items')) = 2
      and (public.security_list_alerts(2) ->> 'has_more')::boolean,
    'alert listing paginates with an explicit has-more marker'
  );
  filtered := public.security_list_alerts(100, null, null, null, 'CRITICAL');
  severity_ok := true;
  type_count := 0;
  for item in select * from pg_catalog.jsonb_array_elements(filtered -> 'items') loop
    type_count := type_count + 1;
    severity_ok := severity_ok and item ->> 'severity' = 'CRITICAL';
  end loop;
  perform pg_temp.sg_assert(
    type_count > 0 and severity_ok,
    'alert listing filters by severity'
  );
  perform pg_temp.sg_reset();

  set local role service_role;
  dedupe_first := public.security_record_event(
    'ACCESS_DENIED', null, null, null, 'edge.dedupe', 'LOW', 'DENIED',
    'Trusted ingestion dedupe probe', '{}'::jsonb, null, 'dedupe-probe-1', 'trusted'
  );
  dedupe_second := public.security_record_event(
    'ACCESS_DENIED', null, null, null, 'edge.dedupe', 'LOW', 'DENIED',
    'Trusted ingestion dedupe probe', '{}'::jsonb, null, 'dedupe-probe-1', 'trusted'
  );
  reset role;
  perform pg_temp.sg_assert(
    dedupe_first = dedupe_second
      and (select pg_catalog.count(*) from public.security_events where source = 'edge.dedupe') = 1,
    'replayed trusted ingestion with the same source event id stores one event'
  );
end;
$pagination_and_filters$;

-- ---------------------------------------------------------------------------
-- Definor invariant shared with the rest of the schema.
-- ---------------------------------------------------------------------------
do $definer_invariant$
declare
  offenders text;
begin
  select pg_catalog.string_agg(namespace.nspname || '.' || routine.proname, ', ')
    into offenders
    from pg_catalog.pg_proc as routine
    join pg_catalog.pg_namespace as namespace on namespace.oid = routine.pronamespace
    where namespace.nspname = 'salahly_private'
      and (
        not routine.prosecdef
        or pg_catalog.pg_get_userbyid(routine.proowner) <> 'postgres'
        or not coalesce(routine.proconfig @> array['search_path=""'], false)
        or pg_catalog.has_function_privilege('anon', routine.oid, 'EXECUTE')
      );
  perform pg_temp.sg_assert(
    offenders is null,
    'every salahly_private routine is postgres-owned SECURITY DEFINER with a locked search_path and no anon execute: '
      || coalesce(offenders, 'ok')
  );
end;
$definer_invariant$;

-- ---------------------------------------------------------------------------
-- Ingestion guards, threshold/window boundaries and injection inertness.
-- ---------------------------------------------------------------------------
do $guards$
declare
  admin_id uuid := pg_catalog.current_setting('sg.admin')::uuid;
  customer_a uuid := pg_catalog.current_setting('sg.customer_a')::uuid;
  attacker uuid := pg_catalog.current_setting('sg.customer_a')::uuid;
  injection_text text := $inj$x'; drop table public.security_events; -- <script>alert(1)</script>$inj$;
  below_actor uuid := pg_catalog.gen_random_uuid();
  window_actor uuid := pg_catalog.gen_random_uuid();
  late_actor uuid := pg_catalog.gen_random_uuid();
  late_window timestamptz;
  late_threshold integer;
  stored_id uuid;
  stored_description text;
  stored_metadata jsonb;
  result jsonb;
  report jsonb;
  alert_event_id uuid;
  i integer;
begin
  -- Owner-only private path: timestamps and the event allowlist are validated.
  perform pg_temp.sg_expect_error($sql$
    select salahly_private.security_insert_event(
      'ACCESS_DENIED', null, null, null, 'edge.guard', 'LOW', 'DENIED',
      'future timestamp guard', '{}'::jsonb, null, null, 'trusted',
      pg_catalog.clock_timestamp() + interval '10 minutes')$sql$, '22023');
  perform pg_temp.sg_expect_error($sql$
    select salahly_private.security_insert_event(
      'ACCESS_DENIED', null, null, null, 'edge.guard', 'LOW', 'DENIED',
      'ancient timestamp guard', '{}'::jsonb, null, null, 'trusted',
      pg_catalog.clock_timestamp() - interval '400 days')$sql$, '22023');
  perform pg_temp.sg_expect_error($sql$
    select salahly_private.security_insert_event(
      'NOT_A_REAL_TYPE', null, null, null, 'edge.guard', 'LOW', 'DENIED',
      'unknown event type guard', '{}'::jsonb, null, null, 'trusted', null)$sql$, '22023');

  -- Trusted recorder rejects unknown types and client trust levels.
  set local role service_role;
  perform pg_temp.sg_expect_error(
    $sql$select public.security_record_event('NOT_A_REAL_TYPE')$sql$, '22023'
  );
  perform pg_temp.sg_expect_error($sql$
    select public.security_record_event(
      'ACCESS_DENIED', null, null, null, 'edge.guard', null, 'DENIED',
      'trust downgrade guard', '{}'::jsonb, null, null, 'unverified')$sql$, '22023');

  -- SQL-injection and XSS indicators are stored as inert text, never executed.
  stored_id := public.security_record_event(
    'ACCESS_DENIED', null, null, null, 'edge.guard', 'LOW', 'DENIED',
    injection_text,
    pg_catalog.jsonb_build_object('injected', '<img src=x onerror=alert(1)>'),
    null, 'injection-probe-1', 'trusted'
  );
  reset role;

  select description, metadata into stored_description, stored_metadata
    from public.security_events where id = stored_id;
  perform pg_temp.sg_assert(
    stored_description = injection_text
      and pg_catalog.to_regclass('public.security_events') is not null
      and pg_catalog.to_regclass('public.security_alerts') is not null
      and pg_catalog.to_regclass('public.detection_rules') is not null,
    'SQL-injection/XSS text is stored literally and cannot alter security tables'
  );
  perform pg_temp.sg_assert(
    pg_catalog.jsonb_typeof(stored_metadata -> 'injected') = 'string'
      and stored_metadata ->> 'injected' = '<img src=x onerror=alert(1)>',
    'XSS indicator inside metadata remains an inert JSON string'
  );

  -- The same indicators through client telemetry stay untrusted and inert.
  perform pg_temp.sg_as(customer_a);
  stored_id := public.security_report_client_event(
    'AUTH_LOGIN_FAILURE', null, null, injection_text,
    pg_catalog.jsonb_build_object('injected', '"><script>alert(1)</script>'), null
  );
  perform pg_temp.sg_reset();
  perform pg_temp.sg_assert(
    (select trust_level = 'unverified' and description = injection_text
       and metadata ->> 'injected' = '"><script>alert(1)</script>'
     from public.security_events where id = stored_id),
    'client-supplied injection indicators are stored as inert unverified text'
  );

  -- Injected RPC parameters are bound values, not SQL, and are rejected.
  perform pg_temp.sg_as(admin_id);
  result := public.security_update_alert_status(
    (select id from public.security_alerts where rule_id = 'R01' order by created_at limit 1),
    'RESOLVED; drop table public.security_alerts; --', null
  );
  perform pg_temp.sg_assert(
    (result ->> 'updated')::boolean is false
      and (result ->> 'reason') = 'invalid_status'
      and pg_catalog.to_regclass('public.security_alerts') is not null,
    'injected alert status is rejected as an invalid status, not executed'
  );
  result := public.security_update_detection_rule(
    'R01'' ; drop table public.detection_rules; --', null, null, null, null, null
  );
  perform pg_temp.sg_assert(
    (result ->> 'updated')::boolean is false
      and (result ->> 'reason') = 'not_found'
      and pg_catalog.to_regclass('public.detection_rules') is not null,
    'injected rule id is treated as a bound value and matches no rule'
  );
  result := public.security_update_detection_rule(
    'R01', null, null, null, null, '{"include_unverified":true}'::jsonb
  );
  perform pg_temp.sg_assert(
    (result ->> 'updated')::boolean is false
      and (result ->> 'reason') = 'invalid_configuration'
      and pg_catalog.to_regclass('public.detection_rules') is not null,
    'rule configuration cannot opt unverified client telemetry into detection: '
      || coalesce(result::text, 'null')
  );
  perform pg_temp.sg_reset();

  -- Below-threshold activity must not alert.
  set local role service_role;
  for i in 1..4 loop
    perform public.security_record_event(
      'AUTH_LOGIN_FAILURE', below_actor, 'auth_session', null, 'edge.guard',
      'MEDIUM', 'FAILURE', 'below-threshold failure ' || i, '{}'::jsonb, null, null, 'trusted'
    );
  end loop;
  reset role;
  perform pg_temp.sg_as(admin_id);
  perform public.security_run_detection_admin();
  perform pg_temp.sg_reset();
  perform pg_temp.sg_assert(
    not exists (
      select 1 from public.security_alerts
      where rule_id = 'R01' and dedupe_key = below_actor::text
    ),
    'four failures below the R01 threshold of five produce no alert'
  );

  -- A failure outside the configured window does not contribute to the count.
  perform salahly_private.security_insert_event(
    'AUTH_LOGIN_FAILURE', window_actor, 'auth_session', null, 'edge.guard',
    'MEDIUM', 'FAILURE', 'outside-window failure', '{}'::jsonb, null, null, 'trusted',
    pg_catalog.clock_timestamp() - interval '10 minutes'
  );
  set local role service_role;
  for i in 1..4 loop
    perform public.security_record_event(
      'AUTH_LOGIN_FAILURE', window_actor, 'auth_session', null, 'edge.guard',
      'MEDIUM', 'FAILURE', 'inside-window failure ' || i, '{}'::jsonb, null, null, 'trusted'
    );
  end loop;
  reset role;
  perform pg_temp.sg_as(admin_id);
  perform public.security_run_detection_admin();
  perform pg_temp.sg_reset();
  perform pg_temp.sg_assert(
    not exists (
      select 1 from public.security_alerts
      where rule_id = 'R01' and dedupe_key = window_actor::text
    ),
    'an authentication failure outside the 300-second window is excluded from R01'
  );

  -- Events created late in a window are evaluated by the next cycle.
  late_window := pg_catalog.to_timestamp(
    pg_catalog.floor(extract(epoch from pg_catalog.clock_timestamp()) / 300) * 300
  );
  select threshold into late_threshold from public.detection_rules where id = 'R01';
  for i in 1..late_threshold loop
    perform salahly_private.security_insert_event(
      'AUTH_LOGIN_FAILURE', late_actor, 'auth_session', null, 'edge.guard',
      'MEDIUM', 'FAILURE', 'late-window failure ' || i, '{}'::jsonb, null, null, 'trusted',
      late_window - interval '60 seconds'
    );
  end loop;
  perform pg_temp.sg_as(admin_id);
  perform public.security_run_detection_admin();
  perform pg_temp.sg_reset();
  perform pg_temp.sg_assert(
    exists (
      select 1 from public.security_alerts
      where rule_id = 'R01' and dedupe_key = late_actor::text
        and window_start = late_window - interval '300 seconds'
    ),
    'an event late in the previous window is alerted on the next cycle'
  );

  -- Alert-to-event correlation and explanation integrity.
  select alert.event_id into alert_event_id
    from public.security_alerts alert where alert.rule_id = 'R01'
    order by alert.created_at limit 1;
  perform pg_temp.sg_assert(
    exists (
      select 1 from public.security_events event
      where event.id = alert_event_id
        and event.event_type = 'AUTH_LOGIN_FAILURE'
        and event.trust_level = 'platform'
        and event.actor_id = attacker
    ),
    'the R01 alert references the latest trusted platform event that triggered it'
  );
  perform pg_temp.sg_assert(
    (select score_explanation like 'Base % + (% excess events x % per event) = %/100.%'
       and risk_score between 0 and 100
       and severity = case
         when risk_score >= 75 then 'CRITICAL'
         when risk_score >= 50 then 'HIGH'
         when risk_score >= 25 then 'MEDIUM'
         else 'LOW' end
     from public.security_alerts where rule_id = 'R01' order by created_at limit 1),
    'risk score, severity band and stored explanation stay internally consistent'
  );

  -- Final metrics are measured after every controlled mutation.
  perform pg_temp.sg_as(admin_id);
  report := public.security_report();
  perform pg_temp.sg_reset();
  raise notice 'METRIC detection_rate_percent=%', report ->> 'detection_rate_percent';
  raise notice 'METRIC false_positive_rate_percent=%', report ->> 'false_positive_rate_percent';
  raise notice 'METRIC prevention_rate_percent=%', report ->> 'prevention_rate_percent';
  raise notice 'METRIC detection_latency_seconds=%', report ->> 'detection_latency_seconds';
  raise notice 'METRIC total_events=%', report ->> 'total_events';
  raise notice 'METRIC total_alerts=%', report ->> 'total_alerts';
end;
$guards$;

do $final$
begin
  raise notice 'PASS: all SecureGuard authorization and detection checks passed';
end;
$final$;

rollback;
