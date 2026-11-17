-- Rollback-only M9 / maintenance Phase1 SQL security and wire-contract checks.
-- Run the WHOLE file as postgres after all six migrations in a disposable TEST
-- database. Synthetic users, verification metadata, rates, appliances, and hostile
-- grants/DDL all roll back. This does not emulate hosted Auth/PostgREST/Storage.

begin;
set local search_path = '';
set local standard_conforming_strings = on;
set local timezone = 'UTC';
create temporary table maintenance_test_scope(unused boolean) on commit drop;

create function pg_temp.maintenance_assert(p_condition boolean, p_label text)
returns void language plpgsql security invoker set search_path = ''
as $function$
begin
  if p_condition is distinct from true then raise exception 'FAIL: %',p_label; end if;
  raise notice 'PASS: %',p_label;
end;
$function$;
create function pg_temp.maintenance_expect_error(p_sql text, p_state text, p_message text default null)
returns void language plpgsql security invoker set search_path = ''
as $function$
declare
  actual_state text;
  actual_message text;
  detail text;
  hint text;
begin
  begin execute p_sql;
  exception when others then
    get stacked diagnostics actual_state = returned_sqlstate,actual_message = message_text,
      detail = pg_exception_detail,hint = pg_exception_hint;
  end;
  if actual_state is null or not actual_state = any(pg_catalog.string_to_array(p_state,','))
    or (p_message is not null and actual_message is distinct from p_message)
    or (p_message like 'maintenance.errors.%' and (coalesce(detail,'') <> '' or coalesce(hint,'') <> '')) then
    raise exception 'FAIL: expected % / %, got % / %; SQL: %',p_state,p_message,actual_state,actual_message,p_sql;
  end if;
  raise notice 'PASS (expected error): % / %',actual_state,actual_message;
end;
$function$;
create function pg_temp.maintenance_login(p_id uuid)
returns void language plpgsql security invoker set search_path = ''
as $function$
begin
  perform pg_catalog.set_config('request.jwt.claim.sub',coalesce(p_id::text,''),true);
  perform pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',p_id,'role','authenticated')::text,true);
end;
$function$;
create function pg_temp.maintenance_keys(p_value jsonb,p_keys text[],p_label text)
returns void language plpgsql security invoker set search_path = ''
as $function$
begin
  perform pg_temp.maintenance_assert(pg_catalog.jsonb_typeof(p_value) = 'object' and p_value ?& p_keys
    and p_value - p_keys = '{}'::jsonb,p_label);
end;
$function$;
create function pg_temp.maintenance_rate_sql(p_id uuid,p_operation uuid,p_changes jsonb default '{}'::jsonb)
returns text language plpgsql security invoker set search_path = ''
as $function$
declare
  p jsonb := '{"expected_revision":0,"appliance_type":"washing_machine","city":"Cairo","inspection_fee_minor":10000,"inclusions":"Inspection visit only.","exclusions":"","scope_rates":[]}'::jsonb || p_changes;
begin
  return pg_catalog.format('select public.save_provider_rate_card(%L::uuid,%L::uuid,%L::integer,%L::text,%L::text,%L::integer,%L::text,%L::text,%L::jsonb)',
    p_id,p_operation,p ->> 'expected_revision',p ->> 'appliance_type',p ->> 'city',p ->> 'inspection_fee_minor',
    p ->> 'inclusions',p ->> 'exclusions',p -> 'scope_rates');
end;
$function$;
create function pg_temp.maintenance_appliance_sql(p_id uuid,p_operation uuid,p_changes jsonb default '{}'::jsonb)
returns text language plpgsql security invoker set search_path = ''
as $function$
declare
  p jsonb := '{"expected_revision":0,"appliance_type":"washing_machine","label":"Kitchen washer","brand":null,"model":null,"installed_on":null,"last_serviced_on":null}'::jsonb || p_changes;
begin
  return pg_catalog.format('select public.save_customer_appliance(%L::uuid,%L::uuid,%L::integer,%L::text,%L::text,%L::text,%L::text,%L::date,%L::date)',
    p_id,p_operation,p ->> 'expected_revision',p ->> 'appliance_type',p ->> 'label',p ->> 'brand',p ->> 'model',
    p ->> 'installed_on',p ->> 'last_serviced_on');
end;
$function$;
create function pg_temp.maintenance_publish_sql(p_id uuid,p_operation uuid,p_revision integer,p_days integer default 30)
returns text language sql immutable security invoker set search_path = ''
as $function$
  select pg_catalog.format('select public.publish_provider_rate_card(%L::uuid,%L::uuid,%L::integer,%L::integer)',p_id,p_operation,p_revision,p_days);
$function$;
create function pg_temp.maintenance_appliance_contract(p_result jsonb)
returns void language plpgsql security invoker set search_path = ''
as $function$
declare
  item jsonb := p_result -> 'item';
begin
  perform pg_temp.maintenance_keys(p_result,array['item'],'appliance mutation exact envelope');
  perform pg_temp.maintenance_keys(item,array['id','customer_id','appliance_type','label','brand','model','installed_on',
    'last_serviced_on','revision','created_at','updated_at','archived_at'],'ApplianceJSON exact keys');
  perform pg_temp.maintenance_assert(item ->> 'customer_id' = auth.uid()::text and (item ->> 'revision')::integer >= 1
    and pg_catalog.jsonb_typeof(item -> 'revision') = 'number' and item ->> 'created_at' ~ 'Z$'
    and item ->> 'updated_at' ~ 'Z$' and (item -> 'archived_at' = 'null'::jsonb or item ->> 'archived_at' ~ 'Z$'),
    'appliance owner, integer revision, UTC instants');
end;
$function$;
create function pg_temp.maintenance_rate_contract(p_result jsonb)
returns void language plpgsql security invoker set search_path = ''
as $function$
declare
  item jsonb := p_result -> 'item';
  version jsonb := item -> 'published_version';
  rates jsonb;
  rate jsonb;
begin
  perform pg_temp.maintenance_keys(p_result,array['item'],'rate mutation exact envelope');
  perform pg_temp.maintenance_keys(item,array['id','provider_id','appliance_type','city','inspection_fee_minor','inclusions',
    'exclusions','scope_rates','currency','revision','is_active','created_at','updated_at','published_version'],'RateCardJSON exact keys');
  perform pg_temp.maintenance_assert(item ->> 'provider_id' = auth.uid()::text and item ->> 'currency' = 'EGP'
    and (item ->> 'revision')::integer >= 1 and pg_catalog.jsonb_typeof(item -> 'is_active') = 'boolean'
    and pg_catalog.jsonb_typeof(item -> 'inspection_fee_minor') = 'number'
    and (item ->> 'inspection_fee_minor')::integer between 1 and 100000000
    and item ->> 'created_at' ~ 'Z$' and item ->> 'updated_at' ~ 'Z$','rate ownership, server currency, bounded integer money, UTC');
  for rates in select item -> 'scope_rates' union all select version -> 'scope_rates' where version <> 'null'::jsonb loop
    perform pg_temp.maintenance_assert(pg_catalog.jsonb_typeof(rates) = 'array' and pg_catalog.jsonb_array_length(rates) <= 2,
      'zero through two explicit repair scope rates');
    for rate in select value from pg_catalog.jsonb_array_elements(rates) loop
      perform pg_temp.maintenance_keys(rate,array['scope_code','min_amount_minor','max_amount_minor'],'ScopeRateJSON exact keys');
      perform pg_temp.maintenance_assert(pg_catalog.jsonb_typeof(rate -> 'min_amount_minor') = 'number'
        and pg_catalog.jsonb_typeof(rate -> 'max_amount_minor') = 'number'
        and (rate ->> 'min_amount_minor')::integer between 1 and 100000000
        and (rate ->> 'max_amount_minor')::integer between (rate ->> 'min_amount_minor')::integer and 100000000,
        'bounded integer repair range, separate from inspection fee');
    end loop;
  end loop;
  if version <> 'null'::jsonb then
    perform pg_temp.maintenance_keys(version,array['id','card_id','provider_id','appliance_type','city','inspection_fee_minor','inclusions',
      'exclusions','scope_rates','currency','revision','published_at','valid_until','source_kind'],'VersionJSON exact keys');
    perform pg_temp.maintenance_assert(version ->> 'source_kind' = 'provider_declared' and version ->> 'currency' = 'EGP'
      and version ->> 'card_id' = item ->> 'id' and version ->> 'provider_id' = auth.uid()::text
      and version ->> 'published_at' ~ 'Z$' and version ->> 'valid_until' ~ 'Z$'
      and (version ->> 'revision')::integer <= (item ->> 'revision')::integer,
      'retained declaration identity/provenance, no demo_sample or market certification');
  end if;
