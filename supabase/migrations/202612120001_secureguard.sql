-- Salahly SecureGuard: security monitoring, detection and incident response.
--
-- This migration is additive. It does not weaken or replace existing business
-- authorization and it never stores credentials, JWTs, passwords, private
-- messages or full AI conversations. Clients cannot create trusted evidence,
-- cannot modify detection rules, and cannot read or change security records
-- unless the database verifies a security administrator.
--
-- Security administrators are deliberately stored outside public.profiles.role
-- so the existing customer/provider role model and its column grants remain
-- unchanged. Bootstrap the first administrator from the SQL editor/service
-- role with public.security_bootstrap_admin(<profile uuid>) or by inserting a
-- row into public.security_admins as postgres.
begin;
set local search_path = '';
set local standard_conforming_strings = on;

-- ---------------------------------------------------------------------------
-- Internal catalog and private counters. Nothing here is exposed to PostgREST.
-- ---------------------------------------------------------------------------
create table if not exists salahly_private.security_event_types (
  event_type text primary key,
  category text not null check (category in (
    'AUTHENTICATION', 'AUTHORIZATION', 'PRIVILEGE', 'RESOURCE', 'AI', 'STORAGE', 'ACCOUNT', 'SYSTEM'
  )),
  default_severity text not null check (default_severity in ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
  client_reportable boolean not null default false,
  description text not null
);
alter table salahly_private.security_event_types owner to postgres;
revoke all on table salahly_private.security_event_types from public, anon, authenticated, service_role;

insert into salahly_private.security_event_types
  (event_type, category, default_severity, client_reportable, description)
values
  ('AUTH_LOGIN_SUCCESS', 'AUTHENTICATION', 'LOW', false, 'Successful credential authentication.'),
  ('AUTH_LOGIN_FAILURE', 'AUTHENTICATION', 'MEDIUM', true, 'Failed credential authentication.'),
  ('AUTH_LOGOUT', 'AUTHENTICATION', 'LOW', false, 'User session ended.'),
  ('AUTH_PASSWORD_RECOVERY', 'AUTHENTICATION', 'MEDIUM', false, 'Password recovery was requested.'),
  ('ACCESS_DENIED', 'AUTHORIZATION', 'MEDIUM', false, 'A protected operation was denied.'),
  ('UNAUTHORIZED_RESOURCE_ACCESS', 'AUTHORIZATION', 'HIGH', false, 'A caller requested a resource it does not own.'),
  ('ROLE_CHANGE_ATTEMPT', 'PRIVILEGE', 'HIGH', false, 'A role or administrator change was attempted.'),
  ('ROLE_CHANGE_SUCCESS', 'PRIVILEGE', 'HIGH', false, 'A trusted role or administrator change completed.'),
  ('API_RATE_LIMIT', 'RESOURCE', 'MEDIUM', false, 'A configured server-side rate limit was exceeded.'),
  ('SUSPICIOUS_REQUEST', 'RESOURCE', 'MEDIUM', false, 'Trusted server-side counters observed abusive request volume.'),
  ('AI_INPUT_FLAGGED', 'AI', 'HIGH', false, 'The AI edge function observed a suspicious instruction pattern.'),
  ('STORAGE_ACCESS_DENIED', 'STORAGE', 'MEDIUM', false, 'A storage access was denied.'),
  ('ACCOUNT_SECURITY_CHANGE', 'ACCOUNT', 'MEDIUM', false, 'An account security attribute was changed by a trusted component.'),
  ('SECURITY_CONFIG_CHANGE', 'SYSTEM', 'HIGH', false, 'A SecureGuard detection rule was changed.')
on conflict (event_type) do nothing;

create table if not exists salahly_private.security_rate_windows (
  actor_id uuid not null,
  bucket text not null,
  window_started_at timestamptz not null,
  window_seconds integer not null check (window_seconds between 1 and 86400),
  hit_count integer not null check (hit_count between 0 and 1000000),
  last_hit_at timestamptz not null,
  primary key (actor_id, bucket)
);
alter table salahly_private.security_rate_windows owner to postgres;
revoke all on table salahly_private.security_rate_windows from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Exposed security records. RLS is enabled on every table.
-- ---------------------------------------------------------------------------
create table if not exists public.security_admins (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  granted_by uuid references public.profiles (id) on delete set null,
  granted_at timestamptz not null default pg_catalog.clock_timestamp(),
  note text,
  constraint security_admins_note_check check (note is null or pg_catalog.char_length(note) <= 300)
);
alter table public.security_admins owner to postgres;
alter table public.security_admins enable row level security;

create table if not exists public.security_events (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  event_type text not null references salahly_private.security_event_types (event_type) on delete restrict,
  actor_id uuid,
  target_type text,
  target_id text,
  source text not null,
  severity text not null check (severity in ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
  outcome text not null default 'UNKNOWN' check (outcome in ('SUCCESS', 'FAILURE', 'DENIED', 'UNKNOWN')),
  description text not null,
  metadata jsonb not null default '{}'::jsonb,
  correlation_id uuid,
  trust_level text not null default 'trusted' check (trust_level in ('trusted', 'platform', 'unverified')),
  source_event_id text,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint security_events_source_check check (
    source ~ '^[a-z][a-z0-9._-]{0,79}$'
  ),
  constraint security_events_target_type_check check (
    target_type is null or target_type ~ '^[a-z][a-z0-9._-]{0,79}$'
  ),
  constraint security_events_target_id_check check (
    target_id is null or pg_catalog.char_length(target_id) <= 200
  ),
  constraint security_events_description_check check (
    pg_catalog.char_length(description) between 1 and 500
  ),
  constraint security_events_metadata_check check (
    pg_catalog.jsonb_typeof(metadata) = 'object'
    and pg_catalog.pg_column_size(metadata) <= 8192
  ),
  constraint security_events_source_event_key unique (source, source_event_id)
);
alter table public.security_events owner to postgres;
alter table public.security_events enable row level security;

create table if not exists public.detection_rules (
  id text primary key,
  rule_name text not null unique,
  alert_type text not null,
  description text not null,
  event_type text not null references salahly_private.security_event_types (event_type) on delete restrict,
  threshold integer not null check (threshold between 1 and 10000),
  time_window_seconds integer not null check (time_window_seconds between 60 and 604800),
  severity text not null check (severity in ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
  enabled boolean not null default true,
  configuration jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint detection_rules_id_check check (id ~ '^R[0-9]{2}$'),
  constraint detection_rules_configuration_check check (
    pg_catalog.jsonb_typeof(configuration) = 'object'
    and pg_catalog.pg_column_size(configuration) <= 4096
  )
);
alter table public.detection_rules owner to postgres;
alter table public.detection_rules enable row level security;

create table if not exists public.security_alerts (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  event_id uuid not null references public.security_events (id) on delete restrict,
  rule_id text not null references public.detection_rules (id) on delete restrict,
  alert_type text not null,
  severity text not null check (severity in ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')),
  risk_score smallint not null check (risk_score between 0 and 100),
  title text not null,
  description text not null,
  status text not null default 'NEW' check (
    status in ('NEW', 'ACKNOWLEDGED', 'INVESTIGATING', 'RESOLVED', 'FALSE_POSITIVE')
  ),
  dedupe_key text not null,
  window_start timestamptz not null,
  score_explanation text not null,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  acknowledged_at timestamptz,
  resolved_at timestamptz,
  constraint security_alerts_title_check check (pg_catalog.char_length(title) between 1 and 160),
  constraint security_alerts_description_check check (pg_catalog.char_length(description) between 1 and 1000),
  constraint security_alerts_score_explanation_check check (
    pg_catalog.char_length(score_explanation) between 1 and 500
  ),
  constraint security_alerts_dedupe_key_check check (
    pg_catalog.char_length(dedupe_key) between 1 and 160
  ),
  constraint security_alerts_window_key unique (rule_id, dedupe_key, window_start),
  constraint security_alerts_acknowledged_check check (
    acknowledged_at is null or acknowledged_at >= created_at
  ),
  constraint security_alerts_resolved_check check (
    resolved_at is null or (resolved_at >= created_at
      and (acknowledged_at is null or resolved_at >= acknowledged_at))
  ),
  constraint security_alerts_status_times_check check (
    (status in ('NEW', 'ACKNOWLEDGED', 'INVESTIGATING') and resolved_at is null)
    or (status in ('RESOLVED', 'FALSE_POSITIVE') and resolved_at is not null)
  )
);
alter table public.security_alerts owner to postgres;
alter table public.security_alerts enable row level security;

create table if not exists public.incident_history (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  alert_id uuid not null references public.security_alerts (id) on delete restrict,
  administrator_id uuid not null,
  action text not null check (action in ('ACKNOWLEDGED', 'INVESTIGATING', 'RESOLVED', 'FALSE_POSITIVE', 'NOTE')),
  investigation_notes text,
  previous_status text,
  new_status text,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint incident_history_notes_check check (
    investigation_notes is null or pg_catalog.char_length(investigation_notes) between 1 and 2000
  ),
  constraint incident_history_status_check check (
    (previous_status is null or previous_status in ('NEW', 'ACKNOWLEDGED', 'INVESTIGATING', 'RESOLVED', 'FALSE_POSITIVE'))
    and (new_status is null or new_status in ('NEW', 'ACKNOWLEDGED', 'INVESTIGATING', 'RESOLVED', 'FALSE_POSITIVE'))
  ),
  constraint incident_history_shape_check check (
    (action = 'NOTE' and previous_status is null and new_status is null and investigation_notes is not null)
    or (action <> 'NOTE' and previous_status is not null and new_status is not null)
  )
);
alter table public.incident_history owner to postgres;
alter table public.incident_history enable row level security;

create table if not exists public.security_test_results (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  scenario_code text not null check (scenario_code in ('T01', 'T02', 'T03', 'T04', 'T05', 'T06')),
  environment text not null check (environment in ('local', 'staging', 'test')),
  passed boolean not null,
  details text not null,
  evidence jsonb not null default '{}'::jsonb,
  is_test_data boolean not null default true check (is_test_data = true),
  executed_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint security_test_results_details_check check (pg_catalog.char_length(details) between 1 and 1000),
  constraint security_test_results_evidence_check check (
    pg_catalog.jsonb_typeof(evidence) = 'object'
    and pg_catalog.pg_column_size(evidence) <= 4096
  )
);
alter table public.security_test_results owner to postgres;
alter table public.security_test_results enable row level security;

-- ---------------------------------------------------------------------------
-- Indexes for dashboard pagination, detection windows and deduplication.
-- ---------------------------------------------------------------------------
create index if not exists security_events_created_idx
  on public.security_events (created_at desc, id desc);
create index if not exists security_events_type_created_idx
  on public.security_events (event_type, created_at desc);
create index if not exists security_events_actor_created_idx
  on public.security_events (actor_id, created_at desc)
  where actor_id is not null;
create index if not exists security_events_severity_created_idx
  on public.security_events (severity, created_at desc);
create index if not exists security_events_correlation_idx
  on public.security_events (correlation_id)
  where correlation_id is not null;
create index if not exists security_alerts_status_created_idx
  on public.security_alerts (status, created_at desc);
create index if not exists security_alerts_severity_created_idx
  on public.security_alerts (severity, created_at desc);
create index if not exists security_alerts_created_idx
  on public.security_alerts (created_at desc, id desc);
create index if not exists incident_history_alert_created_idx
  on public.incident_history (alert_id, created_at, id);
create index if not exists security_test_results_executed_idx
  on public.security_test_results (executed_at desc);

-- ---------------------------------------------------------------------------
-- RLS. Every read is verified server-side. There are no client write policies.
-- The helper is defined before any policy expression references it.
-- ---------------------------------------------------------------------------
create or replace function public.security_is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1 from public.security_admins as admin where admin.user_id = auth.uid()
  );
$function$;
alter function public.security_is_admin() owner to postgres;
revoke all privileges on function public.security_is_admin() from public, anon, authenticated, service_role;
grant execute on function public.security_is_admin() to authenticated, service_role;

drop policy if exists secureguard_admins_select_self on public.security_admins;
create policy secureguard_admins_select_self on public.security_admins
  for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists secureguard_events_admin_select on public.security_events;
create policy secureguard_events_admin_select on public.security_events
  for select to authenticated
  using (public.security_is_admin());

drop policy if exists secureguard_alerts_admin_select on public.security_alerts;
create policy secureguard_alerts_admin_select on public.security_alerts
  for select to authenticated
  using (public.security_is_admin());

drop policy if exists secureguard_rules_admin_select on public.detection_rules;
create policy secureguard_rules_admin_select on public.detection_rules
  for select to authenticated
  using (public.security_is_admin());

drop policy if exists secureguard_history_admin_select on public.incident_history;
create policy secureguard_history_admin_select on public.incident_history
  for select to authenticated
  using (public.security_is_admin());

drop policy if exists secureguard_test_results_admin_select on public.security_test_results;
create policy secureguard_test_results_admin_select on public.security_test_results
  for select to authenticated
  using (public.security_is_admin());

-- Supabase may have granted broad defaults in a hosted project. Clear table and
-- column grants, then allow administrators only through RLS-protected SELECT.
revoke all privileges on table
  public.security_admins, public.security_events, public.detection_rules,
  public.security_alerts, public.incident_history, public.security_test_results
  from public, anon, authenticated, service_role;
revoke all privileges (
  user_id, granted_by, granted_at, note
) on public.security_admins from public, anon, authenticated, service_role;
revoke all privileges (
  id, event_type, actor_id, target_type, target_id, source, severity, outcome,
  description, metadata, correlation_id, trust_level, source_event_id, created_at
) on public.security_events from public, anon, authenticated, service_role;
revoke all privileges (
  id, event_id, rule_id, alert_type, severity, risk_score, title, description,
  status, dedupe_key, window_start, score_explanation, created_at,
  acknowledged_at, resolved_at
) on public.security_alerts from public, anon, authenticated, service_role;
revoke all privileges (
  id, rule_name, alert_type, description, event_type, threshold,
  time_window_seconds, severity, enabled, configuration, created_at, updated_at
) on public.detection_rules from public, anon, authenticated, service_role;
revoke all privileges (
  id, alert_id, administrator_id, action, investigation_notes,
  previous_status, new_status, created_at
) on public.incident_history from public, anon, authenticated, service_role;
revoke all privileges (
  id, scenario_code, environment, passed, details, evidence, is_test_data, executed_at
) on public.security_test_results from public, anon, authenticated, service_role;

grant select on table public.security_events, public.security_alerts,
  public.detection_rules, public.incident_history, public.security_test_results
  to authenticated;
grant select (user_id, granted_at) on public.security_admins to authenticated;

-- ---------------------------------------------------------------------------
-- Helpers. Administrator checks use auth.uid() and the security_admins table;
-- they never read a client-supplied role value.
-- ---------------------------------------------------------------------------
create or replace function public.security_is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1 from public.security_admins as admin where admin.user_id = auth.uid()
  );
$function$;
alter function public.security_is_admin() owner to postgres;
revoke all privileges on function public.security_is_admin() from public, anon, authenticated, service_role;
grant execute on function public.security_is_admin() to authenticated, service_role;

create or replace function salahly_private.security_require_admin()
returns void
language plpgsql security definer set search_path = ''
as $function$
begin
  if not public.security_is_admin() then
    raise exception using errcode = '42501', message = 'security.errors.access';
  end if;
end;
$function$;
alter function salahly_private.security_require_admin() owner to postgres;
revoke all privileges on function salahly_private.security_require_admin() from public, anon, authenticated, service_role;
grant execute on function salahly_private.security_require_admin() to authenticated, service_role;

-- Redact credential-like strings and bound metadata. This is deliberately a
-- conservative sanitizer, not a claim that every sensitive value is caught.
create or replace function salahly_private.security_sanitize_text(p_value text)
returns text
language plpgsql immutable set search_path = ''
as $function$
declare
  cleaned text;
begin
  if p_value is null then return null; end if;
  cleaned := pg_catalog.regexp_replace(p_value, '[[:cntrl:]]', '', 'g');
  if pg_catalog.char_length(cleaned) > 240 then return '[redacted]'; end if;
  if cleaned ~* '(bearer[[:space:]]+[a-z0-9._~+/-]+=*|eyJ[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|(password|passwd|secret|api[_-]?key|access[_-]?token|refresh[_-]?token)[[:space:]]*[=:]|sb_secret_[a-z0-9]+)' then
    return '[redacted]';
  end if;
  return cleaned;
end;
$function$;
alter function salahly_private.security_sanitize_text(text) owner to postgres;
revoke all privileges on function salahly_private.security_sanitize_text(text) from public, anon, authenticated, service_role;

create or replace function salahly_private.security_sanitize_value(p_value jsonb, p_depth integer)
returns jsonb
language plpgsql immutable set search_path = ''
as $function$
declare
  result jsonb;
  item jsonb;
  entry record;
  item_index integer := 0;
begin
  if p_value is null or pg_catalog.jsonb_typeof(p_value) = 'null' then return null; end if;
  if pg_catalog.jsonb_typeof(p_value) = 'string' then
    return pg_catalog.to_jsonb(salahly_private.security_sanitize_text(p_value #>> '{}'));
  end if;
  if pg_catalog.jsonb_typeof(p_value) in ('number', 'boolean') then return p_value; end if;
  if p_depth >= 2 then return to_jsonb('omitted'::text); end if;
  if pg_catalog.jsonb_typeof(p_value) = 'array' then
    result := '[]'::jsonb;
    for item in select * from pg_catalog.jsonb_array_elements(p_value) loop
      item_index := item_index + 1;
      exit when item_index > 10;
      result := result || pg_catalog.jsonb_build_array(
        salahly_private.security_sanitize_value(item, p_depth + 1)
      );
    end loop;
    return result;
  end if;
  if pg_catalog.jsonb_typeof(p_value) = 'object' then
    result := '{}'::jsonb;
    for entry in select * from pg_catalog.jsonb_each(p_value) loop
      item_index := item_index + 1;
      exit when item_index > 20;
      if entry.key ~ '^[a-z][a-z0-9_]{0,39}$'
        and entry.key !~ '(password|passwd|secret|token|jwt|authorization|cookie|api_key|apikey|email|phone|address|description|content|message|prompt|photo|image|body)' then
        result := result || pg_catalog.jsonb_build_object(
          entry.key,
          salahly_private.security_sanitize_value(entry.value, p_depth + 1)
        );
      end if;
    end loop;
    return result;
  end if;
  return to_jsonb('omitted'::text);
end;
$function$;
alter function salahly_private.security_sanitize_value(jsonb, integer) owner to postgres;
revoke all privileges on function salahly_private.security_sanitize_value(jsonb, integer) from public, anon, authenticated, service_role;

create or replace function salahly_private.security_sanitize_metadata(p_metadata jsonb)
returns jsonb
language plpgsql immutable set search_path = ''
as $function$
declare
  result jsonb;
begin
  if p_metadata is null then return '{}'::jsonb; end if;
  if pg_catalog.jsonb_typeof(p_metadata) <> 'object' then
    raise exception using errcode = '22023', message = 'security.errors.metadata';
  end if;
  result := salahly_private.security_sanitize_value(p_metadata, 0);
  if pg_catalog.pg_column_size(result) > 4096 then
    return pg_catalog.jsonb_build_object('truncated', true);
  end if;
  return result;
end;
$function$;
alter function salahly_private.security_sanitize_metadata(jsonb) owner to postgres;
revoke all privileges on function salahly_private.security_sanitize_metadata(jsonb) from public, anon, authenticated, service_role;

-- A single trusted insertion path. p_created_at is only accepted from trusted
-- server code (auth audit ingestion); client RPCs never pass it.
create or replace function salahly_private.security_insert_event(
  p_event_type text,
  p_actor_id uuid,
  p_target_type text,
  p_target_id text,
  p_source text,
  p_severity text,
  p_outcome text,
  p_description text,
  p_metadata jsonb,
  p_correlation_id uuid,
  p_source_event_id text,
  p_trust_level text,
  p_created_at timestamptz default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  type_severity text;
  new_id uuid;
  inserted_id uuid;
  occurred_at timestamptz := coalesce(p_created_at, pg_catalog.clock_timestamp());
begin
  if p_event_type is null or not exists (
    select 1 from salahly_private.security_event_types where event_type = p_event_type
  ) then
    raise exception using errcode = '22023', message = 'security.errors.event_type';
  end if;
  if p_trust_level is null or p_trust_level not in ('trusted', 'platform') then
    raise exception using errcode = '22023', message = 'security.errors.trust';
  end if;
  if p_source is null or p_source !~ '^[a-z][a-z0-9._-]{0,79}$' then
    raise exception using errcode = '22023', message = 'security.errors.source';
  end if;
  if p_target_type is not null and p_target_type !~ '^[a-z][a-z0-9._-]{0,79}$' then
    raise exception using errcode = '22023', message = 'security.errors.target';
  end if;
  if not pg_catalog.isfinite(occurred_at)
    or occurred_at > pg_catalog.clock_timestamp() + interval '5 minutes'
    or occurred_at < pg_catalog.clock_timestamp() - interval '400 days' then
    raise exception using errcode = '22023', message = 'security.errors.created_at';
  end if;
  select event_type_severity.default_severity into type_severity
    from salahly_private.security_event_types as event_type_severity where event_type_severity.event_type = p_event_type;

  insert into public.security_events (
    event_type, actor_id, target_type, target_id, source, severity, outcome,
    description, metadata, correlation_id, trust_level, source_event_id, created_at
  ) values (
    p_event_type, p_actor_id, p_target_type, pg_catalog.left(p_target_id, 200), p_source,
    case when p_severity in ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL') then p_severity else type_severity end,
    case when p_outcome in ('SUCCESS', 'FAILURE', 'DENIED', 'UNKNOWN') then p_outcome else 'UNKNOWN' end,
    pg_catalog.left(coalesce(salahly_private.security_sanitize_text(p_description), p_event_type), 500),
    salahly_private.security_sanitize_metadata(p_metadata),
    p_correlation_id,
    p_trust_level,
    pg_catalog.left(p_source_event_id, 200),
    occurred_at
  )
  on conflict (source, source_event_id) do nothing
  returning id into inserted_id;

  if inserted_id is not null then return inserted_id; end if;
  select id into new_id from public.security_events
    where source = p_source and source_event_id = p_source_event_id;
  return new_id;
end;
$function$;
alter function salahly_private.security_insert_event(
  text, uuid, text, text, text, text, text, text, jsonb, uuid, text, text, timestamptz
) owner to postgres;
revoke all privileges on function salahly_private.security_insert_event(
  text, uuid, text, text, text, text, text, text, jsonb, uuid, text, text, timestamptz
) from public, anon, authenticated, service_role;

create or replace function salahly_private.security_consume_bucket(
  p_actor_id uuid,
  p_bucket text,
  p_limit integer,
  p_window_seconds integer
)
returns boolean
language plpgsql security definer set search_path = ''
as $function$
declare
  current_time_value timestamptz := pg_catalog.clock_timestamp();
  row record;
  allowed boolean;
begin
  if p_actor_id is null or p_bucket is null or p_bucket !~ '^[a-z][a-z0-9._-]{0,79}$'
    or p_limit < 1 or p_limit > 100000 or p_window_seconds < 1 or p_window_seconds > 86400 then
    raise exception using errcode = '22023', message = 'security.errors.rate';
  end if;
  insert into salahly_private.security_rate_windows
    (actor_id, bucket, window_started_at, window_seconds, hit_count, last_hit_at)
    values (p_actor_id, p_bucket, current_time_value, p_window_seconds, 0, current_time_value)
    on conflict (actor_id, bucket) do nothing;
  select * into strict row from salahly_private.security_rate_windows
    where actor_id = p_actor_id and bucket = p_bucket for update;
  if row.window_seconds <> p_window_seconds
    or current_time_value >= row.window_started_at + pg_catalog.make_interval(secs => row.window_seconds) then
    row.window_started_at := current_time_value;
    row.window_seconds := p_window_seconds;
    row.hit_count := 0;
  end if;
  allowed := row.hit_count < p_limit;
  update salahly_private.security_rate_windows set
    window_started_at = row.window_started_at,
    window_seconds = row.window_seconds,
    hit_count = row.hit_count + 1,
    last_hit_at = current_time_value
    where actor_id = p_actor_id and bucket = p_bucket;
  return allowed;
end;
$function$;
alter function salahly_private.security_consume_bucket(uuid, text, integer, integer) owner to postgres;
revoke all privileges on function salahly_private.security_consume_bucket(uuid, text, integer, integer) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Trusted ingestion (service_role only) and unverified client telemetry.
-- ---------------------------------------------------------------------------
create or replace function public.security_record_event(
  p_event_type text,
  p_actor_id uuid default null,
  p_target_type text default null,
  p_target_id text default null,
  p_source text default 'edge',
  p_severity text default null,
  p_outcome text default 'UNKNOWN',
  p_description text default null,
  p_metadata jsonb default '{}'::jsonb,
  p_correlation_id uuid default null,
  p_source_event_id text default null,
  p_trust_level text default 'trusted'
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
begin
  return salahly_private.security_insert_event(
    p_event_type, p_actor_id, p_target_type, p_target_id, p_source,
    p_severity, p_outcome, p_description, p_metadata, p_correlation_id,
    p_source_event_id, p_trust_level, pg_catalog.clock_timestamp()
  );
end;
$function$;
alter function public.security_record_event(
  text, uuid, text, text, text, text, text, text, jsonb, uuid, text, text
) owner to postgres;
revoke all privileges on function public.security_record_event(
  text, uuid, text, text, text, text, text, text, jsonb, uuid, text, text
) from public, anon, authenticated, service_role;
grant execute on function public.security_record_event(
  text, uuid, text, text, text, text, text, text, jsonb, uuid, text, text
) to service_role;

create or replace function public.security_report_client_event(
  p_event_type text,
  p_target_type text default null,
  p_target_id text default null,
  p_description text default null,
  p_metadata jsonb default '{}'::jsonb,
  p_correlation_id uuid default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  actor uuid := auth.uid();
  allowed_type boolean;
  new_id uuid;
begin
  if actor is null then
    raise exception using errcode = '42501', message = 'security.errors.access';
  end if;
  select client_reportable into allowed_type
    from salahly_private.security_event_types as event_type_severity where event_type_severity.event_type = p_event_type;
  if coalesce(allowed_type, false) is not true then
    raise exception using errcode = '22023', message = 'security.errors.event_type';
  end if;
  -- Bound telemetry volume so a client cannot flood the evidence store.
  if not salahly_private.security_consume_bucket(actor, 'client.telemetry', 30, 3600) then
    return null;
  end if;
  insert into public.security_events (
    event_type, actor_id, target_type, target_id, source, severity, outcome,
    description, metadata, correlation_id, trust_level, created_at
  ) values (
    p_event_type, actor, p_target_type, pg_catalog.left(p_target_id, 200), 'client',
    'LOW', 'UNKNOWN',
    pg_catalog.left(coalesce(salahly_private.security_sanitize_text(p_description), 'Unverified client telemetry'), 500),
    salahly_private.security_sanitize_metadata(p_metadata), p_correlation_id,
    'unverified', pg_catalog.clock_timestamp()
  )
  returning id into new_id;
  return new_id;
end;
$function$;
alter function public.security_report_client_event(
  text, text, text, text, jsonb, uuid
) owner to postgres;
revoke all privileges on function public.security_report_client_event(
  text, text, text, text, jsonb, uuid
) from public, anon, authenticated, service_role;
grant execute on function public.security_report_client_event(
  text, text, text, text, jsonb, uuid
) to authenticated;

-- Supabase Auth audit logs are platform evidence. This is deliberately
-- defensive because hosted GoTrue audit schemas vary: only action, actor id,
-- provider and the audit id are extracted. Emails, IPs and payloads are never
-- copied. If the audit table is unavailable, the function returns 0.
create or replace function public.security_ingest_auth_audit(
  p_since timestamptz default null,
  p_limit integer default 500
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  since_value timestamptz := coalesce(p_since, pg_catalog.clock_timestamp() - interval '15 minutes');
  max_rows integer := least(greatest(coalesce(p_limit, 500), 1), 2000);
  rows jsonb := '[]'::jsonb;
  item jsonb;
  payload jsonb;
  action_name text;
  event_type text;
  severity text;
  outcome text;
  actor uuid;
  occurred_at timestamptz;
  audit_id text;
  processed integer := 0;
begin
  if pg_catalog.to_regclass('auth.audit_log_entries') is null then return 0; end if;
  if since_value > pg_catalog.clock_timestamp() then
    since_value := pg_catalog.clock_timestamp() - interval '15 minutes';
  end if;
  if exists (
    select 1 from pg_catalog.pg_attribute a
    join pg_catalog.pg_class c on c.oid = a.attrelid
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'auth' and c.relname = 'audit_log_entries'
      and a.attname = 'created_at' and a.attnum > 0 and not a.attisdropped
  ) then
    execute 'select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at desc), ''[]''::jsonb)
      from (select * from auth.audit_log_entries where created_at >= $1
        order by created_at desc limit $2) a'
      into rows using since_value, max_rows;
  else
    execute 'select coalesce(jsonb_agg(to_jsonb(a)), ''[]''::jsonb)
      from (select * from auth.audit_log_entries limit $1) a'
      into rows using max_rows;
  end if;

  for item in select * from pg_catalog.jsonb_array_elements(rows) loop
    payload := item -> 'payload';
    if payload is null or pg_catalog.jsonb_typeof(payload) <> 'object' then continue; end if;
    action_name := payload ->> 'action';
    event_type := case action_name
      when 'login_failed' then 'AUTH_LOGIN_FAILURE'
      when 'user_login' then 'AUTH_LOGIN_SUCCESS'
      when 'user_logout' then 'AUTH_LOGOUT'
      when 'user_recovery_requested' then 'AUTH_PASSWORD_RECOVERY'
      when 'user_updated' then 'ACCOUNT_SECURITY_CHANGE'
      when 'user_signedup' then 'ACCOUNT_SECURITY_CHANGE'
      else null end;
    severity := case event_type
      when 'AUTH_LOGIN_FAILURE' then 'MEDIUM'
      when 'AUTH_LOGIN_SUCCESS' then 'LOW'
      when 'AUTH_LOGOUT' then 'LOW'
      when 'AUTH_PASSWORD_RECOVERY' then 'MEDIUM'
      when 'ACCOUNT_SECURITY_CHANGE' then 'MEDIUM'
      else 'LOW' end;
    outcome := case event_type
      when 'AUTH_LOGIN_FAILURE' then 'FAILURE'
      else 'SUCCESS' end;
    if event_type is null then continue; end if;

    actor := null;
    if coalesce(payload ->> 'actor_id', '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      actor := (payload ->> 'actor_id')::uuid;
    end if;
    audit_id := coalesce(item ->> 'id', pg_catalog.md5(item::text));
    occurred_at := pg_catalog.clock_timestamp();
    if coalesce(item ->> 'created_at', '') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}' then
      begin
        occurred_at := (item ->> 'created_at')::timestamptz;
      exception when others then
        occurred_at := pg_catalog.clock_timestamp();
      end;
    end if;

    perform salahly_private.security_insert_event(
      event_type, actor, 'auth_session', null, 'auth.audit', severity, outcome,
      'Supabase Auth audit action: ' || pg_catalog.left(action_name, 80),
      pg_catalog.jsonb_build_object(
        'action', action_name,
        'provider', payload ->> 'provider'
      ),
      null, 'auth:' || audit_id, 'platform', occurred_at
    );
    processed := processed + 1;
  end loop;
  return processed;
end;
$function$;
alter function public.security_ingest_auth_audit(timestamptz, integer) owner to postgres;
revoke all privileges on function public.security_ingest_auth_audit(timestamptz, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.security_ingest_auth_audit(timestamptz, integer) to service_role;

-- ---------------------------------------------------------------------------
-- Detection rules. Deterministic, transparent and administrator-configurable.
-- Risk = base_risk_score + max(0, event_count - threshold) * score_per_excess.
-- ---------------------------------------------------------------------------
insert into public.detection_rules
  (id, rule_name, alert_type, description, event_type, threshold,
   time_window_seconds, severity, enabled, configuration)
values
  ('R01', 'Repeated authentication failures', 'BRUTE_FORCE',
   'Five or more failed authentication events in five minutes suggest a brute-force or credential-stuffing attempt. This is suspicion, not proof of account compromise.',
   'AUTH_LOGIN_FAILURE', 5, 300, 'HIGH', true,
   '{"base_risk_score":60,"score_per_excess":8,"title":"Repeated authentication failures"}'::jsonb),
  ('R02', 'Unauthorized resource access (BOLA/IDOR)', 'BOLA_ATTEMPT',
   'Three or more verified authorization denials for resources not owned by the caller in ten minutes. Uses database-verified denials, not client claims.',
   'UNAUTHORIZED_RESOURCE_ACCESS', 3, 600, 'HIGH', true,
   '{"base_risk_score":65,"score_per_excess":10,"title":"Possible BOLA/IDOR access attempts"}'::jsonb),
  ('R03', 'Repeated permission abuse', 'PERMISSION_ABUSE',
   'Five or more verified resource authorization denials in five minutes indicate repeated permission probing.',
   'UNAUTHORIZED_RESOURCE_ACCESS', 5, 300, 'MEDIUM', true,
   '{"base_risk_score":45,"score_per_excess":7,"title":"Repeated permission denials"}'::jsonb),
  ('R04', 'Privilege escalation attempt', 'PRIVILEGE_ESCALATION',
   'Any verified attempt to change a security administrator assignment without authorization is high-signal evidence.',
   'ROLE_CHANGE_ATTEMPT', 1, 300, 'CRITICAL', true,
   '{"base_risk_score":90,"score_per_excess":2,"title":"Privilege escalation attempt"}'::jsonb),
  ('R05', 'Abusive request volume', 'RESOURCE_ABUSE',
   'Trusted server-side counters observed a burst of service-request or provider-quote submissions.',
   'SUSPICIOUS_REQUEST', 1, 300, 'MEDIUM', true,
   '{"base_risk_score":40,"score_per_excess":5,"title":"Abusive request volume"}'::jsonb),
  ('R06', 'Suspicious AI input', 'SUSPICIOUS_AI_INPUT',
   'The AI edge function observed an instruction-injection-like pattern. Detection is heuristic and does not claim complete prompt-injection coverage.',
   'AI_INPUT_FLAGGED', 1, 600, 'HIGH', true,
   '{"base_risk_score":55,"score_per_excess":5,"title":"Suspicious AI input pattern"}'::jsonb)
on conflict (id) do nothing;

create or replace function salahly_private.security_evaluate_rules(p_correlation_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  rule record;
  grp record;
  evaluated integer := 0;
  created integer := 0;
  affected integer;
  window_begin timestamptz;
  risk integer;
  base_score integer;
  step_score integer;
  computed_severity text;
  explanation text;
  alert_title text;
begin
  -- Serialize detection cycles. Unique alert windows are the final guard.
  perform pg_catalog.pg_advisory_xact_lock(7623541);
  for rule in select * from public.detection_rules where enabled order by id loop
    evaluated := evaluated + 1;
    window_begin := pg_catalog.to_timestamp(
      pg_catalog.floor(extract(epoch from pg_catalog.clock_timestamp()) / rule.time_window_seconds)
      * rule.time_window_seconds
    );
    for grp in
      select
        coalesce(event.actor_id::text, 'global') as dedupe_key,
        pg_catalog.count(*)::integer as event_count,
        (pg_catalog.array_agg(event.id order by event.created_at desc, event.id desc))[1] as latest_event_id
      from public.security_events as event
      where event.event_type = rule.event_type
        and event.created_at >= window_begin
        and event.trust_level in ('trusted', 'platform')
      group by coalesce(event.actor_id::text, 'global')
      having pg_catalog.count(*) >= rule.threshold
    loop
      base_score := coalesce((rule.configuration ->> 'base_risk_score')::integer, 40);
      step_score := coalesce((rule.configuration ->> 'score_per_excess')::integer, 5);
      risk := least(100, greatest(0, base_score + greatest(0, grp.event_count - rule.threshold) * step_score));
      computed_severity := case
        when risk >= 75 then 'CRITICAL'
        when risk >= 50 then 'HIGH'
        when risk >= 25 then 'MEDIUM'
        else 'LOW' end;
      explanation := pg_catalog.format(
        'Base %s + (%s excess events x %s per event) = %s/100. Severity band: %s.',
        base_score, greatest(0, grp.event_count - rule.threshold), step_score, risk, computed_severity
      );
      alert_title := coalesce(rule.configuration ->> 'title', rule.rule_name);
      insert into public.security_alerts (
        event_id, rule_id, alert_type, severity, risk_score, title, description,
        status, dedupe_key, window_start, score_explanation, created_at
      ) values (
        grp.latest_event_id, rule.id, rule.alert_type, computed_severity, risk,
        pg_catalog.left(alert_title, 160),
        pg_catalog.left(pg_catalog.format(
          '%s matched %s trusted events in a %s-second window for %s. This is a detection signal, not proof of compromise.',
          rule.rule_name, grp.event_count, rule.time_window_seconds, grp.dedupe_key
        ), 1000),
        'NEW', grp.dedupe_key, window_begin, pg_catalog.left(explanation, 500),
        pg_catalog.clock_timestamp()
      )
      on conflict (rule_id, dedupe_key, window_start) do nothing;
      get diagnostics affected = row_count;
      created := created + affected;
    end loop;
  end loop;
  return pg_catalog.jsonb_build_object(
    'evaluated_rules', evaluated,
    'alerts_created', created,
    'correlation_id', p_correlation_id
  );
end;
$function$;
alter function salahly_private.security_evaluate_rules(uuid) owner to postgres;
revoke all privileges on function salahly_private.security_evaluate_rules(uuid)
  from public, anon, authenticated, service_role;

create or replace function public.security_run_detection(p_correlation_id uuid default null)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  ingested integer;
begin
  ingested := public.security_ingest_auth_audit(null, 1000);
  return salahly_private.security_evaluate_rules(coalesce(p_correlation_id, pg_catalog.gen_random_uuid()))
    || pg_catalog.jsonb_build_object('auth_audit_processed', ingested);
end;
$function$;
alter function public.security_run_detection(uuid) owner to postgres;
revoke all privileges on function public.security_run_detection(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.security_run_detection(uuid) to service_role;

create or replace function public.security_run_detection_admin()
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  ingested integer;
begin
  if not public.security_is_admin() then
    perform public.security_record_event(
      'ACCESS_DENIED', auth.uid(), 'detection_run', null, 'database', 'MEDIUM', 'DENIED',
      'Detection run denied: administrator privileges required', '{}'::jsonb,
      null, null, 'trusted'
    );
    return pg_catalog.jsonb_build_object('started', false, 'reason', 'forbidden');
  end if;
  ingested := public.security_ingest_auth_audit(null, 1000);
  return salahly_private.security_evaluate_rules(pg_catalog.gen_random_uuid())
    || pg_catalog.jsonb_build_object('started', true, 'auth_audit_processed', ingested);
end;
$function$;
alter function public.security_run_detection_admin() owner to postgres;
revoke all privileges on function public.security_run_detection_admin()
  from public, anon, authenticated, service_role;
grant execute on function public.security_run_detection_admin() to authenticated;

-- ---------------------------------------------------------------------------
-- Read APIs for the dashboard. All values are aggregated from stored records.
-- ---------------------------------------------------------------------------
create or replace function public.security_admin_status()
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select public.security_is_admin();
$function$;
alter function public.security_admin_status() owner to postgres;
revoke all privileges on function public.security_admin_status() from public, anon, authenticated, service_role;
grant execute on function public.security_admin_status() to authenticated, service_role;

create or replace function public.security_overview()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $function$
declare
  result jsonb;
begin
  perform salahly_private.security_require_admin();
  select pg_catalog.jsonb_build_object(
    'generated_at', pg_catalog.clock_timestamp(),
    'total_events', (select pg_catalog.count(*) from public.security_events),
    'total_alerts', (select pg_catalog.count(*) from public.security_alerts),
    'critical_alerts', (select pg_catalog.count(*) from public.security_alerts where severity = 'CRITICAL'),
    'high_alerts', (select pg_catalog.count(*) from public.security_alerts where severity = 'HIGH'),
    'open_incidents', (select pg_catalog.count(*) from public.security_alerts
      where status in ('NEW', 'ACKNOWLEDGED', 'INVESTIGATING')),
    'resolved_incidents', (select pg_catalog.count(*) from public.security_alerts where status = 'RESOLVED'),
    'false_positives', (select pg_catalog.count(*) from public.security_alerts where status = 'FALSE_POSITIVE'),
    'blocked_operations', (select pg_catalog.count(*) from public.security_events where outcome = 'DENIED'),
    'detection_latency_seconds', coalesce((
      select pg_catalog.round(pg_catalog.avg(
        extract(epoch from alert.created_at - event.created_at)
      )::numeric, 2)
      from public.security_alerts alert
      join public.security_events event on event.id = alert.event_id
    ), 0),
    'events_by_severity', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('label', severity, 'count', total) order by severity)
      from (select severity, pg_catalog.count(*) as total from public.security_events group by severity) s
    ), '[]'::jsonb),
    'events_by_category', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('label', category, 'count', total) order by category)
      from (
        select type.category, pg_catalog.count(*) as total
        from public.security_events event
        join salahly_private.security_event_types type on type.event_type = event.event_type
        group by type.category
      ) c
    ), '[]'::jsonb),
    'events_by_source', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('label', source, 'count', total) order by source)
      from (select source, pg_catalog.count(*) as total from public.security_events group by source) s
    ), '[]'::jsonb),
    'daily_activity', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'day', day_value::date, 'events', coalesce(events.total, 0), 'alerts', coalesce(alerts.total, 0)
      ) order by day_value)
      from pg_catalog.generate_series(
        current_date - 13, current_date, interval '1 day'
      ) as days(day_value)
      left join (
        select created_at::date as day, pg_catalog.count(*) as total
        from public.security_events group by created_at::date
      ) events on events.day = day_value::date
      left join (
        select created_at::date as day, pg_catalog.count(*) as total
        from public.security_alerts group by created_at::date
      ) alerts on alerts.day = day_value::date
    ), '[]'::jsonb),
    'recent_events', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id', id, 'event_type', event_type, 'severity', severity, 'outcome', outcome,
        'source', source, 'actor_id', actor_id, 'trust_level', trust_level, 'created_at', created_at
      ) order by created_at desc, id desc)
      from (
        select * from public.security_events order by created_at desc, id desc limit 10
      ) recent
    ), '[]'::jsonb)
  ) into result;
  return result;
