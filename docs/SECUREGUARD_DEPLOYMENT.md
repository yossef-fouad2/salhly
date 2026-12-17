# Salahly SecureGuard - Deployment

Hosted deployment was executed against the linked `salhly` project
(`uqhykebllzrwmjddbnlg`) on 2026-12-13 through Supabase CLI 3.4.0. The project
was paused, so it was restored first through the Management API. Function
secrets were generated locally and never printed. The one gap is R01: this
project's `auth.audit_log_entries` stays empty, so brute-force detection has no
hosted telemetry. See the verification table in section 9.

Remaining release step: repeat this procedure for staging with real sign-in
traffic, then apply the same migrations to production.

## 1. Prerequisites

- Supabase CLI logged into the target project.
- Existing Salahly migrations already applied.
- Flutter project configured with the project URL and anon key (set in
  `SETUP.md` / `.env`).
- Two random 64-hex secrets (one for ingest, one for detection). Do not reuse the
  service-role key.

```powershell
# Generate one secret per purpose; repeat for the second value.
openssl rand -hex 32
# If openssl is unavailable on Windows:
-join ((1..32) | ForEach-Object { '{0:x2}' -f (Get-Random -Minimum 0 -Maximum 256) })
```

## 1b. Deploy the trusted login gateway

Supabase Auth does not write audit rows on this project, so password sign-in is
proxied by a small function that records trusted success/failure events:^n
```powershell
supabase functions deploy auth-login --no-verify-jwt
```^n
The Flutter `AuthService.login` calls it and then establishes the session with
the returned tokens. If the function is missing or the upstream fails, the app
falls back to direct `signInWithPassword` so sign-in never breaks; that fallback
is not journaled (SG-F19). No extra secret is required because the function uses
the project's built-in `SUPABASE_SERVICE_ROLE_KEY`.

## 2. Apply the database migrations

Three additive migrations implement SecureGuard. Apply all three, in order:

1. `202612120001_secureguard.sql` - tables, RLS, grants, RPCs, triggers, rules.
2. `202612120002_secureguard_invariants.sql` - recreates the sanitizer helpers as
   SECURITY DEFINER so every `salahly_private` routine satisfies the project
   definer invariant. It changes no table, policy, grant or detection behaviour
   and is safe to re-run.
3. `202612120003_secureguard_window_catchup.sql` - evaluates the current and
   previous aligned window so events that arrive late in a window are still
   alerted. Keeps per-window deduplication. The scheduler must run at least once
   per rule window (300s for R01/R03/R04/R05, 600s for R02/R06).

```powershell
supabase db push
# or, for a linked project:
supabase migration up --linked
```

Required checks:

- `security_admins`, `security_events`, `detection_rules`, `security_alerts`,
  `incident_history`, `security_test_results` exist.
- RLS is enabled on all six tables.
- `security_events` and `security_alerts` are in `supabase_realtime` (the
  migration adds them if the publication exists).
- The `get_service_request` replacement is active and still returns `NULL` for a
  non-owned request and `42501` for a non-customer.

Post-apply verification:

```sql
-- 1. Every private routine must be definer, postgres-owned, locked search_path,
--    and not executable by anon.
select n.nspname || '.' || p.proname as offender
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'salahly_private'
  and (not p.prosecdef
    or pg_get_userbyid(p.proowner) <> 'postgres'
    or not coalesce(p.proconfig @> array['search_path=""'], false)
    or has_function_privilege('anon', p.oid, 'EXECUTE'));
-- Expect: zero rows.

-- 2. RLS enabled on every SecureGuard table.
select relname, relrowsecurity from pg_class
where oid in ('public.security_events'::regclass, 'public.security_alerts'::regclass,
  'public.detection_rules'::regclass, 'public.incident_history'::regclass,
  'public.security_test_results'::regclass, 'public.security_admins'::regclass);
-- Expect: relrowsecurity = true for all six.

-- 3. Publication membership.
select tablename from pg_publication_tables
where pubname = 'supabase_realtime'
  and tablename in ('security_events','security_alerts','incident_history');
-- Expect: three rows in a Supabase project.
```

