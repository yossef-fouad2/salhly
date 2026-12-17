-- Rollback-only offer reputation authorization/Storage/lifecycle SQL assertions.
-- Run the WHOLE file as postgres in the disposable run_local.mjs cluster after
-- all migrations through 202611210001. Never replace ROLLBACK with COMMIT.
-- Auth/JWT GUCs and Storage metadata use the runner's existing bootstrap. These
-- synthetic jobs complete via the real lifecycle RPCs, not fabricated seed ratings.
-- This does not validate JWT signatures, Storage HTTP/bytes, or concurrent sessions.
begin;
set local search_path = '';
set local standard_conforming_strings = on;
set local timezone = 'UTC';
create temporary table reputation_test_scope(unused boolean) on commit drop;

create function pg_temp.reputation_assert(p_condition boolean, p_label text)
returns void language plpgsql security invoker set search_path = '' as $function$
begin
  if p_condition is distinct from true then raise exception 'FAIL: %', p_label; end if;
  raise notice 'PASS: %', p_label;
end;
$function$;
create function pg_temp.reputation_error(p_sql text, p_state text, p_message text default null)
returns void language plpgsql security invoker set search_path = '' as $function$
declare actual_state text; actual_message text;
begin
  begin execute p_sql;
  exception when others then get stacked diagnostics actual_state = returned_sqlstate, actual_message = message_text;
  end;
  if actual_state is null or actual_state <> all(pg_catalog.string_to_array(p_state, ','))
    or (p_message is not null and actual_message is distinct from p_message) then
    raise exception 'FAIL: expected % / %, got % / %; SQL: %', p_state, p_message, actual_state, actual_message, p_sql;
  end if;
  raise notice 'PASS (expected error): % / %', actual_state, actual_message;
end;
$function$;
create function pg_temp.reputation_login(p_user uuid)
returns void language plpgsql security invoker set search_path = '' as $function$
begin
  perform pg_catalog.set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
end;
$function$;
create function pg_temp.reputation_id(p_key text)
returns uuid language sql stable security invoker set search_path = '' as $function$
  select pg_catalog.current_setting('reputation_test.' || p_key)::uuid;
$function$;
create function pg_temp.reputation_path(p_user uuid, p_suffix text default '.jpg')
returns text language sql volatile security invoker set search_path = '' as $function$
  select p_user::text || '/' || pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '') || p_suffix;
$function$;
create function pg_temp.reputation_keys(p_value jsonb, p_keys text[], p_label text)
returns void language plpgsql security invoker set search_path = '' as $function$
begin
  perform pg_temp.reputation_assert(pg_catalog.jsonb_typeof(p_value) = 'object'
    and p_value ?& p_keys and p_value - p_keys = '{}'::jsonb, p_label);
end;
$function$;
create function pg_temp.reputation_item(p_request uuid, p_provider uuid)
returns jsonb language sql stable security invoker set search_path = '' as $function$
  select public.get_offer_provider_details(p_request, array[p_provider]) #> '{items,0}';
$function$;

-- Only the initial postgres session may create lifecycle fixtures or switch SQL
-- roles. No fixture helper is a security-definer shortcut for an API role.
create function pg_temp.reputation_job(p_customer uuid, p_provider uuid, p_completed boolean)
returns jsonb language plpgsql security invoker set search_path = '' as $function$
declare request_id uuid := pg_catalog.gen_random_uuid(); quote jsonb; job jsonb;
begin
  perform pg_temp.reputation_login(p_customer);
  set local role authenticated;
  perform public.submit_service_request(request_id, pg_temp.reputation_id('category'), 'Synthetic repair request',
    'PRIVATE-description of a rollback-only repair.', 'Cairo', 'PRIVATE-address apartment 42', null, '[]', true);
  perform public.publish_request_listing(request_id, 'Public synthetic repair summary', 'Cairo', true);
  set local role postgres;
  perform pg_temp.reputation_login(p_provider);
  set local role authenticated;
  quote := public.save_provider_quote(request_id, 12500, 'EGP', 60, 'Synthetic quote terms', 0);
  set local role postgres;
  perform pg_temp.reputation_login(p_customer);
  set local role authenticated;
  job := public.accept_provider_quote((quote ->> 'id')::uuid, 1, true);
  set local role postgres;
  if p_completed then
    perform pg_temp.reputation_login(p_provider);
    set local role authenticated;
    perform public.transition_service_job((job ->> 'id')::uuid, 'selected', 'in_progress');
    perform public.transition_service_job((job ->> 'id')::uuid, 'in_progress', 'awaiting_confirmation');
    set local role postgres;
    perform pg_temp.reputation_login(p_customer);
    set local role authenticated;
    job := public.transition_service_job((job ->> 'id')::uuid, 'awaiting_confirmation', 'completed');
    set local role postgres;
  end if;
  return job;
end;
$function$;
revoke all on function pg_temp.reputation_job(uuid, uuid, boolean) from public, anon, authenticated, service_role;
do $temp_grants$
begin
  execute pg_catalog.format('grant usage on schema %I to authenticated, anon, service_role',
    (select nspname from pg_catalog.pg_namespace where oid = pg_catalog.pg_my_temp_schema()));
end;
$temp_grants$;
grant execute on function pg_temp.reputation_assert(boolean,text), pg_temp.reputation_error(text,text,text),
  pg_temp.reputation_login(uuid), pg_temp.reputation_id(text), pg_temp.reputation_path(uuid,text),
  pg_temp.reputation_keys(jsonb,text[],text), pg_temp.reputation_item(uuid,uuid) to authenticated, anon, service_role;

