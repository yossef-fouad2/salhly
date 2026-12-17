-- SecureGuard invariant alignment.
--
-- The project-wide definer invariant checked by
-- supabase/tests/provider_onboarding_rls.sql requires every routine in
-- salahly_private to be SECURITY DEFINER, owned by postgres, configured with an
-- empty search_path, and not executable by anon. The first SecureGuard
-- migration created three pure sanitizer helpers as invoker routines with an
-- empty search_path but without SECURITY DEFINER, so the invariant suite failed
-- when the SecureGuard migration was applied.
--
-- The sanitizers read and write no tables and reference no unqualified names.
-- Marking them SECURITY DEFINER does not grant any additional privilege; EXECUTE
-- stays revoked from public, anon, authenticated and service_role. This
-- migration only restates the same bodies with the required routine attributes.
begin;
set local search_path = '';
set local standard_conforming_strings = on;

create or replace function salahly_private.security_sanitize_text(p_value text)
returns text
language plpgsql immutable security definer set search_path = ''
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
revoke all privileges on function salahly_private.security_sanitize_text(text)
  from public, anon, authenticated, service_role;

create or replace function salahly_private.security_sanitize_value(p_value jsonb, p_depth integer)
returns jsonb
language plpgsql immutable security definer set search_path = ''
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
revoke all privileges on function salahly_private.security_sanitize_value(jsonb, integer)
  from public, anon, authenticated, service_role;

create or replace function salahly_private.security_sanitize_metadata(p_metadata jsonb)
returns jsonb
language plpgsql immutable security definer set search_path = ''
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
revoke all privileges on function salahly_private.security_sanitize_metadata(jsonb)
  from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';
commit;

-- Operational notes:
-- * This migration is additive and idempotent (CREATE OR REPLACE + ALTER OWNER).
-- * No table, policy, grant to an API role, or detection behaviour changes.
-- * Apply it directly after 202612120001_secureguard.sql.
