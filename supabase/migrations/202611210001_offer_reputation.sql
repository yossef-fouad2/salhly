-- Public professional photos and genuine completed-job ratings for offer cards.
-- Apply the WHOLE file as postgres after offer_provider_details and the existing
-- marketplace/dispatch lifecycle migrations. No sample reputation is seeded.
-- provider-avatars is intentionally PUBLIC ONLINE; it is not credential storage.
begin;
set local search_path = '';
set local standard_conforming_strings = on;

create table if not exists public.provider_avatar_profiles (
  provider_id uuid primary key references public.profiles(id) on delete restrict,
  storage_path text,
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint provider_avatar_profiles_path_check check (
    storage_path is null or storage_path ~ ('^' || provider_id::text || '/[0-9a-f]{32}\.(jpg|png)$')
  ),
  constraint provider_avatar_profiles_time_check check (pg_catalog.isfinite(updated_at))
);

create table if not exists public.service_job_reviews (
  job_id uuid primary key references public.service_jobs(id) on delete restrict,
  customer_id uuid not null references public.profiles(id) on delete restrict,
  provider_id uuid not null references public.profiles(id) on delete restrict,
  rating smallint not null,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint service_job_reviews_rating_check check (rating between 1 and 5),
  constraint service_job_reviews_participants_check check (customer_id <> provider_id),
  constraint service_job_reviews_time_check check (pg_catalog.isfinite(created_at))
);
create index if not exists service_job_reviews_provider_idx
  on public.service_job_reviews(provider_id, job_id);
create index if not exists service_job_reviews_customer_idx
  on public.service_job_reviews(customer_id);

do $table_security$
declare
  relation_name text;
  columns text;
begin
  if exists (select 1 from pg_catalog.pg_policies where schemaname = 'public'
    and tablename in ('provider_avatar_profiles', 'service_job_reviews')
    and policyname <> 'salahly_' || tablename || '_deny_all') then
    raise exception 'Unexpected RLS policies on offer reputation tables. No changes have been committed.';
  end if;
  foreach relation_name in array array['provider_avatar_profiles', 'service_job_reviews'] loop
    execute pg_catalog.format('alter table public.%I owner to postgres', relation_name);
    execute pg_catalog.format('alter table public.%I enable row level security', relation_name);
    execute pg_catalog.format('alter table public.%I force row level security', relation_name);
    execute pg_catalog.format('revoke all privileges on table public.%I from public, anon, authenticated, service_role', relation_name);
    select pg_catalog.string_agg(pg_catalog.quote_ident(attname), ',' order by attnum) into columns
      from pg_catalog.pg_attribute where attrelid = ('public.' || relation_name)::regclass
        and attnum > 0 and not attisdropped;
    execute pg_catalog.format('revoke all privileges (%s) on public.%I from public, anon, authenticated, service_role', columns, relation_name);
    execute pg_catalog.format('drop policy if exists %I on public.%I', 'salahly_' || relation_name || '_deny_all', relation_name);
    execute pg_catalog.format('create policy %I on public.%I as restrictive for all to public using (false) with check (false)',
      'salahly_' || relation_name || '_deny_all', relation_name);
  end loop;
end;
$table_security$;

-- Finalized Storage metadata, never user_metadata, supplies MIME and byte size.
-- Storage's rolled-back permission probes can lack size (or all metadata).
create or replace function salahly_private.validate_provider_avatar_metadata(
  p_path text, p_metadata jsonb, p_finalized boolean
)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if not p_finalized and (p_metadata is null or p_metadata = '{}'::jsonb) then return; end if;
  if pg_catalog.jsonb_typeof(p_metadata) is distinct from 'object'
    or pg_catalog.jsonb_typeof(p_metadata -> 'mimetype') is distinct from 'string'
    or not ((p_metadata ->> 'mimetype' = 'image/jpeg' and pg_catalog.right(p_path, 4) = '.jpg')
      or (p_metadata ->> 'mimetype' = 'image/png' and pg_catalog.right(p_path, 4) = '.png')) then
    raise exception using message = 'provider.errors.avatar_photo';
  end if;
  if not p_finalized and not (p_metadata ? 'size') then return; end if;
  if pg_catalog.jsonb_typeof(p_metadata -> 'size') is distinct from 'number'
    or (p_metadata ->> 'size') !~ '^[0-9]{1,7}$' then
    raise exception using message = 'provider.errors.avatar_photo';
  end if;
  if (p_metadata ->> 'size')::bigint not between 1 and 1048576 then
    raise exception using message = 'provider.errors.avatar_photo';
  end if;
