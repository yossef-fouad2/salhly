-- Run against a migrated local database as postgres. All fixtures roll back.
begin;
set local search_path = '';
create function pg_temp.ai_assert(ok boolean, label text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'FAIL: %', label; end if;
  raise notice 'PASS: %', label;
end $$;
create function pg_temp.ai_denied(command text) returns void language plpgsql as $$
begin
  begin execute command;
  exception when insufficient_privilege then return;
  end;
  raise exception 'FAIL: expected insufficient_privilege: %',command;
end $$;
do $$ declare customer uuid := gen_random_uuid(); provider uuid := gen_random_uuid(); n integer;
begin
  perform set_config('ai.customer',customer::text,true);
  perform set_config('ai.provider',provider::text,true);
  insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at) values
    (customer,'authenticated','authenticated',customer||'@example.invalid','{}','{"full_name":"AI test","role":"customer"}',now(),now()),
    (provider,'authenticated','authenticated',provider||'@example.invalid','{}','{"full_name":"AI test","role":"provider"}',now(),now());
  perform pg_temp.ai_assert((select relrowsecurity from pg_class where oid='public.ai_assistance_quotas'::regclass),'quota RLS enabled');
  perform pg_temp.ai_assert((select prosecdef and proconfig=array['search_path=""'] and pg_get_userbyid(proowner)='postgres'
    from pg_proc where oid='public.consume_ai_assistance_quota(uuid)'::regprocedure),'trusted owner and closed search path');
  perform pg_temp.ai_assert(not has_function_privilege('anon','public.consume_ai_assistance_quota(uuid)','execute')
    and not has_function_privilege('authenticated','public.consume_ai_assistance_quota(uuid)','execute')
    and has_function_privilege('service_role','public.consume_ai_assistance_quota(uuid)','execute'),'RPC service-only grant');
  for n in 1..5 loop
    perform pg_temp.ai_assert(public.consume_ai_assistance_quota(customer),'first five accepted');
  end loop;
  perform pg_temp.ai_assert(not public.consume_ai_assistance_quota(customer),'sixth denied atomically');
  perform pg_temp.ai_assert((select minute_count=5 and day_count=5 from public.ai_assistance_quotas where user_id=customer),'denial does not increment');
  for n in 1..3 loop
    update public.ai_assistance_quotas set minute_started_at=clock_timestamp()-interval '61 seconds' where user_id=customer;
    perform public.consume_ai_assistance_quota(customer) from generate_series(1,5);
  end loop;
  update public.ai_assistance_quotas set minute_started_at=clock_timestamp()-interval '61 seconds' where user_id=customer;
  perform pg_temp.ai_assert(not public.consume_ai_assistance_quota(customer),'daily twentieth cap survives minute reset');
  perform pg_temp.ai_assert((select day_count=20 from public.ai_assistance_quotas where user_id=customer),'daily exact count');
  update public.ai_assistance_quotas set day_started_at=clock_timestamp()-interval '25 hours' where user_id=customer;
  perform pg_temp.ai_assert(public.consume_ai_assistance_quota(customer),'elapsed windows reset together');
  perform pg_temp.ai_assert((select day_count=1 and minute_count=1 from public.ai_assistance_quotas where user_id=customer),'resets reuse single row');
  perform pg_temp.ai_denied(format('select public.consume_ai_assistance_quota(%L)',provider));
  perform pg_temp.ai_denied(format('select public.consume_ai_assistance_quota(%L)',gen_random_uuid()));
end $$;
do $$ declare role_name text;
begin
  foreach role_name in array array['anon','authenticated','service_role'] loop
    perform pg_temp.ai_assert(not has_table_privilege(role_name,'public.ai_assistance_quotas','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      and not has_any_column_privilege(role_name,'public.ai_assistance_quotas','SELECT,INSERT,UPDATE,REFERENCES'),'no direct quota grants: '||role_name);
  end loop;
end $$;
-- Exercise permissions using actual roles, not only catalog assertions.
set local role authenticated;
do $$ begin
  begin perform public.consume_ai_assistance_quota(current_setting('ai.customer')::uuid);
    raise exception 'FAIL: authenticated executed quota RPC';
  exception when insufficient_privilege then null; end;
  begin update public.ai_assistance_quotas set minute_count=0;
    raise exception 'FAIL: authenticated edited quotas';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role service_role;
do $$ begin
  if not public.consume_ai_assistance_quota(current_setting('ai.customer')::uuid) then raise exception 'FAIL: service quota RPC'; end if;
  begin perform public.consume_ai_assistance_quota(current_setting('ai.provider')::uuid);
    raise exception 'FAIL: provider consumed quota';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
-- Atomicity is supplied by the row lock; the local SQL harness also exercises
-- simultaneous calls from separate database sessions.
do $$ begin raise notice 'PASS: all Salahly AI assistance checks passed'; end $$;
rollback;
