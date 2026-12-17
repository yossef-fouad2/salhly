-- Only counters persist; photos, prompts and generated suggestions never enter SQL.
begin;
create table if not exists public.ai_assistance_quotas (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  minute_started_at timestamptz not null,
  minute_count integer not null check (minute_count between 0 and 5),
  day_started_at timestamptz not null,
  day_count integer not null check (day_count between 0 and 20)
);
alter table public.ai_assistance_quotas enable row level security;
revoke all on public.ai_assistance_quotas from public, anon, authenticated, service_role;

create or replace function public.consume_ai_assistance_quota(p_user_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  quota public.ai_assistance_quotas%rowtype;
  current_time_value timestamptz;
begin
  -- Recheck the trusted application role, even for trusted server calls.
  if not exists (select 1 from public.profiles where id=p_user_id and role='customer') then
    raise exception 'Customer access required' using errcode='42501';
  end if;
  insert into public.ai_assistance_quotas values(p_user_id,clock_timestamp(),0,clock_timestamp(),0)
    on conflict (user_id) do nothing;
  -- The insert/row lock serializes simultaneous isolates before reading time/counts.
  select * into strict quota from public.ai_assistance_quotas where user_id=p_user_id for update;
  current_time_value := clock_timestamp();
  if current_time_value >= quota.minute_started_at + interval '1 minute' then
    quota.minute_started_at := current_time_value; quota.minute_count := 0;
  end if;
  if current_time_value >= quota.day_started_at + interval '1 day' then
    quota.day_started_at := current_time_value; quota.day_count := 0;
  end if;
  if quota.minute_count >= 5 or quota.day_count >= 20 then return false; end if;
  update public.ai_assistance_quotas set
    minute_started_at=quota.minute_started_at, minute_count=quota.minute_count+1,
    day_started_at=quota.day_started_at, day_count=quota.day_count+1
    where user_id=p_user_id;
  return true;
end $$;
alter function public.consume_ai_assistance_quota(uuid) owner to postgres;
revoke all on function public.consume_ai_assistance_quota(uuid) from public, anon, authenticated, service_role;
grant execute on function public.consume_ai_assistance_quota(uuid) to service_role;
-- Exactly one row per participating profile, reused forever and cascade-deleted
-- with the profile, bounds growth without a scheduler or request-content storage.
commit;
