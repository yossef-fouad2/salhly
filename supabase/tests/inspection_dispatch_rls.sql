-- Rollback-only Phase2 SQL/auth/expiry/capacity assertions. Run via run_local.mjs.
-- Auth claims and verification objects are synthetic; no hosted HTTP/GPS/media.
begin;
set local search_path = '';
set local timezone = 'UTC';
create temporary table inspection_test_scope(unused boolean) on commit drop;

create function pg_temp.dispatch_assert(p_condition boolean,p_label text)
returns void language plpgsql security invoker set search_path = '' as $f$
begin
  if p_condition is distinct from true then raise exception 'FAIL: %',p_label; end if;
  raise notice 'PASS: %',p_label;
end; $f$;
create function pg_temp.dispatch_error(p_sql text,p_state text,p_message text default null)
returns void language plpgsql security invoker set search_path = '' as $f$
declare actual_state text; actual_message text;
begin
  begin execute p_sql;
  exception when others then get stacked diagnostics actual_state = returned_sqlstate,actual_message = message_text;
  end;
  if actual_state is null or actual_state <> all(pg_catalog.string_to_array(p_state,','))
    or (p_message is not null and actual_message is distinct from p_message) then
    raise exception 'FAIL: expected % / %, got % / %; SQL: %',p_state,p_message,actual_state,actual_message,p_sql;
  end if;
  raise notice 'PASS (expected error): % / %',actual_state,actual_message;
end; $f$;
create function pg_temp.dispatch_login(p_user uuid)
returns void language plpgsql security invoker set search_path = '' as $f$
begin
  perform pg_catalog.set_config('request.jwt.claim.sub',coalesce(p_user::text,''),true);
  perform pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',p_user,'role','authenticated')::text,true);
end; $f$;
create function pg_temp.dispatch_id(p_key text)
returns uuid language sql stable security invoker set search_path = '' as $f$
  select pg_catalog.current_setting('dispatch_test.' || p_key)::uuid;
$f$;
create function pg_temp.dispatch_input(p_appliance uuid,p_changes jsonb default '{}'::jsonb)
returns jsonb language sql immutable security invoker set search_path = '' as $f$
  select pg_catalog.jsonb_build_object('appliance_id',p_appliance,'summary','Washer is making a loud noise',
    'description','PRIVATE-EVIDENCE: intermittent noise with no inspection photo.',
    'city','Cairo','address','PRIVATE-ADDRESS: 12 Synthetic Street apartment 42',
    'latitude',30.041237,'longitude',31.241987,'location_consent',true,'disclosure_consent',true) || p_changes;
$f$;
create function pg_temp.dispatch_request(p_state jsonb,p_id uuid)
returns jsonb language sql immutable security invoker set search_path = '' as $f$
  select value from pg_catalog.jsonb_array_elements(p_state -> 'requests') where value ->> 'id' = p_id::text;
$f$;
create function pg_temp.dispatch_offer(p_state jsonb,p_id uuid)
returns jsonb language sql immutable security invoker set search_path = '' as $f$
  select value from pg_catalog.jsonb_array_elements(p_state -> 'offers') where value ->> 'id' = p_id::text;
$f$;
-- Synthetic trusted versions solely to test real server deadlines quickly.
-- The supported live configure RPC rejects non-3/30/3/90/60 policies in Phase2.
create function pg_temp.dispatch_test_config(p_wave integer,p_offer integer,p_max integer,p_fee integer,p_stale integer)
returns void language plpgsql security invoker set search_path = '' as $f$
declare cfg public.inspection_dispatch_config%rowtype;
begin
  perform 1 from public.inspection_dispatch_settings where singleton for update;
  select c.* into cfg from public.inspection_dispatch_config c join public.inspection_dispatch_settings s on s.config_revision = c.revision;
  insert into public.inspection_dispatch_config values(cfg.revision+1,p_wave,p_offer,p_max,p_fee,p_stale,
    cfg.distance_weight,cfg.rating_weight,cfg.availability_weight,cfg.experience_weight,cfg.distance_scale_km,cfg.experience_cap_years,pg_catalog.clock_timestamp());
  update public.inspection_dispatch_settings set config_revision = cfg.revision+1,enabled = true where singleton;
end; $f$;
revoke all on function pg_temp.dispatch_test_config(integer,integer,integer,integer,integer) from public,anon,authenticated,service_role;
do $grants$
begin
  execute pg_catalog.format('grant usage on schema %I to anon,authenticated,service_role',
    (select nspname from pg_catalog.pg_namespace where oid = pg_catalog.pg_my_temp_schema()));
end; $grants$;