do $security_contract$
declare relation_name text; api_role text; routine_name text; routine record;
begin
  perform pg_temp.reputation_assert(current_user = 'postgres', 'whole offer reputation suite starts as postgres');
  foreach relation_name in array array['provider_avatar_profiles', 'service_job_reviews'] loop
    perform pg_temp.reputation_assert((select relrowsecurity and relforcerowsecurity
      and pg_catalog.pg_get_userbyid(relowner) = 'postgres' from pg_catalog.pg_class
      where oid = ('public.' || relation_name)::regclass), 'postgres-owned forced RLS: ' || relation_name);
    foreach api_role in array array['anon', 'authenticated', 'service_role'] loop
      perform pg_temp.reputation_assert(not pg_catalog.has_table_privilege(api_role, 'public.' || relation_name,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
        and not pg_catalog.has_any_column_privilege(api_role, 'public.' || relation_name, 'SELECT,INSERT,UPDATE,REFERENCES'),
        'no client/default table or column privileges: ' || api_role || '/' || relation_name);
    end loop;
    perform pg_temp.reputation_assert((select count(*) from pg_catalog.pg_policy where polrelid = ('public.' || relation_name)::regclass) = 1
      and exists (select 1 from pg_catalog.pg_policy where polrelid = ('public.' || relation_name)::regclass
        and not polpermissive and pg_catalog.pg_get_expr(polqual, polrelid) = 'false'
        and pg_catalog.pg_get_expr(polwithcheck, polrelid) = 'false'), 'independent restrictive deny-all: ' || relation_name);
  end loop;
  perform pg_temp.reputation_assert((select count(*) from pg_catalog.pg_attribute where attrelid = 'public.provider_avatar_profiles'::regclass
    and attnum > 0 and not attisdropped) = 3 and (select count(*) from pg_catalog.pg_attribute
      where attrelid = 'public.service_job_reviews'::regclass and attnum > 0 and not attisdropped) = 5,
    'only contracted professional avatar and rating columns, no contact or comment data');
  foreach routine_name in array array['public.get_provider_avatar()', 'public.set_provider_avatar(text,boolean)',
    'public.get_service_job_review(uuid)', 'public.submit_service_job_review(uuid,integer)', 'public.get_offer_provider_details(uuid,uuid[])'] loop
    perform pg_temp.reputation_assert(pg_catalog.has_function_privilege('authenticated', routine_name, 'EXECUTE')
      and not pg_catalog.has_function_privilege('anon', routine_name, 'EXECUTE')
      and not pg_catalog.has_function_privilege('service_role', routine_name, 'EXECUTE'), 'exact authenticated-only RPC ACL: ' || routine_name);
  end loop;
  for routine in select p.* from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'public' and p.proname in ('get_provider_avatar', 'set_provider_avatar', 'get_service_job_review',
      'submit_service_job_review', 'get_offer_provider_details')) or (n.nspname = 'salahly_private' and p.proname in (
      'validate_provider_avatar_metadata', 'provider_avatar_owned', 'provider_avatar_unreferenced',
      'guard_provider_avatar_object', 'lock_service_job_review', 'guard_service_job_review')) loop
    perform pg_temp.reputation_assert(routine.prosecdef and pg_catalog.pg_get_userbyid(routine.proowner) = 'postgres'
      and routine.proconfig @> array['search_path=""'] and not pg_catalog.has_function_privilege('anon', routine.oid, 'EXECUTE'),
      'definer/postgres/empty-search-path/no-anon: ' || routine.proname);
  end loop;
  foreach routine_name in array array['salahly_private.validate_provider_avatar_metadata(text,jsonb,boolean)',
    'salahly_private.guard_provider_avatar_object()', 'salahly_private.lock_service_job_review(uuid)', 'salahly_private.guard_service_job_review()'] loop
    perform pg_temp.reputation_assert(not pg_catalog.has_function_privilege('authenticated', routine_name, 'EXECUTE')
      and not pg_catalog.has_function_privilege('service_role', routine_name, 'EXECUTE'), 'internal-only validation/lock/trigger: ' || routine_name);
  end loop;
  perform pg_temp.reputation_assert(exists (select 1 from storage.buckets where id = 'provider-avatars' and name = id and public
    and file_size_limit = 1048576 and allowed_mime_types = array['image/jpeg', 'image/png']), 'intentionally public JPEG/PNG bucket, exactly 1 MiB');
  perform pg_temp.reputation_assert(exists (select 1 from storage.buckets where id = 'provider-verification' and not public
    and file_size_limit = 5242880 and allowed_mime_types = array['image/jpeg', 'image/png']), 'private verification bucket and limits unchanged');
  perform pg_temp.reputation_assert((select count(*) from pg_catalog.pg_policies where schemaname = 'storage'
    and permissive = 'RESTRICTIVE' and policyname like 'salahly_avatar_%') = 8, 'all eight avatar-scoped restrictive Storage guards');
  perform pg_temp.reputation_assert(exists (select 1 from pg_catalog.pg_constraint where conrelid = 'public.service_job_reviews'::regclass
    and confrelid = 'public.service_jobs'::regclass and contype = 'f' and convalidated and not condeferrable and confdeltype = 'r')
    and (select count(*) from pg_catalog.pg_constraint where conrelid = 'public.service_job_reviews'::regclass
      and confrelid = 'public.profiles'::regclass and contype = 'f' and convalidated and confdeltype = 'r') = 2,
    'review evidence has validated job and participant RESTRICT FKs');
end;
$security_contract$;

do $fixtures$
declare fixture record; user_id uuid; category uuid := pg_catalog.gen_random_uuid(); document text; verification jsonb; job jsonb;
  request_id uuid := pg_catalog.gen_random_uuid(); provider uuid;