end;
$function$;

do $temp_grants$
begin
  execute pg_catalog.format('grant usage on schema %I to authenticated,anon,service_role',
    (select nspname from pg_catalog.pg_namespace where oid = pg_catalog.pg_my_temp_schema()));
end;
$temp_grants$;
grant execute on function pg_temp.maintenance_assert(boolean,text),pg_temp.maintenance_expect_error(text,text,text),
  pg_temp.maintenance_login(uuid),pg_temp.maintenance_keys(jsonb,text[],text),pg_temp.maintenance_rate_sql(uuid,uuid,jsonb),
  pg_temp.maintenance_appliance_sql(uuid,uuid,jsonb),pg_temp.maintenance_publish_sql(uuid,uuid,integer,integer),
  pg_temp.maintenance_appliance_contract(jsonb),pg_temp.maintenance_rate_contract(jsonb) to authenticated,anon,service_role;

do $security_contract$
declare
  relation_name text;
  api_role text;
  routine_name text;
  routine record;
begin
  perform pg_temp.maintenance_assert(current_user = 'postgres','M9 suite starts as postgres');
  perform salahly_private.validate_maintenance_integrity();
  foreach relation_name in array array['maintenance_appliance_types','maintenance_scopes','customer_appliances','provider_rate_cards',
    'provider_rate_versions','provider_rate_version_scopes','maintenance_operations','maintenance_write_commands'] loop
    perform pg_temp.maintenance_assert((select relrowsecurity and relforcerowsecurity and pg_catalog.pg_get_userbyid(relowner) = 'postgres'
      from pg_catalog.pg_class where oid = ('public.' || relation_name)::regclass),'FORCE RLS and postgres ownership: ' || relation_name);
    foreach api_role in array array['anon','authenticated','service_role'] loop
      perform pg_temp.maintenance_assert(not pg_catalog.has_table_privilege(api_role,'public.' || relation_name,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') and not pg_catalog.has_any_column_privilege(api_role,
          'public.' || relation_name,'SELECT,INSERT,UPDATE,REFERENCES'),'RPC-only table AND column ACLs: ' || api_role || '/' || relation_name);
    end loop;
  end loop;
  foreach routine_name in array array['public.get_maintenance_catalog()','public.get_customer_appliances()',
    'public.save_customer_appliance(uuid,uuid,integer,text,text,text,text,date,date)','public.archive_customer_appliance(uuid,uuid,integer)',
    'public.get_provider_rate_profile()','public.save_provider_rate_card(uuid,uuid,integer,text,text,integer,text,text,jsonb)',
    'public.publish_provider_rate_card(uuid,uuid,integer,integer)','public.withdraw_provider_rate_card(uuid,uuid,integer)'] loop
    perform pg_temp.maintenance_assert(pg_catalog.has_function_privilege('authenticated',routine_name,'EXECUTE')
      and not pg_catalog.has_function_privilege('anon',routine_name,'EXECUTE') and not pg_catalog.has_function_privilege('service_role',routine_name,'EXECUTE'),
      'authenticated-only exact RPC signature: ' || routine_name);
  end loop;
  for routine in select p.oid,p.proname from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'salahly_private' and (p.proname like '%maintenance%' or p.proname = 'guard_maintenance_record') loop
    foreach api_role in array array['anon','authenticated','service_role'] loop
      perform pg_temp.maintenance_assert(not pg_catalog.has_function_privilege(api_role,routine.oid,'EXECUTE'),
        'private helper is not an API: ' || api_role || '/' || routine.proname);
    end loop;
  end loop;
  perform pg_temp.maintenance_assert(not exists(select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'salahly_private' and (not p.prosecdef or pg_catalog.pg_get_userbyid(p.proowner) <> 'postgres'
      or not coalesce(p.proconfig @> array['search_path=""'],false) or pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE'))),
    'all old/new private helpers retain closed definer/owner/search_path/no-anon contract');
  perform pg_temp.maintenance_assert(not exists(select 1 from pg_catalog.pg_policies where schemaname = 'public'
    and tablename in ('provider_matching_profiles','matching_rules','request_marketplace_listings','provider_quotes','service_jobs','job_status_history')),
    'strict old M7/M8 tables gained no policies');
  perform pg_temp.maintenance_assert((select count(*) from public.maintenance_appliance_types) = 2
    and (select count(*) from public.maintenance_scopes) = 4
    and not exists(select 1 from public.provider_rate_versions where source_kind <> 'provider_declared'),
    'only additive canonical taxonomy seeds; no fake live publication provenance');
  if not exists(select 1 from auth.users) then
    perform pg_temp.maintenance_assert(not exists(select 1 from public.customer_appliances)
      and not exists(select 1 from public.provider_rate_cards) and not exists(select 1 from public.provider_rate_versions)
      and not exists(select 1 from public.maintenance_operations),'fresh migration creates zero fake appliances, providers, prices, or operations');
  end if;
end;
$security_contract$;

do $fixtures$
declare
  fixture record;
  user_id uuid;
  categories uuid[];
  wm uuid;
  ac uuid;
  document text;
  submitted jsonb;
begin
  select id into wm from public.service_categories where slug = 'appliance_repair';
  select id into ac from public.service_categories where slug = 'air_conditioning';
  perform pg_catalog.set_config('maintenance_test.wm',wm::text,true);
  perform pg_catalog.set_config('maintenance_test.ac',ac::text,true);
  for fixture in select * from (values('customer_a','customer'),('customer_b','customer'),('verified','provider'),
    ('pending','provider'),('foreign','provider'),('empty','provider')) actor(key,role) loop
    user_id := pg_catalog.gen_random_uuid();
    perform pg_catalog.set_config('maintenance_test.' || fixture.key,user_id::text,true);
    insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
      values(user_id,'authenticated','authenticated','m9-test-' || user_id::text || '@example.invalid',
        '{"provider":"email","providers":["email"]}',pg_catalog.jsonb_build_object('full_name','Maintenance ' || fixture.key,'role',fixture.role),now(),now());
    if fixture.role = 'provider' and fixture.key <> 'empty' then
      categories := case when fixture.key = 'foreign' then array[ac] else array[wm,ac] end;
      perform pg_temp.maintenance_login(user_id);
      set local role authenticated;
      perform public.save_provider_onboarding(user_id,'Synthetic Phase1 provider for authorization tests only.',categories,
        case when fixture.key = 'foreign' then array['Giza'] else array['Cairo','Alexandria'] end,
        '[{"weekday":1,"start_minute":480,"end_minute":1080}]');
      set local role postgres;
      document := user_id::text || '/' || pg_catalog.replace(pg_catalog.gen_random_uuid()::text,'-','') || '.jpg';
      insert into storage.objects(bucket_id,name,owner_id,metadata)
        values('provider-verification',document,user_id::text,'{"mimetype":"image/jpeg","size":1}');
      set local role authenticated;
      submitted := public.submit_provider_verification(user_id,document,true);
      set local role postgres;
      if fixture.key <> 'pending' then
        perform public.review_provider_verification((submitted #>> '{verification,id}')::uuid,'verified',null,'isolated-m9-test');
      end if;
    end if;
  end loop;
end;
$fixtures$;

do $catalog_and_drafting$
declare
  key text;
  result jsonb;
  item jsonb;
  card uuid := pg_catalog.gen_random_uuid();
  operation uuid := pg_catalog.gen_random_uuid();
begin
  foreach key in array array['customer_a','verified','pending'] loop
    perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.' || key)::uuid);
    set local role authenticated;
    result := public.get_maintenance_catalog();
    perform pg_temp.maintenance_keys(result,array['types'],'catalog exact envelope, no fake request needed: ' || key);
    perform pg_temp.maintenance_assert(pg_catalog.jsonb_array_length(result -> 'types') = 2,'two active mapped appliance types');
    for item in select value from pg_catalog.jsonb_array_elements(result -> 'types') loop
      perform pg_temp.maintenance_keys(item,array['appliance_type','category_id','scope_codes'],'catalog type exact keys');
      perform pg_temp.maintenance_assert(item ->> 'category_id' = pg_catalog.current_setting(case when item ->> 'appliance_type' = 'washing_machine'
        then 'maintenance_test.wm' else 'maintenance_test.ac' end) and pg_catalog.jsonb_array_length(item -> 'scope_codes') = 2,
        'existing slug/category identity and canonical supported scope codes');
    end loop;
    set local role postgres;
  end loop;
  update public.service_categories set is_active = false where id = pg_catalog.current_setting('maintenance_test.ac')::uuid;
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.customer_a')::uuid);
  set local role authenticated;
  perform pg_temp.maintenance_assert(pg_catalog.jsonb_array_length(public.get_maintenance_catalog() -> 'types') = 1,'catalog omits inactive mapped categories');
  set local role postgres;
  update public.service_categories set is_active = true where id = pg_catalog.current_setting('maintenance_test.ac')::uuid;
  update public.maintenance_scopes set is_active = false where scope_code = 'washing_machine_pump_replacement';
  set local role authenticated;
  perform pg_temp.maintenance_assert((public.get_maintenance_catalog() #> '{types,1,scope_codes}') = '["washing_machine_drain_service"]'::jsonb,
    'catalog omits inactive scope definitions');
  set local role postgres;
  update public.maintenance_scopes set is_active = true where scope_code = 'washing_machine_pump_replacement';
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.pending')::uuid);
  set local role authenticated;
  result := public.get_provider_rate_profile();
  perform pg_temp.maintenance_keys(result,array['provider_id','can_publish','eligible_types','service_areas','cards'],'rate profile exact keys');
  perform pg_temp.maintenance_assert(result -> 'can_publish' = 'false'::jsonb and result -> 'eligible_types' = '["air_conditioner","washing_machine"]'::jsonb
    and result -> 'service_areas' = '["Cairo","Alexandria"]'::jsonb and result -> 'cards' = '[]'::jsonb,
    'pending verification still permits private supported drafts and actual declared area labels');
  execute pg_temp.maintenance_rate_sql(card,operation,'{"city":" cairo "}') into result;
  perform pg_temp.maintenance_rate_contract(result);
  perform pg_temp.maintenance_assert(result #>> '{item,city}' = 'Cairo' and result #> '{item,is_active}' = 'false'::jsonb
    and result #> '{item,published_version}' = 'null'::jsonb,'trim/lower exact area resolution stores canonical spelling, unpublished draft');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_publish_sql(card,pg_catalog.gen_random_uuid(),1),'P0001','maintenance.errors.ineligible');
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.foreign')::uuid);
  perform pg_temp.maintenance_assert(public.get_provider_rate_profile() -> 'cards' = '[]'::jsonb,'another provider cannot read pending private draft');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(card,pg_catalog.gen_random_uuid(),'{"expected_revision":1}'),'P0001','maintenance.errors.not_found');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_publish_sql(card,pg_catalog.gen_random_uuid(),1),'P0001','maintenance.errors.not_found');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('select public.withdraw_provider_rate_card(%L,%L,1)',card,pg_catalog.gen_random_uuid()),'P0001','maintenance.errors.not_found');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()),'P0001','maintenance.errors.category');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),'{"appliance_type":"air_conditioner","city":"Cairo"}'),'P0001','maintenance.errors.city');
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.empty')::uuid);
  perform pg_temp.maintenance_assert(public.get_provider_rate_profile() -> 'eligible_types' = '[]'::jsonb
    and public.get_provider_rate_profile() -> 'can_publish' = 'false'::jsonb,'provider without onboarding gets an empty side-effect-free rate profile');
  set local role postgres;
  perform pg_temp.maintenance_assert(not exists(select 1 from public.provider_rate_versions where card_id = card),'pending draft/publish denial created zero versions');