end;
$function$;

create or replace function salahly_private.provider_avatar_owned(p_name text, p_owner_id text, p_owner uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select coalesce(salahly_private.provider_is_self(auth.uid())
    and p_owner_id = auth.uid()::text and (p_owner is null or p_owner = auth.uid())
    and p_name ~ ('^' || auth.uid()::text || '/[0-9a-f]{32}\.(jpg|png)$'), false);
$function$;

create or replace function salahly_private.provider_avatar_unreferenced(p_name text, p_owner_id text, p_owner uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select salahly_private.provider_avatar_owned(p_name, p_owner_id, p_owner)
    and not exists (select 1 from public.provider_avatar_profiles where storage_path = p_name);
$function$;

create or replace function salahly_private.guard_provider_avatar_object()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  object storage.objects%rowtype;
  provider uuid;
  referenced_path text;
begin
  if tg_op = 'UPDATE' then
    if old.bucket_id is distinct from 'provider-avatars' and new.bucket_id is distinct from 'provider-avatars' then
      return new;
    end if;
    -- No overwrite, rename, transfer, version, or metadata replacement, including
    -- trusted Storage writes. Generated path_tokens is computed AFTER this trigger.
    if (pg_catalog.to_jsonb(new) - array['updated_at', 'last_accessed_at', 'path_tokens'])
      is distinct from (pg_catalog.to_jsonb(old) - array['updated_at', 'last_accessed_at', 'path_tokens']) then
      raise exception using message = 'provider.errors.avatar_unavailable';
    end if;
    return new;
  end if;
  if tg_op = 'DELETE' then object := old; else object := new; end if;
  if object.bucket_id is distinct from 'provider-avatars' then
    if tg_op = 'DELETE' then return old; else return new; end if;
  end if;
  if object.name is null or object.name !~
    '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{32}\.(jpg|png)$' then
    raise exception using message = 'provider.errors.avatar_unavailable';
  end if;
  provider := pg_catalog.split_part(object.name, '/', 1)::uuid;
  if object.owner_id is distinct from provider::text or (object.owner is not null and object.owner <> provider) then
    raise exception using message = 'provider.errors.avatar_unavailable';
  end if;
  -- DELETE already owns the object row. Avatar selection uses that same
  -- object -> foundation profile -> avatar row order; clearing needs no object.
  perform 1 from public.profiles where id = provider and role = 'provider' for update;
  if not found then raise exception using errcode = '42501', message = 'provider.errors.access'; end if;
  if tg_op = 'INSERT' then
    if exists (select 1 from storage.objects where bucket_id = 'provider-avatars' and name = object.name) then
      raise exception using message = 'provider.errors.avatar_unavailable';
    end if;
    perform salahly_private.validate_provider_avatar_metadata(object.name, object.metadata, false);
    -- A NULL placeholder commits atomically with every upload. Locking this row
    -- on DELETE detects a later selection even with a repeatable-read snapshot.
    -- No contact data, credential state, or consented photo reference is created.
    insert into public.provider_avatar_profiles(provider_id) values (provider) on conflict (provider_id) do nothing;
  else
    select storage_path into referenced_path from public.provider_avatar_profiles where provider_id = provider for update;
    if referenced_path = object.name then
      raise exception using message = 'provider.errors.avatar_unavailable';
    end if;
    return old;
  end if;
  return new;
end;
$function$;

create or replace function public.get_provider_avatar()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not salahly_private.provider_is_self(auth.uid()) then
    raise exception using errcode = '42501', message = 'provider.errors.access';
  end if;
  return pg_catalog.jsonb_build_object('provider_id', auth.uid(), 'storage_path',
    (select storage_path from public.provider_avatar_profiles where provider_id = auth.uid()));
end;
$function$;

create or replace function public.set_provider_avatar(p_storage_path text, p_consent boolean)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  provider uuid := auth.uid();
  object storage.objects%rowtype;
  current_path text;
begin
  if not salahly_private.provider_is_self(provider) then
    raise exception using errcode = '42501', message = 'provider.errors.access';
  end if;
  if p_storage_path is not null then
    if p_consent is distinct from true then raise exception using message = 'provider.errors.avatar_consent'; end if;
    if p_storage_path !~ ('^' || provider::text || '/[0-9a-f]{32}\.(jpg|png)$') then
      raise exception using message = 'provider.errors.avatar_unavailable';
    end if;
    select * into object from storage.objects where bucket_id = 'provider-avatars' and name = p_storage_path
      and owner_id = provider::text and (owner is null or owner = provider) for update;
    if not found then raise exception using message = 'provider.errors.avatar_unavailable'; end if;
    perform salahly_private.validate_provider_avatar_metadata(object.name, object.metadata, true);
  end if;
  perform 1 from public.profiles where id = provider and role = 'provider' for update;
  if not found then raise exception using errcode = '42501', message = 'provider.errors.access'; end if;
  select storage_path into current_path from public.provider_avatar_profiles where provider_id = provider for update;
  if not found then
    if p_storage_path is not null then
      insert into public.provider_avatar_profiles(provider_id, storage_path) values (provider, p_storage_path);
    end if;
  elsif current_path is distinct from p_storage_path then
    update public.provider_avatar_profiles set storage_path = p_storage_path,
      updated_at = greatest(pg_catalog.clock_timestamp(), updated_at + interval '1 microsecond') where provider_id = provider;
  end if;
  -- Same-path selection/NULL clear retries leave the timestamp and all other
  -- provider/review/credential tables untouched, including pending verification.
  return pg_catalog.jsonb_build_object('provider_id', provider, 'storage_path', p_storage_path);
end;
$function$;

create or replace function salahly_private.lock_service_job_review(p_job_id uuid)
returns public.service_jobs language plpgsql security definer set search_path = ''
as $function$
declare
  job public.service_jobs%rowtype;
begin
  if not salahly_private.request_customer_is_self(auth.uid()) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access';
  end if;
  select * into job from public.service_jobs where id = p_job_id and customer_id = auth.uid();
  if not found then raise exception using message = 'marketplace.errors.not_found'; end if;
  -- The current dispatch lifecycle locks all participant profiles in UUID order
  -- before the job. Reviews use this subset without changing work/capacity state.
  perform id from public.profiles where id in (job.customer_id, job.provider_id) order by id for update;
  if not salahly_private.request_customer_is_self(auth.uid()) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access';
  end if;
  select * into job from public.service_jobs where id = p_job_id and customer_id = auth.uid() for update;
  if not found then raise exception using message = 'marketplace.errors.not_found'; end if;
  if job.status <> 'completed' or not exists (select 1 from public.job_status_history
    where job_id = job.id and from_status = 'awaiting_confirmation' and status = 'completed'
      and actor_id = job.customer_id and created_at = job.updated_at) then
    raise exception using message = 'marketplace.errors.status';
  end if;
  return job;
end;
$function$;

create or replace function salahly_private.guard_service_job_review()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  job public.service_jobs%rowtype;
begin
  if tg_op in ('DELETE', 'TRUNCATE') then raise exception using message = 'marketplace.errors.status'; end if;
  if tg_op = 'UPDATE' then raise exception using message = 'marketplace.errors.conflict'; end if;
  if new.rating is null or new.rating not between 1 and 5 then raise exception using message = 'marketplace.errors.rating'; end if;
  job := salahly_private.lock_service_job_review(new.job_id);
  if (new.customer_id, new.provider_id) is distinct from (job.customer_id, job.provider_id)
    or not pg_catalog.isfinite(new.created_at) or new.created_at < job.updated_at then
    raise exception using message = 'marketplace.errors.conflict';
  end if;
  return new;
end;
$function$;
drop trigger if exists salahly_service_job_review_guard on public.service_job_reviews;
create trigger salahly_service_job_review_guard before insert or update or delete on public.service_job_reviews
  for each row execute function salahly_private.guard_service_job_review();
drop trigger if exists salahly_service_job_review_truncate_guard on public.service_job_reviews;
create trigger salahly_service_job_review_truncate_guard before truncate on public.service_job_reviews
  for each statement execute function salahly_private.guard_service_job_review();

create or replace function public.get_service_job_review(p_job_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not (salahly_private.request_customer_is_self(auth.uid()) or salahly_private.provider_is_self(auth.uid())) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access';
  end if;
  if not exists (select 1 from public.service_jobs where id = p_job_id and (
    (customer_id = auth.uid() and salahly_private.request_customer_is_self(auth.uid()))
    or (provider_id = auth.uid() and salahly_private.provider_is_self(auth.uid()))
  )) then raise exception using message = 'marketplace.errors.not_found'; end if;
  return pg_catalog.jsonb_build_object('rating', (select rating from public.service_job_reviews where job_id = p_job_id));
end;
$function$;

create or replace function public.submit_service_job_review(p_job_id uuid, p_rating integer)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  job public.service_jobs%rowtype;
  existing_rating smallint;
begin
  if not salahly_private.request_customer_is_self(auth.uid()) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access';
  end if;
  if p_rating is null or p_rating not between 1 and 5 then raise exception using message = 'marketplace.errors.rating'; end if;
  job := salahly_private.lock_service_job_review(p_job_id);
  select rating into existing_rating from public.service_job_reviews where job_id = job.id;
  if found then
    if existing_rating <> p_rating then raise exception using message = 'marketplace.errors.conflict'; end if;
  else
    insert into public.service_job_reviews(job_id, customer_id, provider_id, rating, created_at)
      values (job.id, job.customer_id, job.provider_id, p_rating::smallint, greatest(pg_catalog.clock_timestamp(), job.updated_at));
  end if;
  return pg_catalog.jsonb_build_object('rating', p_rating);
end;
$function$;

-- Preserve the original request-owner/current-customer and quote-scoped read
-- contract. Only these three new fields are added; no account contacts or names.
create or replace function public.get_offer_provider_details(p_request_id uuid, p_provider_ids uuid[])
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.service_requests r join public.profiles c on c.id = r.customer_id
    where r.id = p_request_id and c.id = auth.uid() and c.role = 'customer'
  ) then raise exception 'marketplace.errors.access'; end if;
  if p_provider_ids is null or pg_catalog.cardinality(p_provider_ids) > 50 then
    raise exception 'marketplace.errors.invalid';
  end if;
  return pg_catalog.jsonb_build_object('items', coalesce((
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'provider_id', p.user_id,
      'bio', p.bio,
      'service_areas', coalesce((select pg_catalog.jsonb_agg(a.label order by a.position)
        from public.provider_service_areas a where a.user_id = p.user_id), '[]'::jsonb),
      'verified', coalesce((select v.status = 'verified' from public.provider_verifications v
        where v.user_id = p.user_id order by v.submitted_at desc, v.id desc limit 1), false),
      'avatar_path', avatar.storage_path,
      'average_rating', reputation.average_rating,
      'review_count', reputation.review_count
    ) order by p.user_id)
    from public.provider_profiles p
    join public.profiles account on account.id = p.user_id and account.role = 'provider'
    left join public.provider_avatar_profiles avatar on avatar.provider_id = p.user_id
    cross join lateral (
      select pg_catalog.avg(review.rating) as average_rating, pg_catalog.count(*)::integer as review_count
      from public.service_job_reviews review join public.service_jobs job on job.id = review.job_id
        and job.provider_id = review.provider_id and job.customer_id = review.customer_id and job.status = 'completed'
      where review.provider_id = p.user_id
    ) reputation
    where p.user_id = any(p_provider_ids) and exists (select 1 from public.provider_quotes q
      where q.request_id = p_request_id and q.provider_id = p.user_id)
  ), '[]'::jsonb));
