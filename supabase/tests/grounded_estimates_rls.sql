-- Synthetic fixtures; entire suite rolls back. No hosted services are exercised.
begin;
set local search_path = '';
create temporary table estimate_test_scope(unused boolean);
create function pg_temp.estimate_assert(ok boolean, label text) returns void
language plpgsql as $$ begin
  if ok is distinct from true then raise exception 'FAIL: %',label; end if;
  raise notice 'PASS: %',label;
end $$;
create function pg_temp.estimate_error(command text) returns void
language plpgsql as $$ begin
  begin execute command; exception when others then
    raise notice 'PASS: rejected %',sqlstate; return;
  end;
  raise exception 'FAIL: command was accepted: %',command;
end $$;
create function pg_temp.estimate_login(actor uuid) returns void
language plpgsql as $$ begin
  perform set_config('request.jwt.claim.sub',coalesce(actor::text,''),true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',actor,'role','authenticated')::text,true);
end $$;
create function pg_temp.estimate_preview(city text default 'Cairo', scope text default 'washing_machine_drain_service') returns jsonb
language sql as $$ select public.preview_grounded_estimate(
  current_setting('estimate.wm')::uuid,'washing_machine',city,scope); $$;
do $$ begin
  execute format('grant usage on schema %I to authenticated,anon,service_role',
    (select nspname from pg_namespace where oid = pg_my_temp_schema()));
end $$;
grant execute on function pg_temp.estimate_assert(boolean,text),pg_temp.estimate_error(text),
  pg_temp.estimate_login(uuid),pg_temp.estimate_preview(text,text) to authenticated,anon,service_role;

do $$ declare p record; actor uuid; document text; submitted jsonb; card uuid;
  wm uuid := (select id from public.service_categories where slug='appliance_repair');
begin
  perform set_config('estimate.wm',wm::text,true);
  -- Replay retains real synthetic providers from the race suites. Isolate this
  -- calculator fixture without deleting their immutable rates; rollback restores areas.
  delete from public.provider_service_areas;
  perform pg_temp.estimate_assert(has_function_privilege('authenticated','public.preview_grounded_estimate(uuid,text,text,text)','EXECUTE')
    and not has_function_privilege('anon','public.preview_grounded_estimate(uuid,text,text,text)','EXECUTE')
    and not has_function_privilege('service_role','public.preview_grounded_estimate(uuid,text,text,text)','EXECUTE'),'RPC exact ACL');
  perform pg_temp.estimate_assert((select prosecdef and proconfig = array['search_path=""']
    and pg_get_userbyid(proowner)='postgres' from pg_proc where oid='public.preview_grounded_estimate(uuid,text,text,text)'::regprocedure),
    'definer owner and closed search path');
  for p in select unnest(array['provider_rate_cards','provider_rate_versions','provider_rate_version_scopes']) as name loop
    perform pg_temp.estimate_assert(not has_table_privilege('authenticated','public.'||p.name,'SELECT')
      and not has_any_column_privilege('authenticated','public.'||p.name,'SELECT'),'no direct rate disclosure '||p.name);
  end loop;
  for p in select * from (values ('customer',0),('one',1),('two',2),('draft',3)) v(name,n) loop
    actor := gen_random_uuid();
    perform set_config('estimate.'||p.name,actor::text,true);
    insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
      values(actor,'authenticated','authenticated',actor||'@example.invalid','{"provider":"email"}',
        jsonb_build_object('full_name','Estimate '||p.name,'role',case when p.n=0 then 'customer' else 'provider' end),now(),now());
    if p.n>0 then
      perform pg_temp.estimate_login(actor);
      set local role authenticated;
      perform public.save_provider_onboarding(actor,'Synthetic estimate test provider.',array[wm],array['Cairo'],
        '[{"weekday":1,"start_minute":480,"end_minute":1080}]');
      set local role postgres;
      document := actor||'/'||replace(gen_random_uuid()::text,'-','')||'.jpg';
      insert into storage.objects(bucket_id,name,owner_id,metadata)
        values('provider-verification',document,actor::text,'{"mimetype":"image/jpeg","size":1}');
      set local role authenticated;
      submitted := public.submit_provider_verification(actor,document,true);
      set local role postgres;
      perform public.review_provider_verification((submitted #>> '{verification,id}')::uuid,'verified',null,'estimate-test');
      card := gen_random_uuid();
      perform set_config('estimate.card_'||p.name,card::text,true);
      set local role authenticated;
      perform public.save_provider_rate_card(card,gen_random_uuid(),0,'washing_machine','Cairo',20000+p.n,
        'Inspection visit only.','Parts and repairs need separate approval.',
        jsonb_build_array(jsonb_build_object('scope_code','washing_machine_drain_service','min_amount_minor',25001+p.n,
          'max_amount_minor',45001+p.n)));
      if p.name <> 'draft' then perform public.publish_provider_rate_card(card,gen_random_uuid(),1,30); end if;
      set local role postgres;
    end if;
  end loop;
end $$;

do $$ declare result jsonb; source jsonb; retained jsonb; category uuid := current_setting('estimate.wm')::uuid;
begin
  perform pg_temp.estimate_login(null);
  set local role authenticated;
  perform pg_temp.estimate_error('select pg_temp.estimate_preview()');
  perform pg_temp.estimate_login(current_setting('estimate.one')::uuid);
  perform pg_temp.estimate_error('select pg_temp.estimate_preview()');
  perform pg_temp.estimate_login(current_setting('estimate.customer')::uuid);
  result := pg_temp.estimate_preview(E' \tCaIrO\n');
  perform pg_temp.estimate_assert(result->>'city'='CaIrO' and result->>'currency'='EGP','trim/case exact city matching');
  perform pg_temp.estimate_assert(result->'min_amount_minor'='25002' and result->'max_amount_minor'='45003'
    and jsonb_array_length(result->'sources')=2,'integer envelope of same work, no sum, no draft and no fee addition');
  retained := result->'sources';
  perform pg_temp.estimate_assert(result-array['category_id','appliance_type','city','scope_code','currency','calculated_at',
    'min_amount_minor','max_amount_minor','sources']='{}','exact response projection');
  for source in select value from jsonb_array_elements(result->'sources') loop
    perform pg_temp.estimate_assert(source-array['provider_name','version']='{}'
      and source->>'provider_name' like 'Estimate %','public display name only');
    perform pg_temp.estimate_assert((source->'version')-array['id','card_id','provider_id','appliance_type','city','inspection_fee_minor',
      'inclusions','exclusions','currency','revision','published_at','valid_until','source_kind','scope_rates']='{}','no credential/location/draft fields');
    perform pg_temp.estimate_assert(source#>>'{version,source_kind}'='provider_declared'
      and source#>>'{version,exclusions}'='Parts and repairs need separate approval.'
      and (source#>>'{version,inspection_fee_minor}')::integer between 20001 and 20002
      and jsonb_array_length(source#>'{version,scope_rates}')=1,'separate fee, selected scope, exclusions and provenance');
  end loop;
  perform pg_temp.estimate_assert(pg_temp.estimate_preview('Giza')->'sources'='[]'
    and pg_temp.estimate_preview('القاهرة')->'min_amount_minor'='null','no other area or blanket city alias fallback');
  perform pg_temp.estimate_assert(pg_temp.estimate_preview('Cairo','washing_machine_pump_replacement')->'sources'='[]','unpriced scope unavailable');
  perform pg_temp.estimate_error($q$select pg_temp.estimate_preview('Cairo','air_conditioner_cleaning')$q$);
  perform pg_temp.estimate_error($q$select pg_temp.estimate_preview('Cairo','invented')$q$);
  perform pg_temp.estimate_error($q$select pg_temp.estimate_preview(' ')$q$);
  perform pg_temp.estimate_error($q$select pg_temp.estimate_preview(repeat('x',101))$q$);
  perform pg_temp.estimate_error(format('select public.preview_grounded_estimate(%L,''air_conditioner'',''Cairo'',''air_conditioner_cleaning'')',category));
  perform pg_temp.estimate_error('select * from public.provider_rate_versions');
  set local role postgres;
  perform pg_temp.estimate_error('update public.provider_rate_versions set inspection_fee_minor=1');
  update public.maintenance_scopes set is_active=false where scope_code='washing_machine_drain_service';
  set local role authenticated;
  perform pg_temp.estimate_error('select pg_temp.estimate_preview()');
  set local role postgres;
  update public.maintenance_scopes set is_active=true where scope_code='washing_machine_drain_service';
  update public.service_categories set is_active=false where id=category;
  set local role authenticated;
  perform pg_temp.estimate_error('select pg_temp.estimate_preview()');
  set local role postgres;
  update public.service_categories set is_active=true where id=category;
  -- A saved draft must not replace the published source.
  perform pg_temp.estimate_login(current_setting('estimate.one')::uuid);
  set local role authenticated;
  perform public.save_provider_rate_card(current_setting('estimate.card_one')::uuid,gen_random_uuid(),2,'washing_machine','Cairo',999,
    'Private unpublished terms','PRIVATE', '[{"scope_code":"washing_machine_drain_service","min_amount_minor":1,"max_amount_minor":2}]');
  perform pg_temp.estimate_login(current_setting('estimate.customer')::uuid);
  perform pg_temp.estimate_assert(pg_temp.estimate_preview()->'sources'=retained,'draft edit retains immutable published sources');
  perform pg_temp.estimate_login(current_setting('estimate.one')::uuid);
  perform public.withdraw_provider_rate_card(current_setting('estimate.card_one')::uuid,gen_random_uuid(),3);
  perform pg_temp.estimate_login(current_setting('estimate.customer')::uuid);
  perform pg_temp.estimate_assert(jsonb_array_length(pg_temp.estimate_preview()->'sources')=1,'withdrawal removes source');
  set local role postgres;
  -- Controlled fixture mutations exercise current provider eligibility.
  delete from public.provider_service_areas where user_id=current_setting('estimate.two')::uuid;
  set local role authenticated;
  perform pg_temp.estimate_assert(pg_temp.estimate_preview()->'sources'='[]','removed provider area is ineligible');
  set local role postgres;
  insert into public.provider_service_areas(user_id,position,label) values(current_setting('estimate.two')::uuid,1,'Cairo');
  update public.profiles set role='customer' where id=current_setting('estimate.two')::uuid;
  set local role authenticated;
  perform pg_temp.estimate_assert(pg_temp.estimate_preview()->'sources'='[]','changed provider role is ineligible');
  set local role postgres;
  update public.profiles set role='provider' where id=current_setting('estimate.two')::uuid;
  update public.provider_verifications set status='rejected',review_note='Synthetic revoked credential.' where user_id=current_setting('estimate.two')::uuid;
  set local role authenticated;
  perform pg_temp.estimate_assert(pg_temp.estimate_preview()->'sources'='[]','unverified provider is ineligible');
  set local role postgres;
  update public.provider_verifications set status='verified',review_note=null where user_id=current_setting('estimate.two')::uuid;
  delete from public.provider_skills where user_id=current_setting('estimate.two')::uuid;
  set local role authenticated;
  perform pg_temp.estimate_assert(pg_temp.estimate_preview()->'sources'='[]','removed category skill is ineligible');
  set local role postgres;
  insert into public.provider_skills(user_id,category_id,position) values(current_setting('estimate.two')::uuid,category,1);
  -- Immutable records cannot expire via client writes; time fixture is trusted and rolled back.
  alter table public.provider_rate_versions disable trigger salahly_maintenance_record_guard;
  update public.provider_rate_versions set published_at=published_at-interval '60 days',valid_until=valid_until-interval '60 days';
  alter table public.provider_rate_versions enable trigger salahly_maintenance_record_guard;
  set local role authenticated;
  perform pg_temp.estimate_assert(pg_temp.estimate_preview()->'sources'='[]','expired sources unavailable with null range');
  set local role postgres;
end $$;
do $$ begin raise notice 'PASS: all Salahly grounded estimate checks passed'; end $$;
rollback;