end;
$catalog_and_drafting$;

do $rate_validation$
declare
  bad jsonb;
  money jsonb;
  scope jsonb;
  pair jsonb := '[{"scope_code":"washing_machine_drain_service","min_amount_minor":1,"max_amount_minor":100000000}]';
begin
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.verified')::uuid);
  set local role authenticated;
  for bad in select value from pg_catalog.jsonb_array_elements('[null,0,-1,100000001]') loop
    perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
      pg_catalog.jsonb_build_object('inspection_fee_minor',bad)),'P0001','maintenance.errors.price');
  end loop;
  for money in select value from pg_catalog.jsonb_array_elements('["1",1.5,1.0,0,-1,100000001,2147483648,1e100,null,true]') loop
    scope := pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('scope_code','washing_machine_drain_service',
      'min_amount_minor',money,'max_amount_minor',100000000));
    perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
      pg_catalog.jsonb_build_object('scope_rates',scope)),'P0001','maintenance.errors.price');
    scope := pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('scope_code','washing_machine_drain_service',
      'min_amount_minor',1,'max_amount_minor',money));
    perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
      pg_catalog.jsonb_build_object('scope_rates',scope)),'P0001','maintenance.errors.price');
  end loop;
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
    '{"scope_rates":[{"scope_code":"washing_machine_drain_service","min_amount_minor":2,"max_amount_minor":1}]}'),'P0001','maintenance.errors.price');
  for bad in select value from pg_catalog.jsonb_array_elements('[null,{},[null],[{}],[{"scope_code":"unknown","min_amount_minor":1,"max_amount_minor":2}],
    [{"scope_code":"air_conditioner_cleaning","min_amount_minor":1,"max_amount_minor":2}],
    [{"scope_code":"washing_machine_drain_service","min_amount_minor":1,"max_amount_minor":2,"currency":"USD"}]]') loop
    perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
      pg_catalog.jsonb_build_object('scope_rates',bad)),'P0001','maintenance.errors.scope');
  end loop;
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
    pg_catalog.jsonb_build_object('scope_rates',pair || pair)),'P0001','maintenance.errors.scope');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
    pg_catalog.jsonb_build_object('scope_rates',pair || pair || pair)),'P0001','maintenance.errors.scope');
  for bad in select value from pg_catalog.jsonb_array_elements('[null,"short","          "]') loop
    perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
      pg_catalog.jsonb_build_object('inclusions',bad)),'P0001','maintenance.errors.inclusions');
  end loop;
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
    pg_catalog.jsonb_build_object('inclusions',pg_catalog.repeat('x',1001))),'P0001','maintenance.errors.inclusions');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
    pg_catalog.jsonb_build_object('exclusions',pg_catalog.repeat('x',1001))),'P0001','maintenance.errors.inclusions');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),'{"city":"Cairo outskirts"}'),'P0001','maintenance.errors.city');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(null,pg_catalog.gen_random_uuid()),'P0001','maintenance.errors.invalid');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),null),'P0001','maintenance.errors.invalid');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),'{"expected_revision":-1}'),'P0001','maintenance.errors.invalid');
  set local role postgres;
