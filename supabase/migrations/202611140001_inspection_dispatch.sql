-- Maintenance Phase 2. Apply the WHOLE file after the maintenance foundation.
-- Manual, explicitly consented current points; text-only problem evidence.
-- A provider response reserves capacity, NOT a visit. Only the owner's explicit
-- approval books the immutable fee. Travel/completion/repair handoff are deferred.
begin;
set local search_path = '';
set local standard_conforming_strings = on;

do $replay_guard$
begin
  if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relname in ('inspection_dispatch_config','inspection_dispatch_settings','provider_inspection_presence',
      'inspection_requests','inspection_offers','inspection_visits','provider_work_capacity','service_job_capacity_bindings',
      'inspection_events','inspection_operations','work_write_commands','inspection_schema_contracts')) then
    if pg_catalog.to_regprocedure('salahly_private.validate_inspection_integrity()') is null then
      raise exception using message = 'dispatch.errors.unavailable';
    end if;
    -- Historical migrations intentionally replace M7 routines during a full
    -- ordered replay. Check persisted structure/data here, runtime writers later.
    perform salahly_private.validate_inspection_integrity();
  end if;
end;
$replay_guard$;

create table if not exists public.inspection_dispatch_config (
  revision integer primary key check (revision > 0),
  wave_size integer not null check (wave_size between 1 and 10),
  offer_seconds integer not null check (offer_seconds between 1 and 300),
  max_waves integer not null check (max_waves between 1 and 10),
  fee_lease_seconds integer not null check (fee_lease_seconds between 1 and 600),
  presence_stale_seconds integer not null check (presence_stale_seconds between 1 and 300),
  distance_weight integer not null check (distance_weight between 0 and 1000),
  rating_weight integer not null check (rating_weight between 0 and 1000),
  availability_weight integer not null check (availability_weight between 0 and 1000),
  experience_weight integer not null check (experience_weight between 0 and 1000),
  distance_scale_km numeric not null check (distance_scale_km between 1 and 500),
  experience_cap_years integer not null check (experience_cap_years between 1 and 60),
  created_at timestamptz not null check (pg_catalog.isfinite(created_at)),
  check (distance_weight + rating_weight + availability_weight + experience_weight > 0)
);
create table if not exists public.inspection_dispatch_settings (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null,
  config_revision integer not null references public.inspection_dispatch_config(revision) on delete restrict
);
insert into public.inspection_dispatch_config values
  (1,3,30,3,90,60,35,25,20,20,50,10,pg_catalog.clock_timestamp()) on conflict do nothing;
insert into public.inspection_dispatch_settings values (true,true,1) on conflict do nothing;

create table if not exists public.provider_inspection_presence (
  provider_id uuid primary key references public.profiles(id) on delete restrict,
  online boolean not null,
  latitude numeric,
  longitude numeric,
  consented_at timestamptz,
  observed_at timestamptz not null check (pg_catalog.isfinite(observed_at)),
  constraint provider_inspection_presence_point_check check (
    (online and latitude is not null and longitude is not null
      and latitude between -90 and 90 and longitude between -180 and 180
      and consented_at is not null and consented_at = observed_at)
    or (not online and latitude is null and longitude is null and consented_at is null))
);
create table if not exists public.inspection_requests (
  id uuid primary key,
  customer_id uuid not null references public.profiles(id) on delete restrict,
  appliance_id uuid not null references public.customer_appliances(id) on delete restrict,
  appliance_type text not null references public.maintenance_appliance_types(appliance_type) on delete restrict,
  category_id uuid not null references public.service_categories(id) on delete restrict,
  input_revision integer not null check (input_revision = 1),
  input_fingerprint text not null check (input_fingerprint ~ '^[0-9a-f]{64}$'),
  summary text not null check (summary = salahly_private.maintenance_trim(summary) and pg_catalog.char_length(summary) between 10 and 240),
  description text not null check (description = salahly_private.maintenance_trim(description) and pg_catalog.char_length(description) between 10 and 3000),
  city text not null check (city = salahly_private.maintenance_trim(city) and pg_catalog.char_length(city) between 2 and 100),
  address text not null check (address = salahly_private.maintenance_trim(address) and pg_catalog.char_length(address) between 5 and 500),
  latitude numeric not null check (latitude between -90 and 90),
  longitude numeric not null check (longitude between -180 and 180),
  location_consent boolean not null check (location_consent),
  disclosure_consent boolean not null check (disclosure_consent),
  status text not null check (status in ('searching','awaiting_fee','needs_retry','no_match','confirmed','cancelled')),
  config_revision integer not null references public.inspection_dispatch_config(revision) on delete restrict,
  wave integer not null check (wave between 0 and 10),
  candidate_offer_id uuid,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  cancelled_at timestamptz,
  unique(id,customer_id),
  constraint inspection_requests_state_check check (
    pg_catalog.isfinite(created_at) and pg_catalog.isfinite(updated_at) and updated_at >= created_at
    and ((status = 'cancelled' and cancelled_at is not null and cancelled_at = updated_at) or (status <> 'cancelled' and cancelled_at is null))
    and ((status in ('awaiting_fee','confirmed') and candidate_offer_id is not null)
      or status = 'cancelled' or (status in ('searching','needs_retry','no_match') and candidate_offer_id is null)))
);
create unique index if not exists inspection_requests_one_search_idx on public.inspection_requests(customer_id)
  where status in ('searching','awaiting_fee','needs_retry');
create index if not exists inspection_requests_owner_idx on public.inspection_requests(customer_id,created_at desc,id);

create table if not exists public.inspection_offers (
  id uuid primary key,
  request_id uuid not null references public.inspection_requests(id) on delete restrict,
  provider_id uuid not null references public.profiles(id) on delete restrict,
  provider_name text not null check (pg_catalog.char_length(provider_name) between 2 and 80),
  rate_version_id uuid not null references public.provider_rate_versions(id) on delete restrict,
  revision integer not null check (revision >= 2),
  fee_minor integer not null check (fee_minor between 1 and 100000000),
  currency text not null check (currency = 'EGP'),
  inclusions text not null check (pg_catalog.char_length(inclusions) between 10 and 1000),
  exclusions text not null check (pg_catalog.char_length(exclusions) <= 1000),
  is_sample boolean not null default false check (not is_sample),
  wave integer not null check (wave between 1 and 10),
  distance_km numeric not null check (distance_km between 0 and 21000),
  score_bps integer not null check (score_bps between 0 and 10000),
  status text not null check (status in ('pending','reserved','declined','expired','lost','accepted')),
  expires_at timestamptz not null,
  reservation_until timestamptz,
  claim_token uuid unique,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  unique(request_id,provider_id,wave),
  unique(id,request_id,provider_id),
  constraint inspection_offers_time_check check (
    pg_catalog.isfinite(created_at) and pg_catalog.isfinite(updated_at) and updated_at >= created_at
    and pg_catalog.isfinite(expires_at) and expires_at > created_at
    and ((reservation_until is null and claim_token is null and status not in ('reserved','accepted'))
      or (reservation_until is not null and pg_catalog.isfinite(reservation_until)
        and reservation_until > created_at and claim_token is not null and status <> 'pending')))
);
create unique index if not exists inspection_offers_one_candidate_idx on public.inspection_offers(request_id)
  where status in ('reserved','accepted');
create index if not exists inspection_offers_recipient_idx on public.inspection_offers(provider_id,status,created_at desc,id);
do $candidate_fkey$
begin
  if not exists(select 1 from pg_catalog.pg_constraint where conrelid = 'public.inspection_requests'::regclass
    and conname = 'inspection_requests_candidate_fkey') then
    alter table public.inspection_requests add constraint inspection_requests_candidate_fkey
      foreign key(candidate_offer_id) references public.inspection_offers(id) on delete restrict;
  end if;
end;
$candidate_fkey$;

create table if not exists public.inspection_visits (
  id uuid primary key,
  request_id uuid not null unique,
  offer_id uuid not null unique,
  customer_id uuid not null,
  provider_id uuid not null,
  provider_name text not null,
  rate_version_id uuid not null references public.provider_rate_versions(id) on delete restrict,
  revision integer not null,
  fee_minor integer not null check (fee_minor between 1 and 100000000),
  currency text not null check (currency = 'EGP'),
  inclusions text not null,
  exclusions text not null,
  is_sample boolean not null check (not is_sample),
  claim_token uuid not null unique,
  status text not null check (status in ('confirmed','cancelled')),
  created_at timestamptz not null,
  updated_at timestamptz not null,
  cancelled_at timestamptz,
  foreign key(request_id,customer_id) references public.inspection_requests(id,customer_id) on delete restrict,
  foreign key(offer_id,request_id,provider_id) references public.inspection_offers(id,request_id,provider_id) on delete restrict,
  check (customer_id <> provider_id),
  constraint inspection_visits_state_check check (
    pg_catalog.isfinite(created_at) and pg_catalog.isfinite(updated_at) and updated_at >= created_at
    and ((status = 'confirmed' and cancelled_at is null) or (status = 'cancelled' and cancelled_at is not null and cancelled_at = updated_at)))
);
create index if not exists inspection_visits_provider_idx on public.inspection_visits(provider_id,created_at desc,id);

-- One physical worker per account, shared by inspection and all ordinary jobs.
-- An expired provisional slot may be replaced without locking its old request.
create table if not exists public.provider_work_capacity (
  provider_id uuid primary key references public.profiles(id) on delete restrict,
  source_kind text,
  source_id uuid,
  claim_token uuid unique,
  lease_until timestamptz,
  updated_at timestamptz not null check (pg_catalog.isfinite(updated_at)),
  last_released_at timestamptz check (pg_catalog.isfinite(last_released_at)),
  constraint provider_work_capacity_binding_check check (coalesce(
    (source_kind is null and source_id is null and claim_token is null and lease_until is null)
    or (source_kind in ('service_job','inspection_offer','inspection_visit') and source_id is not null and claim_token is not null
      and ((source_kind = 'inspection_offer' and lease_until is not null and pg_catalog.isfinite(lease_until))
        or (source_kind in ('service_job','inspection_visit') and lease_until is null))),false))
);
create table if not exists public.service_job_capacity_bindings (
  job_id uuid primary key references public.service_jobs(id) on delete restrict,
  provider_id uuid not null references public.profiles(id) on delete restrict,
  claim_token uuid unique,
  is_legacy boolean not null,
  created_at timestamptz not null check (pg_catalog.isfinite(created_at)),
  check ((is_legacy and claim_token is null) or (not is_legacy and claim_token is not null))
);
create table if not exists public.inspection_events (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete restrict,
  request_id uuid not null references public.inspection_requests(id) on delete restrict,
  offer_id uuid references public.inspection_offers(id) on delete restrict,
  visit_id uuid references public.inspection_visits(id) on delete restrict,
  kind text not null check (kind in ('submitted','offered','reserved','declined','expired','lost','confirmed','cancelled','no_match','needs_retry')),
  dedupe_key text not null unique,
  created_at timestamptz not null check (pg_catalog.isfinite(created_at))
);
create index if not exists inspection_events_recipient_idx on public.inspection_events(recipient_id,created_at desc,id);
-- Receipts deliberately do NOT store dashboards or raw availability payloads:
-- that would turn a latest-point presence table into an indefinite route archive.
create table if not exists public.inspection_operations (
  owner_id uuid not null references public.profiles(id) on delete restrict,
  operation_id uuid not null,
  kind text not null check (kind in ('availability','submit','advance','respond','approve','decline','cancel')),
  resource_id uuid not null,
  payload_fingerprint text not null check (payload_fingerprint ~ '^[0-9a-f]{64}$'),
  result jsonb not null check (pg_catalog.jsonb_typeof(result) = 'object'
    and result ?& array['request_id','offer_id','visit_id','status']
    and result - array['request_id','offer_id','visit_id','status'] = '{}'::jsonb),
  created_at timestamptz not null check (pg_catalog.isfinite(created_at)),
  primary key(owner_id,operation_id)
);
create table if not exists public.work_write_commands (
  backend_pid integer primary key,
  transaction_id bigint not null,
  actor_id uuid not null references public.profiles(id) on delete restrict,
  kind text not null,
  target_id uuid not null,
  request_ids uuid[] not null,
  profile_ids uuid[] not null,
  capacity_ids uuid[] not null,
  token uuid not null,
  check (backend_pid > 0 and transaction_id > 0 and kind in ('availability','submit','advance','respond','approve','decline','cancel','reconcile',
    'm7_publish','m7_save','m7_withdraw','m7_accept','m7_cancel','m7_transition'))
);
create table if not exists public.inspection_schema_contracts (
  kind text not null check (kind in ('table','routine')),
  name text not null,
  fingerprint text not null,
  primary key(kind,name)
);
do $retain_legacy$
begin
  if not exists(select 1 from public.inspection_schema_contracts) then
    -- Only the FIRST installation classifies pre-existing jobs as legacy. Never
    -- invent claims, rewrite jobs, or silently adopt unbound rows on a replay.
    insert into public.service_job_capacity_bindings(job_id,provider_id,claim_token,is_legacy,created_at)
      select id,provider_id,null,true,created_at from public.service_jobs;
  end if;