end;
$function$;

do $routine_security$
declare routine_name text;
begin
  foreach routine_name in array array[
    'salahly_private.validate_provider_avatar_metadata(text,jsonb,boolean)',
    'salahly_private.provider_avatar_owned(text,text,uuid)', 'salahly_private.provider_avatar_unreferenced(text,text,uuid)',
    'salahly_private.guard_provider_avatar_object()', 'salahly_private.lock_service_job_review(uuid)',
    'salahly_private.guard_service_job_review()', 'public.get_provider_avatar()', 'public.set_provider_avatar(text,boolean)',
    'public.get_service_job_review(uuid)', 'public.submit_service_job_review(uuid,integer)',
    'public.get_offer_provider_details(uuid,uuid[])'
  ] loop
    execute pg_catalog.format('alter function %s owner to postgres', routine_name::regprocedure);
    execute pg_catalog.format('revoke all privileges on function %s from public, anon, authenticated, service_role', routine_name::regprocedure);
  end loop;
end;
$routine_security$;
grant execute on function salahly_private.provider_avatar_owned(text,text,uuid),
  salahly_private.provider_avatar_unreferenced(text,text,uuid), public.get_provider_avatar(), public.set_provider_avatar(text,boolean),
  public.get_service_job_review(uuid), public.submit_service_job_review(uuid,integer), public.get_offer_provider_details(uuid,uuid[])
  to authenticated;

