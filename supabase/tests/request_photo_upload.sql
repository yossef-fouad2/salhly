-- Rollback-only check of the two Storage INSERT phases, using the request owner's RPC.
begin;
set local search_path = '';

do $test$
declare
  customer uuid := pg_catalog.gen_random_uuid();
  category uuid := (select id from public.service_categories where slug = 'plumbing' and is_active);
  request_id uuid; photo_id uuid; path text; mime text; manifest jsonb; saved jsonb;
  api_role text;
begin
  foreach api_role in array array['anon', 'authenticated', 'service_role'] loop
    if pg_catalog.has_function_privilege(api_role, 'salahly_private.validate_request_photo_metadata(text,jsonb,boolean)', 'EXECUTE') then
      raise exception 'FAIL: private photo validator exposed to %', api_role;
    end if;
  end loop;
  if category is null then raise exception 'FAIL: missing test category'; end if;
  insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    values(customer, 'authenticated', 'authenticated', customer || '@example.invalid', '{}',
      '{"role":"customer","full_name":"Photo upload test"}', now(), now());
  perform pg_catalog.set_config('request.jwt.claim.sub', customer::text, true);
  set local role authenticated;

  foreach mime in array array['image/jpeg', 'image/png'] loop
    request_id := pg_catalog.gen_random_uuid(); photo_id := pg_catalog.gen_random_uuid();
    path := customer || '/' || request_id || '/' || photo_id || case when mime = 'image/jpeg' then '.jpg' else '.png' end;
    manifest := pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'id', photo_id, 'storage_path', path, 'mime_type', mime, 'size_bytes', 274));

    begin
      insert into storage.objects(bucket_id,name,owner,owner_id,metadata)
        values('request-photos',path,customer,customer::text,'{"mimetype":"image/gif"}');
      raise exception 'FAIL: preflight did not check MIME';
    exception when raise_exception then
      if sqlerrm <> 'requests.errors.photo_type' then raise; end if;
    end;
    begin
      -- Transport contentLength is not measured object size, even if equal to the manifest.
      insert into storage.objects(bucket_id,name,owner,owner_id,metadata)
        values('request-photos',path,customer,customer::text,
          pg_catalog.jsonb_build_object('mimetype',mime,'contentLength',274));
      begin
        perform public.submit_service_request(request_id,category,'Test repair','Synthetic repair request',
          'Cairo','Test address',null,manifest,true);
        raise exception 'FAIL: provisional photo was attached to a request';
      exception when raise_exception then
        if sqlerrm <> 'requests.errors.photo_size' then raise; end if;
      end;
      raise exception using errcode = 'PT001', message = 'rollback simulated Storage permission check';
    exception when sqlstate 'PT001' then null; end;

    insert into storage.objects(bucket_id,name,owner,owner_id,metadata)
      values('request-photos',path,customer,customer::text,pg_catalog.jsonb_build_object('mimetype',mime,'size',274));
    saved := public.submit_service_request(request_id,category,'Test repair','Synthetic repair request',
      'Cairo','Test address',null,manifest,true,null::uuid);
    if (saved #>> '{photos,0,id}')::uuid is distinct from photo_id or
       (saved #>> '{photos,0,size_bytes}')::integer is distinct from 274 then
      raise exception 'FAIL: finalized photo not attached';
    end if;
    if public.submit_service_request(request_id,category,'Test repair','Synthetic repair request',
      'Cairo','Test address',null,manifest,true) is distinct from saved then
      raise exception 'FAIL: retry did not return the saved request';
    end if;
    raise notice 'PASS: % permission preflight, strict publication, finalized upload and retry', mime;
  end loop;
  raise notice 'PASS: request photo upload and publication verified';
end;
$test$;
rollback;