end;
$rate_validation$;

do $inventory_and_operations$
declare
  appliance uuid := pg_catalog.gen_random_uuid();
  operation uuid := pg_catalog.gen_random_uuid();
  archive_op uuid := pg_catalog.gen_random_uuid();
  changes jsonb := '{"label":"  Kitchen washer  ","brand":"  ","model":"  WM1  ","installed_on":"1900-01-01","last_serviced_on":"2020-01-01"}';
  original jsonb;
  archived jsonb;
  result jsonb;
  bad jsonb;
  index_number integer;
  other uuid;
begin
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.customer_a')::uuid);
  set local role authenticated;
  perform pg_temp.maintenance_assert(public.get_customer_appliances() = '{"items":[]}'::jsonb,'new customer inventory is empty, side-effect-free');
  execute pg_temp.maintenance_appliance_sql(appliance,operation,changes) into original;
  perform pg_temp.maintenance_appliance_contract(original);
  perform pg_temp.maintenance_assert(original #>> '{item,label}' = 'Kitchen washer' and original #> '{item,brand}' = 'null'::jsonb
    and original #>> '{item,model}' = 'WM1' and original #>> '{item,installed_on}' = '1900-01-01','trimmed optional inventory values and ISO date boundary');
  execute pg_temp.maintenance_appliance_sql(appliance,operation,changes) into result;
  perform pg_temp.maintenance_assert(result = original,'same appliance operation returns exact committed snapshot');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(appliance,operation,changes || '{"label":"different"}'),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),operation,changes),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(null,operation,changes),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('select public.archive_customer_appliance(%L,%L,1)',appliance,operation),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(appliance,pg_catalog.gen_random_uuid(),changes),'P0001','maintenance.errors.conflict');
  for bad in select value from pg_catalog.jsonb_array_elements('[{"label":null},{"label":"x"},{"label":"   "},{"appliance_type":"fridge"},
    {"installed_on":"1899-12-31"},{"installed_on":"infinity"},{"last_serviced_on":"-infinity"},
    {"installed_on":"2020-01-02","last_serviced_on":"2020-01-01"}]') loop
    perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),bad),'P0001','maintenance.errors.invalid');
  end loop;
  for bad in select pg_catalog.jsonb_build_object(key,pg_catalog.repeat('x',81)) from pg_catalog.unnest(array['label','brand','model']) as fields(key) loop
    perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),bad),'P0001','maintenance.errors.invalid');
  end loop;
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
    pg_catalog.jsonb_build_object('installed_on',(pg_catalog.clock_timestamp() at time zone 'UTC')::date + 1)),'P0001','maintenance.errors.invalid');
  execute pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),
    pg_catalog.jsonb_build_object('label',pg_catalog.repeat(U&'\0627',80),'brand',pg_catalog.repeat('b',80),'model',pg_catalog.repeat('m',80))) into result;
  perform pg_temp.maintenance_assert(pg_catalog.char_length(result #>> '{item,label}') = 80,'inventory limits count Unicode runes, not UTF-8 bytes');
  archived := public.archive_customer_appliance(appliance,archive_op,1);
  perform pg_temp.maintenance_appliance_contract(archived);
  perform pg_temp.maintenance_assert(archived #> '{item,revision}' = '2'::jsonb and archived #> '{item,archived_at}' <> 'null'::jsonb
    and pg_catalog.jsonb_array_length(public.get_customer_appliances() -> 'items') = 1,'archive increments revision and omits item from active-only owned list');
  perform pg_temp.maintenance_assert(public.archive_customer_appliance(appliance,archive_op,1) = archived,'archive same-operation retry is exact');
  execute pg_temp.maintenance_appliance_sql(appliance,operation,changes) into result;
  perform pg_temp.maintenance_assert(result = original,'old save retry returns ORIGINAL active snapshot, never unarchives retained row');
  set local timezone = 'America/New_York';
  set local datestyle = 'SQL, DMY';
  execute pg_temp.maintenance_appliance_sql(appliance,operation,changes) into result;
  perform pg_temp.maintenance_assert(result = original and result #>> '{item,created_at}' ~ 'Z$',
    'operation result and ISO dates remain exact across caller time zone/DateStyle changes');
  set local timezone = 'UTC';
  set local datestyle = 'ISO, MDY';
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(appliance,pg_catalog.gen_random_uuid(),'{"expected_revision":2}'),'P0001','maintenance.errors.status');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('select public.archive_customer_appliance(%L,%L,2)',appliance,pg_catalog.gen_random_uuid()),'P0001','maintenance.errors.status');
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.customer_b')::uuid);
  perform pg_temp.maintenance_assert(public.get_customer_appliances() = '{"items":[]}'::jsonb,'foreign customer has no appliance visibility');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(appliance,pg_catalog.gen_random_uuid(),'{"expected_revision":2}'),'P0001','maintenance.errors.not_found');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('select public.archive_customer_appliance(%L,%L,2)',appliance,archive_op),'P0001','maintenance.errors.not_found');
  execute pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),operation) into result;
  perform pg_temp.maintenance_assert(result #>> '{item,customer_id}' = auth.uid()::text,'operation UUID namespace is OWNER-scoped, not globally shareable');
  execute pg_temp.maintenance_appliance_sql((result #>> '{item,id}')::uuid,pg_catalog.gen_random_uuid(),
    '{"expected_revision":1,"label":"Updated owned washer","brand":" Brand ","model":" Model "}') into result;
  perform pg_temp.maintenance_assert(result #> '{item,revision}' = '2'::jsonb and result #>> '{item,label}' = 'Updated owned washer'
    and result #>> '{item,brand}' = 'Brand' and result #>> '{item,model}' = 'Model','owned inventory update increments exact revision and preserves trimmed fields');
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.customer_a')::uuid);
  for index_number in 2..50 loop
    execute pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()) into result;
  end loop;
  perform pg_temp.maintenance_assert(pg_catalog.jsonb_array_length(public.get_customer_appliances() -> 'items') = 50,'inventory active quota/list bound is exactly fifty');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()),'P0001','maintenance.errors.limit');
  other := (public.get_customer_appliances() #>> '{items,0,id}')::uuid;
  perform public.archive_customer_appliance(other,pg_catalog.gen_random_uuid(),1);
  execute pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()) into result;
  perform pg_temp.maintenance_assert(pg_catalog.jsonb_array_length(public.get_customer_appliances() -> 'items') = 50,'archived history does not consume active inventory quota');
  set local role postgres;
  perform pg_temp.maintenance_assert(exists(select 1 from public.customer_appliances where id = appliance and archived_at is not null and revision = 2),
    'records/history are preserved; old retry did not unarchive');
  update public.profiles set role = 'provider' where id = pg_catalog.current_setting('maintenance_test.customer_a')::uuid;
  set local role authenticated;
  execute pg_temp.maintenance_appliance_sql(appliance,operation,changes) into result;
  perform pg_temp.maintenance_assert(result = original and public.archive_customer_appliance(appliance,archive_op,1) = archived,
    'original appliance operations replay before a NEW current-role check');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()),'42501','maintenance.errors.access');
  set local role postgres;
  update public.profiles set role = 'customer' where id = pg_catalog.current_setting('maintenance_test.customer_a')::uuid;
end;
$inventory_and_operations$;