Do not edit or remove existing migrations. If the hosted project already
contains a conflicting trigger or function name, review the conflict rather than
dropping business objects.

## 3. Deploy Edge functions

```powershell
supabase secrets set SECURITY_INGEST_SECRET="<64 hex>"
supabase secrets set SECURITY_DETECT_SECRET="<64 hex>"
supabase functions deploy security-ingest --no-verify-jwt
supabase functions deploy security-detect --no-verify-jwt
# Redeploy the AI function so it emits fixed-pattern security events.
supabase functions deploy ai-diagnose --no-verify-jwt
```

`supabase/config.toml` sets `verify_jwt = false` for the new functions because
they perform their own authentication:

- `security-ingest`: a 64-hex trusted secret for backend callers, or an
  authenticated user JWT for explicitly unverified client telemetry.
- `security-detect`: a 64-hex scheduler secret, or an authenticated JWT whose
  account is re-checked against `security_admins`.

The handlers reject a secret equal to the service-role key and never log request
bodies.

## 4. Bootstrap the first administrator

Get the target profile id:

```sql
select id, full_name, role
from public.profiles
where full_name = 'Replace with the intended administrator';
```

Run in the Supabase SQL editor as the postgres owner:

```sql
select public.security_bootstrap_admin('<profile-uuid>');
```

Verify:

```sql
select * from public.security_admins;
select public.security_admin_status();
```

The first call records a `ROLE_CHANGE_SUCCESS` event with source `bootstrap`.
Subsequent grants should use `security_grant_admin` from an administrator
session, which records audit evidence.

## 5. Verify Auth audit visibility

Detection calls `security_ingest_auth_audit()` before rule evaluation. It reads
`auth.audit_log_entries` only if the table exists and returns 0 otherwise.

Check in the SQL editor:

```sql
select to_regclass('auth.audit_log_entries');
select count(*) from auth.audit_log_entries;
```

If the table is absent or empty after real login attempts, brute-force
monitoring has no trusted Auth telemetry. Do not substitute client failure
reports as authoritative evidence. Record the limitation and use the platform
Auth logs as the fallback.

## 6. Schedule detection

`security-detect` can be invoked:

- by an authenticated security administrator (the Reports screen also has a
  "Run detection" action), or
- by a scheduler using `SECURITY_DETECT_SECRET`.

Example scheduler request:

```text
POST https://<project-ref>.supabase.co/functions/v1/security-detect
Authorization: Bearer <SECURITY_DETECT_SECRET>
Content-Type: application/json
Body: {}
```

Use Supabase Cron / a trusted external scheduler to invoke it every few minutes
(for example every five minutes). Do not put the secret in the Flutter app. Do
not expose the service-role key.

### Deployed configuration (2026-12-13)

On this project `pg_cron` was enabled as postgres and the job calls the SECURITY
DEFINER function directly instead of making an HTTP request. That avoids putting
the detect secret into SQL history or Vault:

```sql
create extension if not exists pg_cron with schema extensions;

select cron.schedule(
  'secureguard-detect',
  '*/5 * * * *',
  select public.security_run_detection(null);
);
```

The job runs as postgres, which owns the function, so no API key is involved.
Verified: two scheduled runs succeeded and a controlled event was alerted in the
03:20 window by the 03:30 run. Check with:

```sql
select jobid, schedule, active from cron.job where jobname = 'secureguard-detect';
select start_time, status from cron.job_run_details where jobid = 1 order by start_time desc limit 5;
```

### HTTP scheduler alternative

If you prefer to invoke the Edge Function, store the detect secret in Vault and
schedule the call from SQL (run once, as postgres):

```sql
-- Store the secret once; never commit it.
select vault.create_secret('<64-hex-detect-secret>', 'security_detect_secret');

select cron.schedule(
  'secureguard-detect',
  '*/5 * * * *',
  $$
  select net.http_post(
    url := 'https://<project-ref>.supabase.co/functions/v1/security-detect',
    headers := jsonb_build_object(
      'Authorization', 'Bearer ' || (
        select decrypted_secret from vault.decrypted_secrets
        where name = 'security_detect_secret'
      ),
      'Content-Type', 'application/json'
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 20000
  );
  $$
);
```

