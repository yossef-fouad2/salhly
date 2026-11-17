-- Optional private appliance association. Apply after inspection dispatch.
-- The original nine-argument RPC remains an unlinked-request wrapper. The new
-- overload has NO defaults, so PostgREST resolves each payload unambiguously.
begin;
set local search_path = '';
set local standard_conforming_strings = on;

alter table public.service_requests add column if not exists appliance_id uuid
  references public.customer_appliances(id) on delete restrict;
create index if not exists service_requests_customer_appliance_history_idx
  on public.service_requests(customer_id, appliance_id, created_at desc, id desc)
  where appliance_id is not null;
revoke all privileges (appliance_id) on public.service_requests
  from public, anon, authenticated, service_role;

create or replace function public.submit_service_request(
  p_request_id uuid, p_category_id uuid, p_title text, p_description text,
  p_city text, p_address text, p_preferred_at timestamptz, p_photos jsonb,
  p_consent boolean, p_appliance_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  customer uuid := auth.uid();
  normalized_title text := pg_catalog.regexp_replace(p_title, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  normalized_description text := pg_catalog.regexp_replace(p_description, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  normalized_city text := pg_catalog.regexp_replace(p_city, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  normalized_address text := pg_catalog.regexp_replace(p_address, '^[[:space:]]+|[[:space:]]+$', '', 'g');
  normalized_photos jsonb := '[]'::jsonb;
  photo_ids uuid[] := '{}'::uuid[];
  photo_paths text[] := '{}'::text[];
  photo_id uuid;
  photo_size bigint;
  photos_error text;
  item jsonb;
  locked_objects integer;
  affected integer;
  existing_request public.service_requests%rowtype;
  category public.service_categories%rowtype;
  appliance public.customer_appliances%rowtype;
  object storage.objects%rowtype;
  snapshot jsonb;
  existing_photos jsonb;
  submitted timestamptz;
begin
  if not salahly_private.request_customer_is_self(customer) then
    raise exception using errcode = '42501', message = 'requests.errors.access';
  end if;
  if p_request_id is null
    or p_request_id::text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
    raise exception using message = 'requests.errors.invalid_request';
  end if;
  if p_consent is distinct from true then
    raise exception using message = 'requests.errors.consent';
  end if;

  -- Preserve the photo manifest, validation and object -> profile lock order.
  -- Malformed changed retries remain conflicts, not new-draft validation errors.
  begin
    if pg_catalog.jsonb_typeof(p_photos) is distinct from 'array' then
      raise exception using message = 'requests.errors.photos';
    end if;
    if pg_catalog.jsonb_array_length(p_photos) > 3 then
      raise exception using message = 'requests.errors.photos';
    end if;
    for item in select value from pg_catalog.jsonb_array_elements(p_photos) loop
      if pg_catalog.jsonb_typeof(item) is distinct from 'object' then
        raise exception using message = 'requests.errors.photos';
      end if;
      if not (item ?& array['id', 'storage_path', 'mime_type', 'size_bytes'])
        or (item - array['id', 'storage_path', 'mime_type', 'size_bytes']) <> '{}'::jsonb
        or pg_catalog.jsonb_typeof(item -> 'id') is distinct from 'string'
        or pg_catalog.jsonb_typeof(item -> 'storage_path') is distinct from 'string'
        or (item ->> 'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
        raise exception using message = 'requests.errors.photos';
      end if;
      photo_id := (item ->> 'id')::uuid;
      if photo_id = any(photo_ids) then
        raise exception using message = 'requests.errors.photos';
      end if;
      if pg_catalog.jsonb_typeof(item -> 'mime_type') is distinct from 'string'
        or (item ->> 'mime_type') not in ('image/jpeg', 'image/png') then
        raise exception using message = 'requests.errors.photo_type';
      end if;
      if pg_catalog.jsonb_typeof(item -> 'size_bytes') is distinct from 'number'
        or (item ->> 'size_bytes') !~ '^[0-9]{1,7}$' then
        raise exception using message = 'requests.errors.photo_size';
      end if;
      photo_size := (item ->> 'size_bytes')::bigint;
      if photo_size not between 1 and 5242880 then
        raise exception using message = 'requests.errors.photo_size';
      end if;
      if (item ->> 'storage_path') is distinct from (customer::text || '/' || p_request_id::text || '/'
        || photo_id::text || case when item ->> 'mime_type' = 'image/jpeg' then '.jpg' else '.png' end) then
        raise exception using message = 'requests.errors.photos';
      end if;
      photo_ids := pg_catalog.array_append(photo_ids, photo_id);
      photo_paths := pg_catalog.array_append(photo_paths, item ->> 'storage_path');
      normalized_photos := normalized_photos || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'id', photo_id, 'storage_path', item ->> 'storage_path',
        'mime_type', item ->> 'mime_type', 'size_bytes', photo_size
      ));
    end loop;
  exception when raise_exception then
    get stacked diagnostics photos_error = message_text;
    photo_paths := '{}'::text[];
  end;

  perform stored.id from storage.objects as stored
    where stored.bucket_id = 'request-photos' and stored.name = any(photo_paths)
      and stored.owner_id = customer::text and (stored.owner is null or stored.owner = customer)
    order by stored.id for update;
  get diagnostics locked_objects = row_count;
  perform salahly_private.lock_request_customer(customer);

  select * into existing_request from public.service_requests where id = p_request_id;
  if found then
    if existing_request.customer_id <> customer or photos_error is not null
      or existing_request.category_id is distinct from p_category_id
      or existing_request.appliance_id is distinct from p_appliance_id
      or existing_request.title is distinct from normalized_title
      or existing_request.description is distinct from normalized_description
      or existing_request.city is distinct from normalized_city
      or existing_request.address is distinct from normalized_address
      or existing_request.preferred_at is distinct from p_preferred_at then
      raise exception using message = 'requests.errors.conflict';
    end if;
    snapshot := salahly_private.service_request_snapshot(p_request_id);
    select coalesce(pg_catalog.jsonb_agg(value - 'position' order by ordinal), '[]'::jsonb)
      into existing_photos from pg_catalog.jsonb_array_elements(snapshot -> 'photos') with ordinality as photo(value, ordinal);
    if existing_photos is distinct from normalized_photos then
      raise exception using message = 'requests.errors.conflict';
    end if;
    -- Canonical success precedes all later appliance/archive/category/time checks.
    return snapshot;
  end if;

  if normalized_title is null or pg_catalog.char_length(normalized_title) not between 5 and 120 then
    raise exception using message = 'requests.errors.title';
  end if;
  if normalized_description is null or pg_catalog.char_length(normalized_description) not between 10 and 2000 then
    raise exception using message = 'requests.errors.description';
  end if;
  if normalized_city is null or pg_catalog.char_length(normalized_city) not between 2 and 100 then
    raise exception using message = 'requests.errors.city';
  end if;
  if normalized_address is null or pg_catalog.char_length(normalized_address) not between 5 and 500 then
    raise exception using message = 'requests.errors.address';
  end if;
  if photos_error is not null then raise exception using message = photos_error; end if;
  if locked_objects <> pg_catalog.cardinality(photo_ids) then
    raise exception using message = 'requests.errors.photos';
  end if;
  select * into category from public.service_categories where id = p_category_id and is_active for share;
  if not found then raise exception using message = 'requests.errors.category'; end if;

  if p_appliance_id is not null then
    -- Appliance saves/archives take the same customer profile lock. Row locks
    -- also prevent stale-snapshot submissions and concurrent catalog changes.
    select * into appliance from public.customer_appliances
      where id = p_appliance_id and customer_id = customer and archived_at is null for share;
    if not found then raise exception using message = 'requests.errors.appliance'; end if;
    perform 1 from public.maintenance_appliance_types
      where appliance_type = appliance.appliance_type and is_active and category_slug = category.slug for share;
    if not found then raise exception using message = 'requests.errors.appliance_category'; end if;
  end if;

  for item in select value from pg_catalog.jsonb_array_elements(normalized_photos) loop
    select * into object from storage.objects where bucket_id = 'request-photos'
      and name = item ->> 'storage_path' and owner_id = customer::text
      and (owner is null or owner = customer);
    if not found then raise exception using message = 'requests.errors.photos'; end if;
    perform salahly_private.validate_request_photo_metadata(object.name, object.metadata);
    if object.metadata ->> 'mimetype' is distinct from item ->> 'mime_type' then
      raise exception using message = 'requests.errors.photo_type';
    end if;
    if (object.metadata ->> 'size')::bigint <> (item ->> 'size_bytes')::bigint then
      raise exception using message = 'requests.errors.photo_size';
    end if;
  end loop;

  submitted := pg_catalog.clock_timestamp();
  if p_preferred_at is not null and (not pg_catalog.isfinite(p_preferred_at)
    or p_preferred_at <= submitted or p_preferred_at > submitted + interval '4320 hours') then
    raise exception using message = 'requests.errors.preferred_time';
  end if;
  insert into public.service_requests (
    id, customer_id, category_id, category_name_en, category_name_ar, category_icon_key,
    title, description, city, address, preferred_at, consented_at, created_at, appliance_id
  ) values (
    p_request_id, customer, category.id, category.name_en, category.name_ar, category.icon_key,
    normalized_title, normalized_description, normalized_city, normalized_address, p_preferred_at,
    submitted, submitted, p_appliance_id
  ) on conflict (id) do nothing;
  get diagnostics affected = row_count;
  if affected <> 1 then raise exception using message = 'requests.errors.conflict'; end if;
  begin
    insert into public.service_request_photos (id, request_id, object_id, storage_path, mime_type, size_bytes, position)
      select (photo.value ->> 'id')::uuid, p_request_id, stored.id, stored.name,
        photo.value ->> 'mime_type', (photo.value ->> 'size_bytes')::bigint, photo.ordinal
      from pg_catalog.jsonb_array_elements(normalized_photos) with ordinality as photo(value, ordinal)
      join storage.objects as stored on stored.bucket_id = 'request-photos' and stored.name = photo.value ->> 'storage_path';
  exception when unique_violation then
    raise exception using message = 'requests.errors.photos';
  end;
  return salahly_private.service_request_snapshot(p_request_id);
end;
$function$;

create or replace function public.submit_service_request(
  p_request_id uuid, p_category_id uuid, p_title text, p_description text,
  p_city text, p_address text, p_preferred_at timestamptz, p_photos jsonb, p_consent boolean
)
returns jsonb language sql security definer set search_path = ''
as $function$
  select public.submit_service_request(p_request_id, p_category_id, p_title, p_description,
    p_city, p_address, p_preferred_at, p_photos, p_consent, null::uuid);
$function$;

alter function public.submit_service_request(uuid,uuid,text,text,text,text,timestamptz,jsonb,boolean,uuid) owner to postgres;
alter function public.submit_service_request(uuid,uuid,text,text,text,text,timestamptz,jsonb,boolean) owner to postgres;
revoke all privileges on function
  public.submit_service_request(uuid,uuid,text,text,text,text,timestamptz,jsonb,boolean,uuid),
  public.submit_service_request(uuid,uuid,text,text,text,text,timestamptz,jsonb,boolean)
  from public, anon, authenticated, service_role;
grant execute on function
  public.submit_service_request(uuid,uuid,text,text,text,text,timestamptz,jsonb,boolean,uuid),
  public.submit_service_request(uuid,uuid,text,text,text,text,timestamptz,jsonb,boolean)
  to authenticated;

-- Existing immutable-record triggers include this column automatically. Owner
-- SELECT/snapshots include it; explicit public listing/job projections do not.
notify pgrst, 'reload schema';
commit;