do $publication_history$
declare
  card uuid := pg_catalog.gen_random_uuid();
  save_op uuid := pg_catalog.gen_random_uuid();
  publish_op uuid := pg_catalog.gen_random_uuid();
  edit_op uuid := pg_catalog.gen_random_uuid();
  republish_op uuid := pg_catalog.gen_random_uuid();
  withdraw_op uuid := pg_catalog.gen_random_uuid();
  changes jsonb := '{"inspection_fee_minor":100000000,"city":" cAiRo ","inclusions":"  Inspection and travel only.  ","exclusions":"  Parts excluded.  ","scope_rates":[{"scope_code":"washing_machine_pump_replacement","min_amount_minor":20000,"max_amount_minor":40000},{"scope_code":"washing_machine_drain_service","min_amount_minor":1,"max_amount_minor":100000000}]}';
  original jsonb;
  published jsonb;
  edited jsonb;
  republished jsonb;
  withdrawn jsonb;
  result jsonb;
  verification_before jsonb;
  version_id uuid;
  days integer;
begin
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.verified')::uuid);
  select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(v) order by id) into verification_before from public.provider_verifications v where user_id = auth.uid();
  set local role authenticated;
  perform pg_temp.maintenance_assert(public.get_provider_rate_profile() -> 'can_publish' = 'true'::jsonb,
    'verified supported provider can publish without M8 discovery prerequisites');
  execute pg_temp.maintenance_rate_sql(card,save_op,changes) into original;
  perform pg_temp.maintenance_rate_contract(original);
  perform pg_temp.maintenance_assert(original #>> '{item,scope_rates,0,scope_code}' = 'washing_machine_drain_service'
    and original #>> '{item,city}' = 'Cairo','repair rates are unique and canonically sorted; city spelling is owner-declared');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(card,save_op,changes || '{"expected_revision":1}'),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),save_op,changes),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_publish_sql(card,save_op,1),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(card,pg_catalog.gen_random_uuid(),changes),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(card,pg_catalog.gen_random_uuid(),'{"expected_revision":1,"city":"Alexandria"}'),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(card,pg_catalog.gen_random_uuid(),'{"expected_revision":1,"appliance_type":"air_conditioner"}'),'P0001','maintenance.errors.conflict');
  foreach days in array array[0,366,-1,null] loop
    perform pg_temp.maintenance_expect_error(pg_temp.maintenance_publish_sql(card,pg_catalog.gen_random_uuid(),1,days),'P0001','maintenance.errors.invalid');
  end loop;
  published := public.publish_provider_rate_card(card,publish_op,1);
  perform pg_temp.maintenance_rate_contract(published);
  perform pg_temp.maintenance_assert(published #> '{item,revision}' = '2'::jsonb
    and published #> '{item,published_version,revision}' = '2'::jsonb and published #> '{item,is_active}' = 'true'::jsonb
    and (published #>> '{item,published_version,valid_until}')::timestamptz - (published #>> '{item,published_version,published_at}')::timestamptz = interval '720 hours',
    'publication appends immutable snapshot with head revision and default thirty absolute UTC days');
  execute pg_temp.maintenance_rate_sql(card,edit_op,'{"expected_revision":2,"inspection_fee_minor":23000,"scope_rates":[]}') into edited;
  perform pg_temp.maintenance_rate_contract(edited);
  perform pg_temp.maintenance_assert(edited #> '{item,revision}' = '3'::jsonb and edited #> '{item,is_active}' = 'true'::jsonb
    and edited #> '{item,published_version}' = published #> '{item,published_version}' and edited #> '{item,scope_rates}' = '[]'::jsonb,
    'draft edit changes neither existing publication snapshot nor publication activation');
  republished := public.publish_provider_rate_card(card,republish_op,3,1);
  perform pg_temp.maintenance_rate_contract(republished);
  perform pg_temp.maintenance_assert(republished #> '{item,revision}' = '4'::jsonb and republished #> '{item,published_version,revision}' = '4'::jsonb
    and republished #> '{item,published_version,id}' <> published #> '{item,published_version,id}'
    and republished #> '{item,published_version,scope_rates}' = '[]'::jsonb,
    'second publication appends a NEW version; empty repair rates are valid, not a fake estimate');
  withdrawn := public.withdraw_provider_rate_card(card,withdraw_op,4);
  perform pg_temp.maintenance_rate_contract(withdrawn);
  perform pg_temp.maintenance_assert(withdrawn #> '{item,revision}' = '5'::jsonb and withdrawn #> '{item,is_active}' = 'false'::jsonb
    and withdrawn #> '{item,published_version}' = republished #> '{item,published_version}','withdrawal retains latest snapshot and increments revision');
  perform pg_temp.maintenance_assert(public.publish_provider_rate_card(card,publish_op,1) = published
    and public.publish_provider_rate_card(card,republish_op,3,1) = republished
    and public.withdraw_provider_rate_card(card,withdraw_op,4) = withdrawn,'old publication/withdrawal retries return ORIGINAL snapshots after later edits/withdrawal');
  execute pg_temp.maintenance_rate_sql(card,save_op,changes) into result;
  perform pg_temp.maintenance_assert(result = original,'old draft-save retry remains exact after publication and withdrawal');
  execute pg_temp.maintenance_rate_sql(card,edit_op,'{"expected_revision":2,"inspection_fee_minor":23000,"scope_rates":[]}') into result;
  perform pg_temp.maintenance_assert(result = edited,'edit-operation retry never replaces current withdrawn head');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_publish_sql(card,publish_op,1,365),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_publish_sql(card,pg_catalog.gen_random_uuid(),4),'P0001','maintenance.errors.conflict');
  set local role postgres;
  version_id := (published #>> '{item,published_version,id}')::uuid;
  perform pg_temp.maintenance_assert(salahly_private.maintenance_version_snapshot(version_id) = published #> '{item,published_version}'
    and (select count(*) from public.provider_rate_versions where card_id = card) = 2,
    'old version AND its scope children remain unchanged after draft/second publication');
  perform pg_temp.maintenance_assert((select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(v) order by id) from public.provider_verifications v where user_id = auth.uid()) = verification_before,
    'rate operations never review verification or certify a declared appliance skill');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('update public.provider_rate_versions set inspection_fee_minor = 1 where id = %L',version_id),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('update public.provider_rate_versions set inspection_fee_minor = inspection_fee_minor where id = %L',version_id),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('delete from public.provider_rate_versions where id = %L',version_id),'P0001','maintenance.errors.status');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('update public.provider_rate_version_scopes set min_amount_minor = 2 where version_id = %L',version_id),'P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('delete from public.provider_rate_version_scopes where version_id = %L',version_id),'P0001','maintenance.errors.status');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('update public.provider_rate_cards set city = ''Alexandria'' where id = %L',card),'42501','maintenance.errors.access');
  perform pg_temp.maintenance_expect_error(pg_catalog.format('update public.provider_rate_cards set inspection_fee_minor = 900 where id = %L',card),'42501','maintenance.errors.access');
  perform pg_catalog.set_config('salahly.maintenance_write_token',pg_catalog.gen_random_uuid()::text,true);
  perform pg_temp.maintenance_expect_error(pg_catalog.format('update public.provider_rate_cards set inspection_fee_minor = 901 where id = %L',card),'42501','maintenance.errors.access');
  perform pg_catalog.set_config('salahly.maintenance_write_token','',true);
  perform pg_temp.maintenance_expect_error(pg_catalog.format('delete from public.provider_rate_cards where id = %L',card),'P0001','maintenance.errors.status');
  perform pg_temp.maintenance_expect_error('update public.maintenance_operations set result = result','P0001','maintenance.errors.conflict');
  perform pg_temp.maintenance_expect_error('delete from public.maintenance_operations','P0001','maintenance.errors.status');
  perform pg_temp.maintenance_expect_error('truncate public.provider_rate_versions cascade','P0001','maintenance.errors.status');
  perform pg_catalog.set_config('maintenance_test.card',card::text,true);
  perform pg_catalog.set_config('maintenance_test.publish_op',publish_op::text,true);
  perform pg_catalog.set_config('maintenance_test.published',published::text,true);
end;
$publication_history$;

do $current_eligibility_and_late_replay$
declare
  provider uuid := pg_catalog.current_setting('maintenance_test.verified')::uuid;
  card uuid := pg_catalog.current_setting('maintenance_test.card')::uuid;
  publish_op uuid := pg_catalog.current_setting('maintenance_test.publish_op')::uuid;
  published jsonb := pg_catalog.current_setting('maintenance_test.published')::jsonb;
  key text;
  document text;
  object_id uuid;
  latest uuid;
  submitted timestamptz;
  withdrawn jsonb;
  withdraw_op uuid := pg_catalog.gen_random_uuid();
begin
  perform pg_temp.maintenance_login(provider);
  foreach key in array array['role','skill','category','area','type','scope','latest_verification'] loop
    if key = 'role' then update public.profiles set role = 'customer' where id = provider;
    elsif key = 'skill' then delete from public.provider_skills where user_id = provider and category_id = pg_catalog.current_setting('maintenance_test.wm')::uuid;
    elsif key = 'category' then update public.service_categories set is_active = false where id = pg_catalog.current_setting('maintenance_test.wm')::uuid;
    elsif key = 'area' then delete from public.provider_service_areas where user_id = provider and label = 'Cairo';
    elsif key = 'type' then update public.maintenance_appliance_types set is_active = false where appliance_type = 'washing_machine';
    elsif key = 'scope' then
      -- Publish the empty-scope head first: scope activity must not invent a repair
      -- obligation or prevent an inspection-only declaration.
      set local role authenticated;
      withdrawn := public.publish_provider_rate_card(card,pg_catalog.gen_random_uuid(),5,365);
      set local role postgres;
      update public.maintenance_scopes set is_active = false where scope_code = 'washing_machine_drain_service';
    else
      -- A newer terminal review can coexist with an older verified record under
      -- M5's existing constraints. This proves latest, not ANY verified, governs.
      latest := pg_catalog.gen_random_uuid();
      document := provider || '/' || pg_catalog.replace(pg_catalog.gen_random_uuid()::text,'-','') || '.jpg';
      insert into storage.objects(bucket_id,name,owner_id,metadata) values('provider-verification',document,provider::text,'{"mimetype":"image/jpeg","size":1}') returning id into object_id;
      select greatest(pg_catalog.clock_timestamp(),max(submitted_at) + interval '1 microsecond') into submitted from public.provider_verifications where user_id = provider;
      insert into public.provider_verifications(id,user_id,document_object_id,document_path,mime_type,size_bytes,status,submitted_profile,
        consented_at,submitted_at,reviewed_at,review_note,reviewer) values(latest,provider,object_id,document,'image/jpeg',1,'rejected','{}',
        submitted,submitted,submitted,'Synthetic newer rejected review.','isolated-m9-test');
    end if;
    set local role authenticated;
    perform pg_temp.maintenance_assert(public.publish_provider_rate_card(card,publish_op,1) = published,
      'original publish result replay precedes NEW mutable eligibility: ' || key);
    if key = 'scope' then
      perform pg_temp.maintenance_assert(public.get_provider_rate_profile() -> 'can_publish' = 'true'::jsonb,'empty repair rates remain publishable when an unused scope is inactive');
      perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(card,pg_catalog.gen_random_uuid(),
        '{"expected_revision":6,"scope_rates":[{"scope_code":"washing_machine_drain_service","min_amount_minor":1,"max_amount_minor":2}]}'),'P0001','maintenance.errors.scope');
    else
      perform pg_temp.maintenance_expect_error(pg_temp.maintenance_publish_sql(card,pg_catalog.gen_random_uuid(),case when key = 'latest_verification' then 6 else 5 end),
        'P0001','maintenance.errors.ineligible');
    end if;
    perform pg_temp.maintenance_assert(pg_catalog.jsonb_array_length(public.get_provider_rate_profile() -> 'cards') = 1,
      'existing/withdrawn cards remain owner-visible after eligibility loss: ' || key);
    set local role postgres;
    if key = 'role' then update public.profiles set role = 'provider' where id = provider;
    elsif key = 'skill' then insert into public.provider_skills(user_id,category_id,position) values(provider,pg_catalog.current_setting('maintenance_test.wm')::uuid,1);
    elsif key = 'category' then update public.service_categories set is_active = true where id = pg_catalog.current_setting('maintenance_test.wm')::uuid;
    elsif key = 'area' then insert into public.provider_service_areas(user_id,position,label) values(provider,1,'Cairo');
    elsif key = 'type' then update public.maintenance_appliance_types set is_active = true where appliance_type = 'washing_machine';
    elsif key = 'scope' then update public.maintenance_scopes set is_active = true where scope_code = 'washing_machine_drain_service';
    else delete from public.provider_verifications where id = latest;
    end if;
  end loop;
  perform pg_temp.maintenance_assert(salahly_private.maintenance_rate_applicable(card),'explicit current unexpired active card is applicable');
  delete from public.provider_skills where user_id = provider;
  delete from public.provider_service_areas where user_id = provider;
  update public.profiles set role = 'customer' where id = provider;
  perform pg_temp.maintenance_assert(not salahly_private.maintenance_rate_applicable(card),'applicability rechecks current role/skill/area despite retained verified publication');
  set local role authenticated;
  withdrawn := public.withdraw_provider_rate_card(card,withdraw_op,6);
  perform pg_temp.maintenance_assert(withdrawn #> '{item,is_active}' = 'false'::jsonb and withdrawn #> '{item,revision}' = '7'::jsonb
    and withdrawn #> '{item,published_version}' <> 'null'::jsonb,'withdrawal works after role, skill, and area loss, retaining the declaration');
  perform pg_temp.maintenance_assert(public.withdraw_provider_rate_card(card,withdraw_op,6) = withdrawn
    and public.publish_provider_rate_card(card,publish_op,1) = published,'late owner retries after loss/withdrawal are exact, not reactivation');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(card,pg_catalog.gen_random_uuid(),'{"expected_revision":7}'),'42501','maintenance.errors.access');
  set local role postgres;
  update public.profiles set role = 'provider' where id = provider;
  insert into public.provider_skills(user_id,category_id,position) values(provider,pg_catalog.current_setting('maintenance_test.wm')::uuid,1),
    (provider,pg_catalog.current_setting('maintenance_test.ac')::uuid,2);
  insert into public.provider_service_areas(user_id,position,label) values(provider,1,'Cairo'),(provider,2,'Alexandria');