end;
$function$;
alter function public.security_overview() owner to postgres;
revoke all privileges on function public.security_overview() from public, anon, authenticated, service_role;
grant execute on function public.security_overview() to authenticated;

create or replace function public.security_list_events(
  p_limit integer default 50,
  p_before_created_at timestamptz default null,
  p_before_id uuid default null,
  p_event_type text default null,
  p_severity text default null,
  p_source text default null,
  p_outcome text default null
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $function$
declare
  page_size integer := least(greatest(coalesce(p_limit, 50), 1), 100);
  items jsonb;
  has_more boolean;
  next_before timestamptz;
  next_id uuid;
begin
  perform salahly_private.security_require_admin();
  with filtered as (
    select * from public.security_events
    where (p_event_type is null or event_type = p_event_type)
      and (p_severity is null or severity = p_severity)
      and (p_source is null or source = p_source)
      and (p_outcome is null or outcome = p_outcome)
      and (p_before_created_at is null
        or created_at < p_before_created_at
        or (created_at = p_before_created_at and p_before_id is not null and id < p_before_id))
    order by created_at desc, id desc
    limit page_size + 1
  ), selected as (
    select * from filtered limit page_size
  )
  select
    coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', id, 'event_type', event_type, 'actor_id', actor_id,
      'target_type', target_type, 'target_id', target_id, 'source', source,
      'severity', severity, 'outcome', outcome, 'description', description,
      'correlation_id', correlation_id, 'trust_level', trust_level, 'created_at', created_at
    ) order by created_at desc, id desc), '[]'::jsonb),
    (select pg_catalog.count(*) > page_size from filtered),
    (select created_at from selected order by created_at asc, id asc limit 1),
    (select id from selected order by created_at asc, id asc limit 1)
  into items, has_more, next_before, next_id
  from selected;
  return pg_catalog.jsonb_build_object(
    'items', items, 'has_more', has_more,
    'next_before', next_before, 'next_before_id', next_id
  );