end;
$retain_legacy$;

create or replace function salahly_private.inspection_fingerprint(p_payload jsonb)
returns text language sql immutable strict security definer set search_path = ''
as $function$
  select pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(p_payload::text,'UTF8')),'hex');
$function$;

create or replace function salahly_private.work_write_allowed(p_kinds text[],p_request uuid default null,p_profile uuid default null)
returns boolean language sql volatile security definer set search_path = ''
as $function$
  select exists(select 1 from public.work_write_commands c where c.backend_pid = pg_catalog.pg_backend_pid()
    and c.transaction_id = pg_catalog.txid_current() and c.actor_id = auth.uid() and c.kind = any(p_kinds)
    and c.token::text = pg_catalog.current_setting('salahly.work_write_token',true)
    and (p_request is null or p_request = any(c.request_ids)) and (p_profile is null or p_profile = any(c.profile_ids)));
$function$;

create or replace function salahly_private.begin_work_command(
  p_kind text,p_target uuid,p_requests uuid[],p_profiles uuid[],p_capacity uuid[],p_categories uuid[]
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  token uuid := pg_catalog.gen_random_uuid();
  provider uuid;
begin
  if actor is null or not actor = any(p_profiles) then
    raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  if (pg_catalog.left(p_kind,3) = 'm7_' and exists(select 1 from public.service_requests where id = any(p_requests) and not customer_id = any(p_profiles)))
    or (pg_catalog.left(p_kind,3) <> 'm7_' and exists(select 1 from public.inspection_requests where id = any(p_requests) and not customer_id = any(p_profiles))) then
    raise exception using message = 'dispatch.errors.invalid'; end if;
  -- All participant profiles FIRST, globally sorted, including crossed-role
  -- customers/providers. Never call this helper from a row trigger.
  perform id from public.profiles where id = any(p_profiles) order by id for update;
  if not exists(select 1 from public.profiles where id = actor) then
    raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  if pg_catalog.left(p_kind,3) = 'm7_' then
    perform id from public.service_requests where id = any(p_requests) order by id for update;
  else
    perform id from public.inspection_requests where id = any(p_requests) order by id for update;
  end if;
  perform id from public.service_categories where id = any(p_categories) order by id for share;
  perform t.appliance_type from public.maintenance_appliance_types t join public.service_categories c on c.slug = t.category_slug
    where c.id = any(p_categories) order by t.appliance_type collate pg_catalog."C" for share of t;
  perform s.scope_code from public.maintenance_scopes s join public.maintenance_appliance_types t on t.appliance_type = s.appliance_type
    join public.service_categories c on c.slug = t.category_slug where c.id = any(p_categories)
    order by s.scope_code collate pg_catalog."C" for share of s;
  if not p_capacity <@ p_profiles then raise exception using message = 'dispatch.errors.invalid'; end if;
  insert into public.work_write_commands values
    (pg_catalog.pg_backend_pid(),pg_catalog.txid_current(),actor,p_kind,p_target,p_requests,p_profiles,p_capacity,token);
  perform pg_catalog.set_config('salahly.work_write_token',token::text,true);
  for provider in select distinct id from pg_catalog.unnest(p_capacity) id order by id loop
    insert into public.provider_work_capacity(provider_id,updated_at) values(provider,pg_catalog.clock_timestamp()) on conflict do nothing;
    perform 1 from public.provider_work_capacity where provider_id = provider for update;
  end loop;
end;
$function$;

create or replace function salahly_private.end_work_command()
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  delete from public.work_write_commands where backend_pid = pg_catalog.pg_backend_pid() and transaction_id = pg_catalog.txid_current();
  perform pg_catalog.set_config('salahly.work_write_token','',true);
end;
$function$;

create or replace function salahly_private.acquire_work_capacity(
  p_provider uuid,p_kind text,p_source uuid,p_token uuid,p_lease timestamptz default null
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare
  slot public.provider_work_capacity%rowtype;
  checked_at timestamptz := pg_catalog.clock_timestamp();
begin
  if not salahly_private.work_write_allowed(array['m7_accept','respond'],null,p_provider) then
    raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  select * into slot from public.provider_work_capacity where provider_id = p_provider;
  if slot.provider_id is null then raise exception using message = 'dispatch.errors.invalid'; end if;
  if exists(select 1 from public.service_jobs where provider_id = p_provider and status in ('selected','on_the_way','in_progress'))
    or exists(select 1 from public.inspection_visits where provider_id = p_provider and status = 'confirmed')
    or (slot.source_id is not null and (slot.lease_until is null or slot.lease_until > checked_at)) then return false; end if;
  if p_kind not in ('service_job','inspection_offer') or p_token is null or p_source is null
    or (p_kind = 'inspection_offer' and (p_lease is null or p_lease <= checked_at)) then
    raise exception using message = 'dispatch.errors.invalid'; end if;
  -- No UPDATE/lock of the old case here. Its next reconciliation observes the
  -- expired/replaced token; it cannot release this new claim.
  update public.provider_work_capacity set source_kind = p_kind,source_id = p_source,claim_token = p_token,
    lease_until = p_lease,updated_at = checked_at where provider_id = p_provider;
  return true;
end;
$function$;

create or replace function salahly_private.release_work_capacity(p_provider uuid,p_kind text,p_source uuid,p_token uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if not salahly_private.work_write_allowed(array['m7_transition','respond','advance','approve','decline','cancel','reconcile'],null,p_provider) then
    raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  update public.provider_work_capacity set source_kind = null,source_id = null,claim_token = null,lease_until = null,
    updated_at = pg_catalog.clock_timestamp(),last_released_at = pg_catalog.clock_timestamp()
    where provider_id = p_provider and source_kind = p_kind and source_id = p_source and claim_token = p_token;
end;
$function$;

create or replace function salahly_private.normalize_inspection_input(p_input jsonb)
returns jsonb language plpgsql immutable security definer set search_path = ''
as $function$
declare
  key text;
  normalized jsonb := p_input;
begin
  if pg_catalog.jsonb_typeof(p_input) is distinct from 'object' or pg_catalog.octet_length(p_input::text) > 20000
    or not p_input ?& array['appliance_id','summary','description','city','address','latitude','longitude','location_consent','disclosure_consent']
    or p_input - array['appliance_id','summary','description','city','address','latitude','longitude','location_consent','disclosure_consent'] <> '{}'::jsonb then
    raise exception using message = 'dispatch.errors.invalid'; end if;
  foreach key in array array['appliance_id','summary','description','city','address'] loop
    if pg_catalog.jsonb_typeof(p_input -> key) is distinct from 'string' then raise exception using message = 'dispatch.errors.invalid'; end if;
    normalized := pg_catalog.jsonb_set(normalized,array[key],pg_catalog.to_jsonb(salahly_private.maintenance_trim(p_input ->> key)));
  end loop;
  if (normalized ->> 'appliance_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    or pg_catalog.char_length(normalized ->> 'summary') not between 10 and 240
    or pg_catalog.char_length(normalized ->> 'description') not between 10 and 3000
    or pg_catalog.char_length(normalized ->> 'city') not between 2 and 100
    or pg_catalog.char_length(normalized ->> 'address') not between 5 and 500
    or pg_catalog.jsonb_typeof(p_input -> 'latitude') is distinct from 'number'
    or pg_catalog.jsonb_typeof(p_input -> 'longitude') is distinct from 'number' then
    raise exception using message = 'dispatch.errors.invalid'; end if;
  if (p_input ->> 'latitude')::numeric not between -90 and 90 or (p_input ->> 'longitude')::numeric not between -180 and 180 then
    raise exception using message = 'dispatch.errors.location'; end if;
  if p_input -> 'location_consent' is distinct from 'true'::jsonb or p_input -> 'disclosure_consent' is distinct from 'true'::jsonb then
    raise exception using message = 'dispatch.errors.consent'; end if;
  return normalized;
end;
$function$;

create or replace function salahly_private.inspection_offer_eligible(p_offer uuid,p_now timestamptz)
returns boolean language sql volatile security definer set search_path = ''
as $function$
  select exists(select 1 from public.inspection_offers o join public.inspection_requests r on r.id = o.request_id
    join public.inspection_dispatch_config cfg on cfg.revision = r.config_revision
    join public.provider_rate_versions v on v.id = o.rate_version_id
    join public.provider_rate_cards card on card.id = v.card_id
    join public.provider_inspection_presence presence on presence.provider_id = o.provider_id
    where o.id = p_offer and o.provider_id <> r.customer_id and card.is_active and card.published_version_id = v.id
      and v.published_at <= p_now and v.valid_until > p_now and presence.online
      and presence.consented_at is not null and presence.observed_at <= p_now
      and presence.observed_at >= p_now - cfg.presence_stale_seconds * interval '1 second'
      and salahly_private.maintenance_rate_applicable(card.id)
      and salahly_private.marketplace_provider_eligible(o.provider_id,r.category_id,r.city));
$function$;

create or replace function salahly_private.inspection_emit(
  p_request uuid,p_kind text,p_offer uuid default null,p_visit uuid default null
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  customer uuid;
  provider uuid;
  recipient uuid;
  key text;
begin
  select customer_id into customer from public.inspection_requests where id = p_request;
  select provider_id into provider from public.inspection_offers where id = p_offer;
  if provider is null then select provider_id into provider from public.inspection_visits where id = p_visit; end if;
  for recipient in select distinct id from pg_catalog.unnest(array[customer,provider]) id where id is not null loop
    key := p_request::text || ':' || coalesce(p_offer::text,p_visit::text,'request') || ':' || p_kind || ':' || recipient::text;
    insert into public.inspection_events(recipient_id,request_id,offer_id,visit_id,kind,dedupe_key,created_at)
      values(recipient,p_request,p_offer,p_visit,p_kind,key,pg_catalog.clock_timestamp()) on conflict(dedupe_key) do nothing;
  end loop;
end;
$function$;

create or replace function salahly_private.inspection_dashboard(p_actor uuid)
returns jsonb language sql volatile security definer set search_path = ''
as $function$
  select pg_catalog.jsonb_build_object(
    'server_time',pg_catalog.clock_timestamp(),
    'requests',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id',r.id,'customer_id',r.customer_id,'appliance_id',r.appliance_id,'appliance_type',r.appliance_type,
      'category_id',r.category_id,'input_revision',r.input_revision,'summary',r.summary,'description',r.description,
      'city',r.city,'address',r.address,'latitude',r.latitude,'longitude',r.longitude,'location_consent',r.location_consent,
      'disclosure_consent',r.disclosure_consent,'status',r.status,'config_revision',r.config_revision,'wave',r.wave,
      'candidate_offer_id',r.candidate_offer_id,'created_at',r.created_at,'updated_at',r.updated_at,'cancelled_at',r.cancelled_at)
      order by r.created_at desc,r.id) from public.inspection_requests r where r.customer_id = p_actor),'[]'::jsonb),
    'offers',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id',o.id,'request_id',o.request_id,'provider_id',o.provider_id,'provider_name',o.provider_name,
      'appliance_type',r.appliance_type,'summary',r.summary,'city',r.city,'status',o.status,'wave',o.wave,
      'rate_version_id',o.rate_version_id,'revision',o.revision,'fee_minor',o.fee_minor,'currency',o.currency,
      'inclusions',o.inclusions,'exclusions',o.exclusions,'is_sample',o.is_sample,'distance_km',o.distance_km,
      'expires_at',o.expires_at,'reservation_until',o.reservation_until,'claim_token',o.claim_token,
      'created_at',o.created_at,'updated_at',o.updated_at) order by o.created_at desc,o.id)
      from public.inspection_offers o join public.inspection_requests r on r.id = o.request_id
      where r.customer_id = p_actor or o.provider_id = p_actor),'[]'::jsonb),
    'visits',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id',v.id,'request_id',v.request_id,'offer_id',v.offer_id,'customer_id',v.customer_id,'provider_id',v.provider_id,
      'provider_name',v.provider_name,'status',v.status,'rate_version_id',v.rate_version_id,'revision',v.revision,
      'fee_minor',v.fee_minor,'currency',v.currency,'inclusions',v.inclusions,'exclusions',v.exclusions,'is_sample',v.is_sample,
      'claim_token',v.claim_token,'appliance_type',r.appliance_type,'summary',r.summary,'city',r.city,
      'description',case when v.customer_id = p_actor or v.status = 'confirmed' then r.description else null end,
      'address',case when v.customer_id = p_actor or v.status = 'confirmed' then r.address else null end,
      'created_at',v.created_at,'updated_at',v.updated_at,'cancelled_at',v.cancelled_at) order by v.created_at desc,v.id)
      from public.inspection_visits v join public.inspection_requests r on r.id = v.request_id
      where p_actor in (v.customer_id,v.provider_id)),'[]'::jsonb),
    'events',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id',e.id,'request_id',e.request_id,'offer_id',e.offer_id,'visit_id',e.visit_id,'kind',e.kind,'created_at',e.created_at)
      order by e.created_at,e.id) from public.inspection_events e where e.recipient_id = p_actor),'[]'::jsonb),
    'presence',(select pg_catalog.jsonb_build_object('provider_id',p.provider_id,'online',p.online,
      'latitude',p.latitude,'longitude',p.longitude,'observed_at',p.observed_at)
      from public.provider_inspection_presence p where p.provider_id = p_actor));
