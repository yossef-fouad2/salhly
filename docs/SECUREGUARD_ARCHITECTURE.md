# Salahly SecureGuard - Architecture

## Purpose

SecureGuard is a defensive security monitoring and intrusion-detection layer
inside the existing Salahly Flutter + Supabase application. It preserves the
existing customer/provider business flows, authorization rules and row-level
security. It adds security evidence, deterministic detection, administrator
alert handling, realtime delivery and a dedicated dashboard.

## Data flow

```text
Flutter app (customer / provider / security administrator)
        |
        | Supabase Auth session + PostgREST / Realtime
        v
Supabase Auth  --->  auth.audit_log_entries (platform evidence)
        |                         |
        |                         | security_ingest_auth_audit()
        v                         v
Existing PostgreSQL RLS/RPCs  --->  public.security_events
        |                              ^
        | verified denials / trusted triggers
        |
        +--------------> Edge function security-ingest (trusted secret or
        |                unverified authenticated client telemetry)
        |
        v
security-detect Edge function / security_run_detection_admin RPC
        |
        v
public.detection_rules ---> detection evaluator ---> public.security_alerts
        |                                                    |
        |                                                    v
        |                                      public.incident_history
        |
        +----------------------> Supabase Realtime (RLS-filtered)
                                        |
                                        v
                             SecureGuard Flutter dashboard
```

### Trust classifications

Every event stores `trust_level` and `source`:

| Classification | Source examples | Can satisfy detection rules? |
| --- | --- | --- |
| `platform` | `auth.audit` from `auth.audit_log_entries` | Yes |
| `trusted` | `database` verified RPC denial or trigger; `edge.*` service-role event | Yes |
| `unverified` | `client` telemetry accepted by `security_report_client_event` | No |

The detection evaluator filters `trust_level in ('trusted','platform')`.
Unverified client telemetry is visible to administrators only for context, is
rate-limited to 30 events/hour per user, and can never be promoted to
authoritative evidence by this code. A client cannot claim an event type that is
not marked `client_reportable` in the private catalog.

## Authorization

- Existing `profiles.role` remains `customer | provider`; no new business role
  was added and no existing RLS policy was weakened.
- SecureGuard administrators are stored in `public.security_admins`, a separate
  server-verified table. `security_is_admin()` checks `auth.uid()` against it.
- A user may read only their own administrator row through RLS, which lets the
  app show the SecureGuard entry without exposing the administrator list.
- All security records are read-only to clients. Alert state, rule changes,
  administrator grants and investigation notes go through validated
  `SECURITY DEFINER` RPCs that re-check the authenticated identity server-side.
- Edge functions validate the actual Supabase JWT and then re-check
  `security_admin_status()` before any administrator action.
- The Flutter route guard also checks `AppUser.isSecurityAdmin` for live mode,
  but it is a UX guard only; the database is the authorization boundary.

## Telemetry sources

1. **Application database events** - verified RPC denials, trusted burst
   counters and role-change triggers.
2. **Supabase Auth audit logs** - `login_failed`, `user_login`, `user_logout`,
   `user_recovery_requested`, `user_updated`, `user_signedup` are mapped to the
   event taxonomy by `security_ingest_auth_audit()`. The function is defensive
   about hosted GoTrue schema differences and returns 0 if the table is absent.
3. **Edge function events** - AI input patterns emit fixed pattern IDs via the AI
   Edge function; no conversation content is recorded.
4. **Authenticated client telemetry** - optional, explicitly `unverified`,
   stored separately and excluded from detection.
5. **Platform logs and storage** - reserved/acknowledged. The custom dashboard
   does not claim to capture every internal Supabase, PostgreSQL or Storage log.

## Detection and alerting

- `public.detection_rules` is data-driven, administrator-configurable and seeded
  with R01-R06.
- `security_run_detection()` (service role) and
  `security_run_detection_admin()` (verified administrator) run the same
  evaluator.
- Evaluation is serialized with an advisory transaction lock. Alerts use a
  unique `(rule_id, dedupe_key, window_start)` constraint, so repeated cycles do
  not duplicate an alert for the same subject and fixed time window.
- Risk scores are transparent: `base_risk_score + excess_events *
  score_per_excess`, bounded 0-100. Severity bands are documented project
  conventions, not universal standards. The explanation is stored on the alert.

## Realtime and dashboard

- `security_events`, `security_alerts` and `incident_history` are added to the
  `supabase_realtime` publication when it exists.
- Realtime respects RLS: only security administrators can receive security rows.
  Realtime is a delivery mechanism, not an authorization mechanism.
- Flutter subscribes once per cubit, cancels subscriptions on close, shows a
  non-blocking offline notice on stream errors, and reloads data after events.
  A stream error releases the dead subscription so the retry action resubscribes
  exactly once; the first delivered event clears the offline notice.
- The dashboard has five sections in one section shell: Overview, Events,
  Alerts, Detection Rules, Reports. Alert investigation is a separate route.
- Demo mode uses synthetic records and an explicit `DEMO / TEST DATA` badge; it
  is never presented as production telemetry. Live mode is labeled
  `LIVE TELEMETRY`.

## Hosted deployment status (2026-12-13)

Deployed and verified against `uqhykebllzrwmjddbnlg`: migrations 001-003, the
trusted ingest and detection functions, the AI function, both function secrets,
first administrator bootstrap, RLS-filtered Realtime delivery, and a five-minute
`pg_cron` detection schedule. Detection evaluates the current and previous
aligned window to catch late events.

Honest boundary: this project's `auth.audit_log_entries` stays empty after real
failed sign-ins, so R01 has no trusted hosted telemetry. Storage and PostgreSQL
server logs remain platform-only. The Flutter app was exercised through its RPCs
and widget tests, not on a device against the hosted project.

## Non-goals and honest boundaries

- Not a penetration-testing product.
- No custom password store or password verification.
- No machine-learning detection at this stage; there is no representative
  labelled dataset.
- No automatic forensic deletion. Retention is documented, not automated.
- No claim that prompt-pattern matching catches every prompt injection.
