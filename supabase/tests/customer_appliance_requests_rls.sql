-- Synthetic, rollback-only checks for the optional private request/appliance link.
-- Run the whole file as postgres in a test project after all eight migrations.
begin;
set local search_path = '';
set local timezone = 'UTC';

create temporary table appliance_request_test_scope(unused boolean) on commit drop;
create function pg_temp.link_assert(p_condition boolean, p_label text)
returns void language plpgsql security invoker set search_path = '' as $function$
begin
  if p_condition is distinct from true then raise exception 'FAIL: %',p_label; end if;
  raise notice 'PASS: %',p_label;
end;
$function$;
create function pg_temp.link_error(p_sql text, p_state text, p_message text default null)
returns void language plpgsql security invoker set search_path = '' as $function$
declare actual_state text; actual_message text;
begin
  begin execute p_sql;
  exception when others then
    get stacked diagnostics actual_state = returned_sqlstate, actual_message = message_text;
  end;
  if actual_state is distinct from p_state or
    (p_message is not null and actual_message is distinct from p_message) then
    raise exception 'FAIL: expected % / %, got % / %',p_state,p_message,actual_state,actual_message;
  end if;
  raise notice 'PASS (expected error): % / %',actual_state,actual_message;
end;
$function$;
create function pg_temp.link_login(p_id uuid)
returns void language plpgsql security invoker set search_path = '' as $function$
begin
  perform pg_catalog.set_config('request.jwt.claim.sub',coalesce(p_id::text,''),true);
  perform pg_catalog.set_config('request.jwt.claims',
    pg_catalog.jsonb_build_object('sub',p_id,'role','authenticated')::text,true);
end;
$function$;
create function pg_temp.link_submit(p_id uuid, p_appliance uuid, p_category uuid default null)
returns text language sql security invoker set search_path = '' as $function$
  select pg_catalog.format(
    'select public.submit_service_request(%L::uuid,%L::uuid,%L,%L,%L,%L,null,''[]''::jsonb,true,%L::uuid)',
    p_id,coalesce(p_category,pg_catalog.current_setting('link_test.category')::uuid),
    'Washer needs repair','The washer stops before draining and needs repair.',
    'Cairo','42 Synthetic Street, apartment 3',p_appliance);
$function$;

do $grants$ begin
  execute pg_catalog.format('grant usage on schema %I to anon,authenticated,service_role',
    (select nspname from pg_catalog.pg_namespace where oid = pg_catalog.pg_my_temp_schema()));
end; $grants$;
grant execute on function pg_temp.link_assert(boolean,text),pg_temp.link_error(text,text,text),
  pg_temp.link_login(uuid),pg_temp.link_submit(uuid,uuid,uuid) to anon,authenticated,service_role;

do $fixtures$
declare customer_a uuid := pg_catalog.gen_random_uuid();
  customer_b uuid := pg_catalog.gen_random_uuid();
  provider uuid := pg_catalog.gen_random_uuid();
  appliance_a uuid := pg_catalog.gen_random_uuid();
  appliance_b uuid := pg_catalog.gen_random_uuid();
  second_appliance uuid := pg_catalog.gen_random_uuid();
  routine text;