begin
  perform pg_catalog.set_config('reputation_test.category', category::text, true);
  insert into public.service_categories(id, slug, name_en, name_ar, description_en, description_ar, icon_key)
    values (category, 'reputation_test_' || category, 'Reputation fixture', 'Reputation fixture', 'Synthetic', 'Synthetic', 'plumbing');
  for fixture in select * from (values ('customer_a','customer'), ('customer_b','customer'), ('provider_a','provider'),
    ('provider_b','provider'), ('unrelated','provider'), ('pending','provider'), ('empty','provider')) people(key,role) loop
    user_id := pg_catalog.gen_random_uuid();
    perform pg_catalog.set_config('reputation_test.' || fixture.key, user_id::text, true);
    insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
      values (user_id, 'authenticated', 'authenticated', 'offer-reputation-' || user_id || '@example.invalid',
        '{"provider":"email","providers":["email"]}', pg_catalog.jsonb_build_object('full_name', 'PRIVATE-name ' || fixture.key,
          'role', fixture.role), pg_catalog.now(), pg_catalog.now());
    update public.profiles set phone = 'PRIVATE-phone', city = 'PRIVATE-account-city' where id = user_id;
    if fixture.role = 'provider' and fixture.key <> 'empty' then
      perform pg_temp.reputation_login(user_id);
      perform public.save_provider_onboarding(user_id, 'Public professional bio for a synthetic provider.', array[category], array['Cairo','Giza'],
        '[{"weekday":1,"start_minute":480,"end_minute":1080}]');
      document := pg_temp.reputation_path(user_id);
      insert into storage.objects(bucket_id, name, owner_id, metadata) values ('provider-verification', document, user_id::text,
        '{"mimetype":"image/jpeg","size":1}');
      verification := public.submit_provider_verification(user_id, document, true);
      if fixture.key <> 'pending' then
        perform public.review_provider_verification((verification #>> '{verification,id}')::uuid, 'verified', null, 'rollback-only reviewer');
      else
        perform pg_catalog.set_config('reputation_test.pending_before', public.get_provider_onboarding(user_id)::text, true);
        perform pg_catalog.set_config('reputation_test.private_document', document, true);
      end if;
    end if;
  end loop;
  -- Optional discovery is not reputation evidence. Neither fixture invents ratings.
  foreach provider in array array[pg_temp.reputation_id('provider_a'), pg_temp.reputation_id('provider_b')] loop
    perform pg_temp.reputation_login(provider);
    perform public.save_provider_matching_profile(true, 30.04, 31.24, pg_catalog.jsonb_build_object(category::text, 4), 0, true);
  end loop;
  perform pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
  set local role authenticated;
  perform public.submit_service_request(request_id, category, 'Compare synthetic quotes', 'PRIVATE-original description of the request.',
    'Cairo', 'PRIVATE-original address', null, '[]', true);
  perform public.publish_request_listing(request_id, 'Public offer comparison summary', 'Cairo', true);
  set local role postgres;
  perform pg_catalog.set_config('reputation_test.compare_request', request_id::text, true);
  foreach provider in array array[pg_temp.reputation_id('provider_a'), pg_temp.reputation_id('provider_b')] loop
    perform pg_temp.reputation_login(provider);
    set local role authenticated;
    perform public.save_provider_quote(request_id, 12500, 'EGP', 60, 'Public quote terms', 0);
    set local role postgres;
  end loop;
  job := pg_temp.reputation_job(pg_temp.reputation_id('customer_a'), pg_temp.reputation_id('provider_a'), true);
  perform pg_catalog.set_config('reputation_test.completed_a', job ->> 'id', true);
  job := pg_temp.reputation_job(pg_temp.reputation_id('customer_b'), pg_temp.reputation_id('provider_a'), true);
  perform pg_catalog.set_config('reputation_test.completed_b', job ->> 'id', true);
  job := pg_temp.reputation_job(pg_temp.reputation_id('customer_a'), pg_temp.reputation_id('provider_b'), true);
  perform pg_catalog.set_config('reputation_test.completed_min', job ->> 'id', true);
  job := pg_temp.reputation_job(pg_temp.reputation_id('customer_b'), pg_temp.reputation_id('unrelated'), true);
  perform pg_catalog.set_config('reputation_test.completed_unrelated', job ->> 'id', true);
  job := pg_temp.reputation_job(pg_temp.reputation_id('customer_a'), pg_temp.reputation_id('provider_a'), false);
  perform pg_catalog.set_config('reputation_test.active', job ->> 'id', true);
  insert into storage.buckets(id, name, public) values ('reputation-unrelated', 'reputation-unrelated', true);
  perform pg_catalog.set_config('reputation_test.other_path', pg_temp.reputation_path(pg_temp.reputation_id('provider_a')), true);
  insert into storage.objects(bucket_id, name, owner_id, metadata) values ('reputation-unrelated',
    pg_catalog.current_setting('reputation_test.other_path'), pg_temp.reputation_id('provider_a')::text, '{"mimetype":"image/jpeg","size":1}');
end;
$fixtures$;

select pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
set local role authenticated;
do $empty_reputation$
declare item jsonb; provider uuid; relation_name text;
begin
  foreach provider in array array[pg_temp.reputation_id('provider_a'), pg_temp.reputation_id('provider_b')] loop
    item := pg_temp.reputation_item(pg_temp.reputation_id('compare_request'), provider);
    perform pg_temp.reputation_keys(item, array['provider_id','bio','service_areas','verified','avatar_path','average_rating','review_count'],
      'offer projection has exactly seven public professional fields');
    perform pg_temp.reputation_assert(item -> 'average_rating' = 'null'::jsonb and item -> 'review_count' = '0'::jsonb
      and item -> 'avatar_path' = 'null'::jsonb and item ->> 'bio' = 'Public professional bio for a synthetic provider.'
      and item -> 'service_areas' = '["Cairo","Giza"]'::jsonb and item -> 'verified' = 'true'::jsonb
      and item::text not like '%PRIVATE-%', 'zero actual reviews is NULL/0, never optional discovery fixture ratings or private contact data');
  end loop;
  perform pg_temp.reputation_assert(public.get_service_job_review(pg_temp.reputation_id('completed_a')) = '{"rating":null}'::jsonb
    and public.get_service_job_review(pg_temp.reputation_id('active')) = '{"rating":null}'::jsonb, 'unreviewed participant jobs have exact nullable rating JSON');
  perform pg_temp.reputation_assert(public.get_offer_provider_details(pg_temp.reputation_id('compare_request'),
    array[pg_temp.reputation_id('unrelated'), auth.uid()]) = '{"items":[]}'::jsonb, 'unrelated providers and customers cannot be projected');
  perform pg_temp.reputation_assert(public.get_offer_provider_details(pg_temp.reputation_id('compare_request'), '{}'::uuid[]) = '{"items":[]}'::jsonb,
    'empty provider subset preserves original semantics');
  perform pg_temp.reputation_error(pg_catalog.format('select public.get_offer_provider_details(%L,null)', pg_temp.reputation_id('compare_request')),
    'P0001', 'marketplace.errors.invalid');
  perform pg_temp.reputation_error(pg_catalog.format('select public.get_offer_provider_details(%L,array_fill(gen_random_uuid(),array[51]))',
    pg_temp.reputation_id('compare_request')), 'P0001', 'marketplace.errors.invalid');
  foreach relation_name in array array['provider_avatar_profiles','service_job_reviews'] loop
    perform pg_temp.reputation_error('select * from public.' || relation_name, '42501');
    perform pg_temp.reputation_error('insert into public.' || relation_name || ' default values', '42501');
    perform pg_temp.reputation_error('update public.' || relation_name || ' set '
      || case when relation_name = 'service_job_reviews' then 'rating = 5' else 'storage_path = null' end, '42501');
    perform pg_temp.reputation_error('delete from public.' || relation_name, '42501');
  end loop;
end;
$empty_reputation$;

do $review_validation$
declare rating_value integer;
begin
  foreach rating_value in array array[null::integer, -2147483648, -1, 0, 6, 2147483647] loop
    perform pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,%L::integer)',
      pg_temp.reputation_id('completed_a'), rating_value), 'P0001', 'marketplace.errors.rating');
  end loop;
  perform pg_temp.reputation_error('select public.submit_service_job_review(null,5)', 'P0001', 'marketplace.errors.not_found');
  perform pg_temp.reputation_error('select public.get_service_job_review(null)', 'P0001', 'marketplace.errors.not_found');
  perform pg_temp.reputation_error('select public.get_service_job_review(gen_random_uuid())', 'P0001', 'marketplace.errors.not_found');
  perform pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,5)', pg_temp.reputation_id('completed_b')),
    'P0001', 'marketplace.errors.not_found');
  perform pg_temp.reputation_error(pg_catalog.format('select public.get_service_job_review(%L)', pg_temp.reputation_id('completed_b')),
    'P0001', 'marketplace.errors.not_found');
  perform pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,5)', pg_temp.reputation_id('active')),
    'P0001', 'marketplace.errors.status');
