-- Salahly M9 / maintenance Phase1. Run the WHOLE file as postgres after M8.
-- Provider-declared appliance offerings/prices and private customer inventory
-- only: no dispatch, capacity, diagnosis, appointment, payment, or fake live data.
-- Drafts never replace published terms. Publication is a retained, expiring
-- declaration, not market/manufacturer verification or an onboarding review.
-- Account/history deletion requires a future, explicit retention procedure.

begin;
set local search_path = '';
set local standard_conforming_strings = on;

-- Validate the OLD installation before replacing helpers or adding constraints.
-- A partial/deformed installation is not permission to repair or reseed history.
do $replay_guard$
begin
  if exists (select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relname in ('maintenance_appliance_types','maintenance_scopes',
      'customer_appliances','provider_rate_cards','provider_rate_versions','provider_rate_version_scopes',
      'maintenance_operations','maintenance_write_commands')) then
    if pg_catalog.to_regprocedure('salahly_private.validate_maintenance_integrity()') is null then
      raise exception using message = 'maintenance.errors.invalid';
    end if;
    perform salahly_private.validate_maintenance_integrity();
  end if;
end;
$replay_guard$;

create or replace function salahly_private.maintenance_trim(p_value text)
returns text language sql immutable security definer set search_path = ''
as $function$
  select pg_catalog.regexp_replace(p_value, '^[[:space:]]+|[[:space:]]+$', '', 'g');
$function$;

create or replace function salahly_private.maintenance_utc(p_value timestamptz)
returns text language sql immutable strict security definer set search_path = ''
as $function$
  select pg_catalog.to_char(p_value at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"');
$function$;

create or replace function salahly_private.maintenance_scope_type(p_code text)
returns text language sql immutable security definer set search_path = ''
as $function$
  select case p_code
    when 'washing_machine_drain_service' then 'washing_machine'
    when 'washing_machine_pump_replacement' then 'washing_machine'
    when 'air_conditioner_cleaning' then 'air_conditioner'
    when 'air_conditioner_fan_repair' then 'air_conditioner'
  end;
$function$;

create or replace function salahly_private.normalize_maintenance_scope_rates(p_type text, p_rates jsonb)
returns jsonb language plpgsql immutable security definer set search_path = ''
as $function$
declare
  item jsonb;
  codes text[] := '{}'::text[];
  minimum integer;
  maximum integer;
  result jsonb := '[]'::jsonb;
begin
  if pg_catalog.jsonb_typeof(p_rates) is distinct from 'array' then
    raise exception using message = 'maintenance.errors.scope';
  end if;
  if pg_catalog.jsonb_array_length(p_rates) > 2 then
    raise exception using message = 'maintenance.errors.scope';
  end if;
  for item in select value from pg_catalog.jsonb_array_elements(p_rates) loop
    if pg_catalog.jsonb_typeof(item) is distinct from 'object' then
      raise exception using message = 'maintenance.errors.scope';
    end if;
    if not (item ?& array['scope_code','min_amount_minor','max_amount_minor'])
      or item - array['scope_code','min_amount_minor','max_amount_minor'] <> '{}'::jsonb
      or pg_catalog.jsonb_typeof(item -> 'scope_code') is distinct from 'string'
      or salahly_private.maintenance_scope_type(item ->> 'scope_code') is distinct from p_type
      or item ->> 'scope_code' = any(codes) then
      raise exception using message = 'maintenance.errors.scope';
    end if;
    -- Check JSON type and bounded lexical form BEFORE casting. Strings, floats,
    -- nulls, booleans, negatives, and huge JSON numbers never reach an int cast.
    if pg_catalog.jsonb_typeof(item -> 'min_amount_minor') is distinct from 'number'
      or pg_catalog.jsonb_typeof(item -> 'max_amount_minor') is distinct from 'number'
      or (item ->> 'min_amount_minor') !~ '^[0-9]{1,9}$'
      or (item ->> 'max_amount_minor') !~ '^[0-9]{1,9}$' then
      raise exception using message = 'maintenance.errors.price';
    end if;
    minimum := (item ->> 'min_amount_minor')::integer;
    maximum := (item ->> 'max_amount_minor')::integer;
    if minimum not between 1 and 100000000 or maximum not between minimum and 100000000 then
      raise exception using message = 'maintenance.errors.price';
    end if;
    codes := pg_catalog.array_append(codes, item ->> 'scope_code');
    result := result || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'scope_code', item ->> 'scope_code', 'min_amount_minor', minimum, 'max_amount_minor', maximum));
  end loop;
  select coalesce(pg_catalog.jsonb_agg(value order by value ->> 'scope_code' collate pg_catalog."C"), '[]'::jsonb)
    into result from pg_catalog.jsonb_array_elements(result);
  return result;
end;
$function$;

create or replace function salahly_private.maintenance_appliance_valid(
  p_type text, p_label text, p_brand text, p_model text, p_installed date, p_serviced date,
  p_revision integer, p_created timestamptz, p_updated timestamptz, p_archived timestamptz
)
returns boolean language sql immutable security definer set search_path = ''
as $function$
  select coalesce(p_type in ('washing_machine','air_conditioner')
    and p_label = salahly_private.maintenance_trim(p_label) and pg_catalog.char_length(p_label) between 2 and 80
    and (p_brand is null or (p_brand = salahly_private.maintenance_trim(p_brand) and pg_catalog.char_length(p_brand) between 1 and 80))
    and (p_model is null or (p_model = salahly_private.maintenance_trim(p_model) and pg_catalog.char_length(p_model) between 1 and 80))
    and (p_installed is null or (pg_catalog.isfinite(p_installed) and p_installed between date '1900-01-01' and (p_updated at time zone 'UTC')::date))
    and (p_serviced is null or (pg_catalog.isfinite(p_serviced) and p_serviced between date '1900-01-01' and (p_updated at time zone 'UTC')::date))
    and (p_installed is null or p_serviced is null or p_serviced >= p_installed)
    and p_revision >= 1 and pg_catalog.isfinite(p_created) and pg_catalog.isfinite(p_updated) and p_updated >= p_created
    and (p_archived is null or (pg_catalog.isfinite(p_archived) and p_archived = p_updated)), false);
$function$;

create or replace function salahly_private.maintenance_rate_values_valid(
  p_type text, p_city text, p_fee integer, p_inclusions text, p_exclusions text, p_rates jsonb, p_currency text
)
returns boolean language plpgsql immutable security definer set search_path = ''
as $function$
begin
  return coalesce(p_type in ('washing_machine','air_conditioner')
    and p_city = salahly_private.maintenance_trim(p_city) and pg_catalog.char_length(p_city) between 2 and 100
    and p_fee between 1 and 100000000 and p_currency = 'EGP'
    and p_inclusions = salahly_private.maintenance_trim(p_inclusions) and pg_catalog.char_length(p_inclusions) between 10 and 1000
    and p_exclusions = salahly_private.maintenance_trim(p_exclusions) and pg_catalog.char_length(p_exclusions) <= 1000
    and p_rates = salahly_private.normalize_maintenance_scope_rates(p_type, p_rates), false);
exception when sqlstate 'P0001' then
  return false;
end;
$function$;

create table if not exists public.maintenance_appliance_types (
  appliance_type text primary key,
  category_slug text not null unique references public.service_categories(slug) on delete restrict on update restrict,
  is_active boolean not null default true,
  constraint maintenance_appliance_types_mapping_check check (
    (appliance_type = 'washing_machine' and category_slug = 'appliance_repair')
    or (appliance_type = 'air_conditioner' and category_slug = 'air_conditioning'))
);
create table if not exists public.maintenance_scopes (
  scope_code text primary key,
  appliance_type text not null references public.maintenance_appliance_types(appliance_type) on delete restrict,
  is_active boolean not null default true,
  constraint maintenance_scopes_type_check check (
    salahly_private.maintenance_scope_type(scope_code) is not null
    and appliance_type = salahly_private.maintenance_scope_type(scope_code))
);
-- Taxonomy definitions ONLY. ON CONFLICT preserves trusted active/inactive state.
insert into public.maintenance_appliance_types(appliance_type, category_slug) values
  ('washing_machine','appliance_repair'), ('air_conditioner','air_conditioning') on conflict do nothing;
insert into public.maintenance_scopes(scope_code, appliance_type) values
  ('washing_machine_drain_service','washing_machine'), ('washing_machine_pump_replacement','washing_machine'),
  ('air_conditioner_cleaning','air_conditioner'), ('air_conditioner_fan_repair','air_conditioner') on conflict do nothing;

