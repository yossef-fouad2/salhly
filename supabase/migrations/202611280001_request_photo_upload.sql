-- Storage tests INSERT permission before it knows the actual byte count.
-- Publication still requires the finalized object's own MIME and measured size.
begin;
set local search_path = '';

create or replace function salahly_private.validate_request_photo_metadata(
  p_path text, p_metadata jsonb, p_finalized boolean
)
returns void language plpgsql stable security definer set search_path = '' as $function$
begin
  if not p_finalized and (p_metadata is null or p_metadata = '{}'::jsonb) then return; end if;
  if pg_catalog.jsonb_typeof(p_metadata) is distinct from 'object'
    or pg_catalog.jsonb_typeof(p_metadata -> 'mimetype') is distinct from 'string'
    or not ((p_metadata ->> 'mimetype' = 'image/jpeg' and pg_catalog.right(p_path, 4) = '.jpg')
      or (p_metadata ->> 'mimetype' = 'image/png' and pg_catalog.right(p_path, 4) = '.png')) then
    raise exception using message = 'requests.errors.photo_type';
  end if;
  if not p_finalized and not (p_metadata ? 'size') then return; end if;
  if pg_catalog.jsonb_typeof(p_metadata -> 'size') is distinct from 'number'
    or (p_metadata ->> 'size') !~ '^[0-9]{1,7}$' then
    raise exception using message = 'requests.errors.photo_size';
  end if;
  if (p_metadata ->> 'size')::bigint not between 1 and 5242880 then
    raise exception using message = 'requests.errors.photo_size';
  end if;
end;
$function$;

-- Both submit_service_request signatures retain the strict publication check.
create or replace function salahly_private.validate_request_photo_metadata(p_path text, p_metadata jsonb)
returns void language sql stable security definer set search_path = '' as $function$
  select salahly_private.validate_request_photo_metadata(p_path, p_metadata, true);
$function$;

create or replace function salahly_private.guard_request_photo()
returns trigger language plpgsql security definer set search_path = '' as $function$
declare
  photo storage.objects%rowtype;
  customer uuid;
begin
  if tg_op = 'UPDATE' then
    if old.bucket_id is distinct from 'request-photos' and new.bucket_id is distinct from 'request-photos' then
      return new;
    end if;
    if (pg_catalog.to_jsonb(new) - array['updated_at', 'last_accessed_at', 'path_tokens'])
      is distinct from (pg_catalog.to_jsonb(old) - array['updated_at', 'last_accessed_at', 'path_tokens']) then
      raise exception using message = 'requests.errors.status';
    end if;
    photo := old;
  elsif tg_op = 'DELETE' then
    photo := old;
  else
    photo := new;
  end if;
  if photo.bucket_id is distinct from 'request-photos' then
    if tg_op = 'DELETE' then return old; else return new; end if;
  end if;
  if photo.name is null or photo.name !~ (
    '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
    || '/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}'
    || '/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.(jpg|png)$'
  ) then
    raise exception using message = 'requests.errors.photos';
  end if;
  customer := pg_catalog.split_part(photo.name, '/', 1)::uuid;
  if photo.owner_id is distinct from customer::text or (photo.owner is not null and photo.owner <> customer) then
    raise exception using message = 'requests.errors.photos';
  end if;
  perform salahly_private.lock_request_customer(customer);
  if tg_op = 'INSERT' then
    if exists (select 1 from storage.objects where id = photo.id or (bucket_id = 'request-photos' and name = photo.name))
      or exists (select 1 from public.service_request_photos where object_id = photo.id or storage_path = photo.name) then
      raise exception using message = 'requests.errors.photos';
    end if;
    perform salahly_private.validate_request_photo_metadata(photo.name, photo.metadata, false);
  elsif tg_op = 'DELETE' then
    if exists (select 1 from public.service_request_photos where object_id = photo.id or storage_path = photo.name) then
      raise exception using message = 'requests.errors.status';
    end if;
    return old;
  end if;
  return new;
end;
$function$;

alter function salahly_private.validate_request_photo_metadata(text,jsonb,boolean) owner to postgres;
alter function salahly_private.validate_request_photo_metadata(text,jsonb) owner to postgres;
alter function salahly_private.guard_request_photo() owner to postgres;
revoke all privileges on function salahly_private.validate_request_photo_metadata(text,jsonb,boolean),
  salahly_private.validate_request_photo_metadata(text,jsonb), salahly_private.guard_request_photo()
  from public, anon, authenticated, service_role;
commit;