end;
$review_validation$;
set local role postgres;
select pg_temp.reputation_login(pg_temp.reputation_id('provider_a'));
set local role authenticated;
select public.transition_service_job(pg_temp.reputation_id('active'), 'selected', 'on_the_way');
set local role postgres;
select pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
set local role authenticated;
select pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,5)', pg_temp.reputation_id('active')),
  'P0001', 'marketplace.errors.status');
set local role postgres;
select pg_temp.reputation_login(pg_temp.reputation_id('provider_a'));
set local role authenticated;
select public.transition_service_job(pg_temp.reputation_id('active'), 'on_the_way', 'in_progress');
set local role postgres;
select pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
set local role authenticated;
select pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,5)', pg_temp.reputation_id('active')),
  'P0001', 'marketplace.errors.status');
set local role postgres;
select pg_temp.reputation_login(pg_temp.reputation_id('provider_a'));
set local role authenticated;
select public.transition_service_job(pg_temp.reputation_id('active'), 'in_progress', 'awaiting_confirmation');
set local role postgres;
select pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
set local role authenticated;
select pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,5)', pg_temp.reputation_id('active')),
  'P0001', 'marketplace.errors.status');
select pg_temp.reputation_assert(public.get_service_job_review(pg_temp.reputation_id('active')) = '{"rating":null}'::jsonb,
  'provider physical finish alone never produces a review');

do $submit_genuine_reviews$
declare result jsonb;
begin
  result := public.submit_service_job_review(pg_temp.reputation_id('completed_a'), 5);
  perform pg_temp.reputation_keys(result, array['rating'], 'review write returns only the rating, not customer names or comments');
  perform pg_temp.reputation_assert(result = '{"rating":5}'::jsonb
    and public.submit_service_job_review(pg_temp.reputation_id('completed_a'), 5) = result
    and public.get_service_job_review(pg_temp.reputation_id('completed_a')) = result, 'maximum rating, same-rating retry, and owning read are canonical');
  perform pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,4)', pg_temp.reputation_id('completed_a')),
    'P0001', 'marketplace.errors.conflict');
  perform pg_temp.reputation_assert(public.submit_service_job_review(pg_temp.reputation_id('completed_min'), 1) = '{"rating":1}'::jsonb,
    'minimum valid rating is accepted for a genuinely completed job');
end;
$submit_genuine_reviews$;
set local role postgres;
select pg_catalog.set_config('reputation_test.review_before', (select pg_catalog.to_jsonb(r)::text from public.service_job_reviews r
  where job_id = pg_temp.reputation_id('completed_a')), true);
select pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
set local role authenticated;
select public.submit_service_job_review(pg_temp.reputation_id('completed_a'), 5);
set local role postgres;
select pg_temp.reputation_assert((select pg_catalog.to_jsonb(r) from public.service_job_reviews r where job_id = pg_temp.reputation_id('completed_a'))
  = pg_catalog.current_setting('reputation_test.review_before')::jsonb, 'idempotent retry does not alter participant IDs, rating, or created_at');
select pg_temp.reputation_login(pg_temp.reputation_id('customer_b'));
set local role authenticated;
select public.submit_service_job_review(pg_temp.reputation_id('completed_b'), 2);
select public.submit_service_job_review(pg_temp.reputation_id('completed_unrelated'), 4);
select pg_temp.reputation_error(pg_catalog.format('select public.get_offer_provider_details(%L,array[%L]::uuid[])',
  pg_temp.reputation_id('compare_request'), pg_temp.reputation_id('provider_a')), 'P0001', 'marketplace.errors.access');
select pg_temp.reputation_error(pg_catalog.format('select public.get_service_job_review(%L)', pg_temp.reputation_id('completed_a')),
  'P0001', 'marketplace.errors.not_found');
select pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,5)', pg_temp.reputation_id('completed_a')),
  'P0001', 'marketplace.errors.not_found');
set local role postgres;
select pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
set local role authenticated;
do $genuine_aggregate$
declare item jsonb;
begin
  item := pg_temp.reputation_item(pg_temp.reputation_id('compare_request'), pg_temp.reputation_id('provider_a'));
  perform pg_temp.reputation_assert((item ->> 'average_rating')::numeric = 3.5 and item -> 'review_count' = '2'::jsonb,
    'actual completed-job ratings 5 and 2 from separate customers aggregate to 3.5/2');
  item := pg_temp.reputation_item(pg_temp.reputation_id('compare_request'), pg_temp.reputation_id('provider_b'));
  perform pg_temp.reputation_assert((item ->> 'average_rating')::numeric = 1 and item -> 'review_count' = '1'::jsonb,
    'provider reputation remains separate, no unrelated-provider reviews contribute');
  perform pg_temp.reputation_assert(public.get_offer_provider_details(pg_temp.reputation_id('compare_request'), array[pg_temp.reputation_id('unrelated')])
    = '{"items":[]}'::jsonb, 'an unrelated provider with genuine review evidence still cannot be queried');
end;
$genuine_aggregate$;

set local role postgres;
do $provider_denials$
declare provider uuid;
begin
  foreach provider in array array[pg_temp.reputation_id('provider_a'), pg_temp.reputation_id('provider_b'), pg_temp.reputation_id('unrelated')] loop
    perform pg_temp.reputation_login(provider);
    set local role authenticated;
    perform pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,5)', pg_temp.reputation_id('completed_a')),
      '42501', 'marketplace.errors.access');
    perform pg_temp.reputation_error(pg_catalog.format('select public.get_offer_provider_details(%L,array[]::uuid[])', pg_temp.reputation_id('compare_request')),
      'P0001', 'marketplace.errors.access');
    if provider = pg_temp.reputation_id('provider_a') then
      perform pg_temp.reputation_assert(public.get_service_job_review(pg_temp.reputation_id('completed_a')) = '{"rating":5}'::jsonb
        and public.get_service_job_review(pg_temp.reputation_id('completed_b')) = '{"rating":2}'::jsonb, 'current selected provider reads only participant ratings');
    else
      perform pg_temp.reputation_error(pg_catalog.format('select public.get_service_job_review(%L)', pg_temp.reputation_id('completed_a')),
        'P0001', 'marketplace.errors.not_found');
    end if;
    set local role postgres;
  end loop;