$function$;

create or replace function salahly_private.inspection_operation_exists(
  p_actor uuid,p_operation uuid,p_kind text,p_resource uuid,p_payload jsonb
)
returns boolean language plpgsql security definer set search_path = ''
as $function$
declare
  receipt public.inspection_operations%rowtype;
begin
  if p_operation is null or p_resource is null then raise exception using message = 'dispatch.errors.invalid'; end if;
  select * into receipt from public.inspection_operations where owner_id = p_actor and operation_id = p_operation;
  if not found then return false; end if;
  if (receipt.kind,receipt.resource_id,receipt.payload_fingerprint)
    is distinct from (p_kind,p_resource,salahly_private.inspection_fingerprint(p_payload)) then
    raise exception using message = 'dispatch.errors.conflict'; end if;
  return true;
end;
$function$;

create or replace function salahly_private.finish_inspection_command(
  p_operation uuid,p_kind text,p_resource uuid,p_payload jsonb,p_request uuid,p_offer uuid default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  result jsonb;
begin
  if p_kind <> 'reconcile' then
    result := pg_catalog.jsonb_build_object('request_id',p_request,'offer_id',p_offer,
      'visit_id',(select id from public.inspection_visits where request_id = p_request),
      'status',case when p_kind = 'availability' then
        (select case when online then 'online' else 'offline' end from public.provider_inspection_presence where provider_id = auth.uid())
        else (select status from public.inspection_requests where id = p_request) end);
    insert into public.inspection_operations(owner_id,operation_id,kind,resource_id,payload_fingerprint,result,created_at)
      values(auth.uid(),p_operation,p_kind,p_resource,salahly_private.inspection_fingerprint(p_payload),result,pg_catalog.clock_timestamp());
  end if;
  perform salahly_private.end_work_command();
  return salahly_private.inspection_dashboard(auth.uid());
end;
$function$;

create or replace function salahly_private.guard_inspection_record()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  command public.work_write_commands%rowtype;
  request public.inspection_requests%rowtype;
  offer public.inspection_offers%rowtype;
  version public.provider_rate_versions%rowtype;
begin
  if tg_op in ('DELETE','TRUNCATE') then raise exception using message = 'dispatch.errors.status'; end if;
  if tg_table_name in ('inspection_operations','inspection_events','service_job_capacity_bindings','inspection_dispatch_config','inspection_schema_contracts')
    and tg_op = 'UPDATE' then raise exception using message = 'dispatch.errors.conflict'; end if;
  if tg_table_name in ('inspection_dispatch_config','inspection_schema_contracts') then return new; end if;
  select * into command from public.work_write_commands where backend_pid = pg_catalog.pg_backend_pid()
    and transaction_id = pg_catalog.txid_current() and actor_id = auth.uid()
    and token::text = pg_catalog.current_setting('salahly.work_write_token',true);
  if command.backend_pid is null then raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  if tg_table_name = 'provider_work_capacity' then
    if not new.provider_id = any(command.capacity_ids) or (tg_op = 'UPDATE' and new.provider_id <> old.provider_id) then
      raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  elsif tg_table_name = 'provider_inspection_presence' then
    if not new.provider_id = any(command.profile_ids)
      or (command.kind = 'availability' and new.provider_id <> command.actor_id)
      or (command.kind <> 'availability' and (new.online or new.latitude is not null or new.longitude is not null)) then
      raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
    if tg_op = 'UPDATE' and (new.provider_id <> old.provider_id or new.observed_at < old.observed_at) then
      raise exception using message = 'dispatch.errors.conflict'; end if;
  elsif tg_table_name = 'service_job_capacity_bindings' then
    if command.kind <> 'm7_accept' or new.is_legacy or not new.provider_id = any(command.capacity_ids)
      or not exists(select 1 from public.service_jobs j join public.provider_work_capacity c on c.provider_id = j.provider_id
        where j.id = new.job_id and j.request_id = any(command.request_ids) and j.provider_id = new.provider_id
          and c.source_kind = 'service_job' and c.source_id = j.id and c.claim_token = new.claim_token
          and new.created_at = j.created_at) then raise exception using message = 'dispatch.errors.conflict'; end if;
  elsif tg_table_name = 'inspection_requests' then
    if not new.id = any(command.request_ids) or not new.customer_id = any(command.profile_ids) then
      raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
    if tg_op = 'INSERT' then
      if command.kind <> 'submit' or new.customer_id <> command.actor_id or new.status <> 'searching' or new.wave <> 0
        or new.candidate_offer_id is not null or new.updated_at <> new.created_at
        or not exists(select 1 from public.customer_appliances a join public.maintenance_appliance_types t on t.appliance_type = a.appliance_type
          join public.service_categories c on c.slug = t.category_slug where a.id = new.appliance_id and a.customer_id = new.customer_id
            and a.archived_at is null and a.appliance_type = new.appliance_type and c.id = new.category_id) then
        raise exception using message = 'dispatch.errors.conflict'; end if;
    else
      if (pg_catalog.to_jsonb(new) - array['status','wave','candidate_offer_id','updated_at','cancelled_at'])
        is distinct from (pg_catalog.to_jsonb(old) - array['status','wave','candidate_offer_id','updated_at','cancelled_at'])
        or new.updated_at <= old.updated_at or new.wave not between old.wave and old.wave + 1
        or (new.wave <> old.wave and command.kind not in ('submit','advance')) then
        raise exception using message = 'dispatch.errors.conflict'; end if;
      if new.status <> old.status and not (
        (old.status = 'searching' and new.status in ('awaiting_fee','no_match','cancelled'))
        or (old.status = 'awaiting_fee' and new.status in ('confirmed','needs_retry','cancelled'))
        or (old.status = 'needs_retry' and new.status in ('searching','no_match','cancelled'))
        or (old.status in ('no_match','confirmed') and new.status = 'cancelled')) then
        raise exception using message = 'dispatch.errors.status'; end if;
    end if;
    if new.wave > (select max_waves from public.inspection_dispatch_config where revision = new.config_revision) then
      raise exception using message = 'dispatch.errors.status'; end if;
    if (new.status = 'awaiting_fee' and not exists(select 1 from public.inspection_offers where id = new.candidate_offer_id and request_id = new.id and status = 'reserved'))
      or (new.status = 'confirmed' and not exists(select 1 from public.inspection_visits where request_id = new.id and offer_id = new.candidate_offer_id and status = 'confirmed')) then
      raise exception using message = 'dispatch.errors.status'; end if;
  elsif tg_table_name = 'inspection_offers' then
    if not new.request_id = any(command.request_ids) or not new.provider_id = any(command.profile_ids) then
      raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
    if tg_op = 'INSERT' then
      select * into request from public.inspection_requests where id = new.request_id;
      select * into version from public.provider_rate_versions where id = new.rate_version_id;
      if command.kind not in ('submit','advance') or new.status <> 'pending' or new.reservation_until is not null
        or new.claim_token is not null or new.updated_at <> new.created_at or new.wave <> request.wave
        or version.id is null or request.status <> 'searching'
        or (new.provider_id,new.revision,new.fee_minor,new.currency,new.inclusions,new.exclusions)
          is distinct from (version.provider_id,version.revision,version.inspection_fee_minor,version.currency,version.inclusions,version.exclusions)
        or version.appliance_type <> request.appliance_type
        or pg_catalog.lower(version.city) <> pg_catalog.lower(request.city) then
        raise exception using message = 'dispatch.errors.conflict'; end if;
    else
      if (pg_catalog.to_jsonb(new) - array['status','reservation_until','claim_token','updated_at'])
        is distinct from (pg_catalog.to_jsonb(old) - array['status','reservation_until','claim_token','updated_at'])
        or new.updated_at <= old.updated_at
        or (old.claim_token is not null and (new.claim_token,new.reservation_until) is distinct from (old.claim_token,old.reservation_until)) then
        raise exception using message = 'dispatch.errors.conflict'; end if;
      if not ((old.status = 'pending' and new.status in ('reserved','declined','expired','lost'))
        or (old.status = 'reserved' and new.status in ('accepted','declined','expired','lost'))) then
        raise exception using message = 'dispatch.errors.status'; end if;
      if new.status = 'reserved' and (command.kind <> 'respond' or command.actor_id <> new.provider_id
        or not exists(select 1 from public.provider_work_capacity where provider_id = new.provider_id
          and source_kind = 'inspection_offer' and source_id = new.id and claim_token = new.claim_token and lease_until = new.reservation_until)) then
        raise exception using message = 'dispatch.errors.conflict'; end if;
    end if;
  elsif tg_table_name = 'inspection_visits' then
    if not new.request_id = any(command.request_ids) or not new.provider_id = any(command.profile_ids) then
      raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
    if tg_op = 'INSERT' then
      select * into offer from public.inspection_offers where id = new.offer_id;
      select * into request from public.inspection_requests where id = new.request_id;
      if command.kind <> 'approve' or command.actor_id <> new.customer_id or new.status <> 'confirmed'
        or new.updated_at <> new.created_at or request.customer_id <> new.customer_id or request.candidate_offer_id <> offer.id
        or (new.provider_id,new.provider_name,new.rate_version_id,new.revision,new.fee_minor,new.currency,new.inclusions,new.exclusions,new.is_sample,new.claim_token)
          is distinct from (offer.provider_id,offer.provider_name,offer.rate_version_id,offer.revision,offer.fee_minor,offer.currency,offer.inclusions,offer.exclusions,offer.is_sample,offer.claim_token)
        or not exists(select 1 from public.provider_work_capacity where provider_id = new.provider_id
          and source_kind = 'inspection_visit' and source_id = new.id and claim_token = new.claim_token and lease_until is null) then
        raise exception using message = 'dispatch.errors.conflict'; end if;
    else
      if command.kind <> 'cancel' or old.status <> 'confirmed' or new.status <> 'cancelled'
        or command.actor_id not in (old.customer_id,old.provider_id) then raise exception using message = 'dispatch.errors.status'; end if;
      if (pg_catalog.to_jsonb(new) - array['status','updated_at','cancelled_at'])
        is distinct from (pg_catalog.to_jsonb(old) - array['status','updated_at','cancelled_at']) or new.updated_at <= old.updated_at then
        raise exception using message = 'dispatch.errors.conflict'; end if;
    end if;
  elsif tg_table_name = 'inspection_events' then
    if not new.request_id = any(command.request_ids) or not (
      exists(select 1 from public.inspection_requests where id = new.request_id and customer_id = new.recipient_id)
      or exists(select 1 from public.inspection_offers where id = new.offer_id and request_id = new.request_id and provider_id = new.recipient_id)
      or exists(select 1 from public.inspection_visits where id = new.visit_id and request_id = new.request_id and provider_id = new.recipient_id)) then
      raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  elsif tg_table_name = 'inspection_operations' then
    if (new.owner_id,new.kind,new.resource_id) is distinct from (command.actor_id,command.kind,command.target_id) then
      raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  end if;
  return new;
end;
$function$;

create or replace function salahly_private.reconcile_inspection_requests(p_requests uuid[],p_profiles uuid[])
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  checked_at timestamptz := pg_catalog.clock_timestamp();
  stale_seconds integer;
  request public.inspection_requests%rowtype;
  offer public.inspection_offers%rowtype;
begin
  select c.presence_stale_seconds into stale_seconds from public.inspection_dispatch_settings s
    join public.inspection_dispatch_config c on c.revision = s.config_revision where s.singleton;
  update public.provider_inspection_presence set online = false,latitude = null,longitude = null,consented_at = null
    where provider_id = any(p_profiles) and online and observed_at < checked_at - stale_seconds * interval '1 second';
  for request in select * from public.inspection_requests where id = any(p_requests)
    and status in ('searching','awaiting_fee','needs_retry') order by id loop
    for offer in select * from public.inspection_offers where request_id = request.id and status in ('pending','reserved') order by id loop
      if (offer.status = 'pending' and offer.expires_at <= checked_at)
        or (offer.status = 'reserved' and (offer.reservation_until <= checked_at
          or not salahly_private.inspection_offer_eligible(offer.id,checked_at)
          or not exists(select 1 from public.provider_work_capacity where provider_id = offer.provider_id
            and source_kind = 'inspection_offer' and source_id = offer.id and claim_token = offer.claim_token
            and lease_until = offer.reservation_until and lease_until > checked_at))) then
        update public.inspection_offers set status = 'expired',updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = offer.id;
        perform salahly_private.inspection_emit(request.id,'expired',offer.id);
        if offer.status = 'reserved' then
          perform salahly_private.release_work_capacity(offer.provider_id,'inspection_offer',offer.id,offer.claim_token);
          update public.inspection_requests set status = 'needs_retry',candidate_offer_id = null,
            updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = request.id and status = 'awaiting_fee';
          perform salahly_private.inspection_emit(request.id,'needs_retry',offer.id);
        end if;
      end if;
    end loop;
    if request.status = 'searching' and request.wave >= (select max_waves from public.inspection_dispatch_config where revision = request.config_revision)
      and not exists(select 1 from public.inspection_offers where request_id = request.id and status = 'pending') then
      update public.inspection_requests set status = 'no_match',updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = request.id;
      perform salahly_private.inspection_emit(request.id,'no_match');
    end if;
  end loop;
end;
$function$;

create or replace function salahly_private.send_inspection_wave(p_request uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  request public.inspection_requests%rowtype;
  config public.inspection_dispatch_config%rowtype;
  candidate record;
  profiles uuid[];
  offer_id uuid;
  sent integer := 0;
  checked_at timestamptz := pg_catalog.clock_timestamp();
begin
  select * into request from public.inspection_requests where id = p_request;
  select * into config from public.inspection_dispatch_config where revision = request.config_revision;
  select profile_ids into profiles from public.work_write_commands where backend_pid = pg_catalog.pg_backend_pid();
  if request.status not in ('searching','needs_retry') or exists(select 1 from public.inspection_offers where request_id = p_request and status = 'pending') then return; end if;
  if request.wave >= config.max_waves then
    update public.inspection_requests set status = 'no_match',candidate_offer_id = null,
      updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = p_request;
    perform salahly_private.inspection_emit(p_request,'no_match');
    return;
  end if;
  update public.inspection_requests set status = 'searching',wave = wave + 1,candidate_offer_id = null,
    updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = p_request returning * into request;
  for candidate in
    with applicable as materialized (
      select distinct on (v.provider_id) v.*,salahly_private.maintenance_trim(p.full_name) as provider_name,
        salahly_private.matching_distance_km(request.latitude,request.longitude,presence.latitude,presence.longitude) as distance,
        case when matching.discoverable then (matching.experience_years ->> request.category_id::text)::integer else null end as experience,
        capacity.last_released_at
      from public.provider_rate_versions v join public.provider_rate_cards card on card.published_version_id = v.id
      join public.profiles p on p.id = v.provider_id
      join public.provider_inspection_presence presence on presence.provider_id = v.provider_id
      join public.provider_work_capacity capacity on capacity.provider_id = v.provider_id
      left join public.provider_matching_profiles matching on matching.provider_id = v.provider_id
      where v.provider_id = any(profiles) and v.provider_id <> request.customer_id
        and v.appliance_type = request.appliance_type and pg_catalog.lower(v.city) = pg_catalog.lower(request.city)
        and card.is_active and v.published_at <= checked_at and v.valid_until > checked_at
        and presence.online and presence.consented_at is not null and presence.observed_at <= checked_at
        and presence.observed_at >= checked_at - config.presence_stale_seconds * interval '1 second'
        and pg_catalog.char_length(salahly_private.maintenance_trim(p.full_name)) between 2 and 80
        and salahly_private.maintenance_rate_applicable(card.id)
        and salahly_private.marketplace_provider_eligible(v.provider_id,request.category_id,request.city)
        and (capacity.source_id is null or capacity.lease_until <= checked_at)
        and not exists(select 1 from public.service_jobs where provider_id = v.provider_id and status in ('selected','on_the_way','in_progress'))
        and not exists(select 1 from public.inspection_visits where provider_id = v.provider_id and status = 'confirmed')
        and not exists(select 1 from public.inspection_offers where request_id = p_request and provider_id = v.provider_id and status <> 'lost')
      order by v.provider_id,v.published_at desc,v.id
    ), scored as (
      select a.*,pg_catalog.round((pg_catalog.round(greatest(0::numeric,1 - distance / config.distance_scale_km) * 10000) * config.distance_weight
        + 5000::numeric * config.rating_weight + 10000::numeric * config.availability_weight
        + coalesce(pg_catalog.round(least(experience::numeric / config.experience_cap_years,1::numeric) * 10000),5000) * config.experience_weight)
        / (config.distance_weight + config.rating_weight + config.availability_weight + config.experience_weight))::integer as score
      from applicable a
    ) select * from scored order by score desc,last_released_at nulls first,
      pg_catalog.md5(p_request::text || ':' || provider_id::text),provider_id limit config.wave_size
  loop
    offer_id := pg_catalog.gen_random_uuid();
    insert into public.inspection_offers(id,request_id,provider_id,provider_name,rate_version_id,revision,fee_minor,currency,inclusions,exclusions,
      is_sample,wave,distance_km,score_bps,status,expires_at,created_at,updated_at)
      values(offer_id,p_request,candidate.provider_id,candidate.provider_name,candidate.id,candidate.revision,candidate.inspection_fee_minor,
        candidate.currency,candidate.inclusions,candidate.exclusions,false,request.wave,pg_catalog.round(candidate.distance,1),candidate.score,
        'pending',checked_at + config.offer_seconds * interval '1 second',checked_at,checked_at);
    perform salahly_private.inspection_emit(p_request,'offered',offer_id);
    sent := sent + 1;
  end loop;
  if sent = 0 then
    update public.inspection_requests set status = 'no_match',updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = p_request;
    perform salahly_private.inspection_emit(p_request,'no_match');
  end if;
end;
$function$;

create or replace function salahly_private.inspection_dispatch_command(
  p_kind text,p_request_id uuid,p_offer_id uuid,p_input jsonb,p_operation_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  resource uuid;
  payload jsonb := pg_catalog.jsonb_build_object('request_id',p_request_id,'offer_id',p_offer_id,'input',p_input);
  normalized jsonb;
  request public.inspection_requests%rowtype;
  offer public.inspection_offers%rowtype;
  visit public.inspection_visits%rowtype;
  appliance public.customer_appliances%rowtype;
  config public.inspection_dispatch_config%rowtype;
  request_ids uuid[] := '{}'::uuid[];
  profile_ids uuid[] := '{}'::uuid[];
  capacity_ids uuid[] := '{}'::uuid[];
  category_ids uuid[] := '{}'::uuid[];
  candidate_ids uuid[] := '{}'::uuid[];
  category uuid;
  prior_status text;
  checked_at timestamptz;
  token uuid;
  lease timestamptz;
  new_visit uuid;
  closing record;
begin
  if actor is null or not exists(select 1 from public.profiles where id = actor) then
    raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  if p_kind not in ('availability','submit','advance','respond','approve','decline','cancel','reconcile') then
    raise exception using message = 'dispatch.errors.invalid'; end if;
  resource := case when p_kind in ('availability','reconcile') then actor when p_kind = 'respond' then p_offer_id else p_request_id end;
  -- Bind immutable resource ownership before looking up a successful operation.
  if p_kind = 'respond' then
    select * into offer from public.inspection_offers where id = p_offer_id and provider_id = actor;
    if not found then raise exception using message = 'dispatch.errors.not_found'; end if;
    p_request_id := offer.request_id;
  end if;
  if p_kind not in ('availability','reconcile') then
    select * into request from public.inspection_requests where id = p_request_id;
    if p_kind = 'submit' then
      if found and request.customer_id <> actor then raise exception using message = 'dispatch.errors.not_found'; end if;
    elsif request.id is null or (p_kind <> 'respond' and request.customer_id <> actor and not (
      p_kind = 'cancel' and exists(select 1 from public.inspection_visits where request_id = request.id and provider_id = actor))) then
      raise exception using message = 'dispatch.errors.not_found';
    end if;
    if p_kind in ('approve','decline') then
      select * into offer from public.inspection_offers where id = p_offer_id and request_id = p_request_id;
      if not found then raise exception using message = 'dispatch.errors.not_found'; end if;
    end if;
  end if;
  if p_kind <> 'reconcile' and salahly_private.inspection_operation_exists(actor,p_operation_id,p_kind,resource,payload) then
    return salahly_private.inspection_dashboard(actor);
  end if;
  if p_kind = 'reconcile' then
    select coalesce(pg_catalog.array_agg(distinct r.id),'{}'::uuid[]) into request_ids from public.inspection_requests r
      where r.status in ('searching','awaiting_fee','needs_retry') and (r.customer_id = actor or exists(
        select 1 from public.inspection_offers o where o.request_id = r.id and o.provider_id = actor and o.status in ('pending','reserved')));
  elsif p_kind <> 'availability' then request_ids := array[p_request_id]; end if;
  if p_kind = 'submit' and request.id is null then
    normalized := salahly_private.normalize_inspection_input(p_input);
    select * into appliance from public.customer_appliances where id = (normalized ->> 'appliance_id')::uuid and customer_id = actor;
    if not found then raise exception using message = 'dispatch.errors.not_found'; end if;
    select id into category from public.service_categories where slug = (
      select category_slug from public.maintenance_appliance_types where appliance_type = appliance.appliance_type);
    category_ids := array[category];
  else
    select coalesce(pg_catalog.array_agg(distinct category_id),'{}'::uuid[]) into category_ids
      from public.inspection_requests where id = any(request_ids);
  end if;
  if (p_kind = 'submit' and request.id is null) or p_kind = 'advance' then
    select coalesce(pg_catalog.array_agg(distinct card.provider_id),'{}'::uuid[]) into candidate_ids
      from public.provider_rate_cards card join public.provider_inspection_presence presence on presence.provider_id = card.provider_id
      where card.appliance_type = coalesce(request.appliance_type,appliance.appliance_type)
        and pg_catalog.lower(card.city) = pg_catalog.lower(coalesce(request.city,normalized ->> 'city')) and card.is_active and presence.online;
  end if;
  select coalesce(pg_catalog.array_agg(distinct id order by id),'{}'::uuid[]) into capacity_ids from (
    select provider_id as id from public.inspection_offers where request_id = any(request_ids)
    union select provider_id from public.inspection_visits where request_id = any(request_ids)
    union select id from pg_catalog.unnest(candidate_ids) id
  ) providers;
  select pg_catalog.array_agg(distinct id order by id) into profile_ids from (
    select actor as id union select customer_id from public.inspection_requests where id = any(request_ids)
    union select id from pg_catalog.unnest(capacity_ids) id
  ) participants;
  perform salahly_private.begin_work_command(p_kind,resource,request_ids,profile_ids,capacity_ids,category_ids);
  if p_kind <> 'reconcile' and salahly_private.inspection_operation_exists(actor,p_operation_id,p_kind,resource,payload) then
    perform salahly_private.end_work_command();
    return salahly_private.inspection_dashboard(actor);
  end if;
  -- A competing wave may have added participants while profiles were waiting.
  -- Restart the command, rather than acquire a previously omitted earlier lock.
  if exists(select 1 from public.inspection_offers where request_id = any(request_ids) and not provider_id = any(profile_ids)) then
    raise exception using message = 'dispatch.errors.conflict'; end if;
  perform id from public.inspection_offers where request_id = any(request_ids) order by id for update;
  perform id from public.inspection_visits where request_id = any(request_ids) order by id for update;
  checked_at := pg_catalog.clock_timestamp();
  select * into request from public.inspection_requests where id = p_request_id;
  prior_status := request.status;
  if p_kind = 'submit' and request.id is not null then
    if request.customer_id <> actor then raise exception using message = 'dispatch.errors.not_found'; end if;
    if request.input_fingerprint <> salahly_private.inspection_fingerprint(p_input) then
      raise exception using message = 'dispatch.errors.conflict'; end if;
    return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,p_request_id,request.candidate_offer_id);
  end if;
  if p_kind = 'approve' and request.status in ('confirmed','cancelled') and exists(
    select 1 from public.inspection_visits where request_id = p_request_id and offer_id = p_offer_id and customer_id = actor) then
    return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,p_request_id,p_offer_id);
  end if;
  if p_kind = 'availability' then
    if pg_catalog.jsonb_typeof(p_input -> 'online') is distinct from 'boolean' then raise exception using message = 'dispatch.errors.invalid'; end if;
    if p_input -> 'online' = 'true'::jsonb then
      perform salahly_private.assert_inspection_runtime();
      checked_at := pg_catalog.clock_timestamp();
      if not salahly_private.provider_is_self(actor) or not salahly_private.marketplace_provider_eligible(actor) then
        raise exception using message = 'dispatch.errors.ineligible'; end if;
      if p_input -> 'consent' is distinct from 'true'::jsonb then raise exception using message = 'dispatch.errors.consent'; end if;
      if pg_catalog.jsonb_typeof(p_input -> 'latitude') is distinct from 'number'
        or pg_catalog.jsonb_typeof(p_input -> 'longitude') is distinct from 'number'
        or (p_input ->> 'latitude')::numeric not between -90 and 90 or (p_input ->> 'longitude')::numeric not between -180 and 180 then
        raise exception using message = 'dispatch.errors.location'; end if;
    elsif not salahly_private.provider_is_self(actor) and not exists(select 1 from public.provider_inspection_presence where provider_id = actor) then
      raise exception using errcode = '42501', message = 'dispatch.errors.access';
    end if;
    insert into public.provider_inspection_presence(provider_id,online,latitude,longitude,consented_at,observed_at)
      values(actor,(p_input ->> 'online')::boolean,
        case when p_input -> 'online' = 'true'::jsonb then (p_input ->> 'latitude')::numeric end,
        case when p_input -> 'online' = 'true'::jsonb then (p_input ->> 'longitude')::numeric end,
        case when p_input -> 'online' = 'true'::jsonb then checked_at end,checked_at)
      on conflict(provider_id) do update set online = excluded.online,latitude = excluded.latitude,longitude = excluded.longitude,
        consented_at = excluded.consented_at,observed_at = excluded.observed_at;
    return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,null);
  end if;
  perform salahly_private.reconcile_inspection_requests(request_ids,profile_ids);
  if p_kind = 'reconcile' then return salahly_private.finish_inspection_command(null,p_kind,resource,payload,null); end if;
  select * into request from public.inspection_requests where id = p_request_id;
  select * into offer from public.inspection_offers where id = p_offer_id;
  select * into visit from public.inspection_visits where request_id = p_request_id;
  checked_at := pg_catalog.clock_timestamp();
  if p_kind = 'submit' then
    perform salahly_private.assert_inspection_runtime();
    if not salahly_private.request_customer_is_self(actor) then raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
    if exists(select 1 from public.inspection_requests where customer_id = actor and status in ('searching','awaiting_fee','needs_retry')) then
      raise exception using message = 'dispatch.errors.active_search'; end if;
    select * into appliance from public.customer_appliances where id = (normalized ->> 'appliance_id')::uuid and customer_id = actor;
    if appliance.id is null or appliance.archived_at is not null then raise exception using message = 'dispatch.errors.not_found'; end if;
    if not exists(select 1 from public.maintenance_appliance_types t join public.service_categories c on c.slug = t.category_slug
      where t.appliance_type = appliance.appliance_type and t.is_active and c.is_active and c.id = category) then
      raise exception using message = 'dispatch.errors.ineligible'; end if;
    select c.* into config from public.inspection_dispatch_config c join public.inspection_dispatch_settings s on s.config_revision = c.revision where s.singleton;
    insert into public.inspection_requests(id,customer_id,appliance_id,appliance_type,category_id,input_revision,input_fingerprint,
      summary,description,city,address,latitude,longitude,location_consent,disclosure_consent,status,config_revision,wave,created_at,updated_at)
      values(p_request_id,actor,appliance.id,appliance.appliance_type,category,1,salahly_private.inspection_fingerprint(p_input),
        normalized ->> 'summary',normalized ->> 'description',normalized ->> 'city',normalized ->> 'address',
        (normalized ->> 'latitude')::numeric,(normalized ->> 'longitude')::numeric,true,true,'searching',config.revision,0,checked_at,checked_at);
    perform salahly_private.inspection_emit(p_request_id,'submitted');
    perform salahly_private.send_inspection_wave(p_request_id);
  elsif p_kind = 'advance' then
    -- An expired reservation is surfaced first. A SECOND explicit action is
    -- required to find another; polling/late approvals never silently continue.
    if prior_status = 'awaiting_fee' and request.status = 'needs_retry' then
      return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,p_request_id,p_offer_id);
    end if;
    if request.status in ('searching','needs_retry') then
      perform salahly_private.assert_inspection_runtime();
      if not salahly_private.request_customer_is_self(actor) then raise exception using message = 'dispatch.errors.ineligible'; end if;
      perform salahly_private.send_inspection_wave(p_request_id);
    end if;
  elsif p_kind = 'respond' then
    if pg_catalog.jsonb_typeof(p_input -> 'accept') is distinct from 'boolean' then raise exception using message = 'dispatch.errors.invalid'; end if;
    if offer.status in ('expired','lost','declined','accepted') or request.status in ('confirmed','cancelled','no_match') then
      return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,p_request_id,p_offer_id);
    end if;
    if p_input -> 'accept' = 'false'::jsonb then
      update public.inspection_offers set status = 'declined',updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = offer.id;
      perform salahly_private.inspection_emit(p_request_id,'declined',offer.id);
      if offer.status = 'reserved' then
        perform salahly_private.release_work_capacity(offer.provider_id,'inspection_offer',offer.id,offer.claim_token);
        update public.inspection_requests set status = 'needs_retry',candidate_offer_id = null,
          updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = p_request_id;
        perform salahly_private.inspection_emit(p_request_id,'needs_retry',offer.id);
      end if;
    elsif offer.status = 'pending' and request.status = 'searching' then
      perform salahly_private.assert_inspection_runtime();
      checked_at := pg_catalog.clock_timestamp();
      if offer.expires_at <= checked_at then
        perform salahly_private.reconcile_inspection_requests(request_ids,profile_ids);
        return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,p_request_id,p_offer_id);
      end if;
      if not salahly_private.inspection_offer_eligible(offer.id,checked_at) then raise exception using message = 'dispatch.errors.ineligible'; end if;
      select * into config from public.inspection_dispatch_config where revision = request.config_revision;
      token := pg_catalog.gen_random_uuid();
      lease := checked_at + config.fee_lease_seconds * interval '1 second';
      if not salahly_private.acquire_work_capacity(actor,'inspection_offer',offer.id,token,lease) then raise exception using message = 'dispatch.errors.busy'; end if;
      update public.inspection_offers set status = 'reserved',claim_token = token,reservation_until = lease,
        updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = offer.id;
      update public.inspection_requests set status = 'awaiting_fee',candidate_offer_id = offer.id,
        updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = p_request_id;
      perform salahly_private.inspection_emit(p_request_id,'reserved',offer.id);
      for closing in update public.inspection_offers set status = 'lost',updated_at = greatest(checked_at,updated_at + interval '1 microsecond')
        where request_id = p_request_id and status = 'pending' returning id loop
        perform salahly_private.inspection_emit(p_request_id,'lost',closing.id);
      end loop;
    end if;
  elsif p_kind in ('approve','decline') then
    if offer.status = 'expired' or (prior_status = 'awaiting_fee' and request.status = 'needs_retry') then
      return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,p_request_id,p_offer_id);
    end if;
    if p_kind = 'decline' and offer.status = 'declined' then
      return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,p_request_id,p_offer_id);
    end if;
    if request.status <> 'awaiting_fee' or request.candidate_offer_id <> offer.id or offer.status <> 'reserved' then
      raise exception using message = 'dispatch.errors.status'; end if;
    if p_kind = 'decline' then
      update public.inspection_offers set status = 'declined',updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = offer.id;
      perform salahly_private.release_work_capacity(offer.provider_id,'inspection_offer',offer.id,offer.claim_token);
      update public.inspection_requests set status = 'needs_retry',candidate_offer_id = null,
        updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = p_request_id;
      perform salahly_private.inspection_emit(p_request_id,'declined',offer.id);
      perform salahly_private.inspection_emit(p_request_id,'needs_retry',offer.id);
    else
      perform salahly_private.assert_inspection_runtime();
      if not salahly_private.request_customer_is_self(actor) then raise exception using message = 'dispatch.errors.ineligible'; end if;
      -- All waits are over. Validate the CURRENT clock and exact immutable fee
      -- head/consent/eligibility/token, not the stale pre-lock offer snapshot.
      checked_at := pg_catalog.clock_timestamp();
      if not salahly_private.inspection_offer_eligible(offer.id,checked_at) or offer.reservation_until <= checked_at then
        perform salahly_private.reconcile_inspection_requests(request_ids,profile_ids);
        return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,p_request_id,p_offer_id);
      end if;
      if exists(select 1 from public.service_jobs where provider_id = offer.provider_id and status in ('selected','on_the_way','in_progress')) then
        raise exception using message = 'dispatch.errors.busy'; end if;
      new_visit := pg_catalog.gen_random_uuid();
      update public.provider_work_capacity set source_kind = 'inspection_visit',source_id = new_visit,lease_until = null,updated_at = checked_at
        where provider_id = offer.provider_id and source_kind = 'inspection_offer' and source_id = offer.id
          and claim_token = offer.claim_token and lease_until = offer.reservation_until and lease_until > checked_at;
      if not found then raise exception using message = 'dispatch.errors.conflict'; end if;
      insert into public.inspection_visits(id,request_id,offer_id,customer_id,provider_id,provider_name,rate_version_id,revision,fee_minor,currency,
        inclusions,exclusions,is_sample,claim_token,status,created_at,updated_at)
        values(new_visit,p_request_id,offer.id,actor,offer.provider_id,offer.provider_name,offer.rate_version_id,offer.revision,offer.fee_minor,
          offer.currency,offer.inclusions,offer.exclusions,offer.is_sample,offer.claim_token,'confirmed',checked_at,checked_at);
      update public.inspection_offers set status = 'accepted',updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = offer.id;
      update public.inspection_requests set status = 'confirmed',updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = p_request_id;
      perform salahly_private.inspection_emit(p_request_id,'confirmed',offer.id,new_visit);
    end if;
  elsif p_kind = 'cancel' and request.status <> 'cancelled' then
    if visit.id is not null then
      update public.inspection_visits set status = 'cancelled',cancelled_at = greatest(checked_at,updated_at + interval '1 microsecond'),
        updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = visit.id;
      perform salahly_private.release_work_capacity(visit.provider_id,'inspection_visit',visit.id,visit.claim_token);
      update public.provider_inspection_presence set online = false,latitude = null,longitude = null,consented_at = null where provider_id = visit.provider_id;
    end if;
    for closing in select * from public.inspection_offers where request_id = p_request_id and status in ('pending','reserved') order by id loop
      if closing.status = 'reserved' then perform salahly_private.release_work_capacity(closing.provider_id,'inspection_offer',closing.id,closing.claim_token); end if;
      update public.inspection_offers set status = 'lost',updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = closing.id;
      perform salahly_private.inspection_emit(p_request_id,'lost',closing.id);
    end loop;
    update public.inspection_requests set status = 'cancelled',cancelled_at = greatest(checked_at,updated_at + interval '1 microsecond'),
      updated_at = greatest(checked_at,updated_at + interval '1 microsecond') where id = p_request_id;
    perform salahly_private.inspection_emit(p_request_id,'cancelled',null,visit.id);
  end if;
  return salahly_private.finish_inspection_command(p_operation_id,p_kind,resource,payload,p_request_id,p_offer_id);
