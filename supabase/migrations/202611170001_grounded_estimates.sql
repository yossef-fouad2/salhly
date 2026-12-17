-- Read-only, one explicitly confirmed scope. No quote, booking or estimate writes.
begin;
create or replace function public.preview_grounded_estimate(
  p_category_id uuid, p_appliance_type text, p_city text, p_scope_code text
)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $function$
declare
  normalized_city text := salahly_private.maintenance_trim(p_city);
  instant timestamptz := pg_catalog.clock_timestamp();
  result jsonb;
begin
  if not salahly_private.request_customer_is_self(auth.uid()) then
    raise exception using errcode = '42501', message = 'maintenance.errors.access';
  end if;
  if normalized_city is null or pg_catalog.char_length(normalized_city) not between 2 and 100 then
    raise exception using message = 'maintenance.errors.city';
  end if;
  if p_category_id is null or not exists (
    select 1 from public.maintenance_appliance_types t
    join public.service_categories c on c.slug = t.category_slug
    join public.maintenance_scopes s on s.appliance_type = t.appliance_type
    where t.appliance_type = p_appliance_type and c.id = p_category_id
      and s.scope_code = p_scope_code and t.is_active and c.is_active and s.is_active
  ) then raise exception using message = 'maintenance.errors.scope'; end if;

  with applicable as materialized (
    select v.id, v.provider_id, p.full_name, s.min_amount_minor, s.max_amount_minor,
      salahly_private.maintenance_version_snapshot(v.id) || pg_catalog.jsonb_build_object(
        'scope_rates',pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
          'scope_code',s.scope_code,'min_amount_minor',s.min_amount_minor,'max_amount_minor',s.max_amount_minor))) as version
    from public.provider_rate_cards c
    join public.provider_rate_versions v on v.id = c.published_version_id
    join public.provider_rate_version_scopes s on s.version_id = v.id and s.scope_code = p_scope_code
    join public.profiles p on p.id = v.provider_id
    where v.appliance_type = p_appliance_type and pg_catalog.lower(v.city) = pg_catalog.lower(normalized_city)
      and v.published_at <= instant and v.valid_until > instant
      and salahly_private.maintenance_rate_applicable(c.id)
  )
  select pg_catalog.jsonb_build_object(
    'category_id',p_category_id,'appliance_type',p_appliance_type,'city',normalized_city,'scope_code',p_scope_code,
    'currency','EGP','calculated_at',salahly_private.maintenance_utc(instant),
    'min_amount_minor',min(min_amount_minor),'max_amount_minor',max(max_amount_minor),
    'sources',coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'provider_name',full_name,'version',version) order by provider_id,id),'[]'::jsonb))
  into result from applicable;
  return result;
end;
$function$;
alter function public.preview_grounded_estimate(uuid,text,text,text) owner to postgres;
revoke all privileges on function public.preview_grounded_estimate(uuid,text,text,text) from public, anon, authenticated, service_role;
grant execute on function public.preview_grounded_estimate(uuid,text,text,text) to authenticated;
commit;