end;
$provider_denials$;

update public.profiles set role = 'provider' where id = pg_temp.reputation_id('customer_a');
select pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
set local role authenticated;
select pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,5)', pg_temp.reputation_id('completed_a')),
  '42501', 'marketplace.errors.access');
select pg_temp.reputation_error(pg_catalog.format('select public.get_service_job_review(%L)', pg_temp.reputation_id('completed_a')),
  'P0001', 'marketplace.errors.not_found');
set local role postgres;
update public.profiles set role = 'customer' where id = pg_temp.reputation_id('customer_a');
update public.profiles set role = 'customer' where id = pg_temp.reputation_id('provider_a');
select pg_temp.reputation_login(pg_temp.reputation_id('provider_a'));
set local role authenticated;
select pg_temp.reputation_error(pg_catalog.format('select public.get_service_job_review(%L)', pg_temp.reputation_id('completed_a')),
  'P0001', 'marketplace.errors.not_found');
set local role postgres;
update public.profiles set role = 'provider' where id = pg_temp.reputation_id('provider_a');

do $trusted_review_backstops$
begin
  perform pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
  perform pg_temp.reputation_error(pg_catalog.format('update public.service_job_reviews set rating = 1 where job_id = %L', pg_temp.reputation_id('completed_a')),
    'P0001', 'marketplace.errors.conflict');
  perform pg_temp.reputation_error(pg_catalog.format('update public.service_job_reviews set rating = rating where job_id = %L', pg_temp.reputation_id('completed_a')),
    'P0001', 'marketplace.errors.conflict');
  perform pg_temp.reputation_error(pg_catalog.format('delete from public.service_job_reviews where job_id = %L', pg_temp.reputation_id('completed_a')),
    'P0001', 'marketplace.errors.status');
  perform pg_temp.reputation_error('truncate public.service_job_reviews', 'P0001', 'marketplace.errors.status');
  perform pg_temp.reputation_error(pg_catalog.format('insert into public.service_job_reviews(job_id,customer_id,provider_id,rating)
    values(%L,%L,%L,5)', pg_temp.reputation_id('active'), pg_temp.reputation_id('customer_a'), pg_temp.reputation_id('provider_a')),
    'P0001', 'marketplace.errors.status');
  -- An adversarial rollback-only record bypasses ONLY the new review guard to
  -- prove the projection independently excludes reviews on uncompleted jobs.
  perform pg_temp.reputation_error($probe$
    do $uncompleted_fixture$ begin
      alter table public.service_job_reviews disable trigger salahly_service_job_review_guard;
      insert into public.service_job_reviews(job_id,customer_id,provider_id,rating)
        values(pg_temp.reputation_id('active'),pg_temp.reputation_id('customer_a'),pg_temp.reputation_id('provider_a'),5);
      alter table public.service_job_reviews enable trigger salahly_service_job_review_guard;
      perform pg_temp.reputation_assert(pg_temp.reputation_item(pg_temp.reputation_id('compare_request'),pg_temp.reputation_id('provider_a')) -> 'review_count'
        = '2'::jsonb, 'aggregate independently ignores an adversarial uncompleted-job review');
      raise exception 'reputation_test.rollback_probe';
    end; $uncompleted_fixture$;
  $probe$, 'P0001', 'reputation_test.rollback_probe');
  perform pg_temp.reputation_assert(not exists (select 1 from public.service_job_reviews where job_id = pg_temp.reputation_id('active')),
    'adversarial review fixture was rolled back, not retained as fabricated reputation');
end;
$trusted_review_backstops$;

-- Broad unrelated permissions must not override bucket-scoped restrictions.
grant select, insert, update, delete on storage.objects, storage.buckets to authenticated, anon;
create policy reputation_test_objects_all on storage.objects for all to public using (true) with check (true);
create policy reputation_test_buckets_all on storage.buckets for all to public using (true) with check (true);
select pg_temp.reputation_login(pg_temp.reputation_id('provider_a'));
set local role authenticated;
do $avatar_validation$
declare own_id uuid := auth.uid(); other_id uuid := pg_temp.reputation_id('provider_b'); path text; invalid record; affected integer;
begin
  perform pg_temp.reputation_assert(public.get_provider_avatar() = pg_catalog.jsonb_build_object('provider_id', own_id, 'storage_path', null),
    'empty provider avatar read is exact and side-effect free');
  perform pg_temp.reputation_error('select salahly_private.validate_provider_avatar_metadata(null,null,true)', '42501');
  perform pg_temp.reputation_error('select salahly_private.lock_service_job_review(null)', '42501');
  for path in select value from pg_catalog.unnest(array['', own_id || '/../' || pg_catalog.repeat('a',32) || '.jpg',
    own_id || '//' || pg_catalog.repeat('a',32) || '.jpg', own_id || '/' || pg_catalog.repeat('a',31) || '.jpg',
    own_id || '/' || pg_catalog.repeat('a',33) || '.jpg', own_id || '/' || pg_catalog.repeat('A',32) || '.jpg',
    own_id || '/' || pg_catalog.repeat('a',32) || '.jpeg', own_id || '/' || pg_catalog.repeat('a',32) || '.PNG',
    own_id || '/' || pg_catalog.repeat('a',32) || '.pdf', own_id || '/' || pg_catalog.repeat('a',32) || '.jpg/extra',
    own_id || '/%2e%2e%2f' || pg_catalog.repeat('a',32) || '.jpg', own_id || '/' || pg_catalog.repeat('a',32) || E'.jpg\n',
    'https://example.invalid/' || pg_temp.reputation_path(own_id), '../' || pg_temp.reputation_path(own_id)]) invalid_path(value) loop
    perform pg_temp.reputation_error(pg_catalog.format('insert into storage.objects(bucket_id,name,owner_id) values(''provider-avatars'',%L,%L)',
      path, own_id), 'P0001', 'provider.errors.avatar_unavailable');
    perform pg_temp.reputation_error(pg_catalog.format('select public.set_provider_avatar(%L,true)', path), 'P0001', 'provider.errors.avatar_unavailable');
  end loop;
  for invalid in select * from (values (other_id::text,null::uuid), (own_id::text,other_id), (null::text,own_id)) bad(owner_id,owner) loop
    perform pg_temp.reputation_error(pg_catalog.format('insert into storage.objects(bucket_id,name,owner_id,owner,metadata)
      values(''provider-avatars'',%L,%L,%L,''{"mimetype":"image/jpeg","size":1}'')', pg_temp.reputation_path(own_id), invalid.owner_id, invalid.owner),
      'P0001', 'provider.errors.avatar_unavailable');
  end loop;
  perform pg_temp.reputation_error(pg_catalog.format('insert into storage.objects(bucket_id,name,owner_id,metadata)
    values(''provider-avatars'',%L,%L,''{"mimetype":"image/jpeg","size":1}'')', pg_temp.reputation_path(other_id), other_id), '42501');
  for invalid in select value as metadata from pg_catalog.jsonb_array_elements('[42,true,[],{"mimetype":null,"size":1},
    {"mimetype":"image/png","size":1},{"mimetype":"application/pdf","size":1},{"mimetype":"IMAGE/JPEG","size":1},
    {"mimetype":"image/jpeg; charset=utf-8","size":1},{"mimetype":"image/jpeg","size":null},{"mimetype":"image/jpeg","size":"1"},
    {"mimetype":"image/jpeg","size":0},{"mimetype":"image/jpeg","size":-1},{"mimetype":"image/jpeg","size":1048577},
    {"mimetype":"image/jpeg","size":1.5},{"mimetype":"image/jpeg","size":1e100},{"mimetype":"image/jpeg","size":true},
    {"mimetype":"image/jpeg","size":[]},{"mimetype":"image/jpeg","size":{}}]') loop
    perform pg_temp.reputation_error(pg_catalog.format('insert into storage.objects(bucket_id,name,owner_id,metadata,user_metadata)
      values(''provider-avatars'',%L,%L,%L::jsonb,''{"mimetype":"image/jpeg","size":1}'')', pg_temp.reputation_path(own_id), own_id, invalid.metadata),
      'P0001', 'provider.errors.avatar_photo');
  end loop;
  -- Older and newer Storage permission probes do not contain finalized size.
  for invalid in select * from (values (null::jsonb), ('{}'::jsonb), ('{"mimetype":"image/jpeg","contentLength":1234}'::jsonb),
    ('{"mimetype":"image/jpeg"}'::jsonb)) probe(metadata) loop
    path := pg_temp.reputation_path(own_id);
    insert into storage.objects(bucket_id,name,owner_id,metadata,user_metadata) values ('provider-avatars',path,own_id::text,invalid.metadata,
      '{"mimetype":"image/jpeg","size":1}');
    perform pg_temp.reputation_error(pg_catalog.format('select public.set_provider_avatar(%L,true)',path), 'P0001', 'provider.errors.avatar_photo');
    delete from storage.objects where bucket_id = 'provider-avatars' and name = path;
    get diagnostics affected = row_count;
    perform pg_temp.reputation_assert(affected = 1, 'permission-probe metadata cannot be selected; unreferenced cleanup remains possible');
  end loop;
  perform pg_temp.reputation_error(pg_catalog.format('select public.set_provider_avatar(%L,true)',pg_temp.reputation_path(own_id)),
    'P0001', 'provider.errors.avatar_unavailable');
  perform pg_temp.reputation_error(pg_catalog.format('select public.set_provider_avatar(%L,true)',pg_catalog.current_setting('reputation_test.other_path')),
    'P0001', 'provider.errors.avatar_unavailable');
  perform pg_catalog.set_config('reputation_test.jpeg', pg_temp.reputation_path(own_id), true);
  perform pg_catalog.set_config('reputation_test.png', pg_temp.reputation_path(own_id,'.png'), true);
  insert into storage.objects(bucket_id,name,owner_id,owner,metadata) values
    ('provider-avatars',pg_catalog.current_setting('reputation_test.jpeg'),own_id::text,own_id,'{"mimetype":"image/jpeg","size":1}'),
    ('provider-avatars',pg_catalog.current_setting('reputation_test.png'),own_id::text,null,'{"mimetype":"image/png","size":1048576}');
  perform pg_temp.reputation_error(pg_catalog.format('select public.set_provider_avatar(%L,false)',pg_catalog.current_setting('reputation_test.jpeg')),
    'P0001', 'provider.errors.avatar_consent');
  perform pg_temp.reputation_error(pg_catalog.format('select public.set_provider_avatar(%L,null)',pg_catalog.current_setting('reputation_test.jpeg')),
    'P0001', 'provider.errors.avatar_consent');
  perform pg_temp.reputation_assert(public.set_provider_avatar(pg_catalog.current_setting('reputation_test.jpeg'),true)
    = pg_catalog.jsonb_build_object('provider_id',own_id,'storage_path',pg_catalog.current_setting('reputation_test.jpeg')),
    'explicit consent selects an owned finalized JPEG with exact two-field JSON');
  perform pg_temp.reputation_error(pg_catalog.format('insert into storage.objects(bucket_id,name,owner_id,metadata)
    values(''provider-avatars'',%L,%L,''{"mimetype":"image/jpeg","size":2}'') on conflict(bucket_id,name) do update set metadata = excluded.metadata',
    pg_catalog.current_setting('reputation_test.jpeg'),own_id), 'P0001', 'provider.errors.avatar_unavailable');
  update storage.objects set metadata = '{"mimetype":"image/jpeg","size":2}' where bucket_id = 'provider-avatars';
  get diagnostics affected = row_count;
  perform pg_temp.reputation_assert(affected = 0, 'no client overwrite even under broad permissive Storage policy');
  delete from storage.objects where bucket_id = 'provider-avatars' and name = pg_catalog.current_setting('reputation_test.jpeg');
  get diagnostics affected = row_count;
  perform pg_temp.reputation_assert(affected = 0, 'owner cannot delete the currently referenced professional avatar');
  update storage.buckets set public = false,file_size_limit = 99999999,allowed_mime_types = null where id = 'provider-avatars';
  get diagnostics affected = row_count;
  perform pg_temp.reputation_assert(affected = 0, 'clients cannot replace public-photo bucket contract or relax upload limits');
  delete from storage.buckets where id = 'provider-avatars';
  get diagnostics affected = row_count;
  perform pg_temp.reputation_assert(affected = 0, 'client cannot delete avatar bucket');
  perform pg_temp.reputation_error('insert into storage.buckets(id,name,public) values(''provider-avatars'',''forged'',false)', '42501');
end;
$avatar_validation$;

set local role postgres;
select pg_catalog.set_config('reputation_test.avatar_before', (select pg_catalog.to_jsonb(a)::text from public.provider_avatar_profiles a
  where provider_id = pg_temp.reputation_id('provider_a')), true);
select pg_temp.reputation_login(pg_temp.reputation_id('provider_a'));
set local role authenticated;
select public.set_provider_avatar(pg_catalog.current_setting('reputation_test.jpeg'),true);
select pg_temp.reputation_error(pg_catalog.format('select public.set_provider_avatar(%L,false)',pg_catalog.current_setting('reputation_test.jpeg')),
  'P0001', 'provider.errors.avatar_consent');
set local role postgres;
select pg_temp.reputation_assert((select pg_catalog.to_jsonb(a) from public.provider_avatar_profiles a where provider_id = pg_temp.reputation_id('provider_a'))
  = pg_catalog.current_setting('reputation_test.avatar_before')::jsonb, 'same avatar path is idempotent without updated_at churn');
select pg_temp.reputation_error(pg_catalog.format('delete from storage.objects where bucket_id = ''provider-avatars'' and name = %L',
  pg_catalog.current_setting('reputation_test.jpeg')), 'P0001', 'provider.errors.avatar_unavailable');
select pg_temp.reputation_error(pg_catalog.format('update storage.objects set version = ''replaced'' where bucket_id = ''provider-avatars'' and name = %L',
  pg_catalog.current_setting('reputation_test.jpeg')), 'P0001', 'provider.errors.avatar_unavailable');
select pg_temp.reputation_error(pg_catalog.format('update storage.objects set bucket_id = ''provider-avatars'' where bucket_id = ''reputation-unrelated'' and name = %L',
  pg_catalog.current_setting('reputation_test.other_path')), 'P0001', 'provider.errors.avatar_unavailable');
update storage.objects set last_accessed_at = '2026-11-21T00:00:00Z' where bucket_id = 'provider-avatars' and name = pg_catalog.current_setting('reputation_test.jpeg');
select pg_temp.reputation_assert(exists (select 1 from storage.objects where bucket_id = 'provider-avatars' and name = pg_catalog.current_setting('reputation_test.jpeg')
  and last_accessed_at = '2026-11-21T00:00:00Z'::timestamptz), 'trusted access-only updates work with generated path_tokens');

select pg_temp.reputation_login(pg_temp.reputation_id('provider_b'));
set local role authenticated;
do $foreign_avatar$
declare affected integer;
begin
  perform pg_temp.reputation_assert(public.get_provider_avatar() = pg_catalog.jsonb_build_object('provider_id',auth.uid(),'storage_path',null),
    'provider cannot read another provider avatar selection through owner-only getter');
  perform pg_temp.reputation_error(pg_catalog.format('select public.set_provider_avatar(%L,true)',pg_catalog.current_setting('reputation_test.jpeg')),
    'P0001', 'provider.errors.avatar_unavailable');
  perform pg_temp.reputation_assert(not exists(select 1 from storage.objects where bucket_id = 'provider-avatars'),
    'public byte bucket does not expose cross-account SQL object metadata');
  delete from storage.objects where bucket_id = 'provider-avatars' and name = pg_catalog.current_setting('reputation_test.png');
  get diagnostics affected = row_count;
  perform pg_temp.reputation_assert(affected = 0, 'foreign unreferenced avatar cannot be deleted');
end;
$foreign_avatar$;
set local role postgres;
select pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
set local role authenticated;
select pg_temp.reputation_assert(pg_temp.reputation_item(pg_temp.reputation_id('compare_request'),pg_temp.reputation_id('provider_a')) ->> 'avatar_path'
  = pg_catalog.current_setting('reputation_test.jpeg'), 'only request owner obtains the quoting provider consented avatar path');
select pg_temp.reputation_error('select public.get_provider_avatar()', '42501', 'provider.errors.access');
select pg_temp.reputation_error('select public.set_provider_avatar(null,false)', '42501', 'provider.errors.access');
select pg_temp.reputation_error(pg_catalog.format('insert into storage.objects(bucket_id,name,owner_id,metadata)
  values(''provider-avatars'',%L,%L,''{"mimetype":"image/jpeg","size":1}'')',pg_temp.reputation_path(auth.uid()),auth.uid()), '42501', 'provider.errors.access');
select pg_temp.reputation_assert(not exists(select 1 from storage.objects where bucket_id = 'provider-verification'),
  'public professional photos do not disclose private credential evidence');

set local role postgres;
update public.profiles set role = 'customer' where id = pg_temp.reputation_id('provider_a');
select pg_temp.reputation_login(pg_temp.reputation_id('provider_a'));
set local role authenticated;
select pg_temp.reputation_error('select public.get_provider_avatar()', '42501', 'provider.errors.access');
select pg_temp.reputation_error('select public.set_provider_avatar(null,true)', '42501', 'provider.errors.access');
select pg_temp.reputation_assert(not exists(select 1 from storage.objects where bucket_id = 'provider-avatars'),
  'current-role change revokes avatar SQL object access');
set local role postgres;
update public.profiles set role = 'provider' where id = pg_temp.reputation_id('provider_a');
select pg_temp.reputation_login(pg_temp.reputation_id('provider_a'));
set local role authenticated;
do $avatar_replace_and_clear$
declare affected integer; result jsonb;
begin
  perform pg_temp.reputation_assert(public.set_provider_avatar(pg_catalog.current_setting('reputation_test.png'),true) ->> 'storage_path'
    = pg_catalog.current_setting('reputation_test.png'), 'a distinct owned PNG at the maximum byte limit replaces the selection');
  delete from storage.objects where bucket_id = 'provider-avatars' and name = pg_catalog.current_setting('reputation_test.jpeg');
  get diagnostics affected = row_count;
  perform pg_temp.reputation_assert(affected = 1, 'replaced old avatar can be deleted without touching the current PNG');
  result := public.set_provider_avatar(null,false);
  perform pg_temp.reputation_assert(result = pg_catalog.jsonb_build_object('provider_id',auth.uid(),'storage_path',null)
    and public.get_provider_avatar() -> 'storage_path' = 'null'::jsonb, 'NULL clears public reference without requiring consent');
  delete from storage.objects where bucket_id = 'provider-avatars' and name = pg_catalog.current_setting('reputation_test.png');
  get diagnostics affected = row_count;
  perform pg_temp.reputation_assert(affected = 1, 'explicit clear permits deletion of the previously referenced photo');
end;
$avatar_replace_and_clear$;
set local role postgres;
select pg_catalog.set_config('reputation_test.avatar_clear_before', (select pg_catalog.to_jsonb(a)::text from public.provider_avatar_profiles a
  where provider_id = pg_temp.reputation_id('provider_a')), true);
set local role authenticated;
select public.set_provider_avatar(null,null);
set local role postgres;
select pg_temp.reputation_assert((select pg_catalog.to_jsonb(a) from public.provider_avatar_profiles a where provider_id = pg_temp.reputation_id('provider_a'))
  = pg_catalog.current_setting('reputation_test.avatar_clear_before')::jsonb, 'repeated NULL clear is timestamp-idempotent');

do $independent_avatar_flows$
declare provider uuid; path text;
begin
  foreach provider in array array[pg_temp.reputation_id('pending'),pg_temp.reputation_id('empty')] loop
    perform pg_temp.reputation_login(provider);
    set local role authenticated;
    path := pg_temp.reputation_path(provider,'.png');
    insert into storage.objects(bucket_id,name,owner_id,metadata) values ('provider-avatars',path,provider::text,'{"mimetype":"image/png","size":100}');
    perform pg_temp.reputation_assert(public.set_provider_avatar(path,true) ->> 'storage_path' = path,
      'current providers can select professional photo without credential/profile prerequisites');
    if provider = pg_temp.reputation_id('pending') then
      perform pg_temp.reputation_assert(public.get_provider_onboarding(provider) = pg_catalog.current_setting('reputation_test.pending_before')::jsonb,
        'avatar selection leaves pending credentials and submitted/live professional profile unchanged');
      perform pg_temp.reputation_error(pg_catalog.format('select public.set_provider_avatar(%L,true)',pg_catalog.current_setting('reputation_test.private_document')),
        'P0001', 'provider.errors.avatar_unavailable');
    end if;
    perform public.set_provider_avatar(null,false);
    delete from storage.objects where bucket_id = 'provider-avatars' and name = path;
    set local role postgres;
  end loop;
  perform pg_temp.reputation_assert(not exists(select 1 from public.provider_profiles where user_id = pg_temp.reputation_id('empty')),
    'avatar flow never creates or edits onboarding drafts');
end;
$independent_avatar_flows$;

-- RPC-only table RLS is independent of ACL drift, even with permissive policies.
grant select on public.provider_avatar_profiles, public.service_job_reviews to authenticated, anon;
create policy reputation_test_avatar_public on public.provider_avatar_profiles for select to public using (true);
create policy reputation_test_reviews_public on public.service_job_reviews for select to public using (true);
select pg_temp.reputation_login(pg_temp.reputation_id('provider_a'));
set local role authenticated;
select pg_temp.reputation_assert(not exists(select 1 from public.provider_avatar_profiles) and not exists(select 1 from public.service_job_reviews),
  'even owned avatar and raw review rows remain hidden under broadened grants/policies');
set local role postgres;
select pg_temp.reputation_login(null);
set local role anon;
select pg_temp.reputation_assert(not exists(select 1 from public.provider_avatar_profiles) and not exists(select 1 from public.service_job_reviews)
  and not exists(select 1 from storage.objects where bucket_id = 'provider-avatars'), 'anon cannot list raw avatar metadata or review/customer evidence');
select pg_temp.reputation_error('select public.get_provider_avatar()', '42501');
select pg_temp.reputation_error('select public.set_provider_avatar(null,true)', '42501');
select pg_temp.reputation_error('select public.get_service_job_review(null)', '42501');
select pg_temp.reputation_error('select public.submit_service_job_review(null,5)', '42501');
select pg_temp.reputation_error('select public.get_offer_provider_details(null,array[]::uuid[])', '42501');
set local role postgres;
set local role service_role;
select pg_temp.reputation_error('select public.get_provider_avatar()', '42501');
select pg_temp.reputation_error('select public.submit_service_job_review(null,5)', '42501');
select pg_temp.reputation_error('select * from public.service_job_reviews', '42501');
set local role postgres;
set local role authenticated;
select pg_temp.reputation_error('select public.get_provider_avatar()', '42501', 'provider.errors.access');
select pg_temp.reputation_error('select public.set_provider_avatar(null,true)', '42501', 'provider.errors.access');
select pg_temp.reputation_error('select public.get_service_job_review(null)', '42501', 'marketplace.errors.access');
select pg_temp.reputation_error('select public.submit_service_job_review(null,5)', '42501', 'marketplace.errors.access');
set local role postgres;

do $cancelled_and_binding_checks$
declare job jsonb;
begin
  job := pg_temp.reputation_job(pg_temp.reputation_id('customer_a'),pg_temp.reputation_id('provider_a'),false);
  perform pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
  set local role authenticated;
  perform public.transition_service_job((job ->> 'id')::uuid,'selected','cancelled');
  perform pg_temp.reputation_error(pg_catalog.format('select public.submit_service_job_review(%L,5)',job ->> 'id'), 'P0001', 'marketplace.errors.status');
  set local role postgres;
  -- Complete the existing awaiting-confirmation job through the owning customer.
  perform pg_temp.reputation_login(pg_temp.reputation_id('customer_a'));
  set local role authenticated;
  perform public.transition_service_job(pg_temp.reputation_id('active'),'awaiting_confirmation','completed');
  set local role postgres;
  perform pg_temp.reputation_error(pg_catalog.format('insert into public.service_job_reviews(job_id,customer_id,provider_id,rating)
    values(%L,%L,%L,3)',pg_temp.reputation_id('active'),pg_temp.reputation_id('customer_b'),pg_temp.reputation_id('provider_a')),
    'P0001','marketplace.errors.conflict');
  set local role authenticated;
  perform pg_temp.reputation_assert(public.submit_service_job_review(pg_temp.reputation_id('active'),3) = '{"rating":3}'::jsonb,
    'review becomes available only after the genuine owning-customer completion');
  set local role postgres;
end;
$cancelled_and_binding_checks$;

do $complete$
begin
  perform pg_temp.reputation_assert((select count(*) from public.service_job_reviews where provider_id = pg_temp.reputation_id('provider_a')) = 3
    and not exists(select 1 from public.service_job_reviews r join public.service_jobs j on j.id = r.job_id where j.status <> 'completed'
      or (r.customer_id,r.provider_id) is distinct from (j.customer_id,j.provider_id)), 'all retained fixture reviews are immutable, derived, completed-job evidence');
  perform pg_temp.reputation_assert(exists(select 1 from storage.buckets where id = 'provider-verification' and not public and file_size_limit = 5242880)
    and exists(select 1 from storage.buckets where id = 'provider-avatars' and public and file_size_limit = 1048576),
    'professional photo public consent never changes private verification storage');
  perform pg_temp.reputation_assert(not exists(select 1 from public.work_write_commands)
    and not exists(select 1 from pg_catalog.pg_trigger where tgname = 'salahly_service_job_review_guard' and tgenabled <> 'O'),
    'existing lifecycle command gates are intact and temporary review-guard bypass was restored');
  raise notice 'PASS: all Salahly offer reputation authorization/Storage/lifecycle SQL checks passed; rolling back every fixture.';
end;
$complete$;
rollback;
