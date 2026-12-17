# Salahly SecureGuard - Security Assessment

Generated evidence is in `docs/SECUREGUARD_REPORT.md`. This narrative explains
the result and its limits.

## Scope

Assessed:

1. Application security controls (RLS, grants, server-side administrator checks).
2. Security event collection and sanitization.
3. Deterministic intrusion detection R01-R06.
4. Alert generation, deduplication and risk scoring.
5. Incident management and audit history.
6. Administrator dashboard (models, cubits, rendering).

Not assessed / unavailable:

- Live hosted Supabase deployment, Auth-audit availability and Realtime
  websocket behavior.
- PostgreSQL server logs, Storage logs and platform-level infrastructure
  monitoring.
- Any external penetration test, load test or red-team exercise.
- Machine-learning detection (no labelled dataset).

## Executed results

| Measure | Result |
| --- | --- |
| Flutter tests | 1323 executed / 1323 passed / 0 failed |
| SecureGuard Flutter tests | 10 / 10 passed |
| Database assertions | 186 PASS notices (SecureGuard suite), 0 failures |
| Full regression (17 migrations, 14 suites) | 6834 PASS notices, 0 failures |
| Edge handler tests | 54 passed, 0 failed |
| Static analysis | No issues |
| Controls assessed | 6 / 7 |
| Controls passed | 6 / 6 assessed |
| Findings recorded | 18 |
| Findings fixed | 11 |
| Accepted risks | 7 |
| Open findings | 0 |

### Test-environment metrics

From the shared `security_report()` inside the rollback suite:

- Total events: 36
- Total alerts: 7
- Detection rate: 19.35% (alert-linked suspicious events / suspicious events;
  grouped alerts deliberately under-count, and the audit deliberately added
  below-threshold and out-of-window failures that must not alert)
- False-positive rate: 0.00% (no alerts were marked false positive in the local
  scenario)
- Prevention rate: 84.62% (DENIED outcomes / DENIED+SUCCESS outcomes in the
  sensitive event set)
- Detection latency: 13.05 seconds average in the local run (the previous-window
  catch-up intentionally includes events that wait for the next cycle)

These are controlled local values, not production claims. The dashboard reads
the same RPCs from the connected project when deployed.

## Passed controls

- Non-administrator reads and writes of security evidence, alerts, rules and
  incident history are denied by GRANT + RLS.
- Administrator writes require a server-verified identity; direct table updates
  are still denied and must use validated RPCs.
- Client telemetry cannot forge trusted evidence, severity, actor, source or
  trust level; it is rate-limited and excluded from detection.
- Metadata is bounded and credential-like values are rejected/redacted at the
  edge and sanitized again in the database.
- Auth-audit ingestion deduplicates platform audit ids and does not copy email or
  IP data.
- R01-R06 thresholds, risk scores, deduplication and status transitions behave as
  documented in the local suite.
- BOLA instrumentation records a verified denial while preserving the original
  `NULL` response and hiding ownership/content.
- Non-admin alert actions and rule changes are recorded as verified denial
  events rather than silently ignored.
- Incident history captures every accepted status change and note with the
  administrator identity.
- The Flutter dashboard labels demo data explicitly and reads live values only
  through the repository/RPC layer.
- Trusted ingestion rejects future/ancient timestamps, unknown event types and
  client trust downgrades; every `salahly_private` routine satisfies the project
  definer invariant.
- SQL-injection and XSS indicators are stored as inert text, and injected RPC
  parameters are bound values that cannot alter schema objects.
- Four failures below the R01 threshold, and failures outside the configured
  window, correctly produce no alert; an alert references the exact triggering
  event with a consistent score, band and explanation.
- Event and alert listings paginate by keyset without duplicates and filter by
  type and severity.
- Realtime errors release the dead subscription, retry resubscribes once, and a
  delivered event clears the offline state.

## Hosted verification (2026-12-13)