end;
$current_eligibility_and_late_replay$;

do $atomic_failure_and_expiry$
declare
  provider uuid := pg_catalog.current_setting('maintenance_test.verified')::uuid;
  failing_card uuid := pg_catalog.gen_random_uuid();
  failing_op uuid := pg_catalog.gen_random_uuid();
  card uuid := pg_catalog.gen_random_uuid();
  save_op uuid := pg_catalog.gen_random_uuid();
  publish_op uuid := pg_catalog.gen_random_uuid();
  version_id uuid := pg_catalog.gen_random_uuid();
  created timestamptz := pg_catalog.clock_timestamp() - interval '960 hours';
  published timestamptz;
  result jsonb;
  expired jsonb;
  draft jsonb;
  versions_before integer;
begin
  perform pg_temp.maintenance_login(provider);
  select count(*) into versions_before from public.provider_rate_versions;
  perform pg_temp.maintenance_expect_error(pg_catalog.format($probe$
    do $failure$ begin
      create function pg_temp.maintenance_injected_failure() returns trigger language plpgsql set search_path = ''
      as $body$ begin raise exception using message = 'maintenance.errors.scope'; end; $body$;
      create trigger maintenance_injected_failure before insert on public.provider_rate_version_scopes
        for each row execute function pg_temp.maintenance_injected_failure();
      perform public.save_provider_rate_card(%L,%L,0,'washing_machine','Cairo',10000,'Synthetic inspection only.','',
        '[{"scope_code":"washing_machine_drain_service","min_amount_minor":1,"max_amount_minor":2}]');
      perform public.publish_provider_rate_card(%L,%L,1);
    end; $failure$;
  $probe$,failing_card,pg_catalog.gen_random_uuid(),failing_card,failing_op),'P0001','maintenance.errors.scope');
  perform pg_temp.maintenance_assert(not exists(select 1 from public.provider_rate_cards where id = failing_card)
    and not exists(select 1 from public.maintenance_operations where owner_id = provider and operation_id = failing_op)
    and (select count(*) from public.provider_rate_versions) = versions_before and not exists(select 1 from public.maintenance_write_commands),
    'injected scope-child failure rolls back head, appended version, children, operation result, and capability atomically');

  -- Historical clock inputs are confined to explicit trusted test setup. No
  -- public RPC takes a clock/provenance override; no migration seeds these rows.
  perform salahly_private.lock_maintenance_owner();
  perform salahly_private.begin_maintenance_write(provider,'save_rate',card);
  insert into public.provider_rate_cards(id,provider_id,appliance_type,city,inspection_fee_minor,inclusions,exclusions,
    scope_rates,currency,revision,is_active,created_at,updated_at)
    values(card,provider,'washing_machine','Cairo',10000,'Synthetic expired inspection only.','',
      '[{"scope_code":"washing_machine_drain_service","min_amount_minor":1,"max_amount_minor":2}]','EGP',1,false,created,created);
  perform salahly_private.finish_maintenance_write(provider,save_op,'save_rate',card,
    '{"expected_revision":0,"appliance_type":"washing_machine","city":"Cairo","inspection_fee_minor":10000,"inclusions":"Synthetic expired inspection only.","exclusions":"","scope_rates":[{"scope_code":"washing_machine_drain_service","min_amount_minor":1,"max_amount_minor":2}]}',
    pg_catalog.jsonb_build_object('item',salahly_private.maintenance_rate_snapshot(card)));
  published := created + interval '1 second';
  perform salahly_private.begin_maintenance_write(provider,'publish_rate',card);
  insert into public.provider_rate_versions(id,card_id,provider_id,appliance_type,city,inspection_fee_minor,inclusions,exclusions,
    currency,revision,published_at,valid_until,source_kind)
    values(version_id,card,provider,'washing_machine','Cairo',10000,'Synthetic expired inspection only.','',
      'EGP',2,published,published + interval '720 hours','provider_declared');
  insert into public.provider_rate_version_scopes(version_id,scope_code,min_amount_minor,max_amount_minor)
    values(version_id,'washing_machine_drain_service',1,2);
  update public.provider_rate_cards set revision = 2,is_active = true,published_version_id = version_id,updated_at = published where id = card;
  expired := salahly_private.finish_maintenance_write(provider,publish_op,'publish_rate',card,'{"expected_revision":1,"valid_days":30}',
    pg_catalog.jsonb_build_object('item',salahly_private.maintenance_rate_snapshot(card)));
  perform pg_temp.maintenance_assert(not salahly_private.maintenance_rate_applicable(card)
    and not salahly_private.maintenance_rate_applicable(pg_catalog.gen_random_uuid()),
    'expiry is rechecked; a broad verified appliance skill alone is never an offering');
  set local role authenticated;
  perform pg_temp.maintenance_assert(pg_catalog.jsonb_array_length(public.get_provider_rate_profile() -> 'cards') = 2
    and public.publish_provider_rate_card(card,publish_op,1) = expired,'expired versions remain owner-visible and original operation remains replayable');
  draft := public.save_provider_rate_card(card,pg_catalog.gen_random_uuid(),2,'washing_machine','cairo',20000,'New draft inspection only.','','[]');
  perform pg_temp.maintenance_assert(draft #> '{item,published_version}' = expired #> '{item,published_version}'
    and draft #> '{item,is_active}' = 'true'::jsonb,'editing an expired draft neither changes its snapshot nor silently extends validity');
  result := public.publish_provider_rate_card(card,pg_catalog.gen_random_uuid(),3);
  perform pg_temp.maintenance_assert(result #> '{item,published_version,id}' <> expired #> '{item,published_version,id}'
    and result #> '{item,published_version,revision}' = '4'::jsonb,'expiry renewal needs explicit publication and a NEW immutable version');
  set local role postgres;
  perform pg_temp.maintenance_assert(salahly_private.maintenance_rate_applicable(card)
    and salahly_private.maintenance_version_snapshot(version_id) = expired #> '{item,published_version}',
    'renewed explicit offering is applicable while the expired historical declaration is untouched');
end;
$atomic_failure_and_expiry$;

do $role_and_private_access$
declare
  key text;
  relation_name text;
  routine_sql text;
  card uuid := pg_catalog.current_setting('maintenance_test.card')::uuid;
begin
  foreach key in array array['customer_a','customer_b','verified','pending'] loop
    perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.' || key)::uuid);
    set local role authenticated;
    -- Application-role metadata never substitutes for current database role.
    perform pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',auth.uid(),'role','authenticated',
      'app_role',case when key like 'customer%' then 'provider' else 'customer' end,
      'app_metadata',pg_catalog.jsonb_build_object('role','admin'))::text,true);
    foreach relation_name in array array['maintenance_appliance_types','maintenance_scopes','customer_appliances','provider_rate_cards',
      'provider_rate_versions','provider_rate_version_scopes','maintenance_operations','maintenance_write_commands'] loop
      perform pg_temp.maintenance_expect_error('select * from public.' || relation_name,'42501');
      perform pg_temp.maintenance_expect_error('delete from public.' || relation_name,'42501');
    end loop;
    if key like 'customer%' then
      perform pg_temp.maintenance_expect_error('select public.get_provider_rate_profile()','42501','maintenance.errors.access');
      perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()),'42501','maintenance.errors.access');
    else
      perform pg_temp.maintenance_expect_error('select public.get_customer_appliances()','42501','maintenance.errors.access');
      perform pg_temp.maintenance_expect_error(pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()),'42501','maintenance.errors.access');
    end if;
    perform pg_temp.maintenance_expect_error('select salahly_private.begin_maintenance_write(auth.uid(),''publish_rate'',gen_random_uuid())','42501');
    perform pg_temp.maintenance_expect_error('select salahly_private.maintenance_operation_result(auth.uid(),gen_random_uuid(),''save_rate'',gen_random_uuid(),''{}'')','42501');
    set local role postgres;
  end loop;
  perform pg_temp.maintenance_login(null);
  set local role authenticated;
  foreach routine_sql in array array['select public.get_maintenance_catalog()','select public.get_customer_appliances()',
    'select public.get_provider_rate_profile()',pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()),
    pg_temp.maintenance_appliance_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid())] loop
    perform pg_temp.maintenance_expect_error(routine_sql,'42501','maintenance.errors.access');
  end loop;
  set local role postgres;
  foreach key in array array['anon','service_role'] loop
    perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.verified')::uuid);
    execute pg_catalog.format('set local role %I',key);
    foreach routine_sql in array array['select public.get_maintenance_catalog()','select public.get_customer_appliances()',
      'select public.get_provider_rate_profile()',pg_temp.maintenance_publish_sql(card,pg_catalog.gen_random_uuid(),7)] loop
      perform pg_temp.maintenance_expect_error(routine_sql,'42501');
    end loop;
    set local role postgres;
  end loop;