create table if not exists public.customer_appliances (
  id uuid primary key,
  customer_id uuid not null references public.profiles(id) on delete restrict,
  appliance_type text not null references public.maintenance_appliance_types(appliance_type) on delete restrict,
  label text not null,
  brand text,
  model text,
  installed_on date,
  last_serviced_on date,
  revision integer not null,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  archived_at timestamptz,
  constraint customer_appliances_values_check check (salahly_private.maintenance_appliance_valid(
    appliance_type,label,brand,model,installed_on,last_serviced_on,revision,created_at,updated_at,archived_at))
);
create index if not exists customer_appliances_owner_idx on public.customer_appliances(customer_id, created_at, id)
  where archived_at is null;

create table if not exists public.provider_rate_cards (
  id uuid primary key,
  provider_id uuid not null references public.provider_profiles(user_id) on delete restrict,
  appliance_type text not null references public.maintenance_appliance_types(appliance_type) on delete restrict,
  city text not null,
  inspection_fee_minor integer not null,
  inclusions text not null,
  exclusions text not null,
  scope_rates jsonb not null,
  currency text not null,
  revision integer not null,
  is_active boolean not null,
  created_at timestamptz not null,
  updated_at timestamptz not null,
  published_version_id uuid,
  constraint provider_rate_cards_identity_key unique(id,provider_id,appliance_type,city),
  constraint provider_rate_cards_values_check check (salahly_private.maintenance_rate_values_valid(
    appliance_type,city,inspection_fee_minor,inclusions,exclusions,scope_rates,currency)),
  constraint provider_rate_cards_state_check check (revision >= 1 and pg_catalog.isfinite(created_at)
    and pg_catalog.isfinite(updated_at) and updated_at >= created_at and (not is_active or published_version_id is not null))
);
create index if not exists provider_rate_cards_owner_idx on public.provider_rate_cards(provider_id, created_at, id);

create table if not exists public.provider_rate_versions (
  id uuid primary key,
  card_id uuid not null,
  provider_id uuid not null,
  appliance_type text not null,
  city text not null,
  inspection_fee_minor integer not null,
  inclusions text not null,
  exclusions text not null,
  currency text not null,
  revision integer not null,
  published_at timestamptz not null,
  valid_until timestamptz not null,
  source_kind text not null,
  constraint provider_rate_versions_identity_key unique(id,card_id,provider_id,appliance_type,city),
  constraint provider_rate_versions_revision_key unique(card_id,revision),
  constraint provider_rate_versions_card_fkey foreign key(card_id,provider_id,appliance_type,city)
    references public.provider_rate_cards(id,provider_id,appliance_type,city) on delete restrict,
  constraint provider_rate_versions_values_check check (salahly_private.maintenance_rate_values_valid(
    appliance_type,city,inspection_fee_minor,inclusions,exclusions,'[]'::jsonb,currency)),
  constraint provider_rate_versions_publication_check check (revision >= 2 and source_kind = 'provider_declared'
    and pg_catalog.isfinite(published_at) and pg_catalog.isfinite(valid_until)
    and valid_until >= published_at + interval '24 hours' and valid_until <= published_at + interval '8760 hours')
);
do $head_version_fkey$
begin
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid = 'public.provider_rate_cards'::regclass
    and conname = 'provider_rate_cards_published_version_fkey') then
    alter table public.provider_rate_cards add constraint provider_rate_cards_published_version_fkey
      foreign key(published_version_id,id,provider_id,appliance_type,city)
      references public.provider_rate_versions(id,card_id,provider_id,appliance_type,city) on delete restrict;
  end if;
end;
$head_version_fkey$;

create table if not exists public.provider_rate_version_scopes (
  version_id uuid not null references public.provider_rate_versions(id) on delete restrict,
  scope_code text not null references public.maintenance_scopes(scope_code) on delete restrict,
  min_amount_minor integer not null,
  max_amount_minor integer not null,
  primary key(version_id,scope_code),
  constraint provider_rate_version_scopes_price_check check (
    min_amount_minor between 1 and 100000000 and max_amount_minor between min_amount_minor and 100000000)
);

create table if not exists public.maintenance_operations (
  owner_id uuid not null references public.profiles(id) on delete restrict,
  operation_id uuid not null,
  kind text not null,
  resource_id uuid not null,
  payload jsonb not null,
  payload_fingerprint text not null,
  result jsonb not null,
  created_at timestamptz not null,
  primary key(owner_id,operation_id),
  constraint maintenance_operations_values_check check (
    kind in ('save_appliance','archive_appliance','save_rate','publish_rate','withdraw_rate')
    and pg_catalog.jsonb_typeof(payload) = 'object' and payload_fingerprint = pg_catalog.md5(payload::text)
    and pg_catalog.jsonb_typeof(result) = 'object' and result ? 'item' and result - 'item' = '{}'::jsonb
    and pg_catalog.jsonb_typeof(result -> 'item') = 'object' and pg_catalog.isfinite(created_at))
);

-- A transaction-local, unguessable write capability, not a client-controlled
-- boolean GUC. Its table and helpers have no API grants. Entries are cleared
-- before returning; operation results, writes, and version children commit together.
create table if not exists public.maintenance_write_commands (
  backend_pid integer primary key,
  transaction_id bigint not null,
  owner_id uuid not null references public.profiles(id) on delete restrict,
  kind text not null,
  resource_id uuid not null,
  token uuid not null,
  constraint maintenance_write_commands_values_check check (backend_pid > 0 and transaction_id > 0
    and kind in ('save_appliance','archive_appliance','save_rate','publish_rate','withdraw_rate'))
);

create or replace function salahly_private.maintenance_raise(p_state text, p_message text)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if p_message = any(array['maintenance.errors.access','maintenance.errors.not_found','maintenance.errors.invalid',
    'maintenance.errors.conflict','maintenance.errors.ineligible','maintenance.errors.category','maintenance.errors.city',
    'maintenance.errors.price','maintenance.errors.scope','maintenance.errors.inclusions','maintenance.errors.limit','maintenance.errors.status']) then
    raise exception using errcode = case when p_message = 'maintenance.errors.access' then '42501' else 'P0001' end,
      message = p_message;
  end if;
  raise exception using errcode = 'P0001', message = case when p_state in ('23505','40001','40P01')
    then 'maintenance.errors.conflict' else 'maintenance.errors.invalid' end;
end;
$function$;

create or replace function salahly_private.lock_maintenance_owner()
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  owner_id uuid := auth.uid();
begin
  if owner_id is null then raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  -- Same foundation mutex as M5/M6/M7/M8, including the FIRST save. Role is
  -- deliberately checked AFTER operation replay, never as a retry prerequisite.
  perform 1 from public.profiles where id = owner_id for update;
  if not found then raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  return owner_id;
end;
$function$;