end;
$function$;
alter function public.security_list_events(integer, timestamptz, uuid, text, text, text, text) owner to postgres;
revoke all privileges on function public.security_list_events(integer, timestamptz, uuid, text, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.security_list_events(integer, timestamptz, uuid, text, text, text, text) to authenticated;

create or replace function public.security_list_alerts(
  p_limit integer default 50,
  p_before_created_at timestamptz default null,
  p_before_id uuid default null,
  p_status text default null,
  p_severity text default null,
  p_rule_id text default null
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $function$
declare
  page_size integer := least(greatest(coalesce(p_limit, 50), 1), 100);
  items jsonb;
  has_more boolean;
  next_before timestamptz;
  next_id uuid;
begin
  perform salahly_private.security_require_admin();
  with filtered as (
    select * from public.security_alerts
    where (p_status is null or status = p_status)
      and (p_severity is null or severity = p_severity)
      and (p_rule_id is null or rule_id = p_rule_id)
      and (p_before_created_at is null
        or created_at < p_before_created_at
        or (created_at = p_before_created_at and p_before_id is not null and id < p_before_id))
    order by created_at desc, id desc
    limit page_size + 1
  ), selected as (
    select * from filtered limit page_size
  )
  select
    coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id', id, 'event_id', event_id, 'rule_id', rule_id, 'alert_type', alert_type,
      'severity', severity, 'risk_score', risk_score, 'title', title,
      'description', description, 'status', status, 'score_explanation', score_explanation,
      'created_at', created_at, 'acknowledged_at', acknowledged_at, 'resolved_at', resolved_at
    ) order by created_at desc, id desc), '[]'::jsonb),
    (select pg_catalog.count(*) > page_size from filtered),
    (select created_at from selected order by created_at asc, id asc limit 1),
    (select id from selected order by created_at asc, id asc limit 1)
  into items, has_more, next_before, next_id
  from selected;
  return pg_catalog.jsonb_build_object(
    'items', items, 'has_more', has_more,
    'next_before', next_before, 'next_before_id', next_id
  );