begin
  perform pg_temp.link_assert(current_user = 'postgres','test starts as postgres');
  foreach routine in array array[
    'public.submit_service_request(uuid,uuid,text,text,text,text,timestamptz,jsonb,boolean)',
    'public.submit_service_request(uuid,uuid,text,text,text,text,timestamptz,jsonb,boolean,uuid)'
  ] loop
    perform pg_temp.link_assert(pg_catalog.has_function_privilege('authenticated',routine,'EXECUTE')
      and not pg_catalog.has_function_privilege('anon',routine,'EXECUTE')
      and not pg_catalog.has_function_privilege('service_role',routine,'EXECUTE'),
      'old and new RPCs retain authenticated-only grants: ' || routine);
    perform pg_temp.link_assert((select prosecdef and
      pg_catalog.pg_get_userbyid(proowner) = 'postgres' and proconfig @> array['search_path=""']
      from pg_catalog.pg_proc where oid = routine::regprocedure),'definer and empty search path: ' || routine);
  end loop;
  perform pg_temp.link_assert(exists(select 1 from pg_catalog.pg_constraint
    where conrelid = 'public.service_requests'::regclass
      and confrelid = 'public.customer_appliances'::regclass and contype = 'f'
      and confdeltype = 'r' and convalidated),'validated DELETE RESTRICT appliance foreign key');
  perform pg_temp.link_assert(exists(select 1 from pg_catalog.pg_indexes
    where schemaname = 'public' and indexname = 'service_requests_customer_appliance_history_idx'
      and indexdef like '%(customer_id, appliance_id, created_at DESC, id DESC)%'),
    'owner/appliance keyset-history index');
  perform pg_temp.link_assert(not pg_catalog.has_any_column_privilege('authenticated',
    'public.service_requests','INSERT,UPDATE,REFERENCES'),'link adds no direct request write privileges');
  perform pg_temp.link_assert(not pg_catalog.has_table_privilege('authenticated',
    'public.customer_appliances','SELECT'),'appliance metadata remains RPC-only');

  insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    select id,'authenticated','authenticated','appliance-link-' || id::text || '@example.invalid',
      '{"provider":"email","providers":["email"]}'::jsonb,
      pg_catalog.jsonb_build_object('full_name','Synthetic appliance owner','role',app_role),
      pg_catalog.now(),pg_catalog.now()
    from (values(customer_a,'customer'),(customer_b,'customer'),(provider,'provider')) fixture(id,app_role);
  perform pg_catalog.set_config('link_test.a',customer_a::text,true);
  perform pg_catalog.set_config('link_test.b',customer_b::text,true);
  perform pg_catalog.set_config('link_test.provider',provider::text,true);
  perform pg_catalog.set_config('link_test.appliance',appliance_a::text,true);
  perform pg_catalog.set_config('link_test.second',second_appliance::text,true);
  perform pg_catalog.set_config('link_test.foreign',appliance_b::text,true);
  perform pg_catalog.set_config('link_test.request',pg_catalog.gen_random_uuid()::text,true);
  perform pg_catalog.set_config('link_test.unlinked',pg_catalog.gen_random_uuid()::text,true);
  perform pg_catalog.set_config('link_test.category',
    (select id::text from public.service_categories where slug = 'appliance_repair'),true);
  perform pg_catalog.set_config('link_test.plumbing',
    (select id::text from public.service_categories where slug = 'plumbing'),true);

  perform pg_temp.link_login(customer_a);
  set local role authenticated;
  perform public.save_customer_appliance(appliance_a,pg_catalog.gen_random_uuid(),0,
    'washing_machine','Synthetic kitchen washer');
  perform public.save_customer_appliance(second_appliance,pg_catalog.gen_random_uuid(),0,
    'washing_machine','Synthetic utility washer');
  reset role;
  perform pg_temp.link_login(customer_b);
  set local role authenticated;
  perform public.save_customer_appliance(appliance_b,pg_catalog.gen_random_uuid(),0,
    'washing_machine','Other customer washer');
  reset role;
end;
$fixtures$;

select pg_temp.link_login(pg_catalog.current_setting('link_test.a')::uuid);
set local role authenticated;
do $owner$
declare appliance uuid := pg_catalog.current_setting('link_test.appliance')::uuid;
  request_id uuid := pg_catalog.current_setting('link_test.request')::uuid;
  unlinked_id uuid := pg_catalog.current_setting('link_test.unlinked')::uuid;
  linked jsonb; replay jsonb; unlinked jsonb; listing jsonb;