do $storage_rls_guard$
begin
  if (select pg_catalog.count(*) from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'storage' and c.relname in ('objects', 'buckets') and c.relrowsecurity) <> 2 then
    raise exception 'Storage objects and buckets must already have RLS enabled.';
  end if;
end;
$storage_rls_guard$;
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
  values ('provider-avatars', 'provider-avatars', true, 1048576, array['image/jpeg', 'image/png'])
  on conflict (id) do update set name = excluded.name, public = true,
    file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- Public byte reads are inherent to the PUBLIC bucket, not an anonymous SQL
-- listing grant. Owner SELECT supports Storage SDK delete permission probes.
-- Restrictive guards survive unrelated broad policies and leave other buckets alone.
drop policy if exists salahly_avatar_objects_client_gate on storage.objects;
create policy salahly_avatar_objects_client_gate on storage.objects as restrictive for all to public
  using (bucket_id is distinct from 'provider-avatars' or current_user = 'authenticated')
  with check (bucket_id is distinct from 'provider-avatars' or current_user = 'authenticated');
drop policy if exists salahly_avatar_objects_select_guard on storage.objects;
create policy salahly_avatar_objects_select_guard on storage.objects as restrictive for select to authenticated
  using (bucket_id is distinct from 'provider-avatars' or salahly_private.provider_avatar_owned(name, owner_id, owner));