end;
$function$;
alter function public.security_list_alerts(integer, timestamptz, uuid, text, text, text) owner to postgres;
revoke all privileges on function public.security_list_alerts(integer, timestamptz, uuid, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.security_list_alerts(integer, timestamptz, uuid, text, text, text) to authenticated;

create or replace function public.security_alert_detail(p_alert_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $function$
declare
  alert_row public.security_alerts%rowtype;
  event_row public.security_events%rowtype;
  rule_row public.detection_rules%rowtype;
  result jsonb;
begin
  perform salahly_private.security_require_admin();
  select * into alert_row from public.security_alerts where id = p_alert_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'security.errors.not_found';
  end if;
  select * into event_row from public.security_events where id = alert_row.event_id;
  select * into rule_row from public.detection_rules where id = alert_row.rule_id;

  select pg_catalog.jsonb_build_object(
    'alert', pg_catalog.to_jsonb(alert_row),
    'event', pg_catalog.jsonb_build_object(
      'id', event_row.id, 'event_type', event_row.event_type, 'actor_id', event_row.actor_id,
      'target_type', event_row.target_type, 'target_id', event_row.target_id,
      'source', event_row.source, 'severity', event_row.severity, 'outcome', event_row.outcome,
      'description', event_row.description, 'correlation_id', event_row.correlation_id,
      'trust_level', event_row.trust_level, 'created_at', event_row.created_at
    ),
    'rule', pg_catalog.to_jsonb(rule_row),
    'related_events', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id', related.id, 'event_type', related.event_type, 'actor_id', related.actor_id,
        'source', related.source, 'severity', related.severity, 'outcome', related.outcome,
        'description', related.description, 'trust_level', related.trust_level,
        'created_at', related.created_at
      ) order by related.created_at desc, related.id desc)
      from (
        select * from public.security_events
        where id <> event_row.id
          and event_type = event_row.event_type
          and created_at between event_row.created_at - interval '1 hour'
            and event_row.created_at + interval '1 hour'
          and (event_row.actor_id is null or actor_id = event_row.actor_id)
        order by created_at desc, id desc limit 20
      ) related
    ), '[]'::jsonb),
    'history', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id', history.id, 'administrator_id', history.administrator_id,
        'action', history.action, 'investigation_notes', history.investigation_notes,
        'previous_status', history.previous_status, 'new_status', history.new_status,
        'created_at', history.created_at
      ) order by history.created_at, history.id)
      from public.incident_history history where history.alert_id = alert_row.id
    ), '[]'::jsonb)
  ) into result;
  return result;