end;
$role_and_private_access$;

-- Adversarial BOTH grants and permissive policies: default-deny alone would
-- fail this test. New restrictive gates continue to deny every raw client row.
do $hostile_grants_and_policies$
declare
  relation_name text;
  api_role text;
  affected integer;
  hidden boolean;
begin
  foreach relation_name in array array['maintenance_appliance_types','maintenance_scopes','customer_appliances','provider_rate_cards',
    'provider_rate_versions','provider_rate_version_scopes','maintenance_operations','maintenance_write_commands'] loop
    execute pg_catalog.format('grant select,insert,update,delete on public.%I to authenticated,anon',relation_name);
    execute pg_catalog.format('create policy maintenance_hostile_access on public.%I for all to public using(true) with check(true)',relation_name);
  end loop;
  grant select(inspection_fee_minor),update(city),references(id) on public.provider_rate_cards to authenticated,anon;
  grant select(label),update(customer_id) on public.customer_appliances to authenticated,anon;
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.verified')::uuid);
  foreach api_role in array array['authenticated','anon'] loop
    execute pg_catalog.format('set local role %I',api_role);
    foreach relation_name in array array['maintenance_appliance_types','maintenance_scopes','customer_appliances','provider_rate_cards',
      'provider_rate_versions','provider_rate_version_scopes','maintenance_operations','maintenance_write_commands'] loop
      execute 'select count(*) = 0 from public.' || relation_name into hidden;
      perform pg_temp.maintenance_assert(hidden,'restrictive deny survives permissive policy + raw grants: ' || api_role || '/' || relation_name);
      execute 'delete from public.' || relation_name;
      get diagnostics affected = row_count;
      perform pg_temp.maintenance_assert(affected = 0,'hostile DELETE grant still filters all rows: ' || relation_name);
    end loop;
    update public.provider_rate_cards set inspection_fee_minor = 1;
    get diagnostics affected = row_count;
    perform pg_temp.maintenance_assert(affected = 0,'hostile UPDATE cannot reprice even owned publications');
    perform pg_temp.maintenance_expect_error('insert into public.customer_appliances(id,customer_id,appliance_type,label,revision,created_at,updated_at)
      values(gen_random_uuid(),auth.uid(),''washing_machine'',''Forged inventory'',1,now(),now())','42501');
    set local role postgres;
  end loop;
  perform pg_temp.maintenance_expect_error('select salahly_private.restore_maintenance_security()','P0001','maintenance.errors.invalid');
  foreach relation_name in array array['maintenance_appliance_types','maintenance_scopes','customer_appliances','provider_rate_cards',
    'provider_rate_versions','provider_rate_version_scopes','maintenance_operations','maintenance_write_commands'] loop
    execute pg_catalog.format('drop policy maintenance_hostile_access on public.%I',relation_name);
    execute pg_catalog.format('alter table public.%I disable row level security',relation_name);
    execute pg_catalog.format('alter table public.%I no force row level security',relation_name);
  end loop;
  grant execute on function public.publish_provider_rate_card(uuid,uuid,integer,integer),
    salahly_private.begin_maintenance_write(uuid,text,uuid) to public,anon,service_role;
  perform salahly_private.restore_maintenance_security();
  perform pg_temp.maintenance_assert(not pg_catalog.has_any_column_privilege('authenticated','public.provider_rate_cards','SELECT,UPDATE,REFERENCES')
    and not pg_catalog.has_any_column_privilege('anon','public.customer_appliances','SELECT,UPDATE')
    and not pg_catalog.has_function_privilege('anon','public.publish_provider_rate_card(uuid,uuid,integer,integer)','EXECUTE')
    and not pg_catalog.has_function_privilege('authenticated','salahly_private.begin_maintenance_write(uuid,text,uuid)','EXECUTE'),
    'security repair revokes hostile table/column/helper/RPC grants without adding an alternate API');
end;
$hostile_grants_and_policies$;

do $rate_quota$
declare
  index_number integer;
  result jsonb;
begin
  perform pg_temp.maintenance_login(pg_catalog.current_setting('maintenance_test.verified')::uuid);
  set local role authenticated;
  for index_number in pg_catalog.jsonb_array_length(public.get_provider_rate_profile() -> 'cards') + 1..50 loop
    execute pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()) into result;
  end loop;
  perform pg_temp.maintenance_assert(pg_catalog.jsonb_array_length(public.get_provider_rate_profile() -> 'cards') = 50,
    'rate quota/list bound counts every draft and withdrawn card, not only live cards');
  perform pg_temp.maintenance_expect_error(pg_temp.maintenance_rate_sql(pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()),'P0001','maintenance.errors.limit');
  set local role postgres;