If `pg_cron`/`pg_net` are unavailable on the plan, use an external scheduler
(GitHub Actions cron, Cloud Scheduler) with the same request. Confirm scheduling
after deploying by checking that alerts appear without a manual "Run detection"
click, and that `security_run_detection` succeeds when invoked with the secret.

## 7. Realtime

Realtime uses the existing `supabase_realtime` publication. Confirm:

```sql
select * from pg_publication_tables
where pubname = 'supabase_realtime'
  and tablename in ('security_events', 'security_alerts', 'incident_history');
```

Then sign in as a security administrator in the app and open SecureGuard. The
dashboard should show recent rows and receive new alerts. Realtime respects RLS:
customers and providers must not receive security rows. Realtime is delivery
only, not authorization.

## 8. Flutter configuration

No new package is required. The SecureGuard repository uses the existing
Supabase client and existing `go_router`/`bloc` stack.

- Live mode: the profile screen shows the SecureGuard entry only when the
  authenticated profile is a security administrator. A direct deep link is also
  guarded by the router and the database.
- Demo mode: synthetic records are labeled `DEMO / TEST DATA`; the customer demo
  profile can open the dashboard for interface review. Demo metrics must not be
  cited as production security metrics.

Run:

```powershell
flutter pub get
flutter analyze
flutter test
flutter run
```

## 9. Verification checklist

Result for the 2026-12-13 hosted run. Repeat and record output for staging and
production.

- [x] `202612120001`, `202612120002` and `202612120003` applied; prior
      migrations were not edited.
- [x] Definer-invariant query returned zero rows.
- [x] RLS enabled on all six tables; a customer direct read returned zero rows.
- [x] Admin RPC access works; direct table UPDATE is denied by grants/RLS.
- [x] Bootstrap admin can read overview, alerts and all six rules.
- [x] `security-detect` with the scheduler secret returned `trusted:true`; no
      auth returned 401.
- [ ] Auth audit ingestion: `auth.audit_log_entries` exists but stayed empty
      after five real failed sign-ins, so R01 is unassessed on this project.
- [x] Detection produced alerts for controlled scenarios (BOLA R02/R03, AI R06).
- [x] Acknowledgement, investigation, resolution and a note wrote history.
- [x] Realtime delivered an alert to the admin and none to a customer.
- [x] No secret values appear in logs, Flutter code or committed files; only
      SHA-256 digests appear in `secrets list`.
- [x] Scheduled detection runs every five minutes through `pg_cron`.
- [ ] Retention/archival policy still requires owner approval.

## 9b. Synthetic hosted records

The hosted verification created deliberate test records in the demo project:
five foreign-request reads, two realtime probes, two AI probes, one scheduled-run
probe, one denied rule change, and their R02/R03/R06 alerts and incident history.
They are labelled in descriptions ("Hosted catch-up probe", "Realtime probe",
"Scheduled detection probe") and use the synthetic test administrator
`617417b8-b244-4709-b7a1-d11fcddeaedd`.

To start the demo database clean after review (destructive; run only with owner
approval and after exporting anything you need):

```sql
delete from public.incident_history
where alert_id in (select id from public.security_alerts where rule_id in ('R02','R03','R06'));
delete from public.security_alerts where rule_id in ('R02','R03','R06');
delete from public.security_events
where source in ('edge.ai','edge.guard')
  or source_event_id like 'realtime-%'
  or description in ('Hosted catch-up probe','Scheduled detection probe')
  or description like 'late-window failure %'
  or description like 'inside-window failure %'
  or description like 'below-threshold failure %';
```

Keep at least one row in `security_admins` while the dashboard is in use.

## 10. Rollback / incident notes

Both migrations are additive; `202612120002` only recreates three pure
sanitizers and is safe to re-run. `202612120001` replaces `get_service_request`
and adds triggers. If rollback is required, restore the prior function definition
from the existing migration history and drop the SecureGuard tables/triggers only
after exporting security evidence. Do not drop evidence during an open
investigation. Never disable RLS as a shortcut.