end;
$function$;
alter function public.security_alert_detail(uuid) owner to postgres;
revoke all privileges on function public.security_alert_detail(uuid) from public, anon, authenticated, service_role;
grant execute on function public.security_alert_detail(uuid) to authenticated;

create or replace function public.security_list_detection_rules()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $function$
declare
  result jsonb;
begin
  perform salahly_private.security_require_admin();
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(rule) order by rule.id), '[]'::jsonb)
    into result from public.detection_rules rule;
  return result;
end;
$function$;
alter function public.security_list_detection_rules() owner to postgres;
revoke all privileges on function public.security_list_detection_rules() from public, anon, authenticated, service_role;
grant execute on function public.security_list_detection_rules() to authenticated;

create or replace function public.security_list_test_results()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $function$
declare
  result jsonb;
begin
  perform salahly_private.security_require_admin();
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(test_result) order by test_result.executed_at desc, test_result.id desc), '[]'::jsonb)
    into result from public.security_test_results test_result;
  return result;
end;
$function$;
alter function public.security_list_test_results() owner to postgres;
revoke all privileges on function public.security_list_test_results() from public, anon, authenticated, service_role;
grant execute on function public.security_list_test_results() to authenticated;

create or replace function public.security_report()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $function$
declare
  total_events integer;
  total_alerts integer;
  suspicious_events integer;
  linked_events integer;
  closed_alerts integer;
  false_positive_alerts integer;
  denied_events integer;
  decided_events integer;
  result jsonb;