end;
$rate_quota$;

select pg_temp.maintenance_expect_error($probe$do $drift$ begin
  alter table public.customer_appliances add column unauthorized_private_note text;
  perform salahly_private.validate_maintenance_integrity();
end; $drift$;$probe$,'P0001','maintenance.errors.invalid');
select pg_temp.maintenance_expect_error($probe$do $drift$ begin
  alter table public.maintenance_operations drop constraint maintenance_operations_values_check;
  alter table public.maintenance_operations add constraint maintenance_operations_values_check check(true);
  perform salahly_private.validate_maintenance_integrity();
end; $drift$;$probe$,'P0001','maintenance.errors.invalid');
select pg_temp.maintenance_expect_error($probe$do $drift$ begin
  alter table public.provider_rate_versions disable trigger salahly_maintenance_record_guard;
  perform salahly_private.validate_maintenance_integrity();
end; $drift$;$probe$,'P0001','maintenance.errors.invalid');
select pg_temp.maintenance_expect_error($probe$do $drift$ begin
  alter table public.provider_rate_version_scopes drop constraint provider_rate_version_scopes_price_check;
  alter table public.provider_rate_version_scopes add constraint provider_rate_version_scopes_price_check check(true);
  perform salahly_private.validate_maintenance_integrity();
end; $drift$;$probe$,'P0001','maintenance.errors.invalid');
select pg_temp.maintenance_expect_error($probe$do $drift$ begin
  alter table public.provider_rate_cards drop constraint provider_rate_cards_published_version_fkey;
  perform salahly_private.validate_maintenance_integrity();
end; $drift$;$probe$,'P0001','maintenance.errors.invalid');
select pg_temp.maintenance_expect_error($probe$do $drift$ begin
  alter policy salahly_provider_rate_cards_client_deny on public.provider_rate_cards using(true) with check(true);
  perform salahly_private.restore_maintenance_security();
end; $drift$;$probe$,'P0001','maintenance.errors.invalid');
select pg_temp.maintenance_expect_error($probe$do $drift$ begin
  alter table public.maintenance_operations alter column result drop not null;
  perform salahly_private.validate_maintenance_integrity();
end; $drift$;$probe$,'P0001','maintenance.errors.invalid');

do $complete$
begin
  perform salahly_private.validate_maintenance_integrity();
  perform pg_temp.maintenance_assert(not exists(select 1 from public.maintenance_write_commands),
    'all capabilities cleared; failures committed no partial operation/version children');
  perform pg_temp.maintenance_assert(not exists(select 1 from pg_catalog.pg_policies where schemaname = 'public'
    and tablename in ('provider_matching_profiles','matching_rules','request_marketplace_listings','provider_quotes','service_jobs','job_status_history')),
    'Phase1 leaves all original M7/M8 policy/eligibility boundaries untouched');
  raise notice 'PASS: all Salahly maintenance foundation authorization/versioning/inventory SQL checks passed; rolling back every fixture.';
end;
$complete$;
rollback;