create or replace function salahly_private.maintenance_operation_result(
  p_owner uuid, p_operation uuid, p_kind text, p_resource uuid, p_payload jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  operation public.maintenance_operations%rowtype;
begin
  if p_operation is null then raise exception using message = 'maintenance.errors.invalid'; end if;
  select * into operation from public.maintenance_operations where owner_id = p_owner and operation_id = p_operation;
  if found then
    if (operation.kind,operation.resource_id,operation.payload_fingerprint,operation.payload)
      is distinct from (p_kind,p_resource,pg_catalog.md5(p_payload::text),p_payload) then
      raise exception using message = 'maintenance.errors.conflict';
    end if;
    return operation.result;
  end if;
  if p_resource is null then raise exception using message = 'maintenance.errors.invalid'; end if;
  return null;
end;
$function$;

create or replace function salahly_private.begin_maintenance_write(p_owner uuid, p_kind text, p_resource uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  token uuid := pg_catalog.gen_random_uuid();
begin
  if p_owner is distinct from auth.uid() then
    raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  -- Authorized internal writers obey the same order even outside a public RPC.
  perform 1 from public.profiles where id = p_owner for update;
  if not found then raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  insert into public.maintenance_write_commands(backend_pid,transaction_id,owner_id,kind,resource_id,token)
    values(pg_catalog.pg_backend_pid(),pg_catalog.txid_current(),p_owner,p_kind,p_resource,token);
  perform pg_catalog.set_config('salahly.maintenance_write_token',token::text,true);
end;
$function$;

create or replace function salahly_private.maintenance_write_allowed(p_owner uuid, p_kind text, p_resource uuid)
returns boolean language sql volatile security definer set search_path = ''
as $function$
  select coalesce(auth.uid() = p_owner and exists(select 1 from public.maintenance_write_commands
    where backend_pid = pg_catalog.pg_backend_pid() and transaction_id = pg_catalog.txid_current()
      and owner_id = p_owner and kind = p_kind and resource_id = p_resource
      and token::text = pg_catalog.current_setting('salahly.maintenance_write_token',true)),false);
$function$;

create or replace function salahly_private.maintenance_appliance_snapshot(p_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select pg_catalog.jsonb_build_object('id',id,'customer_id',customer_id,'appliance_type',appliance_type,'label',label,
    'brand',brand,'model',model,'installed_on',pg_catalog.to_char(installed_on,'YYYY-MM-DD'),
    'last_serviced_on',pg_catalog.to_char(last_serviced_on,'YYYY-MM-DD'),'revision',revision,
    'created_at',salahly_private.maintenance_utc(created_at),'updated_at',salahly_private.maintenance_utc(updated_at),
    'archived_at',salahly_private.maintenance_utc(archived_at)) from public.customer_appliances where id = p_id;
$function$;

create or replace function salahly_private.maintenance_version_snapshot(p_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select pg_catalog.jsonb_build_object('id',v.id,'card_id',v.card_id,'provider_id',v.provider_id,
    'appliance_type',v.appliance_type,'city',v.city,'inspection_fee_minor',v.inspection_fee_minor,
    'inclusions',v.inclusions,'exclusions',v.exclusions,'currency',v.currency,'revision',v.revision,
    'published_at',salahly_private.maintenance_utc(v.published_at),'valid_until',salahly_private.maintenance_utc(v.valid_until),
    'source_kind',v.source_kind,'scope_rates',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'scope_code',s.scope_code,'min_amount_minor',s.min_amount_minor,'max_amount_minor',s.max_amount_minor)
      order by s.scope_code collate pg_catalog."C") from public.provider_rate_version_scopes s where s.version_id = v.id),'[]'::jsonb))
    from public.provider_rate_versions v where v.id = p_id;
$function$;

create or replace function salahly_private.maintenance_rate_snapshot(p_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select pg_catalog.jsonb_build_object('id',id,'provider_id',provider_id,'appliance_type',appliance_type,'city',city,
    'inspection_fee_minor',inspection_fee_minor,'inclusions',inclusions,'exclusions',exclusions,'scope_rates',scope_rates,
    'currency',currency,'revision',revision,'is_active',is_active,'created_at',salahly_private.maintenance_utc(created_at),
    'updated_at',salahly_private.maintenance_utc(updated_at),
    'published_version',salahly_private.maintenance_version_snapshot(published_version_id))
    from public.provider_rate_cards where id = p_id;
$function$;

create or replace function salahly_private.finish_maintenance_write(
  p_owner uuid, p_operation uuid, p_kind text, p_resource uuid, p_payload jsonb, p_result jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
begin
  insert into public.maintenance_operations(owner_id,operation_id,kind,resource_id,payload,payload_fingerprint,result,created_at)
    values(p_owner,p_operation,p_kind,p_resource,p_payload,pg_catalog.md5(p_payload::text),p_result,pg_catalog.clock_timestamp());
  delete from public.maintenance_write_commands where backend_pid = pg_catalog.pg_backend_pid();
  perform pg_catalog.set_config('salahly.maintenance_write_token','',true);
  return p_result;
end;
$function$;

create or replace function salahly_private.guard_maintenance_record()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  kind text;
  card public.provider_rate_cards%rowtype;
  version public.provider_rate_versions%rowtype;
  expected jsonb;
begin
  if tg_op in ('DELETE','TRUNCATE') then raise exception using message = 'maintenance.errors.status'; end if;
  if tg_table_name in ('provider_rate_versions','provider_rate_version_scopes','maintenance_operations') and tg_op = 'UPDATE' then
    raise exception using message = 'maintenance.errors.conflict';
  end if;
  select command.kind into kind from public.maintenance_write_commands command
    where command.backend_pid = pg_catalog.pg_backend_pid() and command.transaction_id = pg_catalog.txid_current();
  if tg_table_name = 'customer_appliances' then
    if kind not in ('save_appliance','archive_appliance') or kind is null
      or not salahly_private.maintenance_write_allowed(new.customer_id,kind,new.id) then
      raise exception using errcode = '42501', message = 'maintenance.errors.access';
    end if;
    if tg_op = 'INSERT' then
      if kind <> 'save_appliance' or new.revision <> 1 or new.archived_at is not null or new.created_at <> new.updated_at then
        raise exception using message = 'maintenance.errors.status';
      end if;
      if (select count(*) from public.customer_appliances where customer_id = new.customer_id and archived_at is null) >= 50 then
        raise exception using message = 'maintenance.errors.limit';
      end if;
    else
      if (new.id,new.customer_id,new.created_at) is distinct from (old.id,old.customer_id,old.created_at)
        or new.revision::bigint <> old.revision::bigint + 1 or new.updated_at <= old.updated_at then
        raise exception using message = 'maintenance.errors.conflict';
      end if;
      if old.archived_at is not null then raise exception using message = 'maintenance.errors.status'; end if;
      if kind = 'archive_appliance' then
        if (pg_catalog.to_jsonb(new) - array['revision','updated_at','archived_at'])
          is distinct from (pg_catalog.to_jsonb(old) - array['revision','updated_at','archived_at'])
          or new.archived_at is distinct from new.updated_at then raise exception using message = 'maintenance.errors.conflict'; end if;
      elsif new.archived_at is not null then raise exception using message = 'maintenance.errors.status'; end if;
    end if;
  elsif tg_table_name = 'provider_rate_cards' then
    if kind not in ('save_rate','publish_rate','withdraw_rate') or kind is null
      or not salahly_private.maintenance_write_allowed(new.provider_id,kind,new.id) then
      raise exception using errcode = '42501', message = 'maintenance.errors.access';
    end if;
    if tg_op = 'INSERT' then
      if kind <> 'save_rate' or new.revision <> 1 or new.is_active or new.published_version_id is not null
        or new.created_at <> new.updated_at then raise exception using message = 'maintenance.errors.status'; end if;
      if (select count(*) from public.provider_rate_cards where provider_id = new.provider_id) >= 50 then
        raise exception using message = 'maintenance.errors.limit';
      end if;
    else
      if (new.id,new.provider_id,new.appliance_type,new.city,new.created_at)
        is distinct from (old.id,old.provider_id,old.appliance_type,old.city,old.created_at)
        or new.revision::bigint <> old.revision::bigint + 1 or new.updated_at <= old.updated_at then
        raise exception using message = 'maintenance.errors.conflict';
      end if;
      if kind = 'save_rate' then
        if (new.is_active,new.published_version_id) is distinct from (old.is_active,old.published_version_id) then
          raise exception using message = 'maintenance.errors.conflict'; end if;
      else
        if (pg_catalog.to_jsonb(new) - array['revision','updated_at','is_active','published_version_id'])
          is distinct from (pg_catalog.to_jsonb(old) - array['revision','updated_at','is_active','published_version_id']) then
          raise exception using message = 'maintenance.errors.conflict'; end if;
        if kind = 'withdraw_rate' then
          if new.is_active or new.published_version_id is distinct from old.published_version_id then
            raise exception using message = 'maintenance.errors.conflict'; end if;
        else
          select * into version from public.provider_rate_versions where id = new.published_version_id;
          expected := salahly_private.maintenance_version_snapshot(version.id) -> 'scope_rates';
          if not new.is_active or version.id is null or new.published_version_id is not distinct from old.published_version_id
            or (version.card_id,version.provider_id,version.appliance_type,version.city,version.inspection_fee_minor,
                version.inclusions,version.exclusions,version.currency,version.revision,version.published_at,expected)
              is distinct from (new.id,new.provider_id,new.appliance_type,new.city,new.inspection_fee_minor,
                new.inclusions,new.exclusions,new.currency,new.revision,new.updated_at,new.scope_rates) then
            raise exception using message = 'maintenance.errors.conflict'; end if;
        end if;
      end if;
    end if;
  elsif tg_table_name = 'provider_rate_versions' then
    select * into card from public.provider_rate_cards where id = new.card_id;
    if not salahly_private.maintenance_write_allowed(new.provider_id,'publish_rate',new.card_id) then
      raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
    if card.id is null or new.revision::bigint <> card.revision::bigint + 1 or new.published_at <= card.updated_at
      or (new.provider_id,new.appliance_type,new.city,new.inspection_fee_minor,new.inclusions,new.exclusions,new.currency)
        is distinct from (card.provider_id,card.appliance_type,card.city,card.inspection_fee_minor,card.inclusions,card.exclusions,card.currency) then
      raise exception using message = 'maintenance.errors.conflict'; end if;
  elsif tg_table_name = 'provider_rate_version_scopes' then
    select * into version from public.provider_rate_versions where id = new.version_id;
    if version.id is null or not salahly_private.maintenance_write_allowed(version.provider_id,'publish_rate',version.card_id) then
      raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
    select value into expected from public.provider_rate_cards c, pg_catalog.jsonb_array_elements(c.scope_rates)
      where c.id = version.card_id and value ->> 'scope_code' = new.scope_code;
    if expected is distinct from pg_catalog.jsonb_build_object('scope_code',new.scope_code,
      'min_amount_minor',new.min_amount_minor,'max_amount_minor',new.max_amount_minor) then
      raise exception using message = 'maintenance.errors.scope'; end if;
  elsif tg_table_name = 'maintenance_operations' then
    if not salahly_private.maintenance_write_allowed(new.owner_id,new.kind,new.resource_id) then
      raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
    expected := pg_catalog.jsonb_build_object('item',case when new.kind in ('save_appliance','archive_appliance')
      then salahly_private.maintenance_appliance_snapshot(new.resource_id) else salahly_private.maintenance_rate_snapshot(new.resource_id) end);
    if new.result is distinct from expected then raise exception using message = 'maintenance.errors.conflict'; end if;
  end if;
  return new;
end;
$function$;

-- Internal applicability predicate for future readers: a broad skill is NOT an
-- offering. The explicit active card + retained unexpired declaration are required.
create or replace function salahly_private.maintenance_rate_applicable(p_id uuid)
returns boolean language sql volatile security definer set search_path = ''
as $function$
  with instant as materialized (select pg_catalog.clock_timestamp() as checked_at)
  select exists(select 1 from public.provider_rate_cards c cross join instant
    join public.provider_rate_versions v on v.id = c.published_version_id
    join public.maintenance_appliance_types t on t.appliance_type = v.appliance_type
    join public.service_categories category on category.slug = t.category_slug
    where c.id = p_id and c.is_active and t.is_active and category.is_active
      and v.published_at <= instant.checked_at and v.valid_until > instant.checked_at
      and salahly_private.marketplace_provider_eligible(c.provider_id,category.id,v.city)
      and not exists(select 1 from public.provider_rate_version_scopes s join public.maintenance_scopes scope on scope.scope_code = s.scope_code
        where s.version_id = v.id and not scope.is_active));
$function$;

create or replace function public.get_maintenance_catalog()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not (salahly_private.provider_is_self(auth.uid()) or salahly_private.request_customer_is_self(auth.uid())) then
    raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  return pg_catalog.jsonb_build_object('types',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'appliance_type',t.appliance_type,'category_id',c.id,'scope_codes',coalesce((select pg_catalog.jsonb_agg(s.scope_code
      order by s.scope_code collate pg_catalog."C") from public.maintenance_scopes s
      where s.appliance_type = t.appliance_type and s.is_active),'[]'::jsonb)) order by t.appliance_type collate pg_catalog."C")
    from public.maintenance_appliance_types t join public.service_categories c on c.slug = t.category_slug
    where t.is_active and c.is_active),'[]'::jsonb));
