-- Review leads only. Nothing in this migration changes marketplace or rating state.
begin;
set local search_path = '';

create table if not exists salahly_private.fraud_flags (
  rule_code text not null check (rule_code in ('request_burst', 'repeated_extreme_reviews', 'rapid_five_star_job')),
  event_id uuid not null,
  event_at timestamptz not null,
  customer_id uuid not null,
  provider_id uuid,
  evidence jsonb not null check (pg_catalog.jsonb_typeof(evidence) = 'object'),
  detected_at timestamptz not null default pg_catalog.clock_timestamp(),
  dismissed_at timestamptz check (dismissed_at >= detected_at),
  primary key (rule_code, event_id)
);
alter table salahly_private.fraud_flags owner to postgres;
alter table salahly_private.fraud_flags enable row level security;
alter table salahly_private.fraud_flags force row level security;
revoke all on table salahly_private.fraud_flags from public, anon, authenticated, service_role;
revoke all (rule_code, event_id, event_at, customer_id, provider_id, evidence, detected_at, dismissed_at)
  on salahly_private.fraud_flags from public, anon, authenticated, service_role;
create index if not exists fraud_flags_pending_idx on salahly_private.fraud_flags (detected_at desc)
  where dismissed_at is null;

create index if not exists service_requests_fraud_scan_idx on public.service_requests (created_at);
create index if not exists service_job_reviews_fraud_scan_idx on public.service_job_reviews (created_at)
  where rating in (1, 5);

-- One day of event timestamps per call. A trusted operator can replay a missed
-- day; the Edge Function always uses the database clock, never a client clock.
create or replace function public.scan_fraud_signals(p_as_of timestamptz default pg_catalog.clock_timestamp())
returns integer language plpgsql security definer set search_path = '' as $function$
declare
  scan_start timestamptz;
  added integer;
begin
  if p_as_of is null or not pg_catalog.isfinite(p_as_of) or p_as_of > pg_catalog.clock_timestamp() then
    raise exception using errcode = '22023', message = 'Expected a finite scan end no later than now';
  end if;
  scan_start := p_as_of - interval '24 hours';

  -- Read the extra history BEFORE filtering candidate events. UUID ordering
  -- breaks timestamp ties, so only the threshold-crossing and later events flag.
  with requests as (
    select id, customer_id, created_at, pg_catalog.lag(created_at, 4) over (
      partition by customer_id order by created_at, id
    ) as first_at
    from public.service_requests
    where created_at between scan_start - interval '10 minutes' and p_as_of
  ), reviews as (
    select job_id, customer_id, provider_id, rating, created_at, pg_catalog.lag(created_at, 2) over (
      partition by customer_id, provider_id, rating order by created_at, job_id
    ) as first_at
    from public.service_job_reviews
    where rating in (1, 5) and created_at between scan_start - interval '24 hours' and p_as_of
  ), signals as (
    select 'request_burst' as rule_code, id as event_id, created_at as event_at, customer_id, null::uuid as provider_id,
      pg_catalog.jsonb_build_object('last_5_span_seconds', extract(epoch from created_at - first_at)) as evidence
    from requests
    where created_at > scan_start and created_at - first_at <= interval '10 minutes'
    union all
    select 'repeated_extreme_reviews', job_id, created_at, customer_id, provider_id,
      pg_catalog.jsonb_build_object('rating', rating, 'last_3_span_seconds', extract(epoch from created_at - first_at))
    from reviews
    where created_at > scan_start and created_at - first_at <= interval '24 hours'
    union all
    select 'rapid_five_star_job', r.job_id, r.created_at, r.customer_id, r.provider_id,
      pg_catalog.jsonb_build_object('quoted_minutes', j.duration_minutes,
        'acceptance_to_completion_seconds', extract(epoch from j.updated_at - j.created_at))
    from reviews r join public.service_jobs j on j.id = r.job_id
    where r.created_at > scan_start and r.rating = 5 and j.status = 'completed'
      and j.duration_minutes >= 60 and j.updated_at - j.created_at <= interval '5 minutes'
  )
  insert into salahly_private.fraud_flags (rule_code, event_id, event_at, customer_id, provider_id, evidence)
    select rule_code, event_id, event_at, customer_id, provider_id, evidence from signals
    order by rule_code, event_id
    on conflict (rule_code, event_id) do nothing;
  get diagnostics added = row_count;
  return added;
end;
$function$;
alter function public.scan_fraud_signals(timestamptz) owner to postgres;
revoke all on function public.scan_fraud_signals(timestamptz) from public, anon, authenticated, service_role;
grant execute on function public.scan_fraud_signals(timestamptz) to service_role;

notify pgrst, 'reload schema';
commit;