exception when others then perform salahly_private.inspection_raise(sqlstate,sqlerrm);
end;
$function$;

create or replace function public.get_inspection_dispatch_state()
returns jsonb language sql volatile security definer set search_path = ''
as $function$ select salahly_private.inspection_dispatch_command('reconcile',null,null,null,null); $function$;
create or replace function public.set_inspection_availability(p_online boolean,p_latitude numeric,p_longitude numeric,p_consent boolean,p_operation_id uuid)
returns jsonb language sql volatile security definer set search_path = ''
as $function$ select salahly_private.inspection_dispatch_command('availability',null,null,
  pg_catalog.jsonb_build_object('online',p_online,'latitude',p_latitude,'longitude',p_longitude,'consent',p_consent),p_operation_id); $function$;
create or replace function public.submit_inspection_request(p_request_id uuid,p_input jsonb,p_operation_id uuid)
returns jsonb language sql volatile security definer set search_path = ''
as $function$ select salahly_private.inspection_dispatch_command('submit',p_request_id,null,p_input,p_operation_id); $function$;
create or replace function public.advance_inspection_dispatch(p_request_id uuid,p_operation_id uuid)
returns jsonb language sql volatile security definer set search_path = ''
as $function$ select salahly_private.inspection_dispatch_command('advance',p_request_id,null,null,p_operation_id); $function$;
create or replace function public.respond_inspection_offer(p_offer_id uuid,p_accept boolean,p_operation_id uuid)
returns jsonb language sql volatile security definer set search_path = ''
as $function$ select salahly_private.inspection_dispatch_command('respond',null,p_offer_id,pg_catalog.jsonb_build_object('accept',p_accept),p_operation_id); $function$;
create or replace function public.approve_inspection_fee(p_request_id uuid,p_offer_id uuid,p_operation_id uuid)
returns jsonb language sql volatile security definer set search_path = ''
as $function$ select salahly_private.inspection_dispatch_command('approve',p_request_id,p_offer_id,null,p_operation_id); $function$;
create or replace function public.decline_inspection_fee(p_request_id uuid,p_offer_id uuid,p_operation_id uuid)
returns jsonb language sql volatile security definer set search_path = ''
as $function$ select salahly_private.inspection_dispatch_command('decline',p_request_id,p_offer_id,null,p_operation_id); $function$;
create or replace function public.cancel_inspection_request(p_request_id uuid,p_operation_id uuid)
returns jsonb language sql volatile security definer set search_path = ''
as $function$ select salahly_private.inspection_dispatch_command('cancel',p_request_id,null,null,p_operation_id); $function$;