drop policy if exists salahly_avatar_objects_insert_guard on storage.objects;
create policy salahly_avatar_objects_insert_guard on storage.objects as restrictive for insert to authenticated
  with check (bucket_id is distinct from 'provider-avatars' or salahly_private.provider_avatar_owned(name, owner_id, owner));
drop policy if exists salahly_avatar_objects_update_guard on storage.objects;
create policy salahly_avatar_objects_update_guard on storage.objects as restrictive for update to public
  using (bucket_id is distinct from 'provider-avatars') with check (bucket_id is distinct from 'provider-avatars');
drop policy if exists salahly_avatar_objects_delete_guard on storage.objects;
create policy salahly_avatar_objects_delete_guard on storage.objects as restrictive for delete to authenticated
  using (bucket_id is distinct from 'provider-avatars' or salahly_private.provider_avatar_unreferenced(name, owner_id, owner));
drop policy if exists salahly_avatar_objects_select_own on storage.objects;
create policy salahly_avatar_objects_select_own on storage.objects for select to authenticated using (bucket_id = 'provider-avatars');
drop policy if exists salahly_avatar_objects_insert_own on storage.objects;
create policy salahly_avatar_objects_insert_own on storage.objects for insert to authenticated with check (bucket_id = 'provider-avatars');
drop policy if exists salahly_avatar_objects_delete_own on storage.objects;
create policy salahly_avatar_objects_delete_own on storage.objects for delete to authenticated using (bucket_id = 'provider-avatars');
drop policy if exists salahly_avatar_bucket_insert_guard on storage.buckets;
create policy salahly_avatar_bucket_insert_guard on storage.buckets as restrictive for insert to public with check (id is distinct from 'provider-avatars');
drop policy if exists salahly_avatar_bucket_update_guard on storage.buckets;
create policy salahly_avatar_bucket_update_guard on storage.buckets as restrictive for update to public
  using (id is distinct from 'provider-avatars') with check (id is distinct from 'provider-avatars');
drop policy if exists salahly_avatar_bucket_delete_guard on storage.buckets;
create policy salahly_avatar_bucket_delete_guard on storage.buckets as restrictive for delete to public using (id is distinct from 'provider-avatars');
drop trigger if exists salahly_provider_avatar_object_guard on storage.objects;
create trigger salahly_provider_avatar_object_guard before insert or update or delete on storage.objects
  for each row execute function salahly_private.guard_provider_avatar_object();

notify pgrst, 'reload schema';
commit;