The paused project was restored and the backend was deployed through the CLI.
Verified hosted: definer invariant (0 offenders), RLS on six tables, Realtime
publication, six rules, admin RPC access, non-admin denials (403 / forbidden /
zero rows), trusted vs unverified ingestion, BOLA alerts (R02 CRITICAL 85, R03
MEDIUM 45), incident lifecycle with four history rows, a real Realtime websocket
that delivered an R06 alert to the admin and none to a customer, and a
five-minute `pg_cron` job that produced an alert for the preceding window.

Hosted verification also found and fixed a detection defect (SG-F17): events
arriving late in an aligned window were never evaluated. The window catch-up
migration is applied and the scheduled run demonstrated the fix.

## Failed or unassessed controls

- Infrastructure monitoring is **NOT ASSESSED**. The custom dashboard does not
  ingest Supabase Storage denials or PostgreSQL server logs.
- Hosted Auth audit is **AVAILABLE BUT EMPTY**: `auth.audit_log_entries` exists
  and is readable, yet five real failed sign-ins and successful sign-ins produced
  zero rows. R01 therefore has no trusted hosted telemetry and must be recorded
  as unassessed in hosted operations (SG-F07).
- The Flutter application was not run on a device against the hosted project; the
  same RPCs and a widget suite were verified instead.

## Monitoring coverage

| Source | Coverage | Status |
| --- | --- | --- |
| Application triggers and RPCs | Trusted events | HOSTED VERIFIED |
| Edge function telemetry | Schema-validated ingestion | HOSTED VERIFIED |
| Supabase Auth audit | Table exists but stays empty | HOSTED VERIFIED EMPTY (R01 unavailable) |
| PostgreSQL server logs | Not ingested | NOT ASSESSED |
| Storage access logs | Not ingested | NOT ASSESSED |
| Edge platform logs | Not ingested | NOT ASSESSED |
| Direct RLS-filtered denials | Not journaled | NOT CAPTURED |
| Scheduled detection | `pg_cron` every 5 min | HOSTED VERIFIED |
| Hosted Realtime delivery | RLS-filtered websocket | HOSTED VERIFIED |

## Accepted risks

- Supabase Auth audit is empty on this project, so R01 has no hosted telemetry
  (accepted, deployment-gated: re-check after any Auth logging/plan change).
- Storage/Postgres platform logs are outside the custom dashboard.
- Direct `profiles.role` column-write attempts are blocked before a trigger and
  are not journaled by this database path; platform logs remain the fallback.
- Prompt-injection detection is heuristic, not complete.
- Detection-rate metrics under-count grouped events.
- The first administrator requires a trusted deployment step.

Independent review found no accepted risk that must be escalated to open. Two of
them (Auth audit, Storage/Postgres logs) leave disclosed blind spots that cannot
be closed from a local environment.

## Findings fixed during implementation

- RLS/read-path and grant hardening for all security tables.
- Direct-write elimination for alerts, rules and history.
- Credential/PII sanitization and client telemetry throttling.
- Alert deduplication and concurrency guard.
- Verified BOLA denial instrumentation without changing the response contract.
- Dashboard test composition/theme issues discovered during widget testing.
- Double-encoded separator text in dashboard strings, replaced with Unicode
  escapes plus a source-hygiene regression test.
- Dead Realtime subscriptions after a stream error.
- Invoker-rights sanitizers that violated the project definer invariant; fixed in
  a follow-up migration with a permanent assertion.
- An evidence gap: the full suite had never run with SecureGuard applied.
- A window-boundary detection gap: late events were skipped; fixed with a
  current+previous window evaluation and verified hosted.
- A CLI restore/push pooler timeout; migration applied through the management
  query path and the version recorded (accepted, SG-F18).


Full detail is in `docs/secureguard_findings.json`.

## Residual limitations / deployment requirements

Completed on 2026-12-13: project restore, migrations (including the window
catch-up), both function secrets, three function deploys, administrator
bootstrap, scheduled detection, and hosted Realtime delivery.

Remaining:

- R01 depends on Auth audit records that this hosted project does not produce.
  Record it as unassessed until the platform exposes them.
- Storage access logs and PostgreSQL server logs remain outside the custom
  dashboard.
- The Flutter UI has not been exercised on a device against the hosted project.
- Approve retention/archival policy before deleting any evidence, and decide
  whether to clear the synthetic hosted verification records.