-- M7 keeps its original row shapes, terms, history triggers, and RPC signatures.
-- Every writer uses the SAME sorted profile -> request -> category -> capacity
-- order. Quote drafting/withdrawal is not a work commitment and remains available
-- to a busy provider. An immutable participant may finish/retry a legacy job.
create or replace function salahly_private.begin_marketplace_work(p_kind text,p_request uuid,p_provider uuid,p_target uuid)
returns public.service_requests language plpgsql security definer set search_path = ''
as $function$
declare
  request public.service_requests%rowtype;
  profiles uuid[];
begin
  select * into request from public.service_requests where id = p_request;
  if not found then raise exception using message = 'marketplace.errors.not_found'; end if;
  select pg_catalog.array_agg(distinct id order by id) into profiles
    from pg_catalog.unnest(array[auth.uid(),request.customer_id,p_provider]) id where id is not null;
  perform salahly_private.begin_work_command(p_kind,p_target,array[p_request],profiles,
    case when p_kind in ('m7_accept','m7_transition') then array[p_provider] else '{}'::uuid[] end,array[request.category_id]);
  select * into request from public.service_requests where id = p_request;
  return request;
end;
$function$;

create or replace function public.publish_request_listing(p_request_id uuid,p_summary text,p_city text,p_consent boolean)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  request public.service_requests%rowtype;
  listing public.request_marketplace_listings%rowtype;
  summary text := salahly_private.maintenance_trim(p_summary);
  city text := salahly_private.maintenance_trim(p_city);
  published timestamptz;