do $contract$
declare relation_name text; api_role text; routine record;
begin
  perform pg_temp.dispatch_assert(current_user = 'postgres','test starts as postgres');
  perform salahly_private.validate_inspection_integrity();
  perform salahly_private.assert_inspection_runtime(false);
  foreach relation_name in array array['inspection_dispatch_config','inspection_dispatch_settings','provider_inspection_presence','inspection_requests',
    'inspection_offers','inspection_visits','provider_work_capacity','service_job_capacity_bindings','inspection_events',
    'inspection_operations','work_write_commands','inspection_schema_contracts'] loop
    perform pg_temp.dispatch_assert((select relrowsecurity and relforcerowsecurity and pg_catalog.pg_get_userbyid(relowner) = 'postgres'
      from pg_catalog.pg_class where oid = ('public.' || relation_name)::regclass),'forced private RLS: ' || relation_name);
    foreach api_role in array array['anon','authenticated','service_role'] loop
      perform pg_temp.dispatch_assert(not pg_catalog.has_table_privilege(api_role,'public.' || relation_name,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
        and not pg_catalog.has_any_column_privilege(api_role,'public.' || relation_name,'SELECT,INSERT,UPDATE,REFERENCES'),
        'closed table/column grant: ' || api_role || '/' || relation_name);
    end loop;
    perform pg_temp.dispatch_assert((select count(*) from pg_catalog.pg_policy where polrelid = ('public.' || relation_name)::regclass) = 1
      and exists(select 1 from pg_catalog.pg_policy where polrelid = ('public.' || relation_name)::regclass and not polpermissive
        and pg_catalog.pg_get_expr(polqual,polrelid) = 'false' and pg_catalog.pg_get_expr(polwithcheck,polrelid) = 'false'),
      'restrictive independent deny: ' || relation_name);
  end loop;
  for routine in select * from public.inspection_schema_contracts where kind = 'routine' loop
    perform pg_temp.dispatch_assert(not pg_catalog.has_function_privilege('anon',routine.name,'EXECUTE')
      and not pg_catalog.has_function_privilege('service_role',routine.name,'EXECUTE'),'closed routine: ' || routine.name);
    if pg_catalog.left(routine.name,16) = 'salahly_private.' then
      perform pg_temp.dispatch_assert(not pg_catalog.has_function_privilege('authenticated',routine.name,'EXECUTE'),'internal only: ' || routine.name);
    end if;
  end loop;
  perform pg_temp.dispatch_assert(exists(select 1 from public.inspection_dispatch_config where revision = 1 and wave_size = 3
    and offer_seconds = 30 and max_waves = 3 and fee_lease_seconds = 90 and presence_stale_seconds = 60),'versioned 3/30/3/90/60 defaults');
  perform pg_temp.dispatch_error('select salahly_private.configure_inspection_dispatch(1,true,1,1,1,1,1)','P0001','dispatch.errors.invalid');
  perform pg_temp.dispatch_assert(not exists(select 1 from storage.buckets where id like 'inspection%'),'no inspection photo bucket introduced');
end; $contract$;

do $fixtures$
declare fixture record; user_id uuid; doc text; verification jsonb; category uuid; card uuid; appliance uuid; index_number integer := 0;
begin
  for fixture in select * from (values ('customer','customer'),('other','customer'),('a','provider'),('b','provider'),('c','provider'),
    ('d','provider'),('ac','provider'),('pending','provider')) people(key,role) loop
    user_id := pg_catalog.gen_random_uuid();
    perform pg_catalog.set_config('dispatch_test.' || fixture.key,user_id::text,true);
    insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
      values(user_id,'authenticated','authenticated','dispatch-' || user_id || '@example.invalid','{"provider":"email","providers":["email"]}',
        pg_catalog.jsonb_build_object('full_name','Dispatch Fixture ' || fixture.key,'role',fixture.role),now(),now());
    perform pg_temp.dispatch_login(user_id);
    if fixture.role = 'customer' then
      appliance := pg_catalog.gen_random_uuid();
      perform pg_catalog.set_config('dispatch_test.' || fixture.key || '_appliance',appliance::text,true);
      perform public.save_customer_appliance(appliance,pg_catalog.gen_random_uuid(),0,'washing_machine','Synthetic washer');
      appliance := pg_catalog.gen_random_uuid();
      perform pg_catalog.set_config('dispatch_test.' || fixture.key || '_ac',appliance::text,true);
      perform public.save_customer_appliance(appliance,pg_catalog.gen_random_uuid(),0,'air_conditioner','Synthetic air conditioner');
    else
      select id into category from public.service_categories where slug = case when fixture.key = 'ac' then 'air_conditioning' else 'appliance_repair' end;
      perform public.save_provider_onboarding(user_id,'Synthetic dispatch provider, not a genuine credential.',array[category],array['Cairo'],
        '[{"weekday":1,"start_minute":480,"end_minute":1080}]');
      doc := user_id || '/' || pg_catalog.replace(pg_catalog.gen_random_uuid()::text,'-','') || '.jpg';
      insert into storage.objects(bucket_id,name,owner_id,metadata) values('provider-verification',doc,user_id::text,'{"mimetype":"image/jpeg","size":1}');
      verification := public.submit_provider_verification(user_id,doc,true);
      if fixture.key <> 'pending' then
        perform public.review_provider_verification((verification #>> '{verification,id}')::uuid,'verified',null,'isolated-dispatch-fixture');
        card := pg_catalog.gen_random_uuid();
        perform pg_catalog.set_config('dispatch_test.card_' || fixture.key,card::text,true);
        perform public.save_provider_rate_card(card,pg_catalog.gen_random_uuid(),0,
          case when fixture.key = 'ac' then 'air_conditioner' else 'washing_machine' end,'Cairo',12500 + index_number * 100,
          'Synthetic inspection visit only.','Parts and repairs excluded.','[]');
        perform public.publish_provider_rate_card(card,pg_catalog.gen_random_uuid(),1);
        perform public.set_inspection_availability(true,30.041237 + index_number * 0.001,31.241987,true,pg_catalog.gen_random_uuid());
      end if;
      index_number := index_number + 1;
    end if;
  end loop;
end; $fixtures$;

select pg_temp.dispatch_login(null);
set local role authenticated;
select pg_temp.dispatch_error('select public.get_inspection_dispatch_state()','42501','dispatch.errors.access');
select pg_temp.dispatch_error('select public.cancel_inspection_request(gen_random_uuid(),gen_random_uuid())','42501','dispatch.errors.access');
set local role anon;
select pg_temp.dispatch_error('select public.get_inspection_dispatch_state()','42501');
set local role service_role;
select pg_temp.dispatch_error('select public.get_inspection_dispatch_state()','42501');
set local role postgres;
select pg_temp.dispatch_login(pg_temp.dispatch_id('pending'));
set local role authenticated;
select pg_temp.dispatch_error('select public.set_inspection_availability(true,30,31,true,gen_random_uuid())','P0001','dispatch.errors.ineligible');
select pg_temp.dispatch_error('select salahly_private.begin_work_command(null,null,null,null,null,null)','42501');
set local role postgres;
select pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
set local role authenticated;
do $input_validation$
declare bad jsonb; payload jsonb := pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance')); result jsonb;
begin
  result := public.get_inspection_dispatch_state();
  perform pg_temp.dispatch_assert(result ?& array['server_time','requests','offers','visits','events','presence']
    and result - array['server_time','requests','offers','visits','events','presence'] = '{}'::jsonb
    and result -> 'requests' = '[]'::jsonb and result -> 'presence' = 'null'::jsonb,'empty owner-scoped dashboard contract');
  perform pg_temp.dispatch_error('select public.set_inspection_availability(true,30,31,true,gen_random_uuid())','P0001','dispatch.errors.ineligible');
  for bad in select value from pg_catalog.jsonb_array_elements('[{"summary":"short"},{"description":"short"},{"city":"x"},{"address":"x"},
    {"appliance_type":"air_conditioner"},{"photos":[]},{"latitude":"30"},{"longitude":null},{"summary":null}]') loop
    perform pg_temp.dispatch_error(pg_catalog.format('select public.submit_inspection_request(gen_random_uuid(),%L::jsonb,gen_random_uuid())',payload || bad),
      'P0001','dispatch.errors.invalid');
  end loop;
  perform pg_temp.dispatch_error(pg_catalog.format('select public.submit_inspection_request(gen_random_uuid(),%L::jsonb,gen_random_uuid())',
    payload || pg_catalog.jsonb_build_object('summary',pg_catalog.repeat('x',241))),'P0001','dispatch.errors.invalid');
  perform pg_temp.dispatch_error(pg_catalog.format('select public.submit_inspection_request(gen_random_uuid(),%L::jsonb,gen_random_uuid())',
    payload || pg_catalog.jsonb_build_object('description',pg_catalog.repeat('x',3001))),'P0001','dispatch.errors.invalid');
  for bad in select value from pg_catalog.jsonb_array_elements('[{"latitude":91},{"longitude":-181}]') loop
    perform pg_temp.dispatch_error(pg_catalog.format('select public.submit_inspection_request(gen_random_uuid(),%L::jsonb,gen_random_uuid())',payload || bad),
      'P0001','dispatch.errors.location');
  end loop;
  for bad in select value from pg_catalog.jsonb_array_elements('[{"location_consent":false},{"disclosure_consent":false},{"location_consent":"true"}]') loop
    perform pg_temp.dispatch_error(pg_catalog.format('select public.submit_inspection_request(gen_random_uuid(),%L::jsonb,gen_random_uuid())',payload || bad),
      'P0001','dispatch.errors.consent');
  end loop;
  perform pg_temp.dispatch_error(pg_catalog.format('select public.submit_inspection_request(gen_random_uuid(),%L::jsonb,gen_random_uuid())',
    pg_temp.dispatch_input(pg_temp.dispatch_id('other_appliance'))),'P0001','dispatch.errors.not_found');
end; $input_validation$;

do $submit$
declare request_id uuid := pg_catalog.gen_random_uuid(); operation_id uuid := pg_catalog.gen_random_uuid(); state jsonb; row jsonb; offer jsonb;
begin
  perform pg_catalog.set_config('dispatch_test.request',request_id::text,true);
  perform pg_catalog.set_config('dispatch_test.submit_operation',operation_id::text,true);
  state := public.submit_inspection_request(request_id,pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance')),operation_id);
  row := pg_temp.dispatch_request(state,request_id);
  perform pg_temp.dispatch_assert(row ->> 'status' = 'searching' and row ->> 'wave' = '1'
    and row -> 'candidate_offer_id' = 'null'::jsonb and row ->> 'appliance_type' = 'washing_machine'
    and row ->> 'input_revision' = '1' and row -> 'latitude' = '30.041237'::jsonb,'frozen owned input and initial simultaneous wave');
  perform pg_temp.dispatch_assert(pg_catalog.jsonb_array_length(state -> 'offers') = 3 and state -> 'visits' = '[]'::jsonb,
    'wave size three, no visit on submission');
  for offer in select value from pg_catalog.jsonb_array_elements(state -> 'offers') loop
    perform pg_temp.dispatch_assert(not offer ?| array['address','description','latitude','longitude','customer_id','appliance_id']
      and offer ?& array['request_id','provider_id','provider_name','appliance_type','summary','city','rate_version_id','revision','fee_minor','currency',
        'inclusions','exclusions','is_sample','distance_km','expires_at','reservation_until','claim_token','created_at','updated_at']
      and offer ->> 'status' = 'pending' and offer -> 'claim_token' = 'null'::jsonb and offer -> 'is_sample' = 'false'::jsonb,
      'offer is a sanitized immutable fee projection');
    if offer ->> 'provider_id' = pg_temp.dispatch_id('a')::text then
      perform pg_catalog.set_config('dispatch_test.offer_a',offer ->> 'id',true);
    elsif offer ->> 'provider_id' = pg_temp.dispatch_id('b')::text then
      perform pg_catalog.set_config('dispatch_test.offer_b',offer ->> 'id',true);
    end if;
  end loop;
  perform pg_temp.dispatch_assert((public.submit_inspection_request(request_id,pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance')),operation_id) - 'server_time')
    = (state - 'server_time'),'submission retry does not add a wave, offer, event, or request');
  perform pg_temp.dispatch_error(pg_catalog.format('select public.submit_inspection_request(%L,%L::jsonb,%L)',request_id,
    pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance'),' {"summary":"Changed public summary"}'),operation_id),'P0001','dispatch.errors.conflict');
  perform pg_temp.dispatch_error(pg_catalog.format('select public.submit_inspection_request(gen_random_uuid(),%L::jsonb,gen_random_uuid())',
    pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance'))),'P0001','dispatch.errors.active_search');
  perform pg_temp.dispatch_error(pg_catalog.format('select public.approve_inspection_fee(%L,%L,gen_random_uuid())',request_id,pg_temp.dispatch_id('offer_a')),
    'P0001','dispatch.errors.status');
end; $submit$;
set local role postgres;
select pg_temp.dispatch_login(pg_temp.dispatch_id('other'));
set local role authenticated;
select pg_temp.dispatch_assert(public.get_inspection_dispatch_state() -> 'requests' = '[]'::jsonb
  and public.get_inspection_dispatch_state() -> 'offers' = '[]'::jsonb,'other household cannot discover request or offered prices');
select pg_temp.dispatch_error(pg_catalog.format('select public.cancel_inspection_request(%L,gen_random_uuid())',pg_temp.dispatch_id('request')),
  'P0001','dispatch.errors.not_found');
select pg_temp.dispatch_error(pg_catalog.format('select public.approve_inspection_fee(%L,%L,gen_random_uuid())',pg_temp.dispatch_id('request'),pg_temp.dispatch_id('offer_a')),
  'P0001','dispatch.errors.not_found');
set local role postgres;
select pg_temp.dispatch_login(pg_temp.dispatch_id('a'));
set local role authenticated;
do $provisional$
declare state jsonb; operation_id uuid := pg_catalog.gen_random_uuid(); candidate jsonb;
begin
  state := public.get_inspection_dispatch_state();
  perform pg_temp.dispatch_assert(state -> 'requests' = '[]'::jsonb and state -> 'visits' = '[]'::jsonb
    and pg_catalog.jsonb_array_length(state -> 'offers') = 1 and state::text not like '%PRIVATE-%','incoming recipient has sanitized own offer only');
  perform pg_temp.dispatch_assert(state #> '{presence,latitude}' = '30.041237'::jsonb,'owner-only current point retains precise decimals');
  perform pg_temp.dispatch_error(pg_catalog.format('select public.respond_inspection_offer(%L,true,gen_random_uuid())',pg_temp.dispatch_id('offer_b')),
    'P0001','dispatch.errors.not_found');
  state := public.respond_inspection_offer(pg_temp.dispatch_id('offer_a'),true,operation_id);
  candidate := pg_temp.dispatch_offer(state,pg_temp.dispatch_id('offer_a'));
  perform pg_catalog.set_config('dispatch_test.response_operation',operation_id::text,true);
  perform pg_catalog.set_config('dispatch_test.first_token',candidate ->> 'claim_token',true);
  perform pg_temp.dispatch_assert(candidate ->> 'status' = 'reserved' and candidate ->> 'claim_token' is not null
    and candidate ->> 'reservation_until' is not null and state -> 'visits' = '[]'::jsonb and state::text not like '%PRIVATE-%',
    'response only provisionally reserves, never books or discloses');
  perform pg_temp.dispatch_assert(pg_temp.dispatch_offer(public.respond_inspection_offer(pg_temp.dispatch_id('offer_a'),true,operation_id),
    pg_temp.dispatch_id('offer_a')) = candidate,'same response operation does not renew lease/token');
  perform pg_temp.dispatch_error(pg_catalog.format('select public.respond_inspection_offer(%L,false,%L)',pg_temp.dispatch_id('offer_a'),operation_id),
    'P0001','dispatch.errors.conflict');
end; $provisional$;
set local role postgres;
select pg_temp.dispatch_assert((select source_kind = 'inspection_offer' and source_id = pg_temp.dispatch_id('offer_a')
  from public.provider_work_capacity where provider_id = pg_temp.dispatch_id('a')),'one shared provisional capacity binding');
select pg_temp.dispatch_assert((select salahly_private.inspection_offer_eligible(pg_temp.dispatch_id('offer_a'),observed_at + interval '60 seconds')
  from public.provider_inspection_presence where provider_id = pg_temp.dispatch_id('a')),'exact 60-second freshness boundary is included');
select pg_temp.dispatch_assert((select not salahly_private.inspection_offer_eligible(pg_temp.dispatch_id('offer_a'),observed_at + interval '60 seconds 1 microsecond')
  from public.provider_inspection_presence where provider_id = pg_temp.dispatch_id('a')),'older than 60 seconds is stale at microsecond precision');
select pg_temp.dispatch_login(pg_temp.dispatch_id('b'));
set local role authenticated;
select pg_temp.dispatch_assert(pg_temp.dispatch_offer(public.respond_inspection_offer(pg_temp.dispatch_id('offer_b'),true,gen_random_uuid()),
  pg_temp.dispatch_id('offer_b')) ->> 'status' = 'lost','losing response does not book behind the selected provisional provider');
set local role postgres;
select pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
set local role authenticated;
do $decline_and_find_another$
declare state jsonb; request_id uuid := pg_temp.dispatch_id('request'); offer_id uuid; count_before integer;
begin
  state := public.decline_inspection_fee(request_id,pg_temp.dispatch_id('offer_a'),pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_assert(pg_temp.dispatch_request(state,request_id) ->> 'status' = 'needs_retry' and state -> 'visits' = '[]'::jsonb,
    'declining fee never silently books another provider');
  count_before := pg_catalog.jsonb_array_length(state -> 'offers');
  state := public.get_inspection_dispatch_state();
  perform pg_temp.dispatch_assert(pg_temp.dispatch_request(state,request_id) ->> 'status' = 'needs_retry'
    and pg_catalog.jsonb_array_length(state -> 'offers') = count_before,'reconcile does not act as Find Another');
  state := public.advance_inspection_dispatch(request_id,pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_assert(pg_temp.dispatch_request(state,request_id) ->> 'status' = 'searching'
    and pg_temp.dispatch_request(state,request_id) ->> 'wave' = '2','explicit advancement creates a second unbooked wave');
  perform pg_temp.dispatch_assert(not exists(select 1 from pg_catalog.jsonb_array_elements(state -> 'offers') where value ->> 'provider_id' = pg_temp.dispatch_id('a')::text
    and value ->> 'status' = 'pending'),'fee-declined provider is excluded for this search');
  select (value ->> 'id')::uuid into offer_id from pg_catalog.jsonb_array_elements(state -> 'offers')
    where value ->> 'provider_id' = pg_temp.dispatch_id('b')::text and value ->> 'status' = 'pending';
  perform pg_temp.dispatch_assert(offer_id is not null and offer_id <> pg_temp.dispatch_id('offer_b'),'previously lost competitor gets a fresh offer, not stale resurrection');
  perform pg_catalog.set_config('dispatch_test.second_offer',offer_id::text,true);
end; $decline_and_find_another$;
set local role postgres;
select pg_temp.dispatch_assert((select source_id is null from public.provider_work_capacity where provider_id = pg_temp.dispatch_id('a')),
  'decline releases exactly its old provisional claim');
select pg_temp.dispatch_login(pg_temp.dispatch_id('a'));
set local role authenticated;
select pg_temp.dispatch_assert(pg_temp.dispatch_offer(public.respond_inspection_offer(pg_temp.dispatch_id('offer_a'),true,pg_temp.dispatch_id('response_operation')),
  pg_temp.dispatch_id('offer_a')) ->> 'status' = 'declined','old successful-response receipt returns current state without re-reserving');
set local role postgres;
select pg_temp.dispatch_login(pg_temp.dispatch_id('b'));
set local role authenticated;
select public.respond_inspection_offer(pg_temp.dispatch_id('second_offer'),true,gen_random_uuid());
-- A draft edit does not replace the published immutable price snapshot.
select public.save_provider_rate_card(pg_temp.dispatch_id('card_b'),gen_random_uuid(),2,'washing_machine','Cairo',99000,
  'Changed DRAFT scope only.','Changed DRAFT exclusion.','[]');
set local role postgres;
select pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
set local role authenticated;
do $approval$
declare state jsonb; visit jsonb; operation_id uuid := pg_catalog.gen_random_uuid(); offer jsonb;
begin
  state := public.approve_inspection_fee(pg_temp.dispatch_id('request'),pg_temp.dispatch_id('second_offer'),operation_id);
  visit := state #> '{visits,0}'; offer := pg_temp.dispatch_offer(state,pg_temp.dispatch_id('second_offer'));
  perform pg_catalog.set_config('dispatch_test.approval_operation',operation_id::text,true);
  perform pg_catalog.set_config('dispatch_test.visit',visit ->> 'id',true);
  perform pg_catalog.set_config('dispatch_test.visit_token',visit ->> 'claim_token',true);
  perform pg_temp.dispatch_assert(pg_catalog.jsonb_array_length(state -> 'visits') = 1 and visit ->> 'status' = 'confirmed'
    and pg_temp.dispatch_request(state,pg_temp.dispatch_id('request')) ->> 'status' = 'confirmed','only explicit customer fee approval creates one confirmed visit');
  perform pg_temp.dispatch_assert((visit -> 'fee_minor') = (offer -> 'fee_minor') and visit ->> 'fee_minor' <> '99000'
    and visit -> 'claim_token' = offer -> 'claim_token' and visit -> 'rate_version_id' = offer -> 'rate_version_id'
    and visit -> 'inclusions' = offer -> 'inclusions','approval freezes exact published price/scope and transfers same token');
  perform pg_temp.dispatch_assert(visit ->> 'description' like 'PRIVATE-%' and visit ->> 'address' like 'PRIVATE-%'
    and not visit ?| array['latitude','longitude'],'confirmed visit projection shares approved details, never raw points');
  perform pg_temp.dispatch_assert(public.approve_inspection_fee(pg_temp.dispatch_id('request'),pg_temp.dispatch_id('second_offer'),operation_id) -> 'visits'
    = state -> 'visits','duplicate approval creates no second visit');
end; $approval$;
set local role postgres;
select pg_temp.dispatch_assert((select source_kind = 'inspection_visit' and source_id = pg_temp.dispatch_id('visit') and lease_until is null
  and claim_token = pg_temp.dispatch_id('visit_token') from public.provider_work_capacity where provider_id = pg_temp.dispatch_id('b')),
  'confirmed visit owns nonexpiring physical capacity');
select pg_temp.dispatch_login(pg_temp.dispatch_id('b'));
set local role authenticated;
select pg_temp.dispatch_assert(public.get_inspection_dispatch_state() -> 'requests' = '[]'::jsonb
  and public.get_inspection_dispatch_state() #>> '{visits,0,address}' like 'PRIVATE-%','provider sees private visit details only after explicit approval');
set local role postgres;
select pg_temp.dispatch_login(pg_temp.dispatch_id('c'));
set local role authenticated;
select pg_temp.dispatch_assert(public.get_inspection_dispatch_state() -> 'visits' = '[]'::jsonb
  and public.get_inspection_dispatch_state()::text not like '%PRIVATE-%','unselected provider never receives approved household details');
set local role postgres;

do $immutable_and_capability$
declare table_name text; column_name text;
begin
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
  foreach table_name in array array['inspection_requests','inspection_offers','inspection_visits','inspection_events','inspection_operations'] loop
    perform pg_temp.dispatch_error('delete from public.' || table_name,'P0001','dispatch.errors.status');
    perform pg_temp.dispatch_error('truncate public.' || table_name || ' cascade','P0001','dispatch.errors.status');
  end loop;
  perform pg_temp.dispatch_error(pg_catalog.format('update public.inspection_requests set summary = ''Forged evidence'' where id = %L',pg_temp.dispatch_id('request')),
    '42501','dispatch.errors.access');
  perform pg_temp.dispatch_error(pg_catalog.format('update public.inspection_offers set fee_minor = fee_minor + 1 where id = %L',pg_temp.dispatch_id('second_offer')),
    '42501','dispatch.errors.access');
  perform pg_temp.dispatch_error(pg_catalog.format('update public.inspection_visits set status = ''completed'' where id = %L',pg_temp.dispatch_id('visit')),
    '42501','dispatch.errors.access');
  perform pg_temp.dispatch_error(pg_catalog.format('update public.provider_work_capacity set source_id = gen_random_uuid() where provider_id = %L',pg_temp.dispatch_id('b')),
    '42501','dispatch.errors.access');
  perform pg_catalog.set_config('salahly.work_write_token',pg_catalog.gen_random_uuid()::text,true);
  perform pg_temp.dispatch_error(pg_catalog.format('update public.provider_work_capacity set source_id = null where provider_id = %L',pg_temp.dispatch_id('b')),
    '42501','dispatch.errors.access');
  perform pg_temp.dispatch_assert(not exists(select 1 from public.work_write_commands),'forged token cannot manufacture a command capability');
  perform pg_temp.dispatch_error($probe$do $tamper$ begin
    perform salahly_private.begin_work_command('approve',pg_temp.dispatch_id('request'),array[pg_temp.dispatch_id('request')],
      array[pg_temp.dispatch_id('customer'),pg_temp.dispatch_id('b')],array[pg_temp.dispatch_id('b')],'{}');
    update public.inspection_offers set fee_minor = fee_minor + 1 where id = pg_temp.dispatch_id('second_offer');
  end; $tamper$;$probe$,'P0001','dispatch.errors.conflict');
  perform pg_temp.dispatch_assert(not exists(select 1 from public.inspection_operations where result::text like '%latitude%'
    or result::text like '%longitude%' or result::text like '%PRIVATE-%'),'retained canonical effect receipts contain no location trail or household evidence');
end; $immutable_and_capability$;

-- Base-table RLS remains closed even under deliberately broadened table grants.
grant select on public.inspection_requests,public.inspection_offers,public.inspection_visits,public.provider_inspection_presence,
  public.provider_work_capacity,public.inspection_events,public.inspection_operations to authenticated,anon;
set local role authenticated;
select pg_temp.dispatch_assert(not exists(select 1 from public.inspection_requests) and not exists(select 1 from public.inspection_offers)
  and not exists(select 1 from public.inspection_visits) and not exists(select 1 from public.provider_inspection_presence)
  and not exists(select 1 from public.provider_work_capacity) and not exists(select 1 from public.inspection_events)
  and not exists(select 1 from public.inspection_operations),'independent RLS denies even owner base rows with granted SELECT');
set local role anon;
select pg_temp.dispatch_assert(not exists(select 1 from public.inspection_requests) and not exists(select 1 from public.provider_inspection_presence),
  'anonymous RLS also hides all requests and precise points');
set local role postgres;
revoke select on public.inspection_requests,public.inspection_offers,public.inspection_visits,public.provider_inspection_presence,
  public.provider_work_capacity,public.inspection_events,public.inspection_operations from authenticated,anon;

update public.profiles set role = 'provider' where id = pg_temp.dispatch_id('customer');
update public.profiles set role = 'customer' where id = pg_temp.dispatch_id('b');
select pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
set local role authenticated;
select pg_temp.dispatch_assert(public.approve_inspection_fee(pg_temp.dispatch_id('request'),pg_temp.dispatch_id('second_offer'),pg_temp.dispatch_id('approval_operation'))
  #>> '{visits,0,status}' = 'confirmed','original owner approval retry precedes role/eligibility/busy gates');
select public.cancel_inspection_request(pg_temp.dispatch_id('request'),gen_random_uuid());
select pg_temp.dispatch_assert(public.approve_inspection_fee(pg_temp.dispatch_id('request'),pg_temp.dispatch_id('second_offer'),pg_temp.dispatch_id('approval_operation'))
  #>> '{visits,0,status}' = 'cancelled','late successful approval retry cannot rebook a cancelled visit');
select pg_temp.dispatch_assert(pg_temp.dispatch_request(public.submit_inspection_request(pg_temp.dispatch_id('request'),
  pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance')),pg_temp.dispatch_id('submit_operation')),pg_temp.dispatch_id('request')) ->> 'status' = 'cancelled',
  'original submit retry remains cancelled after role loss');
set local role postgres;
select pg_temp.dispatch_assert((select source_id is null from public.provider_work_capacity where provider_id = pg_temp.dispatch_id('b')),
  'free early cancellation releases exact confirmed claim');
select pg_temp.dispatch_login(pg_temp.dispatch_id('b'));
set local role authenticated;
select pg_temp.dispatch_assert(public.get_inspection_dispatch_state() #> '{visits,0,address}' = 'null'::jsonb
  and public.get_inspection_dispatch_state() #> '{visits,0,description}' = 'null'::jsonb
  and public.get_inspection_dispatch_state() #> '{presence,latitude}' = 'null'::jsonb,'cancellation removes provider private projection and latest point');
set local role postgres;
update public.profiles set role = 'customer' where id = pg_temp.dispatch_id('customer');
update public.profiles set role = 'provider' where id = pg_temp.dispatch_id('b');

do $rate_revalidation$
declare case_id uuid := pg_catalog.gen_random_uuid(); state jsonb; offer_id uuid;
begin
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('a'));
  perform public.set_inspection_availability(true,30.041237,31.241987,true,pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
  state := public.submit_inspection_request(case_id,pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance')),pg_catalog.gen_random_uuid());
  select (value ->> 'id')::uuid into offer_id from pg_catalog.jsonb_array_elements(state -> 'offers')
    where value ->> 'request_id' = case_id::text and value ->> 'provider_id' = pg_temp.dispatch_id('a')::text;
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('a'));
  perform public.respond_inspection_offer(offer_id,true,pg_catalog.gen_random_uuid());
  perform public.withdraw_provider_rate_card(pg_temp.dispatch_id('card_a'),pg_catalog.gen_random_uuid(),2);
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
  state := public.approve_inspection_fee(case_id,offer_id,pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_assert(pg_temp.dispatch_request(state,case_id) ->> 'status' = 'needs_retry'
    and pg_temp.dispatch_offer(state,offer_id) ->> 'status' = 'expired'
    and not exists(select 1 from public.inspection_visits where request_id = case_id),
    'rate withdrawal is revalidated at approval, releases reservation, and never books');
  perform public.cancel_inspection_request(case_id,pg_catalog.gen_random_uuid());
end; $rate_revalidation$;

do $bounded_waves_and_expiry$
declare revision integer; case_id uuid := pg_catalog.gen_random_uuid(); state jsonb; attempt integer;
begin
  select config_revision into revision from public.inspection_dispatch_settings;
  perform pg_temp.dispatch_test_config(1,1,3,1,60);
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('b'));
  perform public.set_inspection_availability(true,30.042237,31.241987,true,pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
  state := public.submit_inspection_request(case_id,pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance')),pg_catalog.gen_random_uuid());
  for attempt in 1..3 loop
    perform pg_temp.dispatch_assert(pg_temp.dispatch_request(state,case_id) ->> 'wave' = attempt::text,'bounded wave number ' || attempt);
    perform pg_catalog.pg_sleep(1.05);
    state := public.advance_inspection_dispatch(case_id,pg_catalog.gen_random_uuid());
  end loop;
  perform pg_temp.dispatch_assert(pg_temp.dispatch_request(state,case_id) ->> 'status' = 'no_match'
    and (select count(*) from public.inspection_offers where request_id = case_id) = 3,
    'three expiring waves stop at no_match with no fourth wave');
  state := public.advance_inspection_dispatch(case_id,pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_assert(pg_temp.dispatch_request(state,case_id) ->> 'status' = 'no_match','no-match retry needs a fresh explicitly submitted request');
end; $bounded_waves_and_expiry$;

do $stale_claim_and_ordinary_job$
declare request_id uuid := pg_catalog.gen_random_uuid(); ordinary_id uuid := pg_catalog.gen_random_uuid(); state jsonb; offer_id uuid;
  quote jsonb; job jsonb; category uuid; operation uuid := pg_catalog.gen_random_uuid(); slot_token uuid;
begin
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('b'));
  perform public.set_inspection_availability(true,30.041237,31.241987,true,pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
  state := public.submit_inspection_request(request_id,pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance')),pg_catalog.gen_random_uuid());
  select (value ->> 'id')::uuid into offer_id from pg_catalog.jsonb_array_elements(state -> 'offers')
    where value ->> 'request_id' = request_id::text and value ->> 'provider_id' = pg_temp.dispatch_id('b')::text;
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('b'));
  perform public.respond_inspection_offer(offer_id,true,operation);
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('other'));
  select id into category from public.service_categories where slug = 'appliance_repair';
  perform public.submit_service_request(ordinary_id,category,'Ordinary washer work','Synthetic ordinary service after lease expiry.',
    'Cairo','Separate synthetic household',null,'[]',true);
  perform public.publish_request_listing(ordinary_id,'Ordinary washer repair needed','Cairo',true);
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('b'));
  quote := public.save_provider_quote(ordinary_id,25000,'EGP',60,'Separate repair price',0);
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('other'));
  perform pg_temp.dispatch_error(pg_catalog.format('select public.accept_provider_quote(%L,1,true)',quote ->> 'id'),'P0001','marketplace.errors.busy');
  perform pg_catalog.pg_sleep(1.05);
  job := public.accept_provider_quote((quote ->> 'id')::uuid,1,true);
  select claim_token into slot_token from public.provider_work_capacity where provider_id = pg_temp.dispatch_id('b');
  perform pg_temp.dispatch_assert(job ->> 'status' = 'selected','ordinary M7 acceptance reclaims expired reservation without a sweeper');
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
  state := public.approve_inspection_fee(request_id,offer_id,pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_assert(pg_temp.dispatch_request(state,request_id) ->> 'status' = 'needs_retry'
    and pg_temp.dispatch_offer(state,offer_id) ->> 'status' = 'expired','late fee approval expires old case instead of creating a visit');
  perform pg_temp.dispatch_assert((select claim_token = slot_token and source_id = (job ->> 'id')::uuid
    from public.provider_work_capacity where provider_id = pg_temp.dispatch_id('b')),'late inspection expiry cannot release a newer ordinary-job claim');
  perform public.cancel_inspection_request(request_id,pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('b'));
  perform public.transition_service_job((job ->> 'id')::uuid,'selected','in_progress');
  perform public.transition_service_job((job ->> 'id')::uuid,'in_progress','awaiting_confirmation');
  perform pg_temp.dispatch_assert((select source_id is null from public.provider_work_capacity where provider_id = pg_temp.dispatch_id('b')),
    'physical ordinary finish releases capacity before customer confirmation');
end; $stale_claim_and_ordinary_job$;

do $presence_and_ac$
declare revision integer; request_id uuid := pg_catalog.gen_random_uuid(); state jsonb; operation uuid := pg_catalog.gen_random_uuid(); observed text;
begin
  select config_revision into revision from public.inspection_dispatch_settings;
  perform pg_temp.dispatch_test_config(3,30,3,90,1);
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('ac'));
  state := public.set_inspection_availability(true,30.04123456,31.24198765,true,operation);
  observed := state #>> '{presence,observed_at}';
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
  state := public.submit_inspection_request(request_id,pg_temp.dispatch_input(pg_temp.dispatch_id('customer_ac')),pg_catalog.gen_random_uuid());
  perform pg_temp.dispatch_assert(pg_temp.dispatch_request(state,request_id) ->> 'appliance_type' = 'air_conditioner'
    and exists(select 1 from pg_catalog.jsonb_array_elements(state -> 'offers') where value ->> 'request_id' = request_id::text
      and value ->> 'provider_id' = pg_temp.dispatch_id('ac')::text),'server derives AC category and explicit specialization');
  perform public.cancel_inspection_request(request_id,pg_catalog.gen_random_uuid());
  perform pg_catalog.pg_sleep(1.05);
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('ac'));
  state := public.get_inspection_dispatch_state();
  perform pg_temp.dispatch_assert(state #> '{presence,online}' = 'false'::jsonb and state #> '{presence,latitude}' = 'null'::jsonb
    and state #> '{presence,longitude}' = 'null'::jsonb,'stale manual point is purged on authenticated reconciliation');
  state := public.set_inspection_availability(true,30.04123456,31.24198765,true,operation);
  perform pg_temp.dispatch_assert(state #> '{presence,online}' = 'false'::jsonb and state #>> '{presence,observed_at}' = observed,
    'replaying availability cannot renew a stale point or heartbeat');
  perform pg_temp.dispatch_error('select public.set_inspection_availability(true,30,31,false,gen_random_uuid())','P0001','dispatch.errors.consent');
  perform pg_temp.dispatch_error('select public.set_inspection_availability(true,''NaN''::numeric,31,true,gen_random_uuid())','P0001','dispatch.errors.location');
end; $presence_and_ac$;

do $drift_and_disable$
declare revision integer;
begin
  perform pg_temp.dispatch_error($probe$do $drift$ begin
    alter table public.inspection_offers add column injected_private_data text;
    perform salahly_private.validate_inspection_integrity();
  end; $drift$;$probe$,'P0001','dispatch.errors.unavailable');
  perform pg_temp.dispatch_error($probe$do $drift$ begin
    create policy rogue_inspection on public.inspection_requests for select to public using(true);
    perform salahly_private.validate_inspection_integrity();
  end; $drift$;$probe$,'P0001','dispatch.errors.unavailable');
  perform pg_temp.dispatch_error($probe$do $drift$ begin
    alter table public.provider_work_capacity drop constraint provider_work_capacity_binding_check;
    alter table public.provider_work_capacity add constraint provider_work_capacity_binding_check check(true);
    perform salahly_private.validate_inspection_integrity();
  end; $drift$;$probe$,'P0001','dispatch.errors.unavailable');
  perform pg_temp.dispatch_error($probe$do $drift$ begin
    alter table public.service_jobs disable trigger zz_salahly_dispatch_work_guard;
    perform salahly_private.assert_inspection_runtime(false);
  end; $drift$;$probe$,'P0001','dispatch.errors.unavailable');
  select config_revision into revision from public.inspection_dispatch_settings;
  perform salahly_private.configure_inspection_dispatch(revision,false);
  perform pg_temp.dispatch_login(pg_temp.dispatch_id('customer'));
  perform pg_temp.dispatch_error(pg_catalog.format('select public.submit_inspection_request(gen_random_uuid(),%L::jsonb,gen_random_uuid())',
    pg_temp.dispatch_input(pg_temp.dispatch_id('customer_appliance'))),'P0001','dispatch.errors.unavailable');
  perform pg_temp.dispatch_assert(public.get_inspection_dispatch_state() -> 'requests' <> '[]'::jsonb,'disabled acquisition retains participant history/read access');
  perform salahly_private.validate_inspection_integrity();
  perform salahly_private.validate_marketplace_integrity();
  perform salahly_private.validate_maintenance_integrity();
  perform pg_temp.dispatch_assert(not exists(select 1 from public.work_write_commands),'no leaked capability after success, retries, expiry, or rejected writes');
  raise notice 'PASS: all Salahly inspection dispatch authorization/privacy/immutability/expiry/capacity SQL checks passed; rolling back every fixture.';
end; $drift_and_disable$;
rollback;