begin
  perform salahly_private.security_require_admin();
  select pg_catalog.count(*) into total_events from public.security_events;
  select pg_catalog.count(*) into total_alerts from public.security_alerts;
  select pg_catalog.count(*) into suspicious_events
    from public.security_events event
    where event.event_type in (select event_type from public.detection_rules where enabled);
  select pg_catalog.count(distinct alert.event_id) into linked_events
    from public.security_alerts alert
    join public.security_events event on event.id = alert.event_id
    where event.event_type in (select event_type from public.detection_rules where enabled);
  select pg_catalog.count(*) into closed_alerts
    from public.security_alerts where status in ('RESOLVED', 'FALSE_POSITIVE');
  select pg_catalog.count(*) into false_positive_alerts
    from public.security_alerts where status = 'FALSE_POSITIVE';
  select pg_catalog.count(*) into denied_events
    from public.security_events where outcome = 'DENIED';
  select pg_catalog.count(*) into decided_events
    from public.security_events where outcome in ('DENIED', 'SUCCESS');

  select pg_catalog.jsonb_build_object(
    'generated_at', pg_catalog.clock_timestamp(),
    'total_events', total_events,
    'total_alerts', total_alerts,
    'suspicious_events', suspicious_events,
    'detection_rate_percent', case when suspicious_events = 0 then 0
      else least(100, pg_catalog.round((linked_events::numeric / suspicious_events::numeric) * 100, 2)) end,
    'false_positive_rate_percent', case when closed_alerts = 0 then 0
      else pg_catalog.round((false_positive_alerts::numeric / closed_alerts::numeric) * 100, 2) end,
    'prevention_rate_percent', case when decided_events = 0 then 0
      else pg_catalog.round((denied_events::numeric / decided_events::numeric) * 100, 2) end,
    'blocked_operations', denied_events,
    'detection_latency_seconds', coalesce((
      select pg_catalog.round(pg_catalog.avg(
        extract(epoch from alert.created_at - event.created_at)
      )::numeric, 2)
      from public.security_alerts alert
      join public.security_events event on event.id = alert.event_id
    ), 0),
    'severity_distribution', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('label', severity, 'count', total) order by severity)
      from (select severity, pg_catalog.count(*) as total from public.security_alerts group by severity) s
    ), '[]'::jsonb),
    'status_distribution', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('label', status, 'count', total) order by status)
      from (select status, pg_catalog.count(*) as total from public.security_alerts group by status) s
    ), '[]'::jsonb),
    'test_scenarios', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'scenario_code', scenario_code, 'environment', environment, 'passed', passed,
        'details', details, 'executed_at', executed_at
      ) order by scenario_code, executed_at desc)
      from public.security_test_results
    ), '[]'::jsonb)
  ) into result;
  return result;
end;
$function$;
alter function public.security_report() owner to postgres;
revoke all privileges on function public.security_report() from public, anon, authenticated, service_role;
grant execute on function public.security_report() to authenticated;