begin
  if auth.uid() is null or not exists(select 1 from public.profiles where id = auth.uid()) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  if not salahly_private.request_customer_is_self(auth.uid()) and not exists(
    select 1 from public.request_marketplace_listings l join public.service_requests r on r.id = l.request_id
      where r.id = p_request_id and r.customer_id = auth.uid()) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  if p_consent is distinct from true then raise exception using message = 'marketplace.errors.consent'; end if;
  if not exists(select 1 from public.service_requests where id = p_request_id and customer_id = auth.uid()) then
    raise exception using message = 'marketplace.errors.not_found'; end if;
  request := salahly_private.begin_marketplace_work('m7_publish',p_request_id,null,p_request_id);
  select * into listing from public.request_marketplace_listings where request_id = p_request_id;
  if found then
    if (listing.summary,listing.city) is distinct from (summary,city) then raise exception using message = 'marketplace.errors.conflict'; end if;
  else
    if not salahly_private.request_customer_is_self(auth.uid()) then raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
    if request.status <> 'open' then raise exception using message = 'marketplace.errors.status'; end if;
    if summary is null or pg_catalog.char_length(summary) not between 10 and 1000 then raise exception using message = 'marketplace.errors.summary'; end if;
    if city is null or pg_catalog.char_length(city) not between 2 and 100 then raise exception using message = 'marketplace.errors.city'; end if;
    published := greatest(pg_catalog.clock_timestamp(),request.created_at);
    insert into public.request_marketplace_listings values(p_request_id,summary,city,published,published);
  end if;
  perform salahly_private.end_work_command();
  return salahly_private.marketplace_listing_snapshot(p_request_id);
end;
$function$;

