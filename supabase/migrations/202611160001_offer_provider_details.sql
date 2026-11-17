-- Read-only public professional projection for the current request customer.
-- No avatar or review infrastructure exists; do not manufacture those fields.
begin;
create or replace function public.get_offer_provider_details(
  p_request_id uuid, p_provider_ids uuid[]
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.service_requests r
    join public.profiles c on c.id = r.customer_id
    where r.id = p_request_id and c.id = auth.uid() and c.role = 'customer'
  ) then
    raise exception 'marketplace.errors.access';
  end if;
  if p_provider_ids is null or cardinality(p_provider_ids) > 50 then
    raise exception 'marketplace.errors.invalid';
  end if;
  return pg_catalog.jsonb_build_object('items', coalesce((
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'provider_id', p.user_id,
      'bio', p.bio,
      'service_areas', coalesce((select pg_catalog.jsonb_agg(a.label order by a.position)
        from public.provider_service_areas a where a.user_id = p.user_id), '[]'::jsonb),
      'verified', coalesce((select v.status = 'verified'
        from public.provider_verifications v where v.user_id = p.user_id
        order by v.submitted_at desc, v.id desc limit 1), false)
    ) order by p.user_id)
    from public.provider_profiles p
    join public.profiles account on account.id = p.user_id and account.role = 'provider'
    where p.user_id = any(p_provider_ids) and exists (
      select 1 from public.provider_quotes q
      where q.request_id = p_request_id and q.provider_id = p.user_id
    )
  ), '[]'::jsonb));
end;
$$;
alter function public.get_offer_provider_details(uuid, uuid[]) owner to postgres;
revoke all on function public.get_offer_provider_details(uuid, uuid[]) from public, anon, authenticated, service_role;
grant execute on function public.get_offer_provider_details(uuid, uuid[]) to authenticated;
commit;