begin
  execute pg_temp.link_submit(request_id,appliance) into linked;
  perform pg_temp.link_assert(linked ->> 'appliance_id' = appliance::text,
    'owned appliance persisted in private request snapshot');
  perform pg_temp.link_assert(public.get_service_request(request_id) = linked,
    'owner reload retains appliance link');
  listing := public.publish_request_listing(request_id,
    'The washer needs a professional repair.','Cairo',true);
  perform pg_temp.link_assert(pg_catalog.jsonb_typeof(listing) = 'object' and
    not (listing ? 'appliance_id') and not (listing ? 'appliance_label'),
    'separately shared marketplace listing does not disclose appliance metadata');
  execute pg_temp.link_submit(request_id,appliance) into replay;
  perform pg_temp.link_assert(replay = linked,'exact retry preserves canonical request identity and data');
  perform pg_temp.link_error(pg_temp.link_submit(request_id,
    pg_catalog.current_setting('link_test.second')::uuid),'P0001','requests.errors.conflict');
  perform pg_temp.link_error(pg_temp.link_submit(request_id,null),'P0001','requests.errors.conflict');
  perform pg_temp.link_error(pg_temp.link_submit(pg_catalog.gen_random_uuid(),
    pg_catalog.current_setting('link_test.foreign')::uuid),'P0001','requests.errors.appliance');
  perform pg_temp.link_error(pg_temp.link_submit(pg_catalog.gen_random_uuid(),
    pg_catalog.gen_random_uuid()),'P0001','requests.errors.appliance');
  perform pg_temp.link_error(pg_temp.link_submit(pg_catalog.gen_random_uuid(),appliance,
    pg_catalog.current_setting('link_test.plumbing')::uuid),'P0001','requests.errors.appliance_category');

  unlinked := public.submit_service_request(unlinked_id,
    pg_catalog.current_setting('link_test.category')::uuid,'Washer needs repair',
    'The washer stops before draining and needs repair.','Cairo',
    '42 Synthetic Street, apartment 3',null,'[]'::jsonb,true);
  perform pg_temp.link_assert(unlinked -> 'appliance_id' = 'null'::jsonb,
    'legacy nine-argument request remains appliance-optional');
  execute pg_temp.link_submit(unlinked_id,null) into replay;
  perform pg_temp.link_assert(replay = unlinked,'explicit-null new RPC and old RPC have identical semantics');
  perform pg_temp.link_assert((select count(*) from public.service_requests
    where appliance_id = appliance and customer_id = auth.uid()) = 1,
    'appliance-filtered owner history excludes unlinked requests');
  perform pg_temp.link_error(pg_catalog.format(
    'update public.service_requests set appliance_id = null where id = %L::uuid',request_id),'42501');
  perform pg_temp.link_error('select * from public.customer_appliances','42501');

  perform public.archive_customer_appliance(appliance,pg_catalog.gen_random_uuid(),1);
  execute pg_temp.link_submit(request_id,appliance) into replay;
  perform pg_temp.link_assert(replay = linked,'committed exact retry succeeds after appliance archive');
  perform pg_temp.link_error(pg_temp.link_submit(pg_catalog.gen_random_uuid(),appliance),
    'P0001','requests.errors.appliance');
  perform pg_temp.link_assert((public.get_service_request(request_id) ->> 'appliance_id') = appliance::text,
    'archiving retains request history and immutable association');
  perform public.cancel_service_request(request_id);
  execute pg_temp.link_submit(request_id,appliance) into replay;
  perform pg_temp.link_assert(replay ->> 'status' = 'cancelled' and
    replay ->> 'appliance_id' = appliance::text,'retry does not reopen a cancelled linked request');
end;
$owner$;
reset role;

select pg_temp.link_login(pg_catalog.current_setting('link_test.b')::uuid);
set local role authenticated;
do $other_owner$ begin
  perform pg_temp.link_assert(not exists(select 1 from public.service_requests
    where appliance_id = pg_catalog.current_setting('link_test.appliance')::uuid),
    'other customer cannot read linked private history');
  perform pg_temp.link_assert(public.get_service_request(
    pg_catalog.current_setting('link_test.request')::uuid) is null,
    'private read returns no snapshot to another customer');
end; $other_owner$;
reset role;

select pg_temp.link_login(pg_catalog.current_setting('link_test.provider')::uuid);
set local role authenticated;
select pg_temp.link_error(pg_temp.link_submit(pg_catalog.gen_random_uuid(),null),
  '42501','requests.errors.access');
reset role;
set local role anon;
select pg_temp.link_error(pg_temp.link_submit(pg_catalog.gen_random_uuid(),null),'42501');
reset role;

do $done$ begin
  raise notice 'PASS: all Salahly customer appliance request authorization and retry checks passed';
end; $done$;
rollback;