-- ---------------------------------------------------------------------------
-- Alert and incident management. Every change is server-validated and
-- recorded in incident_history. Denied attempts are recorded as verified
-- security events (and returned as JSON rather than rolled back).
-- ---------------------------------------------------------------------------
create or replace function public.security_update_alert_status(
  p_alert_id uuid,
  p_status text,
  p_notes text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  administrator uuid := auth.uid();
  alert_row public.security_alerts%rowtype;
  valid_transition boolean := false;
  clean_notes text;
  acknowledged_value timestamptz;
  resolved_value timestamptz;
begin
  if not public.security_is_admin() then
    perform public.security_record_event(
      'ACCESS_DENIED', administrator, 'security_alert', p_alert_id::text,
      'database', 'MEDIUM', 'DENIED',
      'Alert status update denied: administrator privileges required',
      '{}'::jsonb, null, null, 'trusted'
    );
    return pg_catalog.jsonb_build_object('updated', false, 'reason', 'forbidden');
  end if;
  if p_status is null or p_status not in ('ACKNOWLEDGED', 'INVESTIGATING', 'RESOLVED', 'FALSE_POSITIVE') then
    return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_status');
  end if;
  select * into alert_row from public.security_alerts where id = p_alert_id for update;
  if not found then
    return pg_catalog.jsonb_build_object('updated', false, 'reason', 'not_found');
  end if;
  if alert_row.status = p_status then
    return pg_catalog.jsonb_build_object('updated', true, 'status', alert_row.status);
  end if;
  valid_transition := (alert_row.status = 'NEW' and p_status in ('ACKNOWLEDGED', 'INVESTIGATING', 'RESOLVED', 'FALSE_POSITIVE'))
    or (alert_row.status = 'ACKNOWLEDGED' and p_status in ('INVESTIGATING', 'RESOLVED', 'FALSE_POSITIVE'))
    or (alert_row.status = 'INVESTIGATING' and p_status in ('RESOLVED', 'FALSE_POSITIVE'));
  if not valid_transition then
    return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_transition');
  end if;

  clean_notes := salahly_private.security_sanitize_text(p_notes);
  if clean_notes is not null and pg_catalog.char_length(clean_notes) > 2000 then clean_notes := null; end if;
  acknowledged_value := alert_row.acknowledged_at;
  if acknowledged_value is null then acknowledged_value := pg_catalog.clock_timestamp(); end if;
  resolved_value := case when p_status in ('RESOLVED', 'FALSE_POSITIVE')
    then pg_catalog.clock_timestamp() else null end;

  update public.security_alerts set
    status = p_status,
    acknowledged_at = acknowledged_value,
    resolved_at = resolved_value
    where id = p_alert_id;
  insert into public.incident_history
    (alert_id, administrator_id, action, investigation_notes, previous_status, new_status)
    values (p_alert_id, administrator, p_status, clean_notes, alert_row.status, p_status);
  return pg_catalog.jsonb_build_object('updated', true, 'status', p_status);
end;
$function$;
alter function public.security_update_alert_status(uuid, text, text) owner to postgres;
revoke all privileges on function public.security_update_alert_status(uuid, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.security_update_alert_status(uuid, text, text) to authenticated;

create or replace function public.security_add_incident_note(
  p_alert_id uuid,
  p_notes text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  administrator uuid := auth.uid();
  clean_notes text := salahly_private.security_sanitize_text(p_notes);
  note_id uuid;
begin
  if not public.security_is_admin() then
    perform public.security_record_event(
      'ACCESS_DENIED', administrator, 'security_alert', p_alert_id::text,
      'database', 'MEDIUM', 'DENIED',
      'Incident note denied: administrator privileges required',
      '{}'::jsonb, null, null, 'trusted'
    );
    return pg_catalog.jsonb_build_object('saved', false, 'reason', 'forbidden');
  end if;
  if not exists (select 1 from public.security_alerts where id = p_alert_id) then
    return pg_catalog.jsonb_build_object('saved', false, 'reason', 'not_found');
  end if;
  if clean_notes is null or pg_catalog.char_length(clean_notes) < 3
    or pg_catalog.char_length(clean_notes) > 2000 then
    return pg_catalog.jsonb_build_object('saved', false, 'reason', 'invalid_notes');
  end if;
  insert into public.incident_history
    (alert_id, administrator_id, action, investigation_notes)
    values (p_alert_id, administrator, 'NOTE', clean_notes)
    returning id into note_id;
  return pg_catalog.jsonb_build_object('saved', true, 'id', note_id);
end;
$function$;
alter function public.security_add_incident_note(uuid, text) owner to postgres;
revoke all privileges on function public.security_add_incident_note(uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.security_add_incident_note(uuid, text) to authenticated;

create or replace function public.security_update_detection_rule(
  p_rule_id text,
  p_enabled boolean default null,
  p_threshold integer default null,
  p_window_seconds integer default null,
  p_severity text default null,
  p_configuration jsonb default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  administrator uuid := auth.uid();
  rule_row public.detection_rules%rowtype;
  merged_configuration jsonb;
  key text;
begin
  if not public.security_is_admin() then
    perform public.security_record_event(
      'ROLE_CHANGE_ATTEMPT', administrator, 'detection_rule', p_rule_id,
      'database', 'HIGH', 'DENIED',
      'Detection rule change denied: administrator privileges required',
      '{}'::jsonb, null, null, 'trusted'
    );
    return pg_catalog.jsonb_build_object('updated', false, 'reason', 'forbidden');
  end if;
  select * into rule_row from public.detection_rules where id = p_rule_id for update;
  if not found then
    return pg_catalog.jsonb_build_object('updated', false, 'reason', 'not_found');
  end if;
  if p_threshold is not null and (p_threshold < 1 or p_threshold > 10000) then
    return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_threshold');
  end if;
  if p_window_seconds is not null and (p_window_seconds < 60 or p_window_seconds > 604800) then
    return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_window');
  end if;
  if p_severity is not null and p_severity not in ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL') then
    return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_severity');
  end if;
  merged_configuration := coalesce(rule_row.configuration, '{}'::jsonb);
  if p_configuration is not null then
    if pg_catalog.jsonb_typeof(p_configuration) <> 'object'
      or pg_catalog.pg_column_size(p_configuration) > 4096 then
      return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_configuration');
    end if;
    for key in select jsonb_object_keys(p_configuration) loop
      if key not in ('base_risk_score', 'score_per_excess', 'title') then
        return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_configuration');
      end if;
    end loop;
    if p_configuration ? 'include_unverified' then
      return pg_catalog.jsonb_build_object('updated', false, 'reason', 'unverified_not_allowed');
    end if;
    if p_configuration ? 'base_risk_score'
      and ((p_configuration ->> 'base_risk_score') !~ '^[0-9]{1,3}$'
        or (p_configuration ->> 'base_risk_score')::integer > 100) then
      return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_risk');
    end if;
    if p_configuration ? 'score_per_excess'
      and ((p_configuration ->> 'score_per_excess') !~ '^[0-9]{1,2}$'
        or (p_configuration ->> 'score_per_excess')::integer > 50) then
      return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_risk');
    end if;
    if p_configuration ? 'title' and pg_catalog.char_length(coalesce(p_configuration ->> 'title', '')) > 120 then
      return pg_catalog.jsonb_build_object('updated', false, 'reason', 'invalid_title');
    end if;
    merged_configuration := merged_configuration || p_configuration;
  end if;
  update public.detection_rules set
    enabled = coalesce(p_enabled, enabled),
    threshold = coalesce(p_threshold, threshold),
    time_window_seconds = coalesce(p_window_seconds, time_window_seconds),
    severity = coalesce(p_severity, severity),
    configuration = merged_configuration,
    updated_at = pg_catalog.clock_timestamp()
    where id = p_rule_id
    returning * into rule_row;
  perform public.security_record_event(
    'SECURITY_CONFIG_CHANGE', administrator, 'detection_rule', p_rule_id,
    'database', 'HIGH', 'SUCCESS',
    'Detection rule configuration changed by an administrator',
    pg_catalog.jsonb_build_object('enabled', rule_row.enabled, 'threshold', rule_row.threshold),
    null, null, 'trusted'
  );
  return pg_catalog.jsonb_build_object('updated', true, 'rule', pg_catalog.to_jsonb(rule_row));
end;
$function$;
alter function public.security_update_detection_rule(text, boolean, integer, integer, text, jsonb) owner to postgres;
revoke all privileges on function public.security_update_detection_rule(text, boolean, integer, integer, text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.security_update_detection_rule(text, boolean, integer, integer, text, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- Administrator grants. Requests outside the admin set are recorded and
-- denied without revealing whether the target profile exists.
-- ---------------------------------------------------------------------------
create or replace function public.security_grant_admin(
  p_user_id uuid,
  p_note text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  administrator uuid := auth.uid();
  clean_note text := salahly_private.security_sanitize_text(p_note);
begin
  if not public.security_is_admin() then
    perform public.security_record_event(
      'ROLE_CHANGE_ATTEMPT', administrator, 'security_admin', p_user_id::text,
      'database', 'CRITICAL', 'DENIED',
      'Security administrator grant denied: caller is not an administrator',
      '{}'::jsonb, null, null, 'trusted'
    );
    return pg_catalog.jsonb_build_object('granted', false, 'reason', 'forbidden');
  end if;
  if p_user_id is null or not exists (select 1 from public.profiles where id = p_user_id) then
    return pg_catalog.jsonb_build_object('granted', false, 'reason', 'not_found');
  end if;
  insert into public.security_admins (user_id, granted_by, note)
    values (p_user_id, administrator, pg_catalog.left(clean_note, 300))
    on conflict (user_id) do nothing;
  perform public.security_record_event(
    'ROLE_CHANGE_SUCCESS', administrator, 'security_admin', p_user_id::text,
    'database', 'HIGH', 'SUCCESS',
    'Security administrator granted',
    '{}'::jsonb, null, null, 'trusted'
  );
  return pg_catalog.jsonb_build_object('granted', true);
end;
$function$;
alter function public.security_grant_admin(uuid, text) owner to postgres;
revoke all privileges on function public.security_grant_admin(uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.security_grant_admin(uuid, text) to authenticated;

create or replace function public.security_revoke_admin(p_user_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  administrator uuid := auth.uid();
  remaining integer;
begin
  if not public.security_is_admin() then
    perform public.security_record_event(
      'ROLE_CHANGE_ATTEMPT', administrator, 'security_admin', p_user_id::text,
      'database', 'CRITICAL', 'DENIED',
      'Security administrator revoke denied: caller is not an administrator',
      '{}'::jsonb, null, null, 'trusted'
    );
    return pg_catalog.jsonb_build_object('revoked', false, 'reason', 'forbidden');
  end if;
  select pg_catalog.count(*) into remaining from public.security_admins;
  if remaining <= 1 and exists (select 1 from public.security_admins where user_id = p_user_id) then
    return pg_catalog.jsonb_build_object('revoked', false, 'reason', 'last_admin');
  end if;
  delete from public.security_admins where user_id = p_user_id;
  if not found then
    return pg_catalog.jsonb_build_object('revoked', false, 'reason', 'not_found');
  end if;
  perform public.security_record_event(
    'ROLE_CHANGE_SUCCESS', administrator, 'security_admin', p_user_id::text,
    'database', 'HIGH', 'SUCCESS',
    'Security administrator revoked', '{}'::jsonb, null, null, 'trusted'
  );
  return pg_catalog.jsonb_build_object('revoked', true);
end;
$function$;
alter function public.security_revoke_admin(uuid) owner to postgres;
revoke all privileges on function public.security_revoke_admin(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.security_revoke_admin(uuid) to authenticated;

create or replace function public.security_bootstrap_admin(
  p_user_id uuid,
  p_note text default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  clean_note text := salahly_private.security_sanitize_text(p_note);
begin
  if p_user_id is null or not exists (select 1 from public.profiles where id = p_user_id) then
    raise exception using errcode = '22023', message = 'security.errors.not_found';
  end if;
  insert into public.security_admins (user_id, note)
    values (p_user_id, pg_catalog.left(clean_note, 300))
    on conflict (user_id) do nothing;
  perform public.security_record_event(
    'ROLE_CHANGE_SUCCESS', null, 'security_admin', p_user_id::text,
    'bootstrap', 'HIGH', 'SUCCESS',
    'Security administrator bootstrapped by a trusted server operator',
    '{}'::jsonb, null, null, 'trusted'
  );
  return pg_catalog.jsonb_build_object('granted', true);
end;
$function$;
alter function public.security_bootstrap_admin(uuid, text) owner to postgres;
revoke all privileges on function public.security_bootstrap_admin(uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.security_bootstrap_admin(uuid, text) to service_role;

create or replace function public.security_record_test_result(
  p_scenario_code text,
  p_environment text,
  p_passed boolean,
  p_details text,
  p_evidence jsonb default '{}'::jsonb
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  new_id uuid;
begin
  if p_scenario_code not in ('T01', 'T02', 'T03', 'T04', 'T05', 'T06') then
    raise exception using errcode = '22023', message = 'security.errors.scenario';
  end if;
  if p_environment not in ('local', 'staging', 'test') then
    raise exception using errcode = '22023', message = 'security.errors.environment';
  end if;
  if p_details is null or pg_catalog.char_length(p_details) > 1000 then
    raise exception using errcode = '22023', message = 'security.errors.details';
  end if;
  insert into public.security_test_results
    (scenario_code, environment, passed, details, evidence)
    values (
      p_scenario_code, p_environment, coalesce(p_passed, false),
      pg_catalog.left(salahly_private.security_sanitize_text(p_details), 1000),
      salahly_private.security_sanitize_metadata(p_evidence)
    )
    returning id into new_id;
  return new_id;
end;
$function$;
alter function public.security_record_test_result(text, text, boolean, text, jsonb) owner to postgres;
revoke all privileges on function public.security_record_test_result(text, text, boolean, text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.security_record_test_result(text, text, boolean, text, jsonb) to service_role;

-- ---------------------------------------------------------------------------
-- Instrumentation of existing Salahly operations. These only add monitoring;
-- they do not change business authorization or response contracts.
-- ---------------------------------------------------------------------------
create or replace function public.get_service_request(p_request_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $function$
begin
  if not salahly_private.request_customer_is_self(auth.uid()) then
    raise exception using errcode = '42501', message = 'requests.errors.access';
  end if;
  if not exists (select 1 from public.service_requests where id = p_request_id and customer_id = auth.uid()) then
    -- A verified existing-but-not-owned request is a BOLA/IDOR signal. The
    -- returned value stays exactly NULL; no owner or content information leaks.
    if p_request_id is not null and exists (select 1 from public.service_requests where id = p_request_id) then
      begin
        perform public.security_record_event(
          'UNAUTHORIZED_RESOURCE_ACCESS', auth.uid(), 'service_request', p_request_id::text,
          'database', 'HIGH', 'DENIED',
          'Service request read denied: caller does not own the resource',
          '{}'::jsonb, null, null, 'trusted'
        );
      exception when others then
        raise warning 'SecureGuard write failed for a service request denial';
      end;
    end if;
    return null;
  end if;
  return salahly_private.service_request_snapshot(p_request_id);
end;
$function$;
alter function public.get_service_request(uuid) owner to postgres;
revoke all privileges on function public.get_service_request(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_service_request(uuid) to authenticated;

-- A trusted counter trigger records a burst event only at configured multiples.
-- The business insert is never blocked by monitoring failures.
create or replace function salahly_private.security_watch_request_burst()
returns pg_catalog.trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  recent integer;
begin
  select pg_catalog.count(*) into recent
    from public.service_requests
    where customer_id = new.customer_id
      and created_at >= new.created_at - interval '10 minutes';
  if recent >= 5 and recent % 5 = 0 then
    begin
      perform public.security_record_event(
        'SUSPICIOUS_REQUEST', new.customer_id, 'service_request', new.id::text,
        'database', 'MEDIUM', 'SUCCESS',
        'Trusted counter observed a service request creation burst',
        pg_catalog.jsonb_build_object('count_10m', recent),
        null, null, 'trusted'
      );
    exception when others then
      raise warning 'SecureGuard request burst event write failed: %', sqlerrm;
    end;
  end if;
  return new;
end;
$function$;
alter function salahly_private.security_watch_request_burst() owner to postgres;
revoke all privileges on function salahly_private.security_watch_request_burst()
  from public, anon, authenticated, service_role;
drop trigger if exists salahly_security_request_burst on public.service_requests;
create trigger salahly_security_request_burst
  after insert on public.service_requests
  for each row execute function salahly_private.security_watch_request_burst();

create or replace function salahly_private.security_watch_quote_burst()
returns pg_catalog.trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  recent integer;
begin
  select pg_catalog.count(*) into recent
    from public.provider_quotes
    where provider_id = new.provider_id
      and created_at >= new.created_at - interval '10 minutes';
  if recent >= 10 and recent % 10 = 0 then
    begin
      perform public.security_record_event(
        'SUSPICIOUS_REQUEST', new.provider_id, 'provider_quote', new.id::text,
        'database', 'MEDIUM', 'SUCCESS',
        'Trusted counter observed a provider quote submission burst',
        pg_catalog.jsonb_build_object('count_10m', recent),
        null, null, 'trusted'
      );
    exception when others then
      raise warning 'SecureGuard quote burst event write failed: %', sqlerrm;
    end;
  end if;
  return new;
end;
$function$;
alter function salahly_private.security_watch_quote_burst() owner to postgres;
revoke all privileges on function salahly_private.security_watch_quote_burst()
  from public, anon, authenticated, service_role;
drop trigger if exists salahly_security_quote_burst on public.provider_quotes;
create trigger salahly_security_quote_burst
  after insert on public.provider_quotes
  for each row execute function salahly_private.security_watch_quote_burst();

create or replace function salahly_private.security_watch_profile_role()
returns pg_catalog.trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  changed_fields text[];
begin
  if new.role is distinct from old.role then
    begin
      perform public.security_record_event(
        'ROLE_CHANGE_SUCCESS', auth.uid(), 'profile', new.id::text,
        'database', 'HIGH', 'SUCCESS',
        'Profile role changed by a trusted server operation',
        pg_catalog.jsonb_build_object('old_role', old.role, 'new_role', new.role),
        null, null, 'trusted'
      );
    exception when others then
      raise warning 'SecureGuard profile role event write failed: %', sqlerrm;
    end;
  end if;
  -- Contact/identity changes are security-relevant, so the fact of the change
  -- is recorded. Only field names are stored; the previous and new values are
  -- deliberately never written to security evidence.
  changed_fields := array[]::text[];
  if new.phone is distinct from old.phone then changed_fields := pg_catalog.array_append(changed_fields, 'phone'); end if;
  if new.city is distinct from old.city then changed_fields := pg_catalog.array_append(changed_fields, 'city'); end if;
  if new.full_name is distinct from old.full_name then changed_fields := pg_catalog.array_append(changed_fields, 'full_name'); end if;
  if pg_catalog.array_length(changed_fields, 1) is not null then
    begin
      perform public.security_record_event(
        'ACCOUNT_SECURITY_CHANGE', auth.uid(), 'profile', new.id::text,
        'database', 'MEDIUM', 'SUCCESS',
        'Account contact details were changed',
        pg_catalog.jsonb_build_object('fields', changed_fields),
        null, null, 'trusted'
      );
    exception when others then
      raise warning 'SecureGuard profile change event write failed: %', sqlerrm;
    end;
  end if;
  return new;
end;
$function$;
alter function salahly_private.security_watch_profile_role() owner to postgres;
revoke all privileges on function salahly_private.security_watch_profile_role()
  from public, anon, authenticated, service_role;
drop trigger if exists salahly_security_profile_role on public.profiles;
create trigger salahly_security_profile_role
  after update of role, phone, city, full_name on public.profiles
  for each row execute function salahly_private.security_watch_profile_role();

-- Realtime is delivery only; RLS still decides which rows each subscriber may
-- receive. The publication may not exist in a plain PostgreSQL test database.
do $realtime$
begin
  if exists (select 1 from pg_catalog.pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_catalog.pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'security_events'
    ) then
      alter publication supabase_realtime add table public.security_events;
    end if;
    if not exists (
      select 1 from pg_catalog.pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'security_alerts'
    ) then
      alter publication supabase_realtime add table public.security_alerts;
    end if;
    if not exists (
      select 1 from pg_catalog.pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'incident_history'
    ) then
      alter publication supabase_realtime add table public.incident_history;
    end if;
  end if;
end;
$realtime$;

notify pgrst, 'reload schema';
commit;

-- Operational notes:
-- * Retain security_events and security_alerts while investigations are open.
--   This migration intentionally does not delete forensic evidence. A future
--   trusted retention job may archive events older than 180 days to cold
--   storage after legal/operational review.
-- * Supabase Auth failures appear in the custom dashboard only when the hosted
--   project exposes auth.audit_log_entries and the detection function is run.
--   If that table is unavailable, brute-force monitoring is limited to the
--   platform's own Auth logs.
-- * Storage denials are not available through a client-safe database hook.
--   STORAGE_ACCESS_DENIED is reserved for future trusted integration.