create or replace function public.save_provider_quote(
  p_request_id uuid,p_amount_minor integer,p_currency text,p_duration_minutes integer,p_notes text,p_expected_revision integer
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  request public.service_requests%rowtype;
  quote public.provider_quotes%rowtype;
  listing_city text;
  normalized_notes text := salahly_private.maintenance_trim(p_notes);
  provider_name text;
  saved timestamptz;
begin
  if auth.uid() is null or (not salahly_private.provider_is_self(auth.uid()) and not exists(
    select 1 from public.provider_quotes where request_id = p_request_id and provider_id = auth.uid())) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  if p_expected_revision is null or p_expected_revision < 0 then raise exception using message = 'marketplace.errors.invalid'; end if;
  request := salahly_private.begin_marketplace_work('m7_save',p_request_id,auth.uid(),p_request_id);
  select city into listing_city from public.request_marketplace_listings where request_id = p_request_id;
  if not found then raise exception using message = 'marketplace.errors.unpublished'; end if;
  select * into quote from public.provider_quotes where request_id = p_request_id and provider_id = auth.uid() for update;
  if found then
    if quote.revision::bigint = p_expected_revision::bigint + 1
      and (quote.amount_minor,quote.currency,quote.duration_minutes,quote.notes)
        is not distinct from (p_amount_minor,p_currency,p_duration_minutes,normalized_notes) then
      perform salahly_private.end_work_command();
      return salahly_private.provider_quote_snapshot(quote.id);
    end if;
    if quote.revision <> p_expected_revision then raise exception using message = 'marketplace.errors.conflict'; end if;
    if quote.status not in ('pending','withdrawn') then raise exception using message = 'marketplace.errors.status'; end if;
  elsif p_expected_revision <> 0 then raise exception using message = 'marketplace.errors.conflict'; end if;
  if not salahly_private.provider_is_self(auth.uid()) then raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  if request.status <> 'open' then raise exception using message = 'marketplace.errors.status'; end if;
  if p_amount_minor is null or p_amount_minor not between 1 and 100000000 then raise exception using message = 'marketplace.errors.amount'; end if;
  if p_currency is distinct from 'EGP' then raise exception using message = 'marketplace.errors.currency'; end if;
  if p_duration_minutes is null or p_duration_minutes not between 1 and 43200 then raise exception using message = 'marketplace.errors.duration'; end if;
  if normalized_notes is null or pg_catalog.char_length(normalized_notes) > 1000 then raise exception using message = 'marketplace.errors.notes'; end if;
  if request.customer_id = auth.uid() or not salahly_private.marketplace_provider_eligible(auth.uid(),request.category_id,listing_city) then
    raise exception using message = 'marketplace.errors.ineligible'; end if;
  if quote.id is null then
    select salahly_private.maintenance_trim(full_name) into provider_name from public.profiles where id = auth.uid();
    if provider_name is null or pg_catalog.char_length(provider_name) not between 2 and 80 then raise exception using message = 'marketplace.errors.invalid'; end if;
    saved := pg_catalog.clock_timestamp();
    insert into public.provider_quotes(request_id,provider_id,provider_name,amount_minor,currency,duration_minutes,notes,created_at,updated_at)
      values(p_request_id,auth.uid(),provider_name,p_amount_minor,p_currency,p_duration_minutes,normalized_notes,saved,saved) returning * into quote;
  else
    if quote.revision = 2147483647 then raise exception using message = 'marketplace.errors.conflict'; end if;
    update public.provider_quotes set amount_minor = p_amount_minor,currency = p_currency,duration_minutes = p_duration_minutes,
      notes = normalized_notes,revision = revision + 1,status = 'pending',updated_at = greatest(pg_catalog.clock_timestamp(),updated_at + interval '1 microsecond')
      where id = quote.id returning * into quote;
  end if;
  perform salahly_private.end_work_command();
  return salahly_private.provider_quote_snapshot(quote.id);
end;
$function$;

create or replace function public.withdraw_provider_quote(p_quote_id uuid,p_expected_revision integer)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  request public.service_requests%rowtype;
  quote public.provider_quotes%rowtype;
begin
  if auth.uid() is null or (not salahly_private.provider_is_self(auth.uid()) and not exists(
    select 1 from public.provider_quotes where id = p_quote_id and provider_id = auth.uid())) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  if p_expected_revision is null or p_expected_revision < 1 then raise exception using message = 'marketplace.errors.invalid'; end if;
  select * into quote from public.provider_quotes where id = p_quote_id and provider_id = auth.uid();
  if not found then raise exception using message = 'marketplace.errors.not_found'; end if;
  request := salahly_private.begin_marketplace_work('m7_withdraw',quote.request_id,quote.provider_id,p_quote_id);
  select * into quote from public.provider_quotes where id = p_quote_id for update;
  if quote.revision <> p_expected_revision then raise exception using message = 'marketplace.errors.conflict'; end if;
  if quote.status <> 'withdrawn' then
    if quote.status <> 'pending' or request.status <> 'open' then raise exception using message = 'marketplace.errors.status'; end if;
    update public.provider_quotes set status = 'withdrawn',updated_at = greatest(pg_catalog.clock_timestamp(),updated_at + interval '1 microsecond') where id = quote.id;
  end if;
  perform salahly_private.end_work_command();
  return salahly_private.provider_quote_snapshot(quote.id);
end;
$function$;

create or replace function public.accept_provider_quote(p_quote_id uuid,p_expected_revision integer,p_consent boolean)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  request public.service_requests%rowtype;
  quote public.provider_quotes%rowtype;
  job public.service_jobs%rowtype;
  selected timestamptz;
  new_job uuid := pg_catalog.gen_random_uuid();
  token uuid := pg_catalog.gen_random_uuid();
begin
  if auth.uid() is null or (not salahly_private.request_customer_is_self(auth.uid()) and not exists(
    select 1 from public.service_jobs where quote_id = p_quote_id and customer_id = auth.uid())) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  if p_consent is distinct from true then raise exception using message = 'marketplace.errors.consent'; end if;
  if p_expected_revision is null or p_expected_revision < 1 then raise exception using message = 'marketplace.errors.invalid'; end if;
  select q.* into quote from public.provider_quotes q join public.service_requests r on r.id = q.request_id
    where q.id = p_quote_id and r.customer_id = auth.uid();
  if not found then raise exception using message = 'marketplace.errors.not_found'; end if;
  request := salahly_private.begin_marketplace_work('m7_accept',quote.request_id,quote.provider_id,p_quote_id);
  select * into quote from public.provider_quotes where id = p_quote_id;
  if quote.revision <> p_expected_revision then raise exception using message = 'marketplace.errors.conflict'; end if;
  select * into job from public.service_jobs where request_id = request.id;
  if found then
    if job.quote_id = quote.id and job.quote_revision = p_expected_revision then
      perform salahly_private.end_work_command();
      return salahly_private.service_job_snapshot(job.id);
    end if;
    raise exception using message = 'marketplace.errors.status';
  end if;
  if not salahly_private.request_customer_is_self(auth.uid()) then raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  if request.status <> 'open' or quote.status <> 'pending' then raise exception using message = 'marketplace.errors.status'; end if;
  perform salahly_private.assert_inspection_runtime(false);
  if not salahly_private.marketplace_provider_eligible(quote.provider_id,request.category_id,
    (select city from public.request_marketplace_listings where request_id = request.id)) then raise exception using message = 'marketplace.errors.ineligible'; end if;
  if not salahly_private.acquire_work_capacity(quote.provider_id,'service_job',new_job,token) then raise exception using message = 'marketplace.errors.busy'; end if;
  perform id from public.provider_quotes where request_id = request.id order by id for update;
  selected := greatest(pg_catalog.clock_timestamp(),quote.updated_at);
  insert into public.service_jobs(id,request_id,quote_id,customer_id,provider_id,provider_name,amount_minor,currency,
    duration_minutes,notes,quote_revision,disclosure_consented_at,created_at,updated_at)
    values(new_job,request.id,quote.id,request.customer_id,quote.provider_id,quote.provider_name,quote.amount_minor,
      quote.currency,quote.duration_minutes,quote.notes,quote.revision,selected,selected,selected) returning * into job;
  perform salahly_private.end_work_command();
  return salahly_private.service_job_snapshot(job.id);
end;
$function$;

create or replace function public.cancel_service_request(p_request_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare request public.service_requests%rowtype;
begin
  if auth.uid() is null or (not salahly_private.request_customer_is_self(auth.uid()) and not exists(
    select 1 from public.service_requests where id = p_request_id and customer_id = auth.uid())) then
    raise exception using errcode = '42501', message = 'requests.errors.access'; end if;
  if not exists(select 1 from public.service_requests where id = p_request_id and customer_id = auth.uid()) then
    raise exception using message = 'requests.errors.not_found'; end if;
  request := salahly_private.begin_marketplace_work('m7_cancel',p_request_id,null,p_request_id);
  if request.status = 'open' then
    update public.service_requests set status = 'cancelled',cancelled_at = greatest(pg_catalog.clock_timestamp(),created_at) where id = p_request_id;
  elsif request.status <> 'cancelled' then raise exception using message = 'requests.errors.status'; end if;
  perform salahly_private.end_work_command();
  return salahly_private.service_request_snapshot(p_request_id);
end;
$function$;

create or replace function public.transition_service_job(p_job_id uuid,p_expected_status text,p_status text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  job public.service_jobs%rowtype;
  binding public.service_job_capacity_bindings%rowtype;
begin
  if auth.uid() is null or not exists(select 1 from public.profiles where id = auth.uid()) then
    raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  select * into job from public.service_jobs where id = p_job_id and auth.uid() in (customer_id,provider_id);
  if not found then raise exception using message = 'marketplace.errors.not_found'; end if;
  if p_expected_status is null or p_status is null
    or p_expected_status not in ('selected','on_the_way','in_progress','awaiting_confirmation','completed','cancelled')
    or p_status not in ('selected','on_the_way','in_progress','awaiting_confirmation','completed','cancelled') then
    raise exception using message = 'marketplace.errors.status'; end if;
  perform salahly_private.begin_marketplace_work('m7_transition',job.request_id,job.provider_id,p_job_id);
  select * into job from public.service_jobs where id = p_job_id for update;
  if exists(select 1 from public.job_status_history where job_id = job.id and actor_id = auth.uid()
    and from_status = p_expected_status and status = p_status) then
    perform salahly_private.end_work_command();
    return salahly_private.service_job_snapshot(job.id);
  end if;
  if job.status <> p_expected_status then raise exception using message = 'marketplace.errors.conflict'; end if;
  update public.service_jobs set status = p_status,updated_at = greatest(pg_catalog.clock_timestamp(),updated_at + interval '1 microsecond') where id = job.id;
  if job.status in ('selected','on_the_way','in_progress') and p_status in ('awaiting_confirmation','cancelled') then
    select * into binding from public.service_job_capacity_bindings where job_id = job.id;
    if not binding.is_legacy then
      perform salahly_private.release_work_capacity(job.provider_id,'service_job',job.id,binding.claim_token);
    end if;
  end if;
  -- In particular, awaiting_confirmation -> completed NEVER releases capacity.
  perform salahly_private.end_work_command();
  return salahly_private.service_job_snapshot(job.id);
end;
$function$;

create or replace function salahly_private.guard_marketplace_work_command()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  command public.work_write_commands%rowtype;
  customer uuid;
  binding public.service_job_capacity_bindings%rowtype;
begin
  if tg_op in ('DELETE','TRUNCATE') then raise exception using message = 'marketplace.errors.status'; end if;
  select * into command from public.work_write_commands where backend_pid = pg_catalog.pg_backend_pid()
    and transaction_id = pg_catalog.txid_current() and actor_id = auth.uid()
    and token::text = pg_catalog.current_setting('salahly.work_write_token',true);
  if command.backend_pid is null then raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  if tg_table_name = 'request_marketplace_listings' then
    if command.kind <> 'm7_publish' or command.target_id <> new.request_id then raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  elsif tg_table_name = 'service_requests' then
    if not new.id = any(command.request_ids) or not (
      (command.kind = 'm7_cancel' and new.customer_id = command.actor_id and new.status = 'cancelled')
      or (command.kind = 'm7_accept' and new.status = 'assigned' and pg_catalog.pg_trigger_depth() > 1)) then
      raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  elsif tg_table_name = 'provider_quotes' then
    if not new.request_id = any(command.request_ids) or not (
      (command.kind = 'm7_save' and command.actor_id = new.provider_id and new.status = 'pending')
      or (command.kind = 'm7_withdraw' and command.actor_id = new.provider_id and command.target_id = new.id and new.status = 'withdrawn')
      or (command.kind = 'm7_accept' and pg_catalog.pg_trigger_depth() > 1 and new.status in ('accepted','not_selected'))
      or (command.kind = 'm7_cancel' and pg_catalog.pg_trigger_depth() > 1 and new.status = 'cancelled')) then
      raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
    if command.kind in ('m7_save','m7_withdraw') then
      select customer_id into customer from public.service_requests where id = new.request_id;
      if not array[customer,new.provider_id] <@ command.profile_ids then raise exception using message = 'marketplace.errors.conflict'; end if;
    end if;
  elsif tg_table_name = 'service_jobs' then
    if not new.request_id = any(command.request_ids) or not array[new.customer_id,new.provider_id] <@ command.profile_ids then
      raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
    if tg_op = 'INSERT' then
      if command.kind <> 'm7_accept' or command.target_id <> new.quote_id or not exists(
        select 1 from public.provider_work_capacity where provider_id = new.provider_id and source_kind = 'service_job'
          and source_id = new.id and claim_token is not null and lease_until is null) then
        raise exception using message = 'marketplace.errors.busy'; end if;
    else
      if command.kind <> 'm7_transition' or command.target_id <> new.id then raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
      select * into binding from public.service_job_capacity_bindings where job_id = old.id;
      if binding.job_id is null then raise exception using message = 'marketplace.errors.conflict'; end if;
      if not binding.is_legacy and old.status in ('selected','on_the_way','in_progress') and not exists(
        select 1 from public.provider_work_capacity where provider_id = binding.provider_id and source_kind = 'service_job'
          and source_id = old.id and claim_token = binding.claim_token) then raise exception using message = 'marketplace.errors.busy'; end if;
    end if;
  elsif tg_table_name = 'job_status_history' then
    if command.kind not in ('m7_accept','m7_transition') or pg_catalog.pg_trigger_depth() <= 1 or not exists(
      select 1 from public.service_jobs where id = new.job_id and request_id = any(command.request_ids)) then
      raise exception using errcode = '42501', message = 'marketplace.errors.access'; end if;
  end if;
  return new;
end;
$function$;

create or replace function salahly_private.finish_work_job_binding()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  insert into public.service_job_capacity_bindings(job_id,provider_id,claim_token,is_legacy,created_at)
    select new.id,new.provider_id,claim_token,false,new.created_at from public.provider_work_capacity
      where provider_id = new.provider_id and source_kind = 'service_job' and source_id = new.id;
  if not found then raise exception using message = 'marketplace.errors.busy'; end if;
  return new;
end;
$function$;

create or replace function salahly_private.inspection_raise(p_state text,p_message text)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if p_message = any(array['dispatch.errors.access','dispatch.errors.not_found','dispatch.errors.invalid','dispatch.errors.conflict',
    'dispatch.errors.ineligible','dispatch.errors.location','dispatch.errors.consent','dispatch.errors.status','dispatch.errors.busy',
    'dispatch.errors.active_search','dispatch.errors.unavailable']) then
    raise exception using errcode = case when p_message = 'dispatch.errors.access' then '42501' else 'P0001' end,message = p_message;
  end if;
  raise exception using errcode = 'P0001',message = case when p_state in ('23505','40001','40P01')
    then 'dispatch.errors.conflict' else 'dispatch.errors.invalid' end;
end;
$function$;

create or replace function salahly_private.configure_inspection_dispatch(
  p_expected_revision integer,p_enabled boolean,p_wave_size integer default 3,p_offer_seconds integer default 30,
  p_max_waves integer default 3,p_fee_lease_seconds integer default 90,p_presence_stale_seconds integer default 60
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  settings public.inspection_dispatch_settings%rowtype;
  config public.inspection_dispatch_config%rowtype;
begin
  if coalesce(pg_catalog.current_setting('role',true),'none') not in ('none','postgres') then
    raise exception using errcode = '42501', message = 'dispatch.errors.access'; end if;
  select * into settings from public.inspection_dispatch_settings where singleton for update;
  select * into config from public.inspection_dispatch_config where revision = settings.config_revision;
  if p_expected_revision is null or p_enabled is null or p_wave_size is null or p_wave_size not between 1 and 10
    or p_offer_seconds is null or p_offer_seconds not between 1 and 300 or p_max_waves is null or p_max_waves not between 1 and 10
    or p_fee_lease_seconds is null or p_fee_lease_seconds not between 1 and 600
    or p_presence_stale_seconds is null or p_presence_stale_seconds not between 1 and 300 then
    raise exception using message = 'dispatch.errors.invalid'; end if;
  -- The Phase2 client contract supports this one policy. Numeric changes need a
  -- future versioned client/schema rollout, not a silently incompatible setting.
  if (p_wave_size,p_offer_seconds,p_max_waves,p_fee_lease_seconds,p_presence_stale_seconds)
    is distinct from (3,30,3,90,60) then raise exception using message = 'dispatch.errors.invalid'; end if;
  if config.revision::bigint = p_expected_revision::bigint + 1 and (settings.enabled,config.wave_size,config.offer_seconds,
    config.max_waves,config.fee_lease_seconds,config.presence_stale_seconds)
    is not distinct from (p_enabled,p_wave_size,p_offer_seconds,p_max_waves,p_fee_lease_seconds,p_presence_stale_seconds) then
    return pg_catalog.to_jsonb(config) || pg_catalog.jsonb_build_object('enabled',settings.enabled);
  end if;
  if config.revision <> p_expected_revision or config.revision = 2147483647 then raise exception using message = 'dispatch.errors.conflict'; end if;
  insert into public.inspection_dispatch_config values(config.revision+1,p_wave_size,p_offer_seconds,p_max_waves,p_fee_lease_seconds,
    p_presence_stale_seconds,config.distance_weight,config.rating_weight,config.availability_weight,config.experience_weight,
    config.distance_scale_km,config.experience_cap_years,pg_catalog.clock_timestamp()) returning * into config;
  update public.inspection_dispatch_settings set config_revision = config.revision,enabled = p_enabled where singleton;
  return pg_catalog.to_jsonb(config) || pg_catalog.jsonb_build_object('enabled',p_enabled);
end;
$function$;

create or replace function salahly_private.inspection_table_contract(p_name text)
returns text language sql stable security definer set search_path = ''
as $function$
  select pg_catalog.md5(pg_catalog.jsonb_build_object(
    'columns',(select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(a.attname,pg_catalog.format_type(a.atttypid,a.atttypmod),
      a.attnotnull,a.attidentity,a.attgenerated,pg_catalog.pg_get_expr(d.adbin,d.adrelid)) order by a.attnum)
      from pg_catalog.pg_attribute a left join pg_catalog.pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
      where a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped),
    'constraints',(select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(conname,pg_catalog.pg_get_constraintdef(oid),convalidated,condeferrable)
      order by conname) from pg_catalog.pg_constraint where conrelid = c.oid and contype <> 'n'),
    'indexes',(select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(pg_catalog.pg_get_indexdef(indexrelid),indisvalid,indisready)
      order by pg_catalog.pg_get_indexdef(indexrelid)) from pg_catalog.pg_index where indrelid = c.oid),
    'triggers',(select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(pg_catalog.pg_get_triggerdef(oid),tgenabled) order by tgname)
      from pg_catalog.pg_trigger where tgrelid = c.oid and not tgisinternal),
    'policies',(select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(polname,polcmd,polpermissive,polroles,
      pg_catalog.pg_get_expr(polqual,polrelid),pg_catalog.pg_get_expr(polwithcheck,polrelid)) order by polname)
      from pg_catalog.pg_policy where polrelid = c.oid))::text)
    from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relname = p_name and c.relkind = 'r';
$function$;

