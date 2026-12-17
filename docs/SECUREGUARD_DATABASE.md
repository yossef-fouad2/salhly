# Salahly SecureGuard - Database

Migrations: `supabase/migrations/202612120001_secureguard.sql` (additive),
`202612120002_secureguard_invariants.sql` (sanitizers as SECURITY DEFINER) and
`202612120003_secureguard_window_catchup.sql` (evaluates the current and
previous aligned window with per-window dedupe).

## Tables

### `public.security_admins`

| Column | Type | Notes |
| --- | --- | --- |
| user_id | uuid PK | FK to `profiles(id)` on delete cascade |
| granted_by | uuid | FK to `profiles(id)` on delete set null |
| granted_at | timestamptz | server timestamp |
| note | text | optional, bounded |

No client write policy. A user may select only their own row (used by Flutter to
show the SecureGuard entry). Server-side checks use `security_is_admin()`.

### `public.security_events`

| Column | Type | Notes |
| --- | --- | --- |
| id | uuid PK | generated |
| event_type | text | FK to the private event-type allowlist |
| actor_id | uuid | nullable |
| target_type, target_id | text | bounded, optional |
| source | text | `auth.audit`, `database`, `edge.*`, `client`, `bootstrap` |
| severity | text | LOW/MEDIUM/HIGH/CRITICAL |
| outcome | text | SUCCESS/FAILURE/DENIED/UNKNOWN |
| description | text | 1-500 chars, sanitized |
| metadata | jsonb | object, <= 8 KB, sanitized |
| correlation_id | uuid | optional |
| trust_level | text | trusted/platform/unverified |
| source_event_id | text | unique with source for idempotent platform ingest |
| created_at | timestamptz | trusted timestamp |

Indexes: created_at/id, event_type/created_at, actor/created_at, severity,
correlation, unique `(source, source_event_id)`.

### `public.detection_rules`

`id` (`R01`-style), `rule_name`, `alert_type`, `description`, `event_type`,
`threshold`, `time_window_seconds`, `severity`, `enabled`, `configuration`,
timestamps. Seeded with R01-R06 on conflict do nothing, so administrator edits
survive reapplication. RLS SELECT administrator only; writes only through
`security_update_detection_rule`.

### `public.security_alerts`

`id`, `event_id` (evidence), `rule_id`, `alert_type`, `severity`, `risk_score`
(0-100), `title`, `description`, `status`, `dedupe_key`, `window_start`,
`score_explanation`, `created_at`, `acknowledged_at`, `resolved_at`.
Unique `(rule_id, dedupe_key, window_start)`. Status/timestamp consistency is
enforced by CHECK constraints. RLS SELECT administrator only; no direct writes.

### `public.incident_history`

`id`, `alert_id`, `administrator_id`, `action`, `investigation_notes`,
`previous_status`, `new_status`, `created_at`. Only status RPCs and the note RPC
insert rows. RLS SELECT administrator only.

### `public.security_test_results`

Controlled defensive-test evidence only: `scenario_code` T01-T06,
`environment` local/staging/test, `passed`, `details`, sanitized `evidence`,
`is_test_data = true`, `executed_at`. RLS SELECT administrator only; inserts only
through service-role `security_record_test_result`. This keeps test evidence
visibly separate from production telemetry.

### Private objects (`salahly_private`)

- `security_event_types`: event taxonomy, category, default severity,
  `client_reportable`.
- `security_rate_windows`: per-actor fixed-window counters for client telemetry.
- `security_*` helper functions: sanitizer, insertion, quota, detection. The
  sanitizers are pure SECURITY DEFINER routines with `search_path = ''` and no
  EXECUTE grant for any API role.
  evaluator, admin check.

No usage/table grants are given to API roles for the private tables. Functions
run as the owner with `search_path = ''` and fully qualified names.

## Metrics and aggregation

No duplicated statistics table is maintained. The required `security_metrics`
are computed on demand from `security_events` and `security_alerts`:

- `security_overview()`: totals, severity/source/category distributions, 14-day
  activity, recent events, open/resolved/false-positive counts, blocked
  operations and average detection latency.
- `security_report()`: totals, suspicious events, detection rate, false-positive
  rate, prevention rate, latency, severity/status distributions and controlled
  test scenarios.
- `security_list_events()` / `security_list_alerts()`: keyset pagination with
  bounded page size (1-100).
- `security_alert_detail()`: evidence, rule, score explanation, related events
  and investigation history.

This avoids stale duplicate statistics. If volume later requires materialized
views, they should be refreshed by a trusted job and documented as a separate
performance change.

## RLS and grants

- RLS enabled on all exposed tables.
- SELECT policies use `public.security_is_admin()`; `security_admins` uses
  `auth.uid() = user_id` for self-read only.
- There are no INSERT/UPDATE/DELETE policies for `anon` or `authenticated`.
- Table and column privileges are revoked from `public`, `anon`, `authenticated`
  and `service_role`, then only the necessary SELECT is granted to
  `authenticated`. Service role does not get direct table DML; it uses definer
  functions.
- Function EXECUTE is revoked from all roles and granted explicitly:
  - `security_record_event`, `security_ingest_auth_audit`,
    `security_run_detection`, `security_bootstrap_admin`,
    `security_record_test_result`: `service_role`
  - `security_report_client_event`, read RPCs, alert/rule/admin RPCs:
    `authenticated` with internal administrator checks
  - helper functions: no API grants

## Safe function conventions

- Every definer function sets `search_path = ''` and schema-qualifies objects.
- Administrator checks use `auth.uid()` and `security_admins`, never a
  client-supplied role claim.
- `security_record_event` measures trusted time; auth audit ingestion passes a
  bounded original platform timestamp.
- Metadata is recursively bounded and redacts credential-like strings and
  forbidden keys (`password`, `token`, `jwt`, `email`, `prompt`, `content`,
  etc.).
- Status RPCs validate transitions, write history and return safe JSON for
  rejected calls rather than leaking internals.

## Instrumentation

- `get_service_request` was replaced to add verified BOLA evidence while keeping
  its `NULL` return for non-owned requests and `42501` for non-customers.
- `service_requests` insert trigger records a trusted burst signal at every 5th
  request in 10 minutes.
- `provider_quotes` insert trigger records a trusted burst signal at every 10th
  quote in 10 minutes.
- `profiles` role update trigger records trusted role changes.
- Trigger failures are warnings, not business failures.

## Retention

No retention deletion is automated. `security_events` and `security_alerts` are
forensic evidence. Recommended operational policy (not enforced by the
migration):

- Keep open-incident evidence until resolution plus the organization's incident
  retention period.
- Archive closed events older than 180 days to controlled cold storage after
  legal/security review.
- Do not delete evidence automatically without an explicit approved policy.
- Back up before any archival and keep `incident_history` with its alert.

## Bootstrap

The first administrator must be added by a trusted operator, never by a client:

```sql
-- Run as the postgres owner in the Supabase SQL editor.
select public.security_bootstrap_admin(
  (select id from public.profiles order by created_at limit 1) -- replace with real profile id
);
```

`security_bootstrap_admin` is executable by `service_role` only. It records a
`ROLE_CHANGE_SUCCESS` event with source `bootstrap`. Thereafter, administrators
use `security_grant_admin` / `security_revoke_admin`, both server-verified and
audited.