exception when others then perform salahly_private.maintenance_raise(sqlstate,sqlerrm);
end;
$function$;

create or replace function public.get_customer_appliances()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not salahly_private.request_customer_is_self(auth.uid()) then
    raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  return pg_catalog.jsonb_build_object('items',coalesce((select pg_catalog.jsonb_agg(salahly_private.maintenance_appliance_snapshot(id)
    order by created_at,id) from (select id,created_at from public.customer_appliances
      where customer_id = auth.uid() and archived_at is null order by created_at,id limit 50) a),'[]'::jsonb));
exception when others then perform salahly_private.maintenance_raise(sqlstate,sqlerrm);
end;
$function$;

create or replace function public.save_customer_appliance(
  p_id uuid, p_operation_id uuid, p_expected_revision integer, p_appliance_type text, p_label text,
  p_brand text default null, p_model text default null, p_installed_on date default null, p_last_serviced_on date default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  owner_id uuid;
  payload jsonb := pg_catalog.jsonb_build_object('expected_revision',p_expected_revision,'appliance_type',p_appliance_type,
    'label',p_label,'brand',p_brand,'model',p_model,'installed_on',p_installed_on,'last_serviced_on',p_last_serviced_on);
  result jsonb;
  appliance public.customer_appliances%rowtype;
  normalized_label text := salahly_private.maintenance_trim(p_label);
  normalized_brand text := nullif(salahly_private.maintenance_trim(p_brand),'');
  normalized_model text := nullif(salahly_private.maintenance_trim(p_model),'');
  saved timestamptz;
begin
  owner_id := salahly_private.lock_maintenance_owner();
  result := salahly_private.maintenance_operation_result(owner_id,p_operation_id,'save_appliance',p_id,payload);
  if result is not null then return result; end if;
  if not salahly_private.request_customer_is_self(owner_id) then
    raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  select * into appliance from public.customer_appliances where id = p_id;
  if found and appliance.customer_id <> owner_id then raise exception using message = 'maintenance.errors.not_found'; end if;
  if p_expected_revision is null or p_expected_revision < 0 then raise exception using message = 'maintenance.errors.invalid'; end if;
  if (appliance.id is null and p_expected_revision <> 0)
    or (appliance.id is not null and (appliance.revision <> p_expected_revision or appliance.revision = 2147483647)) then
    raise exception using message = 'maintenance.errors.conflict'; end if;
  if appliance.archived_at is not null then raise exception using message = 'maintenance.errors.status'; end if;
  saved := greatest(pg_catalog.clock_timestamp(),appliance.updated_at + interval '1 microsecond');
  if p_installed_on > (pg_catalog.clock_timestamp() at time zone 'UTC')::date
    or p_last_serviced_on > (pg_catalog.clock_timestamp() at time zone 'UTC')::date
    or not salahly_private.maintenance_appliance_valid(p_appliance_type,normalized_label,normalized_brand,normalized_model,p_installed_on,p_last_serviced_on,
    coalesce(appliance.revision,0)+1,coalesce(appliance.created_at,saved),saved,null) then
    raise exception using message = 'maintenance.errors.invalid'; end if;
  perform salahly_private.begin_maintenance_write(owner_id,'save_appliance',p_id);
  if appliance.id is null then
    insert into public.customer_appliances(id,customer_id,appliance_type,label,brand,model,installed_on,last_serviced_on,revision,created_at,updated_at)
      values(p_id,owner_id,p_appliance_type,normalized_label,normalized_brand,normalized_model,p_installed_on,p_last_serviced_on,1,saved,saved);
  else
    update public.customer_appliances set appliance_type = p_appliance_type,label = normalized_label,
      brand = normalized_brand,model = normalized_model,installed_on = p_installed_on,
      last_serviced_on = p_last_serviced_on,revision = revision+1,updated_at = saved where id = p_id;
  end if;
  return salahly_private.finish_maintenance_write(owner_id,p_operation_id,'save_appliance',p_id,payload,
    pg_catalog.jsonb_build_object('item',salahly_private.maintenance_appliance_snapshot(p_id)));
exception when others then perform salahly_private.maintenance_raise(sqlstate,sqlerrm);
end;
$function$;

create or replace function public.archive_customer_appliance(p_id uuid, p_operation_id uuid, p_expected_revision integer)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  owner_id uuid;
  payload jsonb := pg_catalog.jsonb_build_object('expected_revision',p_expected_revision);
  result jsonb;
  appliance public.customer_appliances%rowtype;
  saved timestamptz;
begin
  owner_id := salahly_private.lock_maintenance_owner();
  result := salahly_private.maintenance_operation_result(owner_id,p_operation_id,'archive_appliance',p_id,payload);
  if result is not null then return result; end if;
  if not salahly_private.request_customer_is_self(owner_id) then
    raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  select * into appliance from public.customer_appliances where id = p_id and customer_id = owner_id;
  if not found then raise exception using message = 'maintenance.errors.not_found'; end if;
  if p_expected_revision is null or p_expected_revision < 1 then raise exception using message = 'maintenance.errors.invalid'; end if;
  if appliance.revision <> p_expected_revision or appliance.revision = 2147483647 then
    raise exception using message = 'maintenance.errors.conflict'; end if;
  if appliance.archived_at is not null then raise exception using message = 'maintenance.errors.status'; end if;
  saved := greatest(pg_catalog.clock_timestamp(),appliance.updated_at + interval '1 microsecond');
  perform salahly_private.begin_maintenance_write(owner_id,'archive_appliance',p_id);
  update public.customer_appliances set archived_at = saved,updated_at = saved,revision = revision+1 where id = p_id;
  return salahly_private.finish_maintenance_write(owner_id,p_operation_id,'archive_appliance',p_id,payload,
    pg_catalog.jsonb_build_object('item',salahly_private.maintenance_appliance_snapshot(p_id)));
exception when others then perform salahly_private.maintenance_raise(sqlstate,sqlerrm);
end;
$function$;

create or replace function public.get_provider_rate_profile()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  provider uuid := auth.uid();
begin
  if provider is null or (not salahly_private.provider_is_self(provider)
    and not exists(select 1 from public.provider_rate_cards where provider_id = provider)) then
    raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  return pg_catalog.jsonb_build_object('provider_id',provider,'can_publish',exists(
    select 1 from public.maintenance_appliance_types t join public.service_categories c on c.slug = t.category_slug
      join public.provider_skills s on s.category_id = c.id and s.user_id = provider
      where t.is_active and c.is_active and salahly_private.marketplace_provider_eligible(provider,c.id)),
    'eligible_types',coalesce((select pg_catalog.jsonb_agg(t.appliance_type order by t.appliance_type collate pg_catalog."C")
      from public.maintenance_appliance_types t join public.service_categories c on c.slug = t.category_slug
        join public.provider_skills s on s.category_id = c.id and s.user_id = provider
        where t.is_active and c.is_active),'[]'::jsonb),
    'service_areas',coalesce((select pg_catalog.jsonb_agg(label order by position) from public.provider_service_areas
      where user_id = provider),'[]'::jsonb),
    'cards',coalesce((select pg_catalog.jsonb_agg(salahly_private.maintenance_rate_snapshot(id) order by created_at,id)
      from (select id,created_at from public.provider_rate_cards where provider_id = provider order by created_at,id limit 50) c),'[]'::jsonb));
exception when others then perform salahly_private.maintenance_raise(sqlstate,sqlerrm);
end;
$function$;

create or replace function public.save_provider_rate_card(
  p_id uuid, p_operation_id uuid, p_expected_revision integer, p_appliance_type text, p_city text,
  p_inspection_fee_minor integer, p_inclusions text, p_exclusions text, p_scope_rates jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  provider uuid;
  payload jsonb := pg_catalog.jsonb_build_object('expected_revision',p_expected_revision,'appliance_type',p_appliance_type,
    'city',p_city,'inspection_fee_minor',p_inspection_fee_minor,'inclusions',p_inclusions,'exclusions',p_exclusions,'scope_rates',p_scope_rates);
  result jsonb;
  card public.provider_rate_cards%rowtype;
  category uuid;
  canonical_city text;
  normalized_inclusions text := salahly_private.maintenance_trim(p_inclusions);
  normalized_exclusions text := salahly_private.maintenance_trim(p_exclusions);
  rates jsonb;
  saved timestamptz;
begin
  provider := salahly_private.lock_maintenance_owner();
  result := salahly_private.maintenance_operation_result(provider,p_operation_id,'save_rate',p_id,payload);
  if result is not null then return result; end if;
  if not salahly_private.provider_is_self(provider) then
    raise exception using errcode = '42501', message = 'maintenance.errors.access'; end if;
  select * into card from public.provider_rate_cards where id = p_id;
  if found and card.provider_id <> provider then raise exception using message = 'maintenance.errors.not_found'; end if;
  if p_expected_revision is null or p_expected_revision < 0 then raise exception using message = 'maintenance.errors.invalid'; end if;
  if (card.id is null and p_expected_revision <> 0)
    or (card.id is not null and (card.revision <> p_expected_revision or card.revision = 2147483647)) then
    raise exception using message = 'maintenance.errors.conflict'; end if;
  if card.id is not null and (card.appliance_type is distinct from p_appliance_type
    or pg_catalog.lower(card.city) is distinct from pg_catalog.lower(salahly_private.maintenance_trim(p_city))) then
    raise exception using message = 'maintenance.errors.conflict'; end if;
  -- Foundation profile BEFORE deterministically ordered category locks, as M5.
  perform c.id from public.service_categories c join public.maintenance_appliance_types t on t.category_slug = c.slug
    where t.appliance_type = p_appliance_type order by c.id for share of c;
  perform 1 from public.maintenance_appliance_types where appliance_type = p_appliance_type for share;
  select c.id into category from public.maintenance_appliance_types t join public.service_categories c on c.slug = t.category_slug
    join public.provider_skills s on s.category_id = c.id and s.user_id = provider
    where t.appliance_type = p_appliance_type and t.is_active and c.is_active;
  if category is null then raise exception using message = 'maintenance.errors.category'; end if;
  select label into canonical_city from public.provider_service_areas where user_id = provider
    and pg_catalog.lower(salahly_private.maintenance_trim(label)) = pg_catalog.lower(salahly_private.maintenance_trim(p_city));
  if canonical_city is null then raise exception using message = 'maintenance.errors.city'; end if;
  -- Retain the ORIGINAL identity spelling when the owner later changes casing.
  canonical_city := coalesce(card.city,canonical_city);
  if p_inspection_fee_minor is null or p_inspection_fee_minor not between 1 and 100000000 then
    raise exception using message = 'maintenance.errors.price'; end if;
  if normalized_inclusions is null or pg_catalog.char_length(normalized_inclusions) not between 10 and 1000
    or normalized_exclusions is null or pg_catalog.char_length(normalized_exclusions) > 1000 then
    raise exception using message = 'maintenance.errors.inclusions'; end if;
  rates := salahly_private.normalize_maintenance_scope_rates(p_appliance_type,p_scope_rates);
  perform s.scope_code from public.maintenance_scopes s join pg_catalog.jsonb_array_elements(rates) r
    on s.scope_code = r.value ->> 'scope_code' order by s.scope_code collate pg_catalog."C" for share of s;
  if exists(select 1 from pg_catalog.jsonb_array_elements(rates) r where not exists(
    select 1 from public.maintenance_scopes s where s.scope_code = r.value ->> 'scope_code' and s.is_active)) then
    raise exception using message = 'maintenance.errors.scope'; end if;
  saved := greatest(pg_catalog.clock_timestamp(),card.updated_at + interval '1 microsecond');
  perform salahly_private.begin_maintenance_write(provider,'save_rate',p_id);
  if card.id is null then
    insert into public.provider_rate_cards(id,provider_id,appliance_type,city,inspection_fee_minor,inclusions,exclusions,
      scope_rates,currency,revision,is_active,created_at,updated_at)
      values(p_id,provider,p_appliance_type,canonical_city,p_inspection_fee_minor,normalized_inclusions,normalized_exclusions,rates,'EGP',1,false,saved,saved);
  else
    update public.provider_rate_cards set inspection_fee_minor = p_inspection_fee_minor,
      inclusions = normalized_inclusions,exclusions = normalized_exclusions,
      scope_rates = rates,revision = revision+1,updated_at = saved where id = p_id;
  end if;
  return salahly_private.finish_maintenance_write(provider,p_operation_id,'save_rate',p_id,payload,
    pg_catalog.jsonb_build_object('item',salahly_private.maintenance_rate_snapshot(p_id)));
exception when others then perform salahly_private.maintenance_raise(sqlstate,sqlerrm);
end;
$function$;

create or replace function public.publish_provider_rate_card(
  p_id uuid, p_operation_id uuid, p_expected_revision integer, p_valid_days integer default 30
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  provider uuid;
  payload jsonb := pg_catalog.jsonb_build_object('expected_revision',p_expected_revision,'valid_days',p_valid_days);
  result jsonb;
  card public.provider_rate_cards%rowtype;
  category uuid;
  new_version_id uuid := pg_catalog.gen_random_uuid();
  published timestamptz;
begin
  provider := salahly_private.lock_maintenance_owner();
  result := salahly_private.maintenance_operation_result(provider,p_operation_id,'publish_rate',p_id,payload);
  if result is not null then return result; end if;
  select * into card from public.provider_rate_cards where id = p_id and provider_id = provider;
  if not found then raise exception using message = 'maintenance.errors.not_found'; end if;
  if p_expected_revision is null or p_expected_revision < 1 or p_valid_days is null or p_valid_days not between 1 and 365 then
    raise exception using message = 'maintenance.errors.invalid'; end if;
  if card.revision <> p_expected_revision or card.revision = 2147483647 then raise exception using message = 'maintenance.errors.conflict'; end if;
  perform c.id from public.service_categories c join public.maintenance_appliance_types t on t.category_slug = c.slug
    where t.appliance_type = card.appliance_type order by c.id for share of c;
  perform 1 from public.maintenance_appliance_types where appliance_type = card.appliance_type for share;
  perform s.scope_code from public.maintenance_scopes s join pg_catalog.jsonb_array_elements(card.scope_rates) r
    on s.scope_code = r.value ->> 'scope_code' order by s.scope_code collate pg_catalog."C" for share of s;
  select c.id into category from public.maintenance_appliance_types t join public.service_categories c on c.slug = t.category_slug
    where t.appliance_type = card.appliance_type and t.is_active and c.is_active;
  if category is null or not salahly_private.marketplace_provider_eligible(provider,category,card.city) then
    raise exception using message = 'maintenance.errors.ineligible'; end if;
  if exists(select 1 from pg_catalog.jsonb_array_elements(card.scope_rates) r where not exists(
    select 1 from public.maintenance_scopes s where s.scope_code = r.value ->> 'scope_code' and s.is_active)) then
    raise exception using message = 'maintenance.errors.scope'; end if;
  published := greatest(pg_catalog.clock_timestamp(),card.updated_at + interval '1 microsecond');
  perform salahly_private.begin_maintenance_write(provider,'publish_rate',p_id);
  insert into public.provider_rate_versions(id,card_id,provider_id,appliance_type,city,inspection_fee_minor,inclusions,exclusions,
    currency,revision,published_at,valid_until,source_kind) values(new_version_id,card.id,provider,card.appliance_type,card.city,
      card.inspection_fee_minor,card.inclusions,card.exclusions,'EGP',card.revision+1,published,
      published + p_valid_days * interval '24 hours','provider_declared');
  insert into public.provider_rate_version_scopes(version_id,scope_code,min_amount_minor,max_amount_minor)
    select new_version_id,value ->> 'scope_code',(value ->> 'min_amount_minor')::integer,
      (value ->> 'max_amount_minor')::integer from pg_catalog.jsonb_array_elements(card.scope_rates);
  update public.provider_rate_cards set revision = revision+1,is_active = true,
    published_version_id = new_version_id,updated_at = published where id = p_id;
  return salahly_private.finish_maintenance_write(provider,p_operation_id,'publish_rate',p_id,payload,
    pg_catalog.jsonb_build_object('item',salahly_private.maintenance_rate_snapshot(p_id)));
exception when others then perform salahly_private.maintenance_raise(sqlstate,sqlerrm);
end;
$function$;

create or replace function public.withdraw_provider_rate_card(p_id uuid, p_operation_id uuid, p_expected_revision integer)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  provider uuid;
  payload jsonb := pg_catalog.jsonb_build_object('expected_revision',p_expected_revision);
  result jsonb;
  card public.provider_rate_cards%rowtype;
begin
  provider := salahly_private.lock_maintenance_owner();
  result := salahly_private.maintenance_operation_result(provider,p_operation_id,'withdraw_rate',p_id,payload);
  if result is not null then return result; end if;
  -- Immutable ownership, not current role, skill, verification, category, or area.
  select * into card from public.provider_rate_cards where id = p_id and provider_id = provider;
  if not found then raise exception using message = 'maintenance.errors.not_found'; end if;
  if p_expected_revision is null or p_expected_revision < 1 then raise exception using message = 'maintenance.errors.invalid'; end if;
  if card.revision <> p_expected_revision or card.revision = 2147483647 then raise exception using message = 'maintenance.errors.conflict'; end if;
  perform salahly_private.begin_maintenance_write(provider,'withdraw_rate',p_id);
  update public.provider_rate_cards set revision = revision+1,is_active = false,
    updated_at = greatest(pg_catalog.clock_timestamp(),updated_at + interval '1 microsecond') where id = p_id;
  return salahly_private.finish_maintenance_write(provider,p_operation_id,'withdraw_rate',p_id,payload,
    pg_catalog.jsonb_build_object('item',salahly_private.maintenance_rate_snapshot(p_id)));
exception when others then perform salahly_private.maintenance_raise(sqlstate,sqlerrm);
end;
$function$;

-- Structural backstops are checked on every whole-file replay AND by the tests.
create or replace function salahly_private.validate_maintenance_integrity()
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  expected record;
  names text[];
  types text[];
  nullability boolean[];
  relation_oid oid;
begin
  for expected in select * from (values
    ('maintenance_appliance_types',array['appliance_type','category_slug','is_active'],array['text','text','boolean'],array[true,true,true],4),
    ('maintenance_scopes',array['scope_code','appliance_type','is_active'],array['text','text','boolean'],array[true,true,true],3),
    ('customer_appliances',array['id','customer_id','appliance_type','label','brand','model','installed_on','last_serviced_on','revision','created_at','updated_at','archived_at'],
      array['uuid','uuid','text','text','text','text','date','date','integer','timestamp with time zone','timestamp with time zone','timestamp with time zone'],
      array[true,true,true,true,false,false,false,false,true,true,true,false],4),
    ('provider_rate_cards',array['id','provider_id','appliance_type','city','inspection_fee_minor','inclusions','exclusions','scope_rates','currency','revision','is_active','created_at','updated_at','published_version_id'],
      array['uuid','uuid','text','text','integer','text','text','jsonb','text','integer','boolean','timestamp with time zone','timestamp with time zone','uuid'],
      array[true,true,true,true,true,true,true,true,true,true,true,true,true,false],7),
    ('provider_rate_versions',array['id','card_id','provider_id','appliance_type','city','inspection_fee_minor','inclusions','exclusions','currency','revision','published_at','valid_until','source_kind'],
      array['uuid','uuid','uuid','text','text','integer','text','text','text','integer','timestamp with time zone','timestamp with time zone','text'],
      array[true,true,true,true,true,true,true,true,true,true,true,true,true],6),
    ('provider_rate_version_scopes',array['version_id','scope_code','min_amount_minor','max_amount_minor'],array['uuid','text','integer','integer'],array[true,true,true,true],4),
    ('maintenance_operations',array['owner_id','operation_id','kind','resource_id','payload','payload_fingerprint','result','created_at'],
      array['uuid','uuid','text','uuid','jsonb','text','jsonb','timestamp with time zone'],array[true,true,true,true,true,true,true,true],3),
    ('maintenance_write_commands',array['backend_pid','transaction_id','owner_id','kind','resource_id','token'],
      array['integer','bigint','uuid','text','uuid','uuid'],array[true,true,true,true,true,true],3)
  ) shape(relation_name,names,types,nullability,constraint_count) loop
    relation_oid := pg_catalog.to_regclass('public.' || expected.relation_name);
    if relation_oid is null then raise exception using message = 'maintenance.errors.invalid'; end if;
    select pg_catalog.array_agg(attname::text order by attnum),pg_catalog.array_agg(pg_catalog.format_type(atttypid,atttypmod) order by attnum),
      pg_catalog.array_agg(attnotnull order by attnum) into names,types,nullability
      from pg_catalog.pg_attribute where attrelid = relation_oid and attnum > 0 and not attisdropped;
    if names is distinct from expected.names or types is distinct from expected.types or nullability is distinct from expected.nullability
      or not exists(select 1 from pg_catalog.pg_class where oid = relation_oid and relkind = 'r')
      or (select count(*) from pg_catalog.pg_constraint where conrelid = relation_oid and contype in ('p','u','f','c')
        and convalidated and not condeferrable) <> expected.constraint_count then
      raise exception using message = 'maintenance.errors.invalid'; end if;
    if (select count(*) from pg_catalog.pg_policy where polrelid = relation_oid) <> 1
      or not exists(select 1 from pg_catalog.pg_policy where polrelid = relation_oid
        and polname = 'salahly_' || expected.relation_name || '_client_deny' and not polpermissive and polcmd = '*'
        and polroles = (select pg_catalog.array_agg(oid order by oid) from pg_catalog.pg_roles where rolname in ('anon','authenticated'))
        and pg_catalog.pg_get_expr(polqual,polrelid) = 'false' and pg_catalog.pg_get_expr(polwithcheck,polrelid) = 'false') then
      raise exception using message = 'maintenance.errors.invalid'; end if;
  end loop;
  -- Compare exact constraint definitions, not just names/counts. Static SQL
  -- expressions are normalized by PostgreSQL in the same catalog representation.
  for expected in select * from (values
    ('maintenance_appliance_types','maintenance_appliance_types_mapping_check','(((appliance_type = ''washing_machine''::text) AND (category_slug = ''appliance_repair''::text)) OR ((appliance_type = ''air_conditioner''::text) AND (category_slug = ''air_conditioning''::text)))'),
    ('customer_appliances','customer_appliances_values_check','salahly_private.maintenance_appliance_valid(appliance_type, label, brand, model, installed_on, last_serviced_on, revision, created_at, updated_at, archived_at)'),
    ('provider_rate_cards','provider_rate_cards_values_check','salahly_private.maintenance_rate_values_valid(appliance_type, city, inspection_fee_minor, inclusions, exclusions, scope_rates, currency)'),
    ('provider_rate_versions','provider_rate_versions_values_check','salahly_private.maintenance_rate_values_valid(appliance_type, city, inspection_fee_minor, inclusions, exclusions, ''[]''::jsonb, currency)'),
    ('maintenance_scopes','maintenance_scopes_type_check','((salahly_private.maintenance_scope_type(scope_code) IS NOT NULL) AND (appliance_type = salahly_private.maintenance_scope_type(scope_code)))'),
    ('provider_rate_cards','provider_rate_cards_state_check','((revision >= 1) AND isfinite(created_at) AND isfinite(updated_at) AND (updated_at >= created_at) AND ((NOT is_active) OR (published_version_id IS NOT NULL)))'),
    ('provider_rate_versions','provider_rate_versions_publication_check','((revision >= 2) AND (source_kind = ''provider_declared''::text) AND isfinite(published_at) AND isfinite(valid_until) AND (valid_until >= (published_at + ''24:00:00''::interval)) AND (valid_until <= (published_at + ''8760:00:00''::interval)))'),
    ('provider_rate_version_scopes','provider_rate_version_scopes_price_check','(((min_amount_minor >= 1) AND (min_amount_minor <= 100000000)) AND ((max_amount_minor >= min_amount_minor) AND (max_amount_minor <= 100000000)))'),
    ('maintenance_operations','maintenance_operations_values_check','((kind = ANY (ARRAY[''save_appliance''::text, ''archive_appliance''::text, ''save_rate''::text, ''publish_rate''::text, ''withdraw_rate''::text])) AND (jsonb_typeof(payload) = ''object''::text) AND (payload_fingerprint = md5((payload)::text)) AND (jsonb_typeof(result) = ''object''::text) AND (result ? ''item''::text) AND ((result - ''item''::text) = ''{}''::jsonb) AND (jsonb_typeof((result -> ''item''::text)) = ''object''::text) AND isfinite(created_at))'),
    ('maintenance_write_commands','maintenance_write_commands_values_check','((backend_pid > 0) AND (transaction_id > 0) AND (kind = ANY (ARRAY[''save_appliance''::text, ''archive_appliance''::text, ''save_rate''::text, ''publish_rate''::text, ''withdraw_rate''::text])))')
  ) backstop(relation_name,constraint_name,expression) loop
    if not exists(select 1 from pg_catalog.pg_constraint where conrelid = ('public.' || expected.relation_name)::regclass
      and conname = expected.constraint_name and contype = 'c' and convalidated and not condeferrable
      and pg_catalog.pg_get_expr(conbin,conrelid) = expected.expression) then
      raise exception using message = 'maintenance.errors.invalid'; end if;
  end loop;
  for expected in select * from (values
    ('maintenance_appliance_types',array[2]::smallint[]),('provider_rate_cards',array[1,2,3,4]::smallint[]),
    ('provider_rate_versions',array[1,2,3,4,5]::smallint[]),('provider_rate_versions',array[2,10]::smallint[])
  ) unique_shape(relation_name,key_columns) loop
    if not exists(select 1 from pg_catalog.pg_constraint where conrelid = ('public.' || expected.relation_name)::regclass
      and contype = 'u' and conkey = expected.key_columns and convalidated and not condeferrable) then
      raise exception using message = 'maintenance.errors.invalid'; end if;
  end loop;
  for expected in select * from (values
    ('customer_appliances',array[1]::smallint[]),('provider_rate_cards',array[1]::smallint[]),
    ('provider_rate_versions',array[1]::smallint[]),('provider_rate_version_scopes',array[1,2]::smallint[]),
    ('maintenance_operations',array[1,2]::smallint[]),('maintenance_write_commands',array[1]::smallint[]),
    ('maintenance_appliance_types',array[1]::smallint[]),('maintenance_scopes',array[1]::smallint[])
  ) key_shape(relation_name,key_columns) loop
    if not exists(select 1 from pg_catalog.pg_constraint where conrelid = ('public.' || expected.relation_name)::regclass
      and contype = 'p' and conkey = expected.key_columns and convalidated and not condeferrable) then
      raise exception using message = 'maintenance.errors.invalid'; end if;
  end loop;
  for expected in select * from (values
    ('maintenance_appliance_types',array[2]::smallint[],'service_categories',array[2]::smallint[]),
    ('maintenance_scopes',array[2]::smallint[],'maintenance_appliance_types',array[1]::smallint[]),
    ('customer_appliances',array[2]::smallint[],'profiles',array[1]::smallint[]),
    ('customer_appliances',array[3]::smallint[],'maintenance_appliance_types',array[1]::smallint[]),
    ('provider_rate_cards',array[2]::smallint[],'provider_profiles',array[1]::smallint[]),
    ('provider_rate_cards',array[3]::smallint[],'maintenance_appliance_types',array[1]::smallint[]),
    ('provider_rate_cards',array[14,1,2,3,4]::smallint[],'provider_rate_versions',array[1,2,3,4,5]::smallint[]),
    ('provider_rate_versions',array[2,3,4,5]::smallint[],'provider_rate_cards',array[1,2,3,4]::smallint[]),
    ('provider_rate_version_scopes',array[1]::smallint[],'provider_rate_versions',array[1]::smallint[]),
    ('provider_rate_version_scopes',array[2]::smallint[],'maintenance_scopes',array[1]::smallint[]),
    ('maintenance_operations',array[1]::smallint[],'profiles',array[1]::smallint[]),
    ('maintenance_write_commands',array[3]::smallint[],'profiles',array[1]::smallint[])
  ) foreign_shape(relation_name,key_columns,target,target_columns) loop
    if not exists(select 1 from pg_catalog.pg_constraint where conrelid = ('public.' || expected.relation_name)::regclass
      and contype = 'f' and conkey = expected.key_columns and confrelid = ('public.' || expected.target)::regclass
      and confkey = expected.target_columns and confdeltype = 'r' and confmatchtype = 's'
      and confupdtype = case when expected.relation_name = 'maintenance_appliance_types' then 'r'::"char" else 'a'::"char" end
      and convalidated and not condeferrable) then
      raise exception using message = 'maintenance.errors.invalid'; end if;
  end loop;
  for expected in select * from (values
    ('maintenance_appliance_types',0),('maintenance_scopes',0),('maintenance_write_commands',0),
    ('customer_appliances',2),('provider_rate_cards',2),('provider_rate_versions',2),
    ('provider_rate_version_scopes',2),('maintenance_operations',2)
  ) trigger_shape(relation_name,trigger_count) loop
    relation_oid := ('public.' || expected.relation_name)::regclass;
    if (select count(*) from pg_catalog.pg_trigger where tgrelid = relation_oid and not tgisinternal) <> expected.trigger_count
      or (expected.trigger_count = 2 and not (
        exists(select 1 from pg_catalog.pg_trigger where tgrelid = relation_oid and tgname = 'salahly_maintenance_record_guard'
          and not tgisinternal and tgtype = 31 and tgenabled = 'O' and tgnargs = 0 and tgqual is null
          and tgfoid = 'salahly_private.guard_maintenance_record()'::regprocedure)
        and exists(select 1 from pg_catalog.pg_trigger where tgrelid = relation_oid and tgname = 'salahly_maintenance_truncate_guard'
          and not tgisinternal and tgtype = 34 and tgenabled = 'O' and tgnargs = 0 and tgqual is null
          and tgfoid = 'salahly_private.guard_maintenance_record()'::regprocedure))) then
      raise exception using message = 'maintenance.errors.invalid'; end if;
  end loop;
  if (select count(*) from public.maintenance_appliance_types) <> 2 or (select count(*) from public.maintenance_scopes) <> 4
    or exists(select 1 from public.maintenance_appliance_types where not ((appliance_type = 'washing_machine' and category_slug = 'appliance_repair')
      or (appliance_type = 'air_conditioner' and category_slug = 'air_conditioning')))
    or exists(select 1 from public.maintenance_scopes where appliance_type is distinct from salahly_private.maintenance_scope_type(scope_code))
    or exists(select 1 from public.customer_appliances where not salahly_private.maintenance_appliance_valid(
      appliance_type,label,brand,model,installed_on,last_serviced_on,revision,created_at,updated_at,archived_at))
    or exists(select 1 from public.provider_rate_cards where not salahly_private.maintenance_rate_values_valid(
      appliance_type,city,inspection_fee_minor,inclusions,exclusions,scope_rates,currency)
      or revision < 1 or not pg_catalog.isfinite(created_at) or not pg_catalog.isfinite(updated_at) or updated_at < created_at
      or (is_active and published_version_id is null))
    or exists(select 1 from public.provider_rate_versions where not salahly_private.maintenance_rate_values_valid(
      appliance_type,city,inspection_fee_minor,inclusions,exclusions,'[]'::jsonb,currency)
      or revision < 2 or source_kind <> 'provider_declared' or not pg_catalog.isfinite(published_at) or not pg_catalog.isfinite(valid_until)
      or valid_until < published_at + interval '24 hours' or valid_until > published_at + interval '8760 hours')
    or exists(select 1 from public.provider_rate_version_scopes where min_amount_minor not between 1 and 100000000
      or max_amount_minor not between min_amount_minor and 100000000)
    or exists(select 1 from public.customer_appliances group by customer_id having count(*) filter(where archived_at is null) > 50)
    or exists(select 1 from public.provider_rate_cards group by provider_id having count(*) > 50)
    or exists(select 1 from public.provider_rate_versions v join public.provider_rate_cards c on c.id = v.card_id
      where v.revision > c.revision or v.published_at < c.created_at)
    or exists(select 1 from public.provider_rate_cards c left join lateral(select id,revision,published_at from public.provider_rate_versions
      where card_id = c.id order by revision desc limit 1) latest on true
      where c.published_version_id is distinct from latest.id or latest.revision > c.revision or latest.published_at > c.updated_at)
    or exists(select 1 from public.provider_rate_version_scopes s join public.provider_rate_versions v on v.id = s.version_id
      where salahly_private.maintenance_scope_type(s.scope_code) is distinct from v.appliance_type)
    or exists(select 1 from public.provider_rate_version_scopes group by version_id having count(*) > 2)
    or exists(select 1 from public.provider_rate_versions v where not exists(select 1 from public.maintenance_operations o
      where o.owner_id = v.provider_id and o.resource_id = v.card_id and o.kind = 'publish_rate'
        and o.result #> '{item,published_version}' = salahly_private.maintenance_version_snapshot(v.id)
        and o.result #> '{item,revision}' = pg_catalog.to_jsonb(v.revision) and o.result #> '{item,is_active}' = 'true'::jsonb))
    or exists(select 1 from public.maintenance_write_commands) then
    raise exception using message = 'maintenance.errors.invalid'; end if;
end;
$function$;

-- Deliberate ACL/RLS repair, never policy/schema repair. No old table/routine
-- grants, policies, columns, quote/job eligibility, or verification are modified.
create or replace function salahly_private.restore_maintenance_security()
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  relation_name text;
  columns text;
  routine_name text;
begin
  perform salahly_private.validate_maintenance_integrity();
  foreach relation_name in array array['maintenance_appliance_types','maintenance_scopes','customer_appliances','provider_rate_cards',
    'provider_rate_versions','provider_rate_version_scopes','maintenance_operations','maintenance_write_commands'] loop
    execute pg_catalog.format('alter table public.%I owner to postgres',relation_name);
    execute pg_catalog.format('alter table public.%I enable row level security',relation_name);
    execute pg_catalog.format('alter table public.%I force row level security',relation_name);
    execute pg_catalog.format('revoke all privileges on table public.%I from public, anon, authenticated, service_role',relation_name);
    select pg_catalog.string_agg(pg_catalog.quote_ident(attname),',' order by attnum) into columns
      from pg_catalog.pg_attribute where attrelid = ('public.' || relation_name)::regclass and attnum > 0 and not attisdropped;
    execute pg_catalog.format('revoke all privileges (%s) on public.%I from public, anon, authenticated, service_role',columns,relation_name);
  end loop;
  foreach routine_name in array array[
    'salahly_private.maintenance_trim(text)','salahly_private.maintenance_utc(timestamptz)','salahly_private.maintenance_scope_type(text)',
    'salahly_private.normalize_maintenance_scope_rates(text,jsonb)',
    'salahly_private.maintenance_appliance_valid(text,text,text,text,date,date,integer,timestamptz,timestamptz,timestamptz)',
    'salahly_private.maintenance_rate_values_valid(text,text,integer,text,text,jsonb,text)',
    'salahly_private.maintenance_raise(text,text)','salahly_private.lock_maintenance_owner()',
    'salahly_private.maintenance_operation_result(uuid,uuid,text,uuid,jsonb)',
    'salahly_private.begin_maintenance_write(uuid,text,uuid)','salahly_private.maintenance_write_allowed(uuid,text,uuid)',
    'salahly_private.finish_maintenance_write(uuid,uuid,text,uuid,jsonb,jsonb)',
    'salahly_private.maintenance_appliance_snapshot(uuid)','salahly_private.maintenance_rate_snapshot(uuid)',
    'salahly_private.maintenance_version_snapshot(uuid)','salahly_private.guard_maintenance_record()',
    'salahly_private.maintenance_rate_applicable(uuid)','salahly_private.validate_maintenance_integrity()',
    'salahly_private.restore_maintenance_security()',
    'public.get_maintenance_catalog()','public.get_customer_appliances()',
    'public.save_customer_appliance(uuid,uuid,integer,text,text,text,text,date,date)',
    'public.archive_customer_appliance(uuid,uuid,integer)','public.get_provider_rate_profile()',
    'public.save_provider_rate_card(uuid,uuid,integer,text,text,integer,text,text,jsonb)',
    'public.publish_provider_rate_card(uuid,uuid,integer,integer)','public.withdraw_provider_rate_card(uuid,uuid,integer)'
  ] loop
    execute pg_catalog.format('alter function %s owner to postgres',routine_name::regprocedure);
    execute pg_catalog.format('revoke all privileges on function %s from public, anon, authenticated, service_role',routine_name::regprocedure);
    if pg_catalog.left(routine_name,7) = 'public.' then
      execute pg_catalog.format('grant execute on function %s to authenticated',routine_name::regprocedure);
    end if;
  end loop;
end;
$function$;

do $install_guards$
declare
  relation_name text;
begin
  foreach relation_name in array array['maintenance_appliance_types','maintenance_scopes','customer_appliances','provider_rate_cards',
    'provider_rate_versions','provider_rate_version_scopes','maintenance_operations','maintenance_write_commands'] loop
    execute pg_catalog.format('drop policy if exists %I on public.%I','salahly_' || relation_name || '_client_deny',relation_name);
    execute pg_catalog.format('create policy %I on public.%I as restrictive for all to anon, authenticated using(false) with check(false)',
      'salahly_' || relation_name || '_client_deny',relation_name);
  end loop;
  foreach relation_name in array array['customer_appliances','provider_rate_cards','provider_rate_versions','provider_rate_version_scopes','maintenance_operations'] loop
    execute pg_catalog.format('drop trigger if exists salahly_maintenance_record_guard on public.%I',relation_name);
    execute pg_catalog.format('create trigger salahly_maintenance_record_guard before insert or update or delete on public.%I
      for each row execute function salahly_private.guard_maintenance_record()',relation_name);
    execute pg_catalog.format('drop trigger if exists salahly_maintenance_truncate_guard on public.%I',relation_name);
    execute pg_catalog.format('create trigger salahly_maintenance_truncate_guard before truncate on public.%I
      for each statement execute function salahly_private.guard_maintenance_record()',relation_name);
  end loop;
end;
$install_guards$;

alter function salahly_private.restore_maintenance_security() owner to postgres;
revoke all privileges on function salahly_private.restore_maintenance_security() from public, anon, authenticated, service_role;
select salahly_private.restore_maintenance_security();
commit;