create or replace function salahly_private.validate_inspection_integrity()
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  relation_name text;
begin
  foreach relation_name in array array['inspection_dispatch_config','inspection_dispatch_settings','provider_inspection_presence','inspection_requests',
    'inspection_offers','inspection_visits','provider_work_capacity','service_job_capacity_bindings','inspection_events',
    'inspection_operations','work_write_commands','inspection_schema_contracts'] loop
    if not exists(select 1 from public.inspection_schema_contracts c where c.kind = 'table' and c.name = relation_name
      and c.fingerprint = salahly_private.inspection_table_contract(relation_name)) then raise exception using message = 'dispatch.errors.unavailable'; end if;
  end loop;
  if (select count(*) from public.inspection_schema_contracts where kind = 'table') <> 12
    or (select count(*) from public.inspection_dispatch_settings) <> 1 or exists(select 1 from public.work_write_commands) then
    raise exception using message = 'dispatch.errors.unavailable'; end if;
  if exists(select 1 from public.service_jobs j left join public.service_job_capacity_bindings b on b.job_id = j.id
      where b.job_id is null or (b.provider_id,b.created_at) is distinct from (j.provider_id,j.created_at)
        or (not b.is_legacy and j.status in ('selected','on_the_way','in_progress') and not exists(
          select 1 from public.provider_work_capacity c where c.provider_id = j.provider_id and c.source_kind = 'service_job'
            and c.source_id = j.id and c.claim_token = b.claim_token)))
    or exists(select 1 from public.provider_work_capacity c where
      (c.source_kind = 'service_job' and not exists(select 1 from public.service_jobs j join public.service_job_capacity_bindings b on b.job_id = j.id
        where j.id = c.source_id and j.provider_id = c.provider_id and j.status in ('selected','on_the_way','in_progress') and b.claim_token = c.claim_token))
      or (c.source_kind = 'inspection_visit' and not exists(select 1 from public.inspection_visits v where v.id = c.source_id
        and v.provider_id = c.provider_id and v.claim_token = c.claim_token and v.status = 'confirmed'))
      or (c.source_kind = 'inspection_offer' and not exists(select 1 from public.inspection_offers o where o.id = c.source_id
        and o.provider_id = c.provider_id and o.claim_token = c.claim_token and o.reservation_until = c.lease_until and o.status = 'reserved')))
    or exists(select 1 from public.inspection_requests r join public.inspection_dispatch_config cfg on cfg.revision = r.config_revision
      where r.wave > cfg.max_waves or (r.candidate_offer_id is not null and not exists(
        select 1 from public.inspection_offers o where o.id = r.candidate_offer_id and o.request_id = r.id))
      or (r.status = 'awaiting_fee' and not exists(select 1 from public.inspection_offers o where o.id = r.candidate_offer_id and o.status = 'reserved'))
      or (r.status = 'confirmed' and not exists(select 1 from public.inspection_visits v where v.request_id = r.id and v.status = 'confirmed'))
      or (r.status in ('needs_retry','no_match','cancelled') and exists(select 1 from public.inspection_offers o where o.request_id = r.id and o.status in ('pending','reserved'))))
    or exists(select 1 from public.inspection_offers o join public.provider_rate_versions v on v.id = o.rate_version_id
      join public.inspection_requests r on r.id = o.request_id where (o.provider_id,o.revision,o.fee_minor,o.currency,o.inclusions,o.exclusions)
        is distinct from (v.provider_id,v.revision,v.inspection_fee_minor,v.currency,v.inclusions,v.exclusions)
      or o.wave > r.wave or (o.status = 'accepted' and not exists(select 1 from public.inspection_visits where offer_id = o.id))
      or (o.status = 'reserved' and o.reservation_until > pg_catalog.clock_timestamp() and not exists(
        select 1 from public.provider_work_capacity c where c.provider_id = o.provider_id and c.source_kind = 'inspection_offer'
          and c.source_id = o.id and c.claim_token = o.claim_token and c.lease_until = o.reservation_until)))
    or exists(select 1 from public.inspection_visits v join public.inspection_offers o on o.id = v.offer_id
      join public.inspection_requests r on r.id = v.request_id where o.status <> 'accepted'
      or (v.provider_name,v.rate_version_id,v.revision,v.fee_minor,v.currency,v.inclusions,v.exclusions,v.claim_token)
        is distinct from (o.provider_name,o.rate_version_id,o.revision,o.fee_minor,o.currency,o.inclusions,o.exclusions,o.claim_token)
      or (v.status = 'confirmed' and (r.status <> 'confirmed' or not exists(select 1 from public.provider_work_capacity c
        where c.provider_id = v.provider_id and c.source_kind = 'inspection_visit' and c.source_id = v.id and c.claim_token = v.claim_token)))
      or (v.status = 'cancelled' and r.status <> 'cancelled')) then
    raise exception using message = 'dispatch.errors.unavailable';
  end if;
end;
$function$;

create or replace function salahly_private.assert_inspection_runtime(p_require_enabled boolean default true)
returns void language plpgsql security definer set search_path = ''
as $function$
declare contract record;
begin
  if not exists(select 1 from public.inspection_schema_contracts where kind = 'routine') then raise exception using message = 'dispatch.errors.unavailable'; end if;
  for contract in select * from public.inspection_schema_contracts where kind = 'table' loop
    if contract.fingerprint is distinct from salahly_private.inspection_table_contract(contract.name)
      or not exists(select 1 from pg_catalog.pg_class where oid = pg_catalog.to_regclass('public.' || contract.name)
        and relrowsecurity and relforcerowsecurity and pg_catalog.pg_get_userbyid(relowner) = 'postgres') then
      raise exception using message = 'dispatch.errors.unavailable'; end if;
  end loop;
  for contract in select * from public.inspection_schema_contracts where kind = 'routine' loop
    if not exists(select 1 from pg_catalog.pg_proc p where p.oid = pg_catalog.to_regprocedure(contract.name)
      and contract.fingerprint = pg_catalog.md5(pg_catalog.pg_get_functiondef(p.oid)) and p.prosecdef
      and pg_catalog.pg_get_userbyid(p.proowner) = 'postgres' and p.proconfig @> array['search_path=""']
      and not pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      and not pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')) then
      raise exception using message = 'dispatch.errors.unavailable'; end if;
  end loop;
  for contract in select * from (values
    ('service_jobs','zz_salahly_dispatch_work_guard',31,'salahly_private.guard_marketplace_work_command()'),
    ('service_jobs','zz_salahly_dispatch_job_binding',5,'salahly_private.finish_work_job_binding()'),
    ('service_jobs','salahly_service_job_guard',31,'salahly_private.guard_service_job()'),
    ('service_jobs','salahly_service_job_write',21,'salahly_private.finish_service_job_write()'),
    ('provider_quotes','zz_salahly_dispatch_work_guard',31,'salahly_private.guard_marketplace_work_command()'),
    ('service_requests','zz_salahly_dispatch_work_guard',27,'salahly_private.guard_marketplace_work_command()'),
    ('job_status_history','zz_salahly_dispatch_work_guard',31,'salahly_private.guard_marketplace_work_command()'),
    ('request_marketplace_listings','zz_salahly_dispatch_work_guard',31,'salahly_private.guard_marketplace_work_command()')
  ) required(relation_name,trigger_name,trigger_type,routine) loop
    if not exists(select 1 from pg_catalog.pg_trigger where tgrelid = ('public.' || contract.relation_name)::regclass
      and tgname = contract.trigger_name and tgtype = contract.trigger_type and tgenabled = 'O' and not tgisinternal
      and tgfoid = pg_catalog.to_regprocedure(contract.routine) and tgqual is null and tgnargs = 0) then
      raise exception using message = 'dispatch.errors.unavailable'; end if;
  end loop;
  if p_require_enabled then
    -- Serialize feature disable with new acquisitions. The trusted configuration
    -- writer only locks this head, never participant profiles in reverse order.
    perform 1 from public.inspection_dispatch_settings where singleton for share;
    if not found or not (select enabled from public.inspection_dispatch_settings where singleton) then
      raise exception using message = 'dispatch.errors.unavailable'; end if;
  end if;
end;
$function$;

do $install_guards$
declare name text;
begin
  foreach name in array array['inspection_dispatch_config','inspection_dispatch_settings','provider_inspection_presence','inspection_requests',
    'inspection_offers','inspection_visits','provider_work_capacity','service_job_capacity_bindings','inspection_events',
    'inspection_operations','work_write_commands','inspection_schema_contracts'] loop
    execute pg_catalog.format('alter table public.%I owner to postgres',name);
    execute pg_catalog.format('alter table public.%I enable row level security',name);
    execute pg_catalog.format('alter table public.%I force row level security',name);
    execute pg_catalog.format('drop policy if exists salahly_inspection_client_deny on public.%I',name);
    execute pg_catalog.format('create policy salahly_inspection_client_deny on public.%I as restrictive for all to anon,authenticated using(false) with check(false)',name);
  end loop;
  foreach name in array array['inspection_dispatch_config','provider_inspection_presence','inspection_requests','inspection_offers','inspection_visits',
    'provider_work_capacity','service_job_capacity_bindings','inspection_events','inspection_operations'] loop
    execute pg_catalog.format('drop trigger if exists salahly_inspection_record_guard on public.%I',name);
    execute pg_catalog.format('create trigger salahly_inspection_record_guard before insert or update or delete on public.%I
      for each row execute function salahly_private.guard_inspection_record()',name);
    execute pg_catalog.format('drop trigger if exists salahly_inspection_truncate_guard on public.%I',name);
    execute pg_catalog.format('create trigger salahly_inspection_truncate_guard before truncate on public.%I
      for each statement execute function salahly_private.guard_inspection_record()',name);
  end loop;
  foreach name in array array['request_marketplace_listings','provider_quotes','service_jobs','job_status_history','service_requests'] loop
    execute pg_catalog.format('drop trigger if exists zz_salahly_dispatch_work_guard on public.%I',name);
    execute pg_catalog.format('create trigger zz_salahly_dispatch_work_guard before %s on public.%I
      for each row execute function salahly_private.guard_marketplace_work_command()',
      case when name = 'service_requests' then 'update or delete' else 'insert or update or delete' end,name);
    execute pg_catalog.format('drop trigger if exists zz_salahly_dispatch_truncate_guard on public.%I',name);
    execute pg_catalog.format('create trigger zz_salahly_dispatch_truncate_guard before truncate on public.%I
      for each statement execute function salahly_private.guard_marketplace_work_command()',name);
  end loop;
end;
$install_guards$;
drop trigger if exists zz_salahly_dispatch_job_binding on public.service_jobs;
create trigger zz_salahly_dispatch_job_binding after insert on public.service_jobs for each row execute function salahly_private.finish_work_job_binding();

do $security_and_contracts$
declare
  object_name text;
  columns text;
  routine record;
  public_names text[] := array['get_inspection_dispatch_state','set_inspection_availability','submit_inspection_request','advance_inspection_dispatch',
    'respond_inspection_offer','approve_inspection_fee','decline_inspection_fee','cancel_inspection_request',
    'publish_request_listing','save_provider_quote','withdraw_provider_quote','accept_provider_quote','cancel_service_request','transition_service_job'];
  private_names text[] := array['inspection_fingerprint','work_write_allowed','begin_work_command','end_work_command','acquire_work_capacity',
    'release_work_capacity','normalize_inspection_input','inspection_offer_eligible','inspection_emit','inspection_dashboard','inspection_operation_exists',
    'finish_inspection_command','guard_inspection_record','reconcile_inspection_requests','send_inspection_wave','inspection_dispatch_command',
    'begin_marketplace_work','guard_marketplace_work_command','finish_work_job_binding','inspection_raise','configure_inspection_dispatch',
    'inspection_table_contract','validate_inspection_integrity','assert_inspection_runtime',
    'guard_provider_quote','guard_service_job','guard_job_status_history','guard_service_request_record','finish_service_job_write','finish_request_marketplace_status'];
begin
  foreach object_name in array array['inspection_dispatch_config','inspection_dispatch_settings','provider_inspection_presence','inspection_requests',
    'inspection_offers','inspection_visits','provider_work_capacity','service_job_capacity_bindings','inspection_events',
    'inspection_operations','work_write_commands','inspection_schema_contracts'] loop
    execute pg_catalog.format('revoke all privileges on table public.%I from public,anon,authenticated,service_role',object_name);
    select pg_catalog.string_agg(pg_catalog.quote_ident(attname),',' order by attnum) into columns from pg_catalog.pg_attribute
      where attrelid = ('public.' || object_name)::regclass and attnum > 0 and not attisdropped;
    execute pg_catalog.format('revoke all privileges (%s) on public.%I from public,anon,authenticated,service_role',columns,object_name);
    insert into public.inspection_schema_contracts(kind,name,fingerprint)
      values('table',object_name,salahly_private.inspection_table_contract(object_name)) on conflict(kind,name) do nothing;
  end loop;
  for routine in select p.oid,p.proname,n.nspname from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'public' and p.proname = any(public_names)) or (n.nspname = 'salahly_private' and p.proname = any(private_names)) loop
    execute pg_catalog.format('alter function %s owner to postgres',routine.oid::regprocedure);
    execute pg_catalog.format('revoke all privileges on function %s from public,anon,authenticated,service_role',routine.oid::regprocedure);
    insert into public.inspection_schema_contracts(kind,name,fingerprint)
      values('routine',routine.oid::regprocedure::text,pg_catalog.md5(pg_catalog.pg_get_functiondef(routine.oid)))
      on conflict(kind,name) do update set fingerprint = excluded.fingerprint;
  end loop;
  foreach object_name in array array[
    'public.get_inspection_dispatch_state()','public.set_inspection_availability(boolean,numeric,numeric,boolean,uuid)',
    'public.submit_inspection_request(uuid,jsonb,uuid)','public.advance_inspection_dispatch(uuid,uuid)',
    'public.respond_inspection_offer(uuid,boolean,uuid)','public.approve_inspection_fee(uuid,uuid,uuid)',
    'public.decline_inspection_fee(uuid,uuid,uuid)','public.cancel_inspection_request(uuid,uuid)',
    'public.publish_request_listing(uuid,text,text,boolean)','public.save_provider_quote(uuid,integer,text,integer,text,integer)',
    'public.withdraw_provider_quote(uuid,integer)','public.accept_provider_quote(uuid,integer,boolean)',
    'public.cancel_service_request(uuid)','public.transition_service_job(uuid,text,text)'
  ] loop execute pg_catalog.format('grant execute on function %s to authenticated',object_name::regprocedure); end loop;
end;
$security_and_contracts$;
select salahly_private.validate_inspection_integrity();
select salahly_private.assert_inspection_runtime(false);
commit;
